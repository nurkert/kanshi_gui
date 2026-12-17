import 'dart:async';
import 'dart:io';

import 'package:kanshi_gui/domain/generated_profiles.dart';
import 'package:kanshi_gui/domain/kanshi/kanshi_document.dart';
import 'package:kanshi_gui/domain/kanshi/scfg.dart';
import 'package:kanshi_gui/models/profiles.dart';
import 'package:kanshi_gui/services/kanshi_config_parser.dart';
import 'package:kanshi_gui/services/kanshi_config_writer.dart';

/// Thrown by [ConfigService.saveProfiles] when the live kanshi config
/// uses `include` directives. Saving would render only the profiles
/// the GUI parsed (the main file's profiles, NOT the included
/// files') and would silently drop the `include` line, orphaning
/// every profile in the included files. Refuse rather than corrupt.
class ConfigHasIncludesException implements Exception {
  final String configPath;
  const ConfigHasIncludesException(this.configPath);
  @override
  String toString() =>
      'kanshi config at $configPath uses `include` directives. '
      'Saving would overwrite them and orphan profiles in the '
      'included files. Move profiles into the main config to '
      're-enable saving from the GUI.';
}

/// Thrown by [ConfigService.saveProfiles] when the live kanshi config holds
/// constructs the parser did not understand.
///
/// The GUI re-renders the entire config from its in-memory model, so saving a
/// file it only partially read deletes whatever it never saw. A hand-written
/// config using kanshi's optional-`enable` form used to parse as zero
/// monitors per profile; the writer skips empty profiles; the first save
/// therefore replaced the user's file with an empty one.
class ConfigNotFullyParsedException implements Exception {
  final String configPath;

  /// What would be lost, e.g. "2 of 3 output lines".
  final String loss;

  const ConfigNotFullyParsedException(this.configPath, this.loss);

  @override
  String toString() =>
      'kanshi config at $configPath uses syntax kanshi_gui does not model yet '
      '($loss would be dropped). Refusing to save rather than delete it.';
}

/// Thrown when the freshly rendered config does not read back as the model
/// that produced it. A writer bug must not reach the user's disk.
class ConfigRoundTripException implements Exception {
  final String detail;
  const ConfigRoundTripException(this.detail);
  @override
  String toString() =>
      'refusing to save: the rendered config does not read back as written '
      '($detail). This is a bug in kanshi_gui, not in your config.';
}

/// Thin filesystem layer around the kanshi config file. Parsing and rendering
/// live in [KanshiConfigParser] / [KanshiConfigWriter] respectively so they
/// can be unit-tested without touching disk.
///
/// The save path is crash-safe and rotates a small number of historical
/// snapshots. On every successful save the previous live config is copied
/// to `<backupPrefix>.<unix-ms>` and the new content is written via
/// `<configPath>.tmp` + atomic `rename`. The backup directory is pruned to
/// the newest [maxBackups] entries.
///
/// Saves are also content-deduplicated: when the rendered profiles produce
/// byte-identical output to the live config, [saveProfiles] returns
/// without writing or creating a backup. This prevents drag-then-cancel
/// cycles, undo/redo round-trips, and profile-switch-and-back from
/// littering the backup directory with identical snapshots — a long-
/// standing complaint that turned `~/.config/kanshi/` into a wall of
/// near-duplicate files.
class ConfigService {
  /// Default location of the kanshi config (`~/.config/kanshi/config`).
  final String configPath;
  /// Backup files use this as their prefix and append `.<unix-ms>`. Older
  /// releases used the prefix verbatim as a single backup file; the
  /// rotation introduced in 1.3.1 keeps the prefix for compat with the
  /// constructor argument while writing timestamped variants. 1.5.7
  /// relocates the default into a `backups/` sub-directory so the main
  /// config dir stays tidy.
  final String backupPrefix;
  /// How many timestamped backups to retain. Older ones are pruned after
  /// each successful save. Mutable so the settings UI can retune it.
  int maxBackups;

  /// Write options used when serialising profiles. Defaults to a
  /// compositor-neutral profile (no Sway-specific exec lines). The Sway
  /// backend (or callers that know they target Sway) override this.
  KanshiWriteOptions writeOptions;

