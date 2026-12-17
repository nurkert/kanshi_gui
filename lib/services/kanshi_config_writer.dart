import 'package:kanshi_gui/domain/generated_profiles.dart';
import 'package:kanshi_gui/domain/mirror_geometry.dart';
import 'package:kanshi_gui/domain/output_identity.dart';
import 'package:kanshi_gui/domain/workspace_declared.dart';
import 'package:kanshi_gui/domain/workspace_layout.dart';
import 'package:kanshi_gui/domain/workspace_plan.dart';
import 'package:kanshi_gui/models/monitor_mode.dart';
import 'package:kanshi_gui/models/monitor_tile_data.dart';
import 'package:kanshi_gui/models/profiles.dart';
import 'package:kanshi_gui/services/layout_math.dart';

// Workspace distribution moved to lib/domain/workspace_layout.dart — it is
// pure geometry over ranked outputs and has nothing to do with rendering a
// config file. Re-exported so the existing importers are untouched.
export 'package:kanshi_gui/domain/workspace_layout.dart';

/// Knobs that influence what the [KanshiConfigWriter] emits in addition to
/// the bare per-output lines. These reflect the historically Sway-specific
/// behaviours of the app — they default to *off* so the writer is
/// compositor-neutral by default and only enables the Sway extras when the
/// caller (typically the SwayBackend) explicitly asks for them.

class KanshiWriteOptions {
  final bool injectSwayWorkspaceExec;
  final bool writeCurrentProfileMarker;
  /// Emit `exec wl-mirror …` lines for outputs whose `mirrorOf` is set.
  /// Sway-only — wl-mirror runs on any wlroots compositor in principle
  /// but the rest of the GUI's mirror UX (capability flag, toggle menu)
  /// is gated on the Sway backend, so the writer follows suit. Off in
  /// neutral mode so wlr-randr-style profiles stay portable.
  final bool injectMirrorExec;
  /// Which [WorkspaceDistribution] the injected workspace chain uses.
  /// Ignored when [injectSwayWorkspaceExec] is false.
  final WorkspaceDistribution workspaceDistribution;
  /// Whether a setup's observed [Profile.workspaceMap] overlays the
  /// distribution rule ("keep them where I put them") or is ignored in favour
  /// of the rule alone. Off by default: a user who picked a distribution
  /// asked for that distribution, and an observation that contradicts it is
  /// as likely to be an accident as a preference. Ignored when
  /// [injectSwayWorkspaceExec] is false.
  final bool followProfileWorkspaceMap;
  /// `--scaling` mode for the boot-fallback `exec wl-mirror …` lines.
  /// Ignored when [injectMirrorExec] is false. Mirrors the live
  /// MirrorRunner setting so the config and the GUI agree.
  final String mirrorScaling;
  /// Start the boot-fallback mirror through `kanshi-gui-mirror` instead of
  /// calling `wl-mirror` directly. The launcher refuses to start a second
  /// wl-mirror for a destination that already has one, which a config line
  /// cannot express on its own (see the script for why). On only when the
  /// launcher is installed; a config that names a program the machine does
  /// not have would mirror nothing at boot.
  final bool useMirrorLauncher;
  /// Add `exec kanshi-gui-workspaced --from-kanshi` to every profile while
  /// workspace placement is on, so kanshi itself starts the helper once the
  /// profile is applied. Written even where no `exec swaymsg workspace …`
  /// binding could be (a display name a shell cannot be trusted with): the
  /// helper talks to sway's socket, so that is exactly where it still works.
  /// Ignored when [injectSwayWorkspaceExec] is false. On
  /// only when the helper is installed AND the user switched on "Keep this up
  /// with the app closed": the line moves open workspaces after a dock, which
  /// is what that switch promises and nothing else does.
  final bool useWorkspaceHelper;

  /// The command [useWorkspaceHelper] writes. Plain words only — kanshi hands
  /// it to /bin/sh.
  static const workspaceHelperCommand = 'kanshi-gui-workspaced --from-kanshi';

