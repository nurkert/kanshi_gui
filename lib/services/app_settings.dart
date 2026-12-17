import 'dart:async';
import 'dart:convert';
import 'dart:io';

// The domain module directly, not the writer that re-exports it. The writer
// reaches `dart:ui` through layout_math, and `dart:ui` exists only inside a
// Flutter engine — which would make this file, and everything that reads a
// setting, impossible to compile into the standalone helper binary.
import 'package:kanshi_gui/domain/workspace_layout.dart';

/// User-facing choice for the (Sway-only) workspace-management feature.
/// [off] is the default for fresh installs so a first launch never reshuffles
/// a new user's workspaces; the rest pick where the numeric workspaces live
/// (see [WorkspaceDistribution]).
enum WorkspaceManagementMode {
  off,
  interleaved,
  grouped,

  /// Keep the workspaces where the user put them: an observed map overlays
  /// the [interleaved] rule instead of the rule deciding on its own.
  ///
  /// M9 made this the ONLY behaviour, silently, for any setup that had ever
  /// been observed — including the setups of users who had explicitly picked
  /// [interleaved] or [grouped]. Two things went wrong with that. sway only
  /// reports the workspaces that exist, so what got learned was a fragment;
  /// and once a fragment replaced the rule, every workspace outside it lost
  /// its home. It is a real preference, so it stays — as a preference.
  learned,

  /// Nine deliberate choices, one per workspace, made in the grid and kept in
  /// the setup's own map.
  ///
  /// Mechanically the same overlay as [learned]; the difference is who writes
  /// it. [learned] copies down wherever the workspaces happen to be, which
  /// means it also copies down accidents. This one only ever changes when the
  /// user changes it.
  ///
  /// The map is per setup, because "the middle screen" is not a thing that
  /// survives unplugging it. A setup that has never been edited falls back to
  /// [interleaved] until it is.
  custom;

  /// Parses the JSON string written by [AppSettings.save]. Anything
  /// unrecognised (including null) falls back to [off].
  static WorkspaceManagementMode fromJson(Object? raw) {
    switch (raw) {
      case 'interleaved':
        return WorkspaceManagementMode.interleaved;
      case 'grouped':
        return WorkspaceManagementMode.grouped;
      case 'learned':
        return WorkspaceManagementMode.learned;
      case 'custom':
        return WorkspaceManagementMode.custom;
      default:
        return WorkspaceManagementMode.off;
    }
  }

  String get jsonValue => name;

  bool get enabled => this != WorkspaceManagementMode.off;

  /// Whether the app copies down where the workspaces currently are. Only
  /// [learned] does; [custom] holds a map too, but one the user wrote.
  bool get learns => this == WorkspaceManagementMode.learned;

  /// Whether the setup's own `workspace → screen` map is honoured at all.
  /// Both map-backed modes answer yes; the rule modes deliberately ignore it
  /// so a stale observation cannot outvote the rule the user picked.
  bool get followsMap =>
      this == WorkspaceManagementMode.learned ||
      this == WorkspaceManagementMode.custom;

  /// The writer-level distribution this mode maps to, or null when
  /// management is [off]. The controller uses this to gate the Sway
  /// workspace exec injection. The map-backed modes still need one: a map
  /// covers only the workspaces it names — an observation covers only those
  /// that existed when it was taken, and a setup you have not edited yet has
  /// none at all — and the rule is what fills in the rest.
  WorkspaceDistribution? get distribution {
    switch (this) {
      case WorkspaceManagementMode.off:
        return null;
      case WorkspaceManagementMode.interleaved:
      case WorkspaceManagementMode.learned:
      case WorkspaceManagementMode.custom:
        return WorkspaceDistribution.interleaved;
      case WorkspaceManagementMode.grouped:
        return WorkspaceDistribution.grouped;
    }
  }
}

/// App-wide theme preference. Defaults to [dark] to preserve the historical
/// dark-only look; [system] follows the platform brightness.
enum AppThemeChoice {
  system,
  light,
  dark;