  ConfigService({
    String? configPath,
    String? backupPrefix,
    KanshiWriteOptions? writeOptions,
    this.maxBackups = 10,
  })  : configPath = configPath ??
            "${Platform.environment['HOME']}/.config/kanshi/config",
        backupPrefix = backupPrefix ??
            "${Platform.environment['HOME']}/.config/kanshi/backups/config.bak",
        writeOptions = writeOptions ?? KanshiWriteOptions.swayDefaults;

  Future<List<Profile>> loadProfiles() async {
    final file = File(configPath);
    if (!await file.exists()) return [];
    final content = await file.readAsString();
    return KanshiConfigParser.parse(content);
  }

  /// Whether the file still holds workspace `exec` lines in a shape this
  /// version knows does not work.
  ///
  /// The `; `-joined `exec swaymsg "…"` chain every release before 2.1.1
  /// wrote is handed to `/bin/sh` by kanshi, which splits it on the
  /// semicolons and — where a display's EDID carries a bracket — refuses the
  /// whole line. A config in that shape places nothing at all with the app
  /// closed, so it is worth one rewrite on launch.
  Future<bool> carriesLegacyWorkspaceExec() async {
    try {
      final file = File(configPath);
      if (!await file.exists()) return false;
      final raw = await file.readAsString();
      // The `;`-joined chain: kanshi hands it to /bin/sh, which read the
      // semicolons as command separators and looked the rest up as programs.
      if (raw.contains('exec swaymsg "')) return true;

      // And the shape after that one: a binding that names the screen THIS
      // setup uses. sway keeps the first binding a session is given and
      // ignores every later one, so a per-setup answer stops being true the
      // moment a second setup activates — dock a laptop and all nine
      // workspaces stay on the panel for the rest of the session, whatever
      // the file says. See [workspaceHomes].
      //
      // Recognised by the setups disagreeing with each other rather than by
      // counting targets: a workspace legitimately has one target when every
      // setup puts it on the same screen, and a config that is already right
      // must not be rewritten on every launch.
      final blocks = <List<String>>[];
      List<String>? current;
      for (final line in raw.split('\n')) {
        final trimmed = line.trim();
        if (trimmed.startsWith('profile ')) {
          current = <String>[];
          blocks.add(current);
        } else if (current != null &&
            trimmed.startsWith('exec swaymsg workspace ')) {
          current.add(trimmed);
        }
      }
      final withBindings = blocks.where((b) => b.isNotEmpty).toList();
      if (withBindings.length < 2) return false;
      return withBindings
          .any((b) => b.join('\n') != withBindings.first.join('\n'));
    } catch (_) {
      return false;
    }
  }

  /// Whether the file's workspace-helper line disagrees with [writeOptions]:
  /// the helper is switched on and a profile with workspace bindings lacks
  /// the line (the cheap signal that the file predates the switch), or it is
  /// switched off and the line is still there.
  ///
  /// The switch lives in systemd and can change with the app closed, and an
  /// upgrade brings the option to a config that was written before it
  /// existed. Either way the file would say something the switch does not
  /// until the next save, so the app rewrites it once on launch.
  Future<bool> workspaceHelperLineDisagrees() async {
    try {
      final file = File(configPath);
      if (!await file.exists()) return false;
      final want = writeOptions.injectSwayWorkspaceExec &&
          writeOptions.useWorkspaceHelper;
      final helper = 'exec ${KanshiWriteOptions.workspaceHelperCommand}';
      var bindingBlocks = 0;
      var helperBlocks = 0;
      var inBlock = false;
      var hasBindings = false;
      var hasHelper = false;
      void close() {
        if (!inBlock) return;
        if (hasBindings) bindingBlocks++;
        if (hasHelper) helperBlocks++;
      }

      for (final line in (await file.readAsString()).split('\n')) {
        final trimmed = line.trim();
        if (trimmed.startsWith('profile ')) {
          close();
          inBlock = true;
          hasBindings = false;
          hasHelper = false;
        } else if (trimmed.startsWith('exec swaymsg workspace ')) {
          hasBindings = true;
        } else if (trimmed == helper) {
          hasHelper = true;
        }
      }
      close();
      // Switched on, the helper line stands INSTEAD of the bindings since
      // 2.5.0: a file that still has bindings predates that, whether or not
      // it has the line beside them.
      return want ? bindingBlocks > 0 : helperBlocks > 0;
    } catch (_) {
      return false;
    }
  }