  /// Add `exec kanshi-gui-workspaced --lid` to every profile, so a profile
  /// kanshi applies with the lid closed does not leave the built-in screen
  /// on. kanshi re-applies on every plug and every save, and each time it
  /// switches the panel back on — a sway binding only fires when the lid
  /// moves, so this is the one moment nothing else covers. Where the
  /// [workspaceHelperCommand] line is written it does the lid first, and
  /// this line is left out: one process, so the workspaces are placed on the
  /// screens that are still on. Sway-only, like the binding.
  final bool useLidHelper;

  /// The command [useLidHelper] writes. Plain words only.
  static const lidHelperCommand = 'kanshi-gui-workspaced --lid';

  /// Write a fallback profile for every screen alone, so a screen a setup
  /// switches off comes back on when it is the only one left. See
  /// lib/domain/generated_profiles.dart. On unless the user switched it off:
  /// it applies to every compositor and needs nothing installed.
  final bool screenAloneComesOn;

  /// Write, for every setup, a profile that kanshi matches with one screen
  /// more and that starts the helper to ask — mirror or extend. Only where
  /// the helper is installed, the compositor is sway, and the user has not
  /// switched it off; a profile that names a program the machine does not
  /// have would only log an error on every unknown screen.
  final bool askAboutNewScreen;

  const KanshiWriteOptions({
    this.injectSwayWorkspaceExec = false,
    this.writeCurrentProfileMarker = false,
    this.injectMirrorExec = false,
    this.workspaceDistribution = WorkspaceDistribution.interleaved,
    this.followProfileWorkspaceMap = false,
    this.mirrorScaling = 'fit',
    this.useMirrorLauncher = false,
    this.useWorkspaceHelper = false,
    this.useLidHelper = false,
    this.screenAloneComesOn = false,
    this.askAboutNewScreen = false,
  });

  KanshiWriteOptions copyWith({
    bool? injectSwayWorkspaceExec,
    bool? writeCurrentProfileMarker,
    bool? injectMirrorExec,
    WorkspaceDistribution? workspaceDistribution,
    bool? followProfileWorkspaceMap,
    String? mirrorScaling,
    bool? useMirrorLauncher,
    bool? useWorkspaceHelper,
    bool? useLidHelper,
    bool? screenAloneComesOn,
    bool? askAboutNewScreen,
  }) {
    return KanshiWriteOptions(
      injectSwayWorkspaceExec:
          injectSwayWorkspaceExec ?? this.injectSwayWorkspaceExec,
      writeCurrentProfileMarker:
          writeCurrentProfileMarker ?? this.writeCurrentProfileMarker,
      injectMirrorExec: injectMirrorExec ?? this.injectMirrorExec,
      workspaceDistribution:
          workspaceDistribution ?? this.workspaceDistribution,
      followProfileWorkspaceMap:
          followProfileWorkspaceMap ?? this.followProfileWorkspaceMap,
      mirrorScaling: mirrorScaling ?? this.mirrorScaling,
      useMirrorLauncher: useMirrorLauncher ?? this.useMirrorLauncher,
      useWorkspaceHelper: useWorkspaceHelper ?? this.useWorkspaceHelper,
      useLidHelper: useLidHelper ?? this.useLidHelper,
      screenAloneComesOn: screenAloneComesOn ?? this.screenAloneComesOn,
      askAboutNewScreen: askAboutNewScreen ?? this.askAboutNewScreen,
    );
  }

  static const swayDefaults = KanshiWriteOptions(
    injectSwayWorkspaceExec: true,
    writeCurrentProfileMarker: true,
    injectMirrorExec: true,
  );

  static const neutral = KanshiWriteOptions();
}

class KanshiConfigWriter {
  KanshiConfigWriter._();

  /// Escapes a profile name for the single-quoted `profile '<name>' {` form.
  ///
  /// Before this, the name went in raw: a profile called "Nico's Desk"
  /// produced `profile 'Nico's Desk' {`, which kanshi refuses to parse. The
  /// daemon then stops managing displays altogether and the GUI can no
  /// longer read its own profiles back — from one apostrophe in a rename
  /// box. [KanshiConfigParser] performs the inverse.
  /// Sanitises a value going into a `# kanshi_gui:…` annotation.
  ///
  /// These are comments — kanshi never executes them — but they are still
  /// *lines*. A newline inside one ends the comment and whatever follows
  /// becomes a config directive in its own right, which is a way to smuggle
  /// an `exec` into the file from an EDID string or a hand-edited value.
  /// Control characters out, apostrophes escaped for the parser that reads
  /// these back.
  static String _annotationValue(String value) => value
      .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')
      .replaceAll("'", r"\'");