  static AppThemeChoice fromJson(Object? raw) {
    switch (raw) {
      case 'system':
        return AppThemeChoice.system;
      case 'light':
        return AppThemeChoice.light;
      default:
        return AppThemeChoice.dark;
    }
  }

  String get jsonValue => name;
}

/// Who looks after a mirror once it is set up.
///
/// [managed] (the default) is the mirror as the app has always done it: saved
/// with the setup, brought back after a reboot or a redock, restarted when
/// wl-mirror exits, and given a workspace of its own on the destination.
/// [window] only opens wl-mirror's window and leaves it alone — nothing is
/// saved, nothing is restarted, and closing the window ends the mirror.
enum MirrorMode {
  managed,
  window;

  static MirrorMode fromJson(Object? raw) =>
      raw == 'window' ? MirrorMode.window : MirrorMode.managed;

  String get jsonValue => name;
}

/// wl-mirror's `--scaling` mode for mirror destinations. [fit] (the
/// historical default) letterboxes to preserve aspect ratio; [cover] fills
/// the destination by cropping; [exact] forbids scaling.
enum MirrorScaling {
  fit,
  cover,
  exact;

  static MirrorScaling fromJson(Object? raw) {
    switch (raw) {
      case 'cover':
        return MirrorScaling.cover;
      case 'exact':
        return MirrorScaling.exact;
      default:
        return MirrorScaling.fit;
    }
  }

  String get jsonValue => name;

  /// The literal string passed to `wl-mirror --scaling`.
  String get arg => name;
}

/// kanshi_gui's own state, at `~/.config/kanshi-gui/settings.json`. The
/// kanshi config itself stays where kanshi expects it.
///
/// This used to hold eighteen preferences. Ten are gone: how close an edge
/// has to be before it snaps, how long a countdown runs, whether to show a
/// toast, how many backups to keep, which accent to use — every one a
/// decision pushed onto someone who opened the app to move a screen, and
/// every one now derived, fixed, or read from sway. See PLAN-2.0.md 7.4.
///
/// Keys that no longer exist are simply ignored on load, and dropped on the
/// next save. An older kanshi_gui reading a newer file falls back to its own
/// defaults for what it cannot find, which is the same behaviour it always
/// had for missing keys.
class AppSettings {
  final String filePath;
  /// Whether the one-line "drag a screen to move it" hint has been shown.
  /// All that survives of the first-run wizard: the app no longer asks four
  /// questions before it will show the user their own desk.
  bool coachHintShown;
  /// When true, plugging a known monitor set in switches the GUI to the
  /// matching profile automatically (with an Undo toast). When false the
  /// hotplug listener falls back to the suggestion SnackBar.
  bool autoSwitchProfile;
  /// Whether (and how) kanshi_gui distributes Sway workspaces across the
  /// active outputs. Opt-in: defaults to [WorkspaceManagementMode.off] for
  /// fresh installs (see [load] for the upgrade migration that preserves the
  /// historical always-on behaviour for existing users).
  WorkspaceManagementMode workspaceManagement;

  /// When true (the default), edits go straight to the compositor as you
  /// make them and there is no Apply button. Turn it off to stage changes
  /// behind an explicit Apply.
  bool liveApply;
  /// When true, kanshi_gui automatically fires `kanshictl reload` after a
  /// hotplug if the live output positions drift away from the active
  /// profile's positions. Off by default — the drift banner still shows
  /// so the user can re-apply with one click; this flag just removes that
  /// click.
  bool autoReapplyOnDrift;


  // ── Appearance ─────────────────────────────────────────────────────────
  AppThemeChoice themeChoice;