  /// Whether the generated section of the file — a screen alone, one screen
  /// more — is not what [writeOptions] would write for [profiles] now.
  ///
  /// It is missing after an upgrade, and out of date when the helper was
  /// installed or removed, or a setting changed, while the app was closed.
  /// Compared as text: the section is derived from the setups alone, so the
  /// same setups give the same bytes.
  Future<bool> generatedSectionDisagrees(List<Profile> profiles) async {
    try {
      final file = File(configPath);
      if (!await file.exists()) return false;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return false;
      final want = KanshiConfigWriter.generated(profiles, writeOptions);
      final at = raw.indexOf(generatedMarker);
      final have = at < 0 ? '' : raw.substring(at);
      return have.trim() != want.trim();
    } catch (_) {
      return false;
    }
  }

  /// Whether the file's lid lines disagree with [writeOptions]: the lid
  /// switch is on and a profile carries neither the lid line nor the helper
  /// line (which does the lid too), or it is off and a lid line is left.
  ///
  /// Same reason as [workspaceHelperLineDisagrees]: an upgrade, or a file
  /// written by an older version, would otherwise say something the setting
  /// does not until the next save.
  Future<bool> lidHelperLineDisagrees() async {
    try {
      final file = File(configPath);
      if (!await file.exists()) return false;
      final lid = 'exec ${KanshiWriteOptions.lidHelperCommand}';
      final helper = 'exec ${KanshiWriteOptions.workspaceHelperCommand}';
      var blocks = 0;
      var covered = 0;
      var lidLines = 0;
      var inBlock = false;
      var hasCover = false;
      void close() {
        if (!inBlock) return;
        blocks++;
        if (hasCover) covered++;
      }

      for (final line in (await file.readAsString()).split('\n')) {
        final trimmed = line.trim();
        if (trimmed.startsWith('profile ')) {
          close();
          inBlock = true;
          hasCover = false;
        } else if (trimmed == lid) {
          lidLines++;
          hasCover = true;
        } else if (trimmed == helper) {
          hasCover = true;
        }
      }
      close();
      return writeOptions.useLidHelper ? covered < blocks : lidLines > 0;
    } catch (_) {
      return false;
    }
  }

  /// Rewrites a config whose `transform` values are in sway's naming rather
  /// than kanshi's, and stamps the file so it is only ever done once.
  ///
  /// Every release up to 2.3.0 read the rotation off sway's IPC and wrote that
  /// number straight into the config file. Sway and the wlr-output-management
  /// protocol kanshi speaks disagree about which orientation is called `90`
  /// and which `270` (see [swayTransformFor]), so a portrait screen came back
  /// from every reboot standing on its head — invisibly, because the GUI read
  /// the same wrong number back and reported no drift. Rotating it in the GUI
  /// applied the right thing live and then saved the wrong thing again, which
  /// is why it kept coming back.
  ///
  /// Only `output` lines inside profiles this app wrote are touched,
  /// recognised by their `# kanshi_gui:` annotations. A hand-written profile
  /// always meant kanshi's names and must be left alone — but the file still
  /// gets the marker, so a later save through the GUI is not mistaken for a
  /// legacy one.
  ///
  /// Returns true when a value actually changed, so the caller can decide
  /// whether the running compositor needs to hear about it.
  Future<bool> migrateTransformConvention() async {
    final file = File(configPath);
    if (!await file.exists()) return false;
    final String raw;
    try {
      raw = await file.readAsString();
    } catch (_) {
      return false;
    }
    if (raw.trim().isEmpty) return false;
    if (raw.contains(KanshiConfigWriter.transformConventionMarker)) {
      return false;
    }

    // Tag every line with the profile block it belongs to, so the annotation
    // test below is scoped to one profile rather than the whole file.
    final lines = raw.split('\n');
    final blockOf = List<int>.filled(lines.length, -1);
    var block = -1;
    var depth = 0;
    for (var i = 0; i < lines.length; i++) {
      final trimmed = lines[i].trim();
      if (depth == 0 && trimmed.startsWith('profile ')) {
        block++;
        blockOf[i] = block;
        depth += '{'.allMatches(trimmed).length;
        continue;
      }
      if (depth > 0) {
        blockOf[i] = block;
        depth += '{'.allMatches(trimmed).length;
        depth -= '}'.allMatches(trimmed).length;
      }
    }
    final ours = <int>{
      for (var i = 0; i < lines.length; i++)
        if (blockOf[i] >= 0 && lines[i].trim().startsWith('# kanshi_gui:'))
          blockOf[i],
    };

    final swap = RegExp(r'(\btransform\s+)(90|270)\b');
    var changed = false;
    for (var i = 0; i < lines.length; i++) {
      if (!ours.contains(blockOf[i])) continue;
      if (!lines[i].trim().startsWith('output ')) continue;
      final rewritten = lines[i].replaceAllMapped(
        swap,
        (m) => '${m.group(1)}${m.group(2) == '90' ? '270' : '90'}',
      );
      if (rewritten != lines[i]) {
        lines[i] = rewritten;
        changed = true;
      }
    }

    // Nothing rotated, nothing to correct — and opening the app must not
    // write to disk. The scan is pure string work and simply runs again next
    // launch; the marker gets stamped by the first real save instead.
    if (!changed) return false;

    await _writeRawAtomically(
      '${KanshiConfigWriter.transformConventionMarker}\n${lines.join('\n')}',
    );
    return true;
  }