  /// Control characters go first: a newline in a name would end the
  /// `profile '…' {` line and turn the rest into config directives.
  static String escapeProfileName(String name) => name
      .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')
      .replaceAll('\\', r'\\')
      .replaceAll("'", r"\'");

  /// Stamped at the top of every file this app writes — by the save path, not
  /// by [render], so a caller rendering a single block for inspection gets the
  /// block and nothing else. Its presence says the
  /// `transform` values below are in the wlr-output-management sense — the one
  /// kanshi itself executes — rather than the sway IPC names releases up to
  /// 2.3.0 wrote there by mistake. See
  /// [ConfigService.migrateTransformConvention].
  static const transformConventionMarker =
      '# kanshi_gui:transform wlr-output-management';

  /// [among] are all the setups there are, when [profiles] is only some of
  /// them: the save renders one block at a time and puts each into the
  /// existing file, and the fixed workspace lists have to span every setup
  /// all the same ([workspaceHomes]). Rendered one at a time without it, each
  /// block named only its own screens — the shape sway keeps forever after
  /// the first dock.
  ///
  /// [withGenerated] appends the generated section
  /// ([renderGeneratedProfiles]). Off for a single block; the save puts the
  /// section at the end of the whole file itself.
  static String render(
    List<Profile> profiles, {
    KanshiWriteOptions options = KanshiWriteOptions.neutral,
    List<Profile>? among,
    bool withGenerated = false,
  }) {
    final buffer = StringBuffer();
    // Worked out once, from ALL the setups, and written identically into
    // every one of them. A `workspace N output X` binding outlives the desk it
    // was written for — sway keeps the first one it was given and ignores
    // every later one — so a per-profile answer is a trap the moment you
    // dock. See [workspaceHomes].
    final homes = options.injectSwayWorkspaceExec
        ? workspaceHomes(
            profiles: among ?? profiles,
            distribution: options.workspaceDistribution,
            followProfileMap: options.followProfileWorkspaceMap,
          )
        : const <int, List<OutputCriteria>>{};
    for (final profile in profiles) {
      if (profile.monitors.isEmpty) continue;
      _renderProfile(buffer, profile, options, homes);
    }
    if (withGenerated) buffer.write(generated(among ?? profiles, options));
    return buffer.toString();
  }

  /// The generated section for [profiles] under [options]; empty when both
  /// kinds are off or there is nothing to generate.
  static String generated(List<Profile> profiles, KanshiWriteOptions options) =>
      renderGeneratedProfiles(
        profiles,
        alone: options.screenAloneComesOn,
        askNewScreen: options.askAboutNewScreen,
      );

  /// How a profile's comment block names the rule. See
  /// [placementCommentLines].
  static String _placementRule(KanshiWriteOptions options, bool followsMap) {
    if (followsMap) return 'as arranged in kanshi_gui';
    return switch (options.workspaceDistribution) {
      WorkspaceDistribution.interleaved => 'round robin, left to right',
      WorkspaceDistribution.grouped => 'a block per screen, left to right',
    };
  }