  // ── Advanced & mirror ──────────────────────────────────────────────────
  MirrorScaling mirrorScaling;
  MirrorMode mirrorMode;
  /// Whether a [MirrorMode.window] mirror opens fullscreen on the destination.
  /// Off, it opens as an ordinary window there.
  bool mirrorFullscreen;
  /// Whether closing the laptop lid switches the built-in screen off while
  /// another screen is on. Off by default: it adds two lines to the sway
  /// config, and nothing touches that file without being asked to. See
  /// lib/domain/lid_policy.dart.
  bool lidTurnsOffPanel;

  /// Whether the workspace helper may reload sway when sway would otherwise
  /// open a workspace on the wrong screen.
  ///
  /// sway keeps the first screens it was told for a workspace until it reads
  /// its config again, so after a change of desk an old declaration can lead
  /// a closed workspace to the wrong screen; a reload is the only thing that
  /// clears it. On by default, because without it the placement is wrong in
  /// exactly the case it exists for. A reload runs every `exec_always` of
  /// the sway config again, which some setups do not want — hence a switch.
  /// At most three a minute. See lib/domain/workspace_declared.dart.
  bool workspaceReloadsSway;

  /// Whether the kanshi config carries a fallback for each screen alone: a
  /// profile that switches it on when it is the only one connected. Without
  /// one, a laptop panel a docked setup switches off stays off when the dock
  /// goes, and the session is left without a screen.
  bool screenAloneComesOn;

  /// Whether plugging an unknown screen into a known desk asks once — mirror
  /// or extend — through a desktop notification, and remembers the answer.
  /// Sway only, and only with the helper installed. It changes nothing
  /// without an answer.
  bool asksAboutNewScreen;

  /// Override for the kanshi config path. Null = the standard
  /// `~/.config/kanshi/config`. Takes effect on the next launch.
  String? kanshiConfigPath;

  AppSettings({
    required this.filePath,
    this.coachHintShown = false,
    this.autoSwitchProfile = true,
    this.workspaceManagement = WorkspaceManagementMode.off,
    this.liveApply = true,
    this.autoReapplyOnDrift = false,
    this.themeChoice = AppThemeChoice.dark,
    this.mirrorScaling = MirrorScaling.fit,
    this.mirrorMode = MirrorMode.managed,
    this.mirrorFullscreen = true,
    this.lidTurnsOffPanel = false,
    this.workspaceReloadsSway = true,
    this.screenAloneComesOn = true,
    this.asksAboutNewScreen = true,
    this.kanshiConfigPath,
  });

  static bool _bool(Object? v, bool def) => v is bool ? v : def;

  static String _defaultPath() {
    final home = Platform.environment['HOME'] ?? '';
    return '$home/.config/kanshi-gui/settings.json';
  }

  static Future<AppSettings> load({String? path}) async {
    final p = path ?? _defaultPath();
    final file = File(p);
    if (!await file.exists()) {
      return AppSettings(filePath: p);
    }
    try {
      final raw = await file.readAsString();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return AppSettings(
        filePath: p,
        // Existing installs pass their old firstRunDone through, so an
        // upgrade does not re-show a hint they have already seen.
        coachHintShown:
            json['coachHintShown'] == true || json['firstRunDone'] == true,
        // Missing key → keep the default (true). An older settings.json
        // upgrades silently on next save.
        autoSwitchProfile: json['autoSwitchProfile'] is bool
            ? json['autoSwitchProfile'] as bool
            : true,
        // Upgrade migration: a settings.json that predates this feature has
        // no `workspaceManagement` key but was written by a version where
        // workspace management was unconditionally on (interleaved). Default
        // those existing users to `interleaved` so the upgrade doesn't
        // silently stop managing their workspaces. Only fresh installs (no
        // file at all — handled above) get `off`.
        workspaceManagement: json.containsKey('workspaceManagement')
            ? WorkspaceManagementMode.fromJson(json['workspaceManagement'])
            : WorkspaceManagementMode.interleaved,
        // New keys (added after the workspace feature) simply fall back to
        // their defaults when absent — no migration needed.
        liveApply: _bool(json['liveApply'], true),
        autoReapplyOnDrift: _bool(json['autoReapplyOnDrift'], false),
        themeChoice: AppThemeChoice.fromJson(json['themeChoice']),
        mirrorScaling: MirrorScaling.fromJson(json['mirrorScaling']),
        mirrorMode: MirrorMode.fromJson(json['mirrorMode']),
        mirrorFullscreen: _bool(json['mirrorFullscreen'], true),
        lidTurnsOffPanel: _bool(json['lidTurnsOffPanel'], false),
        workspaceReloadsSway: _bool(json['workspaceReloadsSway'], true),
        screenAloneComesOn: _bool(json['screenAloneComesOn'], true),
        asksAboutNewScreen: _bool(json['asksAboutNewScreen'], true),
        kanshiConfigPath: json['kanshiConfigPath'] is String &&
                (json['kanshiConfigPath'] as String).isNotEmpty
            ? json['kanshiConfigPath'] as String
            : null,
      );
    } catch (_) {
      return AppSettings(filePath: p);
    }
  }