  /// Backup + tmp + atomic rename, for a rewrite that bypasses the renderer.
  /// Same contract as the save path: the previous file is snapshotted first,
  /// and a failed write leaves the live config untouched.
  Future<void> _writeRawAtomically(String content) async {
    final file = File(configPath);
    await Directory(file.parent.path).create(recursive: true);
    await Directory(File(backupPrefix).parent.path).create(recursive: true);
    File? backup;
    if (await file.exists()) {
      final ts = DateTime.now().millisecondsSinceEpoch;
      backup = await file.copy('$backupPrefix.$ts');
    }
    final tmp = File('$configPath.tmp.${pid}_${_writeSeq++}');
    try {
      await tmp.writeAsString(content, flush: true);
      await tmp.rename(configPath);
    } catch (e) {
      if (await tmp.exists()) {
        try {
          await tmp.delete();
        } catch (_) {/* best effort cleanup */}
      }
      if (backup != null && await backup.exists()) {
        try {
          await backup.copy(configPath);
        } catch (_) {/* best effort */}
      }
      rethrow;
    }
    _unparsedCache = null;
    _unparsedCacheValid = false;
    await _pruneBackups();
  }

  /// True iff the live kanshi config contains an `include <pattern>`
  /// directive (kanshi's DSL feature for splitting profiles across
  /// files). Result is cached after the first call to keep the save
  /// hot-path fast — the file's include-status is treated as stable
  /// for the lifetime of the controller; a user who edits in their
  /// includes mid-session needs to relaunch the GUI.
  ///
  /// `#`-commented include lines do not count; the line is stripped
  /// of trailing comments via the same simple split as
  /// `KanshiConfigParser._stripComments`.
  bool? _hasIncludesCache;
  Future<bool> hasIncludeDirectives() async {
    final cached = _hasIncludesCache;
    if (cached != null) return cached;
    final file = File(configPath);
    if (!await file.exists()) {
      _hasIncludesCache = false;
      return false;
    }
    final content = await file.readAsString();
    final result = content.split('\n').any((line) {
      // Strip inline comments. We don't care about quoting here —
      // kanshi profile names with literal `#` are not a real
      // collision risk because the include directive lives outside
      // any profile block.
      final hashIdx = line.indexOf('#');
      final stripped = (hashIdx == -1 ? line : line.substring(0, hashIdx))
          .trim();
      // `include <pattern>` — pattern must be non-empty.
      return RegExp(r'^include\s+\S').hasMatch(stripped);
    });
    _hasIncludesCache = result;
    return result;
  }

  /// Describes what the parser could not read out of the live config, or null
  /// when it understood all of it (including when there is no file yet).
  ///
  /// Cached like [hasIncludeDirectives], and for the same reason: it is
  /// consulted on the save hot path and the file's shape is treated as stable
  /// for the lifetime of the controller. [invalidateInspectionCache] clears
  /// it after the GUI itself rewrites the file.
  String? _unparsedCache;
  bool _unparsedCacheValid = false;
  Future<String?> unparsedContentDescription() async {
    if (_unparsedCacheValid) return _unparsedCache;
    final file = File(configPath);
    if (!await file.exists()) {
      _unparsedCache = null;
      _unparsedCacheValid = true;
      return null;
    }
    final content = await file.readAsString();
    _unparsedCache = KanshiConfigParser.diagnose(content).lossDescription;
    _unparsedCacheValid = true;
    return _unparsedCache;
  }