  static void _renderProfile(
    StringBuffer buffer,
    Profile profile,
    KanshiWriteOptions options,
    Map<int, List<OutputCriteria>> homes,
  ) {
    final referenceMonitors =
        profile.monitors.where((m) => m.enabled).toList();
    final baseForOffsets =
        referenceMonitors.isNotEmpty ? referenceMonitors : profile.monitors;

    final minX =
        baseForOffsets.map((m) => m.x).reduce((a, b) => a < b ? a : b);
    final minY =
        baseForOffsets.map((m) => m.y).reduce((a, b) => a < b ? a : b);
    final offsetX = (minX < 0) ? -minX : 0.0;
    final offsetY = (minY < 0) ? -minY : 0.0;

    final sanitized = profile.monitors
        .map((m) => _sanitizeMonitor(m, offsetX, offsetY))
        .toList()
      ..sort((a, b) {
        final byX = a.x.compareTo(b.x);
        if (byX != 0) return byX;
        return a.id.compareTo(b.id);
      });
    // Hard guarantee: never emit an overlapping layout. Sway stacks outputs
    // that share logical coordinates, which is the "a screen landed on top
    // of the GUI" disaster. `resolveOverlaps` is idempotent, so a clean
    // layout passes through untouched.
    // Mirror destinations are applied a pointer-proof distance away from the
    // screens that own the picture; see [MirrorGeometry.pointerGap]. Done
    // after the overlap pass, which only looks at independent screens.
    final mons = MirrorGeometry.withDetachedDestinations(
      LayoutMath.resolveOverlaps(sanitized),
    );

    // How kanshi should address each output. Descriptions win wherever the
    // display supplied one and it is unique inside this profile; see
    // [chooseOutputCriteria]. Outputs whose EDID we have never observed keep
    // the connector name — the descriptor is never guessed, only recorded.
    String? descriptorOf(String connector) {
      final m = mons.firstWhere((e) => e.id == connector);
      return m.edidDescriptor.isEmpty ? null : m.edidDescriptor;
    }

    final criteria = chooseOutputCriteria(mons.map((m) => m.id), descriptorOf);
    // The `exec` lines get a second, narrower answer, and it is not computed
    // here: the `output` directive above is read by kanshi itself and must
    // keep the stable description whatever it contains, while an `exec` line
    // goes to a shell where the same description can be a syntax error. That
    // answer now spans every setup at once — see [workspaceHomes] — so it is
    // worked out in [render] and handed down.

    buffer.writeln("profile '${escapeProfileName(profile.name)}' {");

    for (final m in mons) {
      final crit = criteria[m.id] ?? OutputCriteria.connector(m.id);
      if (!m.enabled) {
        buffer.writeln("    output ${crit.configForm} disable");
        continue;
      }
      // mode line is always landscape-oriented, transform handles rotation.
      final baseW = (m.rotation % 180 == 0) ? m.width : m.height;
      final baseH = (m.rotation % 180 == 0) ? m.height : m.width;
      final refresh = m.refresh > 0 ? m.refresh : 60.0;

      // A mirror destination never shares the source's rectangle. 1.5.7
      // stacked them so the pointer could not get "lost" on the destination,
      // and with wl-mirror running that painted wl-mirror's own surface onto
      // the source, which wl-mirror then captured again: an infinity-mirror
      // cascade. Since 2.3.4 the destination sits a pointer-proof gap away
      // instead (`MirrorGeometry.withDetachedDestinations`, applied above),
      // which keeps the pointer on the screens the user can see.
      final posX = m.x < 0 ? 0 : m.x.toInt();
      final posY = m.y < 0 ? 0 : m.y.toInt();
      final transform = m.rotation == 0 ? 'normal' : m.rotation.toString();

      buffer.writeln(
        "    output ${crit.configForm} enable "
        "scale ${m.scale.toStringAsFixed(2)} "
        "mode ${baseW.toInt()}x${baseH.toInt()}@${formatHz(refresh)}Hz "
        "transform $transform position $posX,$posY",
      );
    }

    // Record which connector each stable criteria resolved to when the file
    // was written. Purely informational for the GUI (it shows the port and
    // can re-key its annotations); kanshi ignores it, and a stale entry is
    // harmless because the live output set is what actually resolves names.
    for (final m in mons) {
      final crit = criteria[m.id];
      if (crit == null || !crit.isDescription) continue;
      buffer.writeln(
        "    # kanshi_gui:port '${_annotationValue(crit.value)}'"
        "='${m.id}'",
      );
    }

    // Persist EDID-derived manufacturer info as a comment annotation so
    // profile matching survives a restart even when the user plugs the
    // same physical monitor into a different port (port id changes,
    // manufacturer/model/serial does not). Without this, the parser
    // would fall back to "manufacturer = port id" and the rehydrate +
    // match logic could only ever match on port id.
    //
    // We only emit when the manufacturer string carries information
    // beyond the port id itself (the parser's default for hand-edited
    // configs is `manufacturer == id` — round-tripping that would just
    // be noise) and we always emit irrespective of writer options
    // because the cost is one comment line per monitor and the
    // robustness payoff is meaningful for the auto-switch path.
    for (final m in mons) {
      if (m.manufacturer.isEmpty) continue;
      if (m.manufacturer == m.id) continue;
      // Manufacturer comes from EDID and is otherwise free-form. We
      // wrap the value in single quotes so the parser regex can rely
      // on a stable terminator, but a `'` inside the value would
      // close the quote prematurely. Escape literal apostrophes as
      // `\'`; the parser unescapes them on read. Real-world EDID
      // strings rarely contain apostrophes, but stripping them
      // (the pre-1.5.1 behaviour) was lossy: downstream
      // manufacturer-fallback matching byte-compares against the
      // unstripped live data, so a manufacturer like `L'Hôtel`
      // would silently drop out of matching after a save+load.
      final safeManuf = _annotationValue(m.manufacturer);
      buffer.writeln(
        "    # kanshi_gui:edid '${_annotationValue(m.id)}'='$safeManuf'",
      );
    }

    if (options.injectMirrorExec) {
      // Mirror persistence has two parts that must agree:
      //   1) a `# kanshi_gui:mirror` annotation so the parser can
      //      hydrate `mirrorOf` back into the model on GUI launch,
      //   2) a `pgrep`-guarded `exec wl-mirror …` so the mirror is
      //      actually live whether or not the GUI is running — the
      //      destination output is otherwise just stacked on the source
      //      with no content-mirroring, which is the broken-after-boot
      //      state users hit when kanshi applies the profile alone.
      //
      // The guard is the load-bearing detail: a bare `exec wl-mirror`
      // re-ran on every `kanshictl reload` and stacked duplicate
      // processes; pgrep-checking the live `--fullscreen-output <dst>`
      // argv makes the spawn idempotent across reloads. The GUI's
      // MirrorRunner still takes ownership at runtime by killing the
      // kanshi-spawned process via `_killExternalForDst` and replacing
      // it with a managed one, so a single owner exists when the GUI
      // is up (managed retries, crash handling) and a "best-effort"
      // owner (kanshi's exec) covers the boot window.
      for (final m in mons.where((m) => m.enabled && m.mirrorOf != null)) {
        buffer.writeln(
          "    # kanshi_gui:mirror '${_annotationValue(m.id)}'"
          "='${_annotationValue(m.mirrorOf!)}'",
        );
        // The annotation above is a comment and harmless. The command below
        // is not: both names land inside a single-quoted `sh -c '…'`, where
        // one apostrophe ends the quoting and the rest of the string becomes
        // shell code. Connector names come from the kernel and never contain
        // one — but this config is a text file the user can edit, and a
        // mirror that silently does not start is a far better outcome than a
        // config that runs something.
        if (!isShellSafeCriteria(m.id) ||
            !isShellSafeCriteria(m.mirrorOf!)) {
          continue;
        }
        // No shell operators. This was once `exec sh -c 'pgrep … || wl-mirror
        // … &'`, and it never ran: kanshi hands exec lines to /bin/sh after
        // escaping only whitespace and quotes, so `|`, `||` and `&` stayed
        // bare at the OUTER level and the shell ran the words after them as
        // commands.
        //
        // The guard still matters, though: kanshi runs every exec line again
        // on each reload, and a second wl-mirror on a sway output takes the
        // fullscreen slot from the first for good. So the guard lives in a
        // program — `kanshi-gui-mirror`, shipped with the package — and the
        // line calls that. Where the launcher is not installed the line calls
        // wl-mirror directly; the running GUI then removes the duplicates
        // kanshi produces (`MirrorRunner.purgeExternalNotMatching`).
        // The scaling word is one of wl-mirror's mode names; anything else
        // would reach the shell unquoted, so an unknown value falls back.
        final scaling = RegExp(r'^[a-z]+$').hasMatch(options.mirrorScaling)
            ? options.mirrorScaling
            : 'fit';
        buffer.writeln(
          options.useMirrorLauncher
              ? '    exec kanshi-gui-mirror "${m.id}" "${m.mirrorOf}" $scaling'
              : '    exec wl-mirror --scaling $scaling '
                  '--fullscreen-output "${m.id}" "${m.mirrorOf}"',
        );
      }
    }

    if (options.injectSwayWorkspaceExec) {
      final ranked = resolveWorkspaceRanks(
        mons.where((m) => m.enabled && m.mirrorOf == null).toList(),
      );
      for (final entry in ranked) {
        if (entry.explicit) {
          buffer.writeln(
            "    # kanshi_gui:rank '${entry.id}'=${entry.rank}",
          );
        }
      }
      // An observed map only ever OVERLAYS the rule — it never replaces it.
      // Replacing it is what left workspaces 4..9 with no `workspace N
      // output X` line at all on a three-screen desk, because sway can only
      // report the workspaces that happen to exist. See [resolveWorkspaceMap].
      // Re-keyed onto this profile's own output ids before use. An observation
      // is recorded against the LIVE connector sway reported, while a profile
      // monitor may be keyed by its EDID descriptor — and an entry whose
      // target does not match a monitor here is dropped as unknown, which
      // would silently discard the very preference the mode exists to keep.
      final saved = rekeyWorkspaceMap(profile.workspaceMap, mons);
      if (saved != null && saved.isNotEmpty) {
        // Written whatever mode is active, because the annotation is STORAGE
        // and the mode is POLICY. It used to be written only while a map was
        // being followed, which meant switching to a pattern erased a
        // hand-made arrangement from the file — nine deliberate choices gone
        // for choosing "left to right" once, with no warning and no undo.
        // Now the pattern simply takes precedence while it is selected, and
        // "my own" still has something to come back to.
        //
        // Round-trip the RECORDED map, not the resolved one: writing the
        // resolved one back would make every setup look edited, and a rule
        // would be indistinguishable from a choice.
        for (final entry in (saved.keys.toList()..sort())) {
          buffer.writeln("    # kanshi_gui:ws '$entry'='${saved[entry]}'");
        }
      }
      // What the workspaces come to for this setup, in words. For people:
      // nothing reads these lines back, and a save replaces them. Written
      // above whatever carries the placement out, so the file shows what is
      // set whichever way it is done.
      final placed = resolveWorkspaceMap(
        ranked,
        distribution: options.workspaceDistribution,
        learned: options.followProfileWorkspaceMap ? saved : null,
      );
      for (final line in placementCommentLines(
        rule: _placementRule(
            options, options.followProfileWorkspaceMap && saved != null),
        map: placed,
        screens: [for (final entry in ranked) entry.id],
        label: (id) => (criteria[id] ?? OutputCriteria.connector(id)).value,
      )) {
        buffer.writeln('    $line');
      }
      if (options.useWorkspaceHelper) {
        // One line. kanshi runs it once the compositor has confirmed every
        // output of the profile, and the helper does the rest over sway's
        // socket, where no shell is involved: it declares each workspace for
        // the screens that are on, moves the open ones that stand elsewhere,
        // and reloads sway when an older declaration would still lead one to
        // the wrong screen. See lib/domain/workspace_declared.dart.
        //
        // The `exec swaymsg workspace N output …` lines this used to stand
        // beside are gone with it, and that is not tidiness. sway only ever
        // appends to a workspace's list of screens, and kanshi ran those
        // lines in parallel with the helper on every profile it applied — so
        // sway's lists held entries the helper had never noted, and it could
        // not tell when they led a workspace astray.
        buffer.writeln(
            '    exec ${KanshiWriteOptions.workspaceHelperCommand}');
      } else {
        // Without the helper nothing runs after kanshi, so the file has to
        // carry the placement itself: one `exec` per binding, and criteria
        // chosen for a shell rather than for kanshi's own parser.
        //
        // One per line because kanshi 1.9 hands each line to `/bin/sh` after
        // re-escaping only whitespace and quotes: a `;` between commands was
        // a shell separator, workspace 1 was bound and the other eight were
        // looked up as programs. And every binding names every screen the
        // workspace could live on across ALL setups rather than the one this
        // setup uses, because sway keeps the first binding it is given in a
        // session and nothing here could correct it. See [workspaceHomes].
        //
        // These lines only say where a workspace is BORN. Moving one that is
        // open needs a focus walk, which the app does while it is open.
        final execs = buildWorkspaceConfigExecs(homes);
        for (final line in execs) {
          buffer.writeln('    exec $line');
        }
      }
    }
    if (options.useLidHelper &&
        !(options.injectSwayWorkspaceExec && options.useWorkspaceHelper)) {
      buffer.writeln('    exec ${KanshiWriteOptions.lidHelperCommand}');
    }

    if (options.writeCurrentProfileMarker) {
      // The name went in raw between double quotes, and kanshi runs this line
      // through a shell — so a setup called `home $(rm -rf ~) office` executed
      // on every activation. Quoting cannot fix it: scfg eats our quotes
      // before the shell ever sees them. See [shellSafeText].
      //
      // The marker is a convenience for status bars and for the helper
      // service's tie-break, so a name reduced to its printable part is a
      // perfectly good marker; a name with nothing printable left gets no
      // line at all.
      final marker = shellSafeText(profile.name);
      if (marker.isNotEmpty) {
        buffer.writeln(
          '    exec echo "$marker" > ~/.current_kanshi_profile',
        );
      }
    }

    buffer.writeln("}\n");
  }