  /// Serialises writes. Dragging a slider in the settings page calls [save]
  /// on every frame; each call used to race the others through one shared
  /// `<path>.tmp`, so renames landed out of order (the value written last
  /// was not necessarily the value the user let go of) and every rename that
  /// lost the race threw `PathNotFoundException` into an unhandled async
  /// error — around sixty of them per drag.
  Future<void> _chain = Future.value();

  /// A write that is queued but has not started yet. Because [_writeOnce]
  /// serialises the *current* field values at the moment it runs, one queued
  /// write is always enough: it will pick up whatever the newest values are.
  /// A burst of sixty therefore collapses into at most two writes.
  Completer<void>? _queued;

  /// Distinguishes concurrent temp files. Writes are serialised, so this is
  /// belt and braces — but two AppSettings instances pointing at the same
  /// path (tests, a second window) would otherwise share one temp name.
  static int _writeSeq = 0;

  Future<void> save() {
    final queued = _queued;
    if (queued != null) return queued.future;

    final completer = Completer<void>();
    _queued = completer;
    _chain = _chain.then((_) async {
      // Cleared before the write, not after: a save requested *during* the
      // write must queue a fresh one, because this write has already
      // serialised its values.
      _queued = null;
      try {
        await _writeOnce();
        completer.complete();
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<void> _writeOnce() async {
    final json = jsonEncode({
      'coachHintShown': coachHintShown,
      'autoSwitchProfile': autoSwitchProfile,
      'workspaceManagement': workspaceManagement.jsonValue,
      'liveApply': liveApply,
      'autoReapplyOnDrift': autoReapplyOnDrift,
      'themeChoice': themeChoice.jsonValue,
      'mirrorScaling': mirrorScaling.jsonValue,
      'mirrorMode': mirrorMode.jsonValue,
      'mirrorFullscreen': mirrorFullscreen,
      'lidTurnsOffPanel': lidTurnsOffPanel,
      'workspaceReloadsSway': workspaceReloadsSway,
      'screenAloneComesOn': screenAloneComesOn,
      'asksAboutNewScreen': asksAboutNewScreen,
      if (kanshiConfigPath != null) 'kanshiConfigPath': kanshiConfigPath,
    });
    // Atomic write: fully populate `<path>.tmp`, fsync via flush, then
    // rename over the live file. A crash mid-write leaves either the
    // old contents (still valid) or the new contents (still valid) —
    // never a half-truncated JSON that would parse-fail and silently
    // reset every setting on the next launch.
    final live = File(filePath);
    await live.create(recursive: true);
    final tmp = File('$filePath.tmp.${pid}_${_writeSeq++}');
    try {
      await tmp.writeAsString(json, flush: true);
      await tmp.rename(filePath);
    } catch (_) {
      // Never leave a stray temp file behind — the settings directory is
      // one the user may well look into.
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {/* best effort */}
      rethrow;
    }
  }
}