  /// Drops the cached inspection results. Called after the GUI writes the
  /// file, since it just replaced the content the cache described.
  void invalidateInspectionCache() {
    _unparsedCacheValid = false;
    _unparsedCache = null;
    _hasIncludesCache = null;
  }

  /// Rewrites only what this app owns inside an existing config.
  ///
  /// The alternative — re-rendering the whole file from the model, which is
  /// what this did for its whole life — deletes everything the model cannot
  /// represent. Editing in place means the app can only lose what it
  /// deliberately replaces.
  String _editInPlace(String existing, List<Profile> profiles) {
    final doc = KanshiDocument.parse(existing);
    // Out first, so a new setup is appended after the user's own profiles
    // and not after the fallbacks; back in at the end.
    doc.removeGeneratedProfiles();

    // Profiles the current parser genuinely read — meaning it found outputs
    // in them, not merely that it saw the header. A profile parsed as empty
    // is one the app could NOT read, and its absence from the model means
    // "I never saw it", not "the user deleted it". Treating those two the
    // same is how a hand-written profile would get removed by a save that
    // was only meant to touch a different one.
    final readable = {
      for (final p in KanshiConfigParser.parse(existing))
        if (p.monitors.isNotEmpty) p.name,
    };
    final modelNames = profiles.map((p) => p.name).toSet();

    for (final p in profiles) {
      if (p.monitors.isEmpty) continue;
      // Render the profile with the normal writer, then take its body: the
      // rendering rules stay in one place and this only decides where the
      // result goes.
      final block = KanshiConfigWriter.render([p],
          options: writeOptions, among: profiles);
      _assertBlockRoundTrips(p, block);
      final nodes = ScfgDocument.parse(block).nodes;
      if (nodes.isEmpty) continue;
      if (!doc.replaceManagedChildren(p.name, nodes.first.children,
          trailing: nodes.first.trailingLines)) {
        doc.appendProfile(block.trimRight().split('\n'));
      }
    }

    for (final name in doc.profileNames.toList()) {
      if (modelNames.contains(name)) continue;
      if (!readable.contains(name)) continue;
      doc.removeProfile(name);
    }
    // Last, and always last: kanshi applies the first profile that fits, so
    // a setup appended above must still come before the fallbacks.
    doc.appendText(KanshiConfigWriter.generated(profiles, writeOptions));
    return doc.render();
  }

  /// Verifies that a profile block reads back as the profile that produced
  /// it.
  ///
  /// Scoped to the app's OWN rendering, not the whole file: since M9 the file
  /// legitimately contains profiles and directives the model cannot express,
  /// and comparing against those would report a loss that is actually a
  /// preservation. What must hold is that nothing the app wrote came back
  /// wrong — the check that would have caught the transposed-mode oscillation
  /// before it shipped.
  static void _assertBlockRoundTrips(Profile profile, String block) {
    final back = KanshiConfigParser.parse(block);
    if (back.length != 1) {
      throw ConfigRoundTripException(
          'profile "${profile.name}" rendered to ${back.length} profiles');
    }
    if (back.single.name != profile.name) {
      throw ConfigRoundTripException(
          'profile "${profile.name}" came back as "${back.single.name}"');
    }
    if (back.single.monitors.length != profile.monitors.length) {
      throw ConfigRoundTripException(
          'profile "${profile.name}" wrote ${profile.monitors.length} '
          'outputs, read back ${back.single.monitors.length}');
    }
  }

  /// Serialises writes so two saves can never interleave.
  ///
  /// [saveProfiles] is async and was previously re-entrant: two overlapping
  /// calls both took a backup, both wrote the SAME `<path>.tmp`, and both
  /// renamed it over the live config. The loser's rename hit a file the
  /// winner had already moved, and the file could end up holding the older
  /// of the two renders — i.e. an edit silently rolled back.
  Future<void> _writeChain = Future.value();

  /// Distinguishes temp files between processes and instances.
  static int _writeSeq = 0;