  static MonitorTileData _sanitizeMonitor(
      MonitorTileData m, double offsetX, double offsetY) {
    final posX = (m.x + offsetX) < 0 ? 0 : (m.x + offsetX).toInt();
    final posY = (m.y + offsetY) < 0 ? 0 : (m.y + offsetY).toInt();

    final bestMode = _pickBestMode(m, m.modes);

    final baseW = (m.rotation % 180 == 0) ? bestMode.width : bestMode.height;
    final baseH = (m.rotation % 180 == 0) ? bestMode.height : bestMode.width;
    final refresh = bestMode.refresh > 0 ? bestMode.refresh : 60.0;

    final orientation = (m.rotation % 180 == 0) ? 'landscape' : 'portrait';
    final resolution = '${baseW.toInt()}x${baseH.toInt()}';

    return m.copyWith(
      x: posX.toDouble(),
      y: posY.toDouble(),
      width: baseW,
      height: baseH,
      refresh: refresh,
      resolution: resolution,
      orientation: orientation,
      rotation: m.rotation % 360,
      scale: m.scale == 0 ? 1.0 : m.scale,
      id: m.id.trim(),
      manufacturer: m.manufacturer.trim(),
    );
  }

  static MonitorMode _pickBestMode(
    MonitorTileData monitor,
    List<MonitorMode> modes,
  ) {
    if (modes.isEmpty) {
      // MonitorTileData.width/height carry the ROTATED extent — both the
      // parser (kanshi_config_parser.dart) and the backends swap them for a
      // 90/270 transform. A MonitorMode is a PHYSICAL panel mode, so the
      // fallback has to swap back.
      //
      // Without this, a rotated output whose modes list is empty — which is
      // every output loaded from the config file, since the config carries
      // no mode list — had its rotated extent returned as if it were a
      // physical mode. _sanitizeMonitor then transposed it once and the
      // render line transposed it a second time, so `transform 270` with
      // `mode 1920x1080` was written back as `mode 1080x1920`, and the save
      // after that flipped it again. The mode oscillated on every save and
      // every second save asked the panel for a resolution it does not have.
      final landscape = monitor.rotation % 180 == 0;
      return MonitorMode(
        width: landscape ? monitor.width : monitor.height,
        height: landscape ? monitor.height : monitor.width,
        refresh: monitor.refresh > 0 ? monitor.refresh : 60,
      );
    }

    final desiredWidth =
        (monitor.rotation % 180 == 0) ? monitor.width : monitor.height;
    final desiredHeight =
        (monitor.rotation % 180 == 0) ? monitor.height : monitor.width;
    final desiredRefresh = monitor.refresh;

    var best = modes.first;
    var bestScore = 1e12;
    for (final m in modes) {
      final dw = (m.width - desiredWidth).abs().round();
      final dh = (m.height - desiredHeight).abs().round();
      final dr = (m.refresh - desiredRefresh).abs();
      final score = dw * 2000 + dh * 2000 + dr * 10;
      if (score < bestScore) {
        bestScore = score;
        best = m;
      }
      if (dw == 0 && dh == 0 && dr < 0.01) {
        best = m;
        break;
      }
    }
    return best;
  }

  static String formatHz(double hz) {
    final isInt = (hz - hz.round()).abs() < 0.01;
    return isInt ? hz.round().toString() : hz.toStringAsFixed(3);
  }

  /// Refresh for `wlr-randr --mode`. It matches a mode by its exact value,
  /// so a mode reported as 143.996 must not be sent as "144" ([formatHz]
  /// rounds anything within 0.01 of a whole number).
  static String formatHzExact(double hz) => hz.toStringAsFixed(3);
}