  Future<void> saveProfiles(List<Profile> profiles) {
    // A snapshot per call: `profiles` and its Profile objects are mutable and
    // owned by the controller, which keeps editing while a write is queued.
    // Without this, a queued save would render whatever the model looks like
    // when it finally runs, not what the caller asked to persist.
    final snapshot = [
      for (final p in profiles)
        Profile(
          name: p.name,
          monitors: List.of(p.monitors),
          workspaceMap:
              p.workspaceMap == null ? null : Map.of(p.workspaceMap!),
        ),
    ];
    final completer = Completer<void>();
    _writeChain = _writeChain.then((_) async {
      try {
        await _saveProfilesLocked(snapshot);
        completer.complete();
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<void> _saveProfilesLocked(List<Profile> profiles) async {
    // The include refusal is gone too, and for the same reason as M2's gate:
    // it existed because re-rendering dropped the `include` line and orphaned
    // every profile in the included files. Editing in place preserves the
    // line, and profiles defined elsewhere were never in this file to lose.

    // M2's refusal gate is gone, and deliberately so. It existed because the
    // writer re-rendered the whole file from the model, so anything the
    // parser had not read was deleted. Since M9 the save edits the document
    // in place and only replaces what this app owns, which means a config
    // full of syntax the model cannot express is no longer dangerous to save
    // — and refusing to save it would leave those users with a read-only app
    // for no remaining reason.

    final existing =
        await File(configPath).exists() ? await File(configPath).readAsString() : null;
    final String rendered;
    if (existing == null || existing.trim().isEmpty) {
      // Nothing to preserve — render from the model, verifying each block.
      for (final p in profiles.where((p) => p.monitors.isNotEmpty)) {
        _assertBlockRoundTrips(
            p, KanshiConfigWriter.render([p], options: writeOptions));
      }
      rendered = KanshiConfigWriter.render(profiles,
          options: writeOptions, withGenerated: true);
    } else {
      rendered = _editInPlace(existing, profiles);
    }


    // Stamp the convention the `transform` values below are written in, so a
    // later launch does not mistake this file for one an older release wrote
    // and flip every rotation. Applies to both branches above: a rendered file
    // and an edited-in-place one are equally ours.
    // See [migrateTransformConvention].
    final stamped =
        rendered.contains(KanshiConfigWriter.transformConventionMarker)
            ? rendered
            : '${KanshiConfigWriter.transformConventionMarker}\n$rendered';

    final file = File(configPath);
    await Directory(file.parent.path).create(recursive: true);

    // One-time relocation of any legacy `<configDir>/config.bak[.<ts>]`
    // files into the new `<configDir>/backups/` layout. Lazy + idempotent.
    await _migrateLegacyBackupsIfNeeded();

    // Skip-if-identical: when the rendered output is byte-for-byte the
    // same as the live config, suppress the save entirely. Without
    // this, drag-then-drop-back / undo-redo round-trips / profile-
    // switch-and-back each produce an identical backup snapshot,
    // burning through the rotation ring within minutes.
    if (await file.exists()) {
      try {
        final current = await file.readAsString();
        if (current == stamped) return;
      } catch (_) {
        // Read failed (permissions, disk error, …) — fall through and
        // let the write attempt either succeed or surface the real
        // error from there.
      }
    }

    await Directory(File(backupPrefix).parent.path).create(recursive: true);

    File? backup;
    if (await file.exists()) {
      // Snapshot the current live config to a fresh timestamped backup
      // *before* attempting the new write, so we can roll back if the
      // tmp+rename below fails for any reason.
      final ts = DateTime.now().millisecondsSinceEpoch;
      backup = await file.copy('$backupPrefix.$ts');
    }

    final tmp = File('$configPath.tmp.${pid}_${_writeSeq++}');
    try {
      // Atomic write: a partial failure leaves the live config untouched
      // (the tmp file is on the same filesystem so rename is atomic).
      await tmp.writeAsString(stamped, flush: true);
      await tmp.rename(configPath);
    } catch (e) {
      if (await tmp.exists()) {
        try {
          await tmp.delete();
        } catch (_) {/* best effort cleanup */}
      }
      if (backup != null && await backup.exists()) {
        // Best-effort restore: if the live config was clobbered before
        // the rename failed (it shouldn't have been, but defend anyway),
        // copy the backup back.
        try {
          await backup.copy(configPath);
        } catch (_) {/* best effort */}
      }
      rethrow;
    }

    // The file the inspection cache described has just been replaced by our
    // own output, which is lossless by construction (gate 2 above).
    _unparsedCache = null;
    _unparsedCacheValid = true;

    // Pruning happens after a successful write so a failed save never
    // walks the backup ring forward.
    await _pruneBackups();
  }

  /// Returns the timestamped backup files, newest first.
  Future<List<File>> listBackups() async {
    final prefixFile = File(backupPrefix);
    final dir = Directory(prefixFile.parent.path);
    if (!await dir.exists()) return [];
    final base = prefixFile.uri.pathSegments.last;
    final entries = <File>[];
    await for (final ent in dir.list(followLinks: false)) {
      if (ent is! File) continue;
      final name = ent.uri.pathSegments.last;
      if (!name.startsWith('$base.')) continue;
      // Reject anything that doesn't have a numeric timestamp suffix —
      // we share the directory with the live config and any stray files.
      final suffix = name.substring(base.length + 1);
      if (int.tryParse(suffix) == null) continue;
      entries.add(ent);
    }
    entries.sort((a, b) {
      int ts(String p) => int.parse(p.substring(p.lastIndexOf('.') + 1));
      return ts(b.path).compareTo(ts(a.path));
    });
    return entries;
  }

  /// Newest timestamped backup, or null if no rotated backup exists.
  Future<File?> newestBackup() async {
    final list = await listBackups();
    return list.isEmpty ? null : list.first;
  }

  Future<void> _pruneBackups() async {
    final list = await listBackups();
    if (list.length <= maxBackups) return;
    for (final f in list.skip(maxBackups)) {
      try {
        await f.delete();
      } catch (_) {/* best effort */}
    }
  }

  /// Set once we've checked / completed the one-time relocation of
  /// legacy backups for the lifetime of this [ConfigService] instance.
  /// Subsequent saves skip the scan; instance-scoped is fine because
  /// after the first migration the source directory has no matching
  /// files left to move anyway.
  bool _legacyMigrationDone = false;

  /// Move any `config.bak[.<ts>]` files that pre-1.5.7 releases dropped
  /// next to the live config into the new `<backupDir>/` layout, and
  /// delete the pre-1.3.1 single-file `config.bak` (no suffix) since
  /// the rotation logic has never been able to clean it up. Skipped
  /// when backup and config directories coincide (test fixtures and
  /// users who explicitly opt into the old layout).
  Future<void> _migrateLegacyBackupsIfNeeded() async {
    if (_legacyMigrationDone) return;
    _legacyMigrationDone = true;

    final configDir = File(configPath).parent.path;
    final backupFile = File(backupPrefix);
    final backupDir = backupFile.parent.path;
    if (configDir == backupDir) return;

    final liveDir = Directory(configDir);
    if (!await liveDir.exists()) return;
    final base = backupFile.uri.pathSegments.last; // e.g. "config.bak"

    final toMigrate = <File>[];
    final toDelete = <File>[];
    await for (final ent in liveDir.list(followLinks: false)) {
      if (ent is! File) continue;
      final name = ent.uri.pathSegments.last;
      if (name == base) {
        // Pre-rotation single-file backup — orphan since 1.3.1.
        toDelete.add(ent);
        continue;
      }
      if (!name.startsWith('$base.')) continue;
      final suffix = name.substring(base.length + 1);
      // Only relocate the canonical timestamped form. Anything else
      // (e.g. `config.bak.notes`) is the user's — leave it alone.
      if (int.tryParse(suffix) == null) continue;
      toMigrate.add(ent);
    }

    if (toMigrate.isNotEmpty) {
      await Directory(backupDir).create(recursive: true);
    }
    for (final src in toMigrate) {
      final name = src.uri.pathSegments.last;
      final dest = '$backupDir/$name';
      try {
        await src.rename(dest);
      } catch (_) {
        // Cross-filesystem rename fails with EXDEV — copy then delete.
        try {
          await src.copy(dest);
          await src.delete();
        } catch (_) {/* best effort */}
      }
    }
    for (final f in toDelete) {
      try {
        await f.delete();
      } catch (_) {/* best effort */}
    }
  }
}
