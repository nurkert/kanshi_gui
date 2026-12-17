import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:kanshi_gui/domain/lid_policy.dart';
import 'package:kanshi_gui/domain/mirror_geometry.dart';
import 'package:kanshi_gui/domain/output_matcher.dart';
import 'package:kanshi_gui/domain/workspace_plan.dart';
import 'package:kanshi_gui/models/monitor_mode.dart';
import 'package:kanshi_gui/models/monitor_tile_data.dart';
import 'package:kanshi_gui/models/profiles.dart';
import 'package:kanshi_gui/services/app_settings.dart';
import 'package:kanshi_gui/services/config_service.dart';
import 'package:kanshi_gui/services/kanshi_autostart.dart';
import 'package:kanshi_gui/services/kanshi_config_writer.dart';
import 'package:kanshi_gui/services/kanshi_daemon.dart';
import 'package:kanshi_gui/services/layout_math.dart';
import 'package:kanshi_gui/services/lid_switch.dart';
import 'package:kanshi_gui/services/mirror_runner.dart';
import 'package:kanshi_gui/services/monitor_service.dart';
import 'package:kanshi_gui/services/process_runner.dart';
import 'package:kanshi_gui/services/sway_config_files.dart';
import 'package:kanshi_gui/services/workspace_daemon.dart';
import 'package:kanshi_gui/state/app_status.dart';
import 'package:kanshi_gui/state/history_stack.dart';
import 'package:kanshi_gui/state/live_outputs.dart';
import 'package:kanshi_gui/state/mirror_coordinator.dart';
import 'package:kanshi_gui/state/operation_queue.dart';
import 'package:kanshi_gui/state/profile_store.dart';
import 'package:kanshi_gui/state/custom_mode_revert_scheduler.dart';
import 'package:kanshi_gui/state/drag_sessions.dart';
import 'package:kanshi_gui/state/drift_monitor.dart';
import 'package:kanshi_gui/state/safety_net.dart';
import 'package:kanshi_gui/state/save_coordinator.dart';
import 'package:kanshi_gui/state/workspace_placement.dart';

/// Lightweight result type returned by mutating controller operations so the
/// UI can decide whether to show a snackbar. Avoids leaking [ProcessResult]
/// or stack traces into the widget tree.
class OpResult {
  final bool success;
  final String? message;
  const OpResult.ok([this.message]) : success = true;
  const OpResult.err(this.message) : success = false;
}

/// Holds the live application state (profiles, currently connected outputs,
/// active profile) and orchestrates compositor + config-file mutations.
/// All UI state changes happen through this controller; widgets observe via
/// [ListenableBuilder] / [AnimatedBuilder].
class KanshiController extends ChangeNotifier {
  final MonitorService monitors;
  final ConfigService config;
  final MirrorRunner mirrorRunner;
  final CustomModeRevertScheduler _revertScheduler =
      CustomModeRevertScheduler();
  final SafetyNet safetyNet = SafetyNet();

  /// Snap distance used by the layout helpers, in *logical* (sway-coord)
  /// pixels — same units as `MonitorTileData.x/y`. Public so widgets
  /// that need to mirror the value (e.g. for cursor hints) can read
  /// it.
  ///
  /// 60 was chosen as a balance: it's small enough that an intentional
  /// ~100 px gap between two monitors stays free (no surprise snap
  /// pulling the user to alignment), yet generous enough that "near
  /// flush against the neighbour" reliably engages. The historical
  /// default was 500, which was effectively "always snap" because for
  /// a 1920-wide monitor 500 px is more than a quarter of the screen.
  ///
  /// Derived from the canvas size rather than configured. Stored
  /// privately; widgets read it through the [snapThreshold] getter and
  /// rebuild on the change's `notifyListeners`.
  double _snapThreshold;
  double get snapThreshold => _snapThreshold;

  final ProfileStore _store = ProfileStore();

  /// Read-only view onto [ProfileStore]. Every write goes through a named
  /// store method, so no caller can hold a mutable list across an await.
  List<Profile> get _profiles => _store.profiles;

  int? get _activeProfileIndex => _store.activeIndex;
  set _activeProfileIndex(int? v) => _store.activeIndex = v;
  /// Serialises everything that reaches the compositor. See [OperationQueue]
  /// for why: these operations are multi-step, and interleaving two of them
  /// leaves the compositor with half of each.
  final OperationQueue _ops = OperationQueue();
  final DriftMonitor _drift = DriftMonitor();
  late final MirrorCoordinator _mirrors =
      MirrorCoordinator(monitors, mirrorRunner);
  late final DragSessions _drags = DragSessions()
    ..onChanged = notifyListeners;
  late final LiveOutputs _live = LiveOutputs(monitors);
  late final WorkspacePlacement _workspaces = WorkspacePlacement(monitors);

  /// The connected hardware, owned by [LiveOutputs]. Read-only here on
  /// purpose: this used to be assignable from four places, which is how the
  /// auto-created setup ended up aliasing it and blinding drift detection.
  List<MonitorTileData> get _currentMonitors => _live.current;
  bool _isApplyingBatch = false;
  /// True when the active layout has edits that haven't been pushed to the
  /// compositor via an explicit Apply yet. Set whenever a mutation schedules
  /// a save, cleared on a successful [reloadAndApply]. Drives the header's
  /// "unapplied changes" dot + Apply button.
  bool _hasUnappliedEdits = false;
  late final SaveCoordinator _saves = _buildSaveCoordinator();

  SaveCoordinator _buildSaveCoordinator() {
    final s = SaveCoordinator(config);
    s.onBlocked = (reason) => onConfigSaveBlocked?.call(reason);
    s.onChanged = () {
      if (!_isDisposed) notifyListeners();
    };
    return s;
  }
  /// Serialises [_reconcileMirrors] so concurrent calls (hotplug listener,
  /// `setActiveProfile`, undo/redo, `setMirror`) cannot interleave inside
  /// `MirrorRunner` and clobber each other's `_entries[dst]` state. Each
  /// `_reconcileMirrors()` chains `_doReconcileMirrors` onto the previous
  /// future; failures are caught at the chain boundary so a poisoned run
  /// can't block subsequent reconciles.
  /// Set in [dispose] before `super.dispose()`. Async paths that survive
  /// past dispose (the hotplug listener body, fire-and-forget reconciles,
  /// callbacks the controller fires after awaiting work) check this and
  /// short-circuit so a stale event can't drive `notifyListeners` on a
  /// disposed `ChangeNotifier` (asserts in debug) or fire UI callbacks
  /// against a disposed widget.
  bool _isDisposed = false;
  /// Set during [init] when the live kanshi config carries `include`
  /// directives. While true, all save paths short-circuit and fire
  /// [onConfigSaveBlocked] instead of writing — overwriting would
  /// orphan profiles in the included files.

  /// Whether a kanshi daemon was seen running. Null until probed.
  bool? _kanshiRunning;
  bool? get kanshiRunning => _kanshiRunning;

  /// Re-probes whether kanshi is running. Cheap, and the answer decides
  /// whether the app may promise that the layout comes back after a reboot.
  Future<void> refreshKanshiRunning() async {
    _kanshiRunning = await KanshiDaemon(_processRunner).isRunning();
    if (!_isDisposed) notifyListeners();
  }

  /// What the "kanshi isn't running" dialog needs to know.
  ///
  /// Asked when the dialog opens, not on launch: reading the sway config and
  /// asking systemd is not worth doing for a status that is fine on almost
  /// every start.
  Future<KanshiSetupFacts> kanshiSetupFacts() async {
    Future<bool> has(String exe) async {
      try {
        return await _processRunner.exists(exe);
      } catch (_) {
        return false;
      }
    }

    final sway = monitors.writeOptions.injectSwayWorkspaceExec;
    final autostart =
        await KanshiAutostart.detect(runner: _processRunner, sway: sway);
    final configExists = await File(config.configPath).exists();
    final swayPath = autostart.swayConfigPath;
    final writable =
        swayPath != null && await SwayConfigFiles.isWritable(swayPath);
    return KanshiSetupFacts(
      installed: await has('kanshi'),
      configExists: configExists,
      autostart: autostart,
      swayLines: sway && configExists
          ? KanshiAutostart.swayLines(
              kanshictl: await has('kanshictl'),
              kanshiConfigPath: _kanshiConfigArgument(),
            )
          : null,
      swayConfigWritable: writable,
    );
  }

  /// The kanshi config path as kanshi has to be told it, or null when it is
  /// the file kanshi reads anyway (`$XDG_CONFIG_HOME/kanshi/config`).
  String? _kanshiConfigArgument() {
    final env = Platform.environment;
    final xdg = (env['XDG_CONFIG_HOME'] ?? '').isNotEmpty
        ? env['XDG_CONFIG_HOME']!
        : '${env['HOME'] ?? ''}/.config';
    return config.configPath == '$xdg/kanshi/config' ? null : config.configPath;
  }

  /// Starts kanshi for this session, detached from the app.
  Future<OpResult> startKanshi() async {
    final probe = KanshiDaemon(_processRunner);
    if (await probe.isRunning() == true) {
      await refreshKanshiRunning();
      return const OpResult.ok('kanshi is already running.');
    }
    final r = await KanshiDaemon(_processRunner, configPath: config.configPath)
        .start();
    if (r.exitCode != 0) {
      final why = '${r.stderr}'.trim();
      return OpResult.err(why.isEmpty ? 'kanshi could not be started.' : why);
    }
    // `setsid … &` returns before kanshi is up, and a kanshi that cannot read
    // its config exits within milliseconds. Look a few times before saying
    // either.
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (await probe.isRunning() != false) break;
    }
    await refreshKanshiRunning();
    return _kanshiRunning != false
        ? const OpResult.ok('kanshi is running.')
        : const OpResult.err(
            'kanshi did not stay up. What it said is in /tmp/kanshi_gui.log.');
  }

  /// Appends the lines from [facts] to the sway config, then starts kanshi.
  ///
  /// Looks again first: the dialog may have been open while the user added a
  /// line by hand, and two `exec kanshi` lines start two daemons.
  Future<OpResult> addKanshiToSwayConfig(KanshiSetupFacts facts) async {
    final path = facts.autostart.swayConfigPath;
    final lines = facts.swayLines;
    if (path == null || lines == null || !facts.swayConfigWritable) {
      return const OpResult.err('There is no sway config this app can add '
          'kanshi to.');
    }
    final now = await KanshiAutostart.detect(
        runner: _processRunner, swayConfigPath: path);
    if (!now.complete) {
      return OpResult.err('Could not read $path, so nothing was added.');
    }
    if (!now.found) {
      final err = await KanshiAutostart.addToSwayConfig(path, lines);
      if (err != null) return OpResult.err(err);
    }
    final started = await startKanshi();
    if (!started.success) {
      return OpResult.err(now.found
          ? 'kanshi is already set up to start, but did not start: '
              '${started.message}'
          : 'Added to $path, but kanshi did not start: ${started.message}');
    }
    return OpResult.ok(now.found
        ? 'kanshi was already set up to start with sway, and is running now.'
        : 'Added to $path. kanshi starts with sway from now on.');
  }

  // ── The lid ──────────────────────────────────────────────────────────────

  /// Whether a closed lid switches the built-in screen off.
  bool get lidSwitchOn => _lidSwitchOn;

  /// Whether the lid switch can be offered at all: sway (the binding and the
  /// commands are sway's), the helper installed, and a built-in screen among
  /// the connected ones. A desktop is not asked about a lid it does not have.
  bool get supportsLidSwitch =>
      supportsWorkspaceManagement &&
      _helperInstalled &&
      _currentMonitors.any((m) => isBuiltInPanel(m.id));

  /// What the lid dialog shows before anything is written: which sway config
  /// would get the binding, whether it can, and lid bindings already there.
  Future<LidSwitchFacts> lidSwitchFacts() async {
    final path = await SwayConfigFiles.locate(runner: _processRunner);
    if (path == null) return const LidSwitchFacts();
    LidSwitchScan? scan;
    try {
      scan = LidSwitchBinding.scan(await SwayConfigFiles.readLines(path));
    } catch (_) {/* unreadable: the dialog says so */}
    return LidSwitchFacts(
      swayConfigPath: path,
      writable: await SwayConfigFiles.isWritable(path),
      scan: scan,
    );
  }

  /// Switches the lid rule on or off: the sway binding, the setting the
  /// helper reads, and the kanshi line that covers a profile applied with the
  /// lid already closed — in that order, so the reload at the end runs the
  /// helper against the new setting.
  ///
  /// Switching off needs nothing switched back on by hand: kanshi re-applies
  /// the profile on that reload, and the profile says the panel is on.
  Future<OpResult> setLidSwitch(bool on, {required String swayConfigPath}) async {
    final err = on
        ? await LidSwitchBinding.install(swayConfigPath, runner: _processRunner)
        : await LidSwitchBinding.uninstall(swayConfigPath,
            runner: _processRunner);
    if (err != null) return OpResult.err(err);
    _lidSwitchOn = on;
    final s = _settings;
    if (s != null) {
      s.lidTurnsOffPanel = on;
      try {
        await s.save();
      } catch (e) {
        return OpResult.err('The sway binding is '
            '${on ? 'in place' : 'removed'}, but the setting could not be '
            'saved: $e');
      }
    }
    config.writeOptions = _effectiveWriteOptions();
    await _flushSaveAndReload();
    notifyListeners();
    return OpResult.ok(on
        ? 'Closing the lid now switches the built-in screen off while '
            'another screen is on.'
        : 'Closing the lid no longer switches the built-in screen off.');
  }

  /// How much of "these screens will come back exactly like this" the app has
  /// actually earned right now.
  ///
  /// Deliberately conservative: every gate that cannot be checked downgrades
  /// the sentence. The green check must never be a decoration.
  AssuranceLevel get assuranceLevel {
    if (_saves.lastSaveOk == false) return AssuranceLevel.written;
    if (saveBlockedReason != null) return AssuranceLevel.written;
    if (_saves.lastSaveOk == null && _profiles.isEmpty) {
      return AssuranceLevel.unknown;
    }
    // No live backend: the file is all we can speak for.
    if (!monitors.isLive) return AssuranceLevel.writtenOnly;
    // Something else is driving the screens away from what we saved.
    if (hasLayoutDrift) return AssuranceLevel.written;
    // Nothing will re-apply the file at boot.
    if (_kanshiRunning == false) return AssuranceLevel.written;
    return AssuranceLevel.verified;
  }

  /// Why saving is currently refused, or null when it is not.
  String? get saveBlockedReason => _saves.blockedReason;

  final Map<String, MonitorMode> _lastModeBeforeCustom = {};

  void Function(String message)? onHotplugToast;
  /// Fired after a hotplug event when the connected output set matches a
  /// non-active profile better than the currently active one (confidence
  /// > 0.5). The HomePage typically surfaces this as a SnackBar with a
  /// "Switch" action; the controller never auto-switches on its own
  /// from the suggestion path.
  void Function(ProfileSuggestion suggestion)? onProfileSuggestion;
  /// Pulled by the hotplug listener to decide whether to auto-switch on
  /// an exact profile match. Defaults to "no" so the controller stays
  /// inert until the host page wires its AppSettings flag in. Returning
  /// false keeps the legacy suggestion-toast behaviour.
  bool Function()? autoSwitchProfileEnabled;
  /// Fired after the hotplug listener auto-switches to a matching
  /// profile. The HomePage surfaces this as a non-blocking toast with
  /// an Undo action. Distinct from [onProfileSuggestion] because the
  /// switch already happened — the toast is informational, not a
  /// prompt.
  void Function(String profileName)? onAutoSwitchedProfile;
  /// Fired when a save was attempted but refused, with the reason. Two
  /// things can refuse: the config uses `include` directives (saving would
  /// orphan profiles in the included files), or it contains syntax the
  /// parser did not model (saving would delete it). The HomePage surfaces
  /// this as a persistent SnackBar so the user knows why their changes are
  /// not landing on disk — a silent refusal would be worse than the data
  /// loss it prevents.
  void Function(String reason)? onConfigSaveBlocked;
  /// Fired when a safety-net revert threw. This is the worst moment the app
  /// has: the risky change is still in effect — the user may be looking at
  /// a black screen — and the automatic way out just failed. It must be
  /// surfaced with a retry, never swallowed. [retrySafetyNetReverts] runs
  /// the failed inverses again.
  void Function(String label, Object error)? onSafetyNetRevertFailed;
  /// Wallclock of the last manual profile switch. Auto-suggestions are
  /// suppressed for [_suggestionCooldown] after this so a user who just
  /// picked profile A on purpose doesn't get nagged into switching back.
  DateTime? _lastManualProfileSwitchAt;
  static const Duration _suggestionCooldown = Duration(seconds: 30);

  /// Undo/redo history. Each entry is a deep snapshot of `_profiles` and
  /// the active index taken just before a mutation. The stacks are LIFO;
  /// pushing onto undo clears redo, undoing pops onto redo, redoing pops
  /// onto undo. Capped at [_historyCap] entries to keep memory bounded.
  final HistoryStack _history = HistoryStack();
  Map<String, int> _identifyNumbers = const {};
  Timer? _identifyTimer;
  final List<ProcessStream> _identifyBanners = [];
  /// Monotonically increasing token bumped whenever in-flight drag state
  /// is invalidated (hotplug clearing sessions, profile switch, etc.).
  /// Tiles snapshot this on `beginDragSession` and treat any later
  /// `onPanUpdate` / `onPanEnd` whose snapshot doesn't match the current
  /// epoch as stale — they snap back instead of writing into a session
  /// the controller has already torn down.

  /// Scale values the slider rasters onto on release. Chosen for real-world
  /// HiDPI scenarios; intentionally excludes integer scales > 3 because
  /// they are essentially never useful and would create the "I can't get
  /// off 1.0" trap if every integer were a magnet.

  /// User opt-in for the Sway workspace distribution. `null` means the
  /// feature is off; a non-null value also picks how workspaces are spread
  /// (see [WorkspaceDistribution]). Held here so [_effectiveWriteOptions]
  /// can gate the backend's capability default on the user's choice, and so
  /// [setWorkspaceDistribution] can flip it at runtime.
  WorkspaceDistribution? _workspaceDistribution;

  /// Whether the setup's own [Profile.workspaceMap] overlays the rule. False
  /// means the rule alone decides, so a map left over from another mode
  /// cannot outvote the rule the user picked.
  bool _followsWorkspaceMap = false;

  /// Whether the app writes that map itself, by copying down where the
  /// workspaces currently are.
  ///
  /// Separate from [_followsWorkspaceMap] because
  /// [WorkspaceManagementMode.custom] follows a map without ever recording
  /// one: the nine choices in the grid are the user's, and an observation
  /// taken behind their back would quietly overwrite them with wherever a
  /// window happened to open. Only [WorkspaceManagementMode.learned] sets
  /// this.
  bool _learnsWorkspaceMap = false;

  /// Whether scale-slider release rasters onto the common HiDPI snap
  /// values. Always on; Alt suppresses it during a drag.
  bool scaleSnapping = true;

  /// Whether an explicit Apply arms the auto-revert countdown. Off by
  /// default — routine applies shouldn't nag; opt in for the safety net.
  bool autoRevertOnApply = false;

  /// When true (default), edits push to the compositor immediately and the
  /// UI hides the Apply button. When false, edits are staged until Apply.
  bool liveApply = true;

  /// When true, the hotplug listener fires `kanshictl reload` automatically
  /// if the live output positions don't match the active profile after a
  /// hotplug. Off by default — the drift banner gives the user a one-click
  /// re-apply; this flag removes the click.
  bool autoReapplyOnDrift = false;

  /// True after the user explicitly dismissed the drift banner so it does
  /// not nag again until the next hotplug clears it.

  /// Debounce timer for the auto-reapply path. Cleared on every hotplug;
  /// the body re-checks `hasLayoutDrift` at fire time so a drift that
  /// resolved itself in the meantime doesn't trigger a redundant reload.
  Timer? _driftAutoReapplyTimer;
  Timer? _liveApplyRefreshTimer;
  /// Settle window after a [pushLiveApply] before we re-read Sway's outputs.
  /// Sway can silently auto-arrange around the just-applied output (e.g.
  /// shift a sibling rightwards to resolve an overlap), so we wait briefly
  /// and then refresh `_currentMonitors` — that in turn recomputes drift
  /// and surfaces the banner if the live layout no longer matches the
  /// profile. Tests override this with [Duration.zero].
  Duration postLiveApplyDelay = const Duration(milliseconds: 200);

  /// How long the identify-display number banners stay on screen.
  Duration identifyBannerDuration = const Duration(seconds: 3);

  /// wl-mirror `--scaling` mode, folded into the effective write options
  /// (boot-fallback exec line) and pushed to the live [mirrorRunner].
  String _mirrorScaling = 'fit';

  /// Whether `kanshi-gui-mirror` is on this machine's PATH. Probed once at
  /// [init]; decides how the boot-fallback exec line is written. See
  /// [KanshiWriteOptions.useMirrorLauncher].
  bool _mirrorLauncherAvailable = false;

  /// Whether profiles carry `exec kanshi-gui-workspaced --from-kanshi`: the
  /// helper is installed and its switch is on. Probed at [init] and again by
  /// [refreshWorkspaceHelper]. See [KanshiWriteOptions.useWorkspaceHelper].
  bool _workspaceHelperOn = false;

  /// Whether a closed lid switches the built-in screen off. The setting, as
  /// [applyStartupSettings] and [setLidSwitch] last left it.
  bool _lidSwitchOn = false;

  /// Whether `kanshi-gui-workspaced`, which carries out the lid rule, is on
  /// this machine. Probed at [init].
  bool _helperInstalled = false;

  /// The switch behind [_workspaceHelperOn]. Null leaves the helper line out
  /// entirely — the default, so no test and no embedding asks the real
  /// systemd; the app's entry point passes the real one.
  final WorkspaceDaemon? _workspaceDaemon;

  final ProcessRunner _processRunner;

  KanshiController({
    required this.monitors,
    required this.config,
    MirrorRunner? mirrorRunner,
    double snapThreshold = 60.0,
    WorkspaceDistribution? workspaceDistribution,
    bool followProfileWorkspaceMap = false,
    bool learnWorkspaceMapFromLive = false,
    ProcessRunner? processRunner,
    WorkspaceDaemon? workspaceDaemon,
  })  : mirrorRunner = mirrorRunner ?? MirrorRunner(),
        _workspaceDaemon = workspaceDaemon,
        _snapThreshold = snapThreshold,
        _workspaceDistribution = workspaceDistribution,
        _followsWorkspaceMap =
            followProfileWorkspaceMap || learnWorkspaceMapFromLive,
        _learnsWorkspaceMap = learnWorkspaceMapFromLive,
        _processRunner = processRunner ?? const DefaultProcessRunner() {
    config.writeOptions = _effectiveWriteOptions();
    safetyNet.onChange((prompt) {
      _syncSafetyPrompts(prompt);
      notifyListeners();
    });
    safetyNet.onRevertFailed = (key, label, error) {
      debugPrint('safety-net revert failed for $key: $error');
      onSafetyNetRevertFailed?.call(label, error);
    };
    // The runner mutates failedDestinations / activeDestinations on
    // wl-mirror exits. UI surfaces that via this controller's
    // notifyListeners pipeline.
    this.mirrorRunner.addListener(notifyListeners);
  }

  // ── Read-only accessors ────────────────────────────────────────────────
  /// Snapshot of the cancel-epoch at the time of the call. Tiles record
  /// this in `beginDragSession` and compare it on every drag update; a
  /// mismatch means an external event (hotplug, profile switch) tore
  /// down the drag and the gesture should be aborted to its start
  /// position.
  int get dragCancelEpoch => _drags.cancelEpoch;
  List<Profile> get profiles => List.unmodifiable(_profiles);
  List<MonitorTileData> get currentMonitors =>
      List.unmodifiable(_currentMonitors);
  int? get activeProfileIndex => _activeProfileIndex;
  Profile? get activeProfile =>
      _activeProfileIndex == null ? null : _profiles[_activeProfileIndex!];
  List<MonitorTileData> get activeMonitors =>
      activeProfile?.monitors ?? const [];
  bool get isApplyingBatch => _isApplyingBatch;
  /// True only in staged (non-live) mode. With live apply on, every edit is
  /// pushed immediately, so there is by definition nothing "unapplied".
  bool get hasUnappliedEdits => !liveApply && _hasUnappliedEdits;
  bool get supportsLiveApply => monitors.isLive;
  /// True when there's a snapshot to roll back to via [undo].
  bool get canUndo => _history.canUndo;
  /// True when [redo] has a snapshot to replay.
  bool get canRedo => _history.canRedo;
  /// Human-readable label of the most recent undoable mutation, or null
  /// when the stack is empty. Used by the UI for tooltips like
  /// "Undo: toggle DP-1".
  String? get nextUndoLabel => _history.nextUndoLabel;
  String? get nextRedoLabel => _history.nextRedoLabel;
  bool get supportsMirror => monitors.supportsMirror;
  List<SnapLine> get activeSnapLines => _drags.activeSnapLines;

  /// Backend capability: can this compositor distribute workspaces via the
  /// Sway exec chain at all? True only for the Sway backend (wlr-randr /
  /// niri / noop emit a neutral config with no workspace exec). Independent
  /// of the user's opt-in — the UI uses this to decide whether to even
  /// surface the workspace-management control.
  bool get supportsWorkspaceManagement =>
      monitors.writeOptions.injectSwayWorkspaceExec;

  /// The active workspace distribution, or null when management is off.
  WorkspaceDistribution? get workspaceDistribution => _workspaceDistribution;

  /// Effective write options: the backend's capability defaults, with the
  /// Sway workspace exec gated on the user's opt-in (and forced off entirely
  /// on backends that can't do it). Keeping this in one place means the
  /// rendered kanshi config and the controller's runtime apply path always
  /// agree on whether — and how — to distribute workspaces.
  KanshiWriteOptions _effectiveWriteOptions() {
    final base = monitors.writeOptions.copyWith(
      mirrorScaling: _mirrorScaling,
      useMirrorLauncher: _mirrorLauncherAvailable,
      useWorkspaceHelper: _workspaceHelperOn,
      useLidHelper: _lidSwitchOn &&
          _helperInstalled &&
          monitors.writeOptions.injectSwayWorkspaceExec,
      // Both come from the settings file, so an embedding that never loads
      // one (every test that does not ask for them) writes neither.
      screenAloneComesOn: _settings?.screenAloneComesOn ?? false,
      // Only where the helper that asks is installed and has a sway to talk
      // to; a profile that names a missing program would only log an error
      // each time an unknown screen is plugged in.
      askAboutNewScreen: (_settings?.asksAboutNewScreen ?? false) &&
          _helperInstalled &&
          monitors.writeOptions.injectSwayWorkspaceExec,
    );
    final dist = _workspaceDistribution;
    if (!supportsWorkspaceManagement || dist == null) {
      return base.copyWith(injectSwayWorkspaceExec: false);
    }
    return base.copyWith(
      injectSwayWorkspaceExec: true,
      workspaceDistribution: dist,
      followProfileWorkspaceMap: _followsWorkspaceMap,
    );
  }

  /// Bounding box (in absolute monitor space) the canvas should pin its
  /// projection to. Non-null only while a drag session is active. Without
  /// this, dragging a monitor into negative coordinates (e.g. above origin)
  /// would shift `minX`/`minY` every frame, causing the entire layout —
  /// including non-dragged tiles — to reflow under the cursor and produce
  /// "duplicate" / overlapping ghost imprints.
  Rect? get pinnedLayoutBounds => _drags.pinnedBounds;
  Map<String, int> get identifyNumbers =>
      Map.unmodifiable(_identifyNumbers);
  bool get isIdentifying => _identifyNumbers.isNotEmpty;

  /// Flashes a numbered overlay on each active monitor tile for ~3 seconds
  /// so the user can map "tile 1 ↔ physical screen 1". The numbering goes
  /// left-to-right, top-to-bottom by absolute position.
  void identifyDisplays() {
    final mons = activeMonitors.where((m) => m.enabled).toList();
    if (mons.isEmpty) return;
    final sorted = [...mons]..sort((a, b) {
        final byY = a.y.compareTo(b.y);
        if (byY != 0) return byY;
        return a.x.compareTo(b.x);
      });
    final numbers = <String, int>{
      for (var i = 0; i < sorted.length; i++) sorted[i].id: i + 1,
    };
    _identifyNumbers = numbers;
    _identifyTimer?.cancel();

    // Spawn an on-screen banner per physical output so the user can map
    // "tile N in the GUI" → "screen N in front of me". Backends that
    // can't target a specific output return null — for those we fall
    // back to the in-GUI overlay only.
    _killIdentifyBanners();
    for (final entry in numbers.entries) {
      // Skip mirrored tiles — their banner would render on the source's
      // pixels, leading to two banners on the same physical screen.
      final tile = sorted.firstWhere((m) => m.id == entry.key);
      if (tile.mirrorOf != null) continue;
      final ps = monitors.spawnIdentifyBanner(
          _resolveOutputName(entry.key), entry.value.toString());
      if (ps != null) {
        _identifyBanners.add(ps);
        // Drain stdout to keep the pipe from blocking the child.
        ps.lines.listen((_) {}, onError: (_) {}, cancelOnError: false);
      }
    }

    _identifyTimer = Timer(identifyBannerDuration, () {
      _identifyNumbers = const {};
      _killIdentifyBanners();
      notifyListeners();
    });
    notifyListeners();
  }

  /// Per-output prompts shown while a risky change is on trial.
  final List<ProcessStream> _safetyPrompts = [];

  /// Mirrors the armed guard onto every connected output.
  ///
  /// The in-window countdown is not enough on its own: the window may be
  /// sitting on the screen the change just blacked out, in which case the
  /// user sees nothing at all and simply waits for the revert without knowing
  /// one is coming. A prompt on every output means the message survives its
  /// own worst case.
  void _syncSafetyPrompts(SafetyNetPrompt? prompt) {
    if (prompt == null) {
      _killSafetyPrompts();
      return;
    }
    if (_safetyPrompts.isNotEmpty) return; // already showing for this guard
    if (!monitors.isLive) return;
    final seconds = safetyNet.window.inSeconds;
    final message = 'Can you read this? ${prompt.label}. '
        'It undoes itself in ${seconds}s unless you keep it in kanshi_gui.';
    for (final m in _currentMonitors.where((m) => m.enabled)) {
      try {
        final stream = monitors.spawnSafetyPrompt(m.id, message);
        if (stream != null) _safetyPrompts.add(stream);
      } catch (e) {
        debugPrint('safety prompt on ${m.id} failed: $e');
      }
    }
  }

  void _killSafetyPrompts() {
    for (final s in _safetyPrompts) {
      try {
        s.kill();
      } catch (_) {/* best effort */}
    }
    _safetyPrompts.clear();
  }

  void _killIdentifyBanners() {
    for (final ps in _identifyBanners) {
      // ignore: discarded_futures
      ps.kill();
    }
    _identifyBanners.clear();
  }

  // ── Lifecycle ──────────────────────────────────────────────────────────
  Future<void> init() async {
    // BEFORE anything reads the file: this one rewrites raw text, so it has to
    // happen while the file is still the only copy of the truth.
    await _migrateTransformConvention();
    await _loadConfig();
    // Before anything can write the config: the exec line for a mirrored
    // screen depends on it.
    try {
      _mirrorLauncherAvailable =
          await _processRunner.exists('kanshi-gui-mirror');
    } catch (_) {
      _mirrorLauncherAvailable = false;
    }
    // The workspace helper's line depends on a switch that lives in systemd,
    // and so is asked here, before anything writes.
    await _stopHelperWhilePlacementOff();
    try {
      _helperInstalled = await _processRunner.exists(LidSwitchBinding.helper);
    } catch (_) {
      _helperInstalled = false;
    }
    _workspaceHelperOn = await _probeWorkspaceHelper();
    // The config service was handed its options in the constructor, before
    // this probe could run; without this line the launcher was found and
    // never used, and every profile kept the bare `exec wl-mirror` line.
    config.writeOptions = _effectiveWriteOptions();
    await refreshConnectedMonitors();
    // Detect include directives BEFORE `ensureCurrentSetupMatches` —
    // that helper schedules a save, and we want the include-block
    // flag to be in place so the schedule short-circuits cleanly
    // instead of throwing later from inside the debounce timer.
    // Learn the shape of the live config before anything can schedule a
    // save, so a refusal is known up front rather than after the user's
    // first edit silently fails to land.
    await _saves.inspect();
    // BEFORE ensureCurrentSetupMatches, which may add an in-memory scratch
    // setup that must not reach the file. See [_migrateStaleWorkspaceExecs].
    await _migrateStaleWorkspaceExecs();
    // persist: false — opening the app must never rewrite (and risk
    // re-applying) the user's working config. See [ensureCurrentSetupMatches].
    await ensureCurrentSetupMatches(persist: false);
    _subscribeHotplug();
    await _reconcileMirrors();
    // Self-healing pass: kanshi's `exec swaymsg "…"` chain ran once
    // when it activated the profile, but on a cold boot that exec
    // can race against sway's output discovery — if an output isn't
    // yet known by name when the chain fires, sway silently drops the
    // affected `output 'X'` targets and workspaces land in whatever
    // order they were first created (typically reverse of left-to-
    // right). Verify the live mapping against the desired one and
    // reapply only on mismatch. Idempotent and best-effort: any
    // backend that doesn't speak swaymsg returns an empty map and
    // this becomes a no-op.
    await _verifyAndFixWorkspacePlacement();
    // The status line may only promise the layout comes back if something
    // will actually re-apply it at boot.
    await refreshKanshiRunning();
    // Notice where the user's workspaces are, once the repair pass above has
    // settled the layout. Only records what it can attribute to this setup;
    // see [learnWorkspaceMap] for why it is cautious about the moment.
    if (config.writeOptions.injectSwayWorkspaceExec && _learnsWorkspaceMap) {
      await learnWorkspaceMap();
    }
  }

  /// Repairs the rotation naming in a config written before 2.3.1, once.
  ///
  /// Sway's `output … transform 90` and kanshi's `transform 90` are opposite
  /// orientations; every earlier release read the first and wrote the second
  /// unchanged, so a portrait screen came back from every reboot upside down
  /// and rotating it in the GUI saved the wrong value again. See
  /// [ConfigService.migrateTransformConvention] for the rewrite itself.
  ///
  /// When a value actually flipped, the screens on the desk are now standing
  /// the way the file no longer asks for, so kanshi is told to re-read it.
  /// That is the same self-healing licence [_verifyAndFixWorkspacePlacement]
  /// takes later in this method — the app correcting a state it knows is
  /// wrong, out of the user's own file, not applying anything new.
  ///
  /// Best-effort throughout: a config that cannot be read or written is left
  /// exactly as it is and the app opens against it normally.
  Future<void> _migrateTransformConvention() async {
    bool flipped;
    try {
      flipped = await config.migrateTransformConvention();
    } catch (e) {
      debugPrint('transform migration skipped: $e');
      return;
    }
    if (!flipped) return;
    try {
      await KanshiDaemon(_processRunner).reload();
    } catch (e) {
      debugPrint('kanshi reload after transform migration failed: $e');
    }
  }

  /// Rewrites a config whose `exec` lines this version can no longer stand
  /// behind.
  ///
  /// Two shapes qualify. A config written between M9 and 2.0.2 carries an
  /// observed map that REPLACED the distribution rule instead of overlaying
  /// it, so most of 1..9 had no binding at all. And every config written
  /// before 2.1.1 carries the `;`-joined `exec swaymsg "…"` chain, which
  /// kanshi hands to /bin/sh — where the semicolons separate shell commands
  /// and a bracket in an EDID description aborts the line outright. Either
  /// way the file on disk does nothing useful, and the file is the only thing
  /// there is with the app closed.
  ///
  /// It no longer nulls anyone's map: that field can now hold nine deliberate
  /// choices, and the writer keeps them as an annotation whatever mode is
  /// active. Re-rendering is enough — the new writer simply does not emit the
  /// old shape.
  ///
  /// Not routed through [_scheduleSave]: this is the app correcting its own
  /// bookkeeping, not the user editing a layout, so it must not light up
  /// "Not applied yet" on a window nobody has touched.
  ///
  /// Two things make this an immediate, awaited write over an explicit copy
  /// rather than a scheduled save of `_profiles`:
  ///
  ///  * [SaveCoordinator.schedule] keeps the list it was handed and serialises
  ///    it 600ms later, so a live `_profiles` would pick up whatever was
  ///    appended in the meantime — including the scratch `Setup N` that
  ///    [ensureCurrentSetupMatches] creates in memory and deliberately does
  ///    NOT persist. Hence also the call order in [init].
  ///  * `dispose()` cancels a pending timer without flushing it, so a launch
  ///    short enough would drop the repair on the floor and leave the user
  ///    with the broken config they opened the app to fix.
  ///
  /// A third reason joined them in 2.3.6: the workspace helper's line not
  /// matching its switch — after an upgrade, or after the switch was flipped
  /// with `systemctl` while the app was closed. Written without a reload, like
  /// the other two, so launching never re-applies anything; kanshi reads the
  /// line at its next reload or login.
  ///
  /// And one in 2.4.0: the lid line not matching the lid setting, for the
  /// same reasons. It is not tied to workspace placement, so it is asked
  /// whatever placement is set to.
  Future<void> _migrateStaleWorkspaceExecs() async {
    final workspaces = config.writeOptions.injectSwayWorkspaceExec &&
        (await config.carriesLegacyWorkspaceExec() ||
            await config.workspaceHelperLineDisagrees());
    final lid = supportsWorkspaceManagement &&
        await config.lidHelperLineDisagrees();
    // And one in 2.5.0: the generated section (a screen alone, one screen
    // more) missing or out of date — an upgrade, or the helper installed or
    // removed since the file was written.
    final generated = await config.generatedSectionDisagrees(_profiles);
    if (!workspaces && !lid && !generated) return;
    await _saves.flush(List<Profile>.of(_profiles));
  }

  /// Whether the helper is on this machine and its switch is on.
  Future<bool> _probeWorkspaceHelper() async {
    final daemon = _workspaceDaemon;
    if (daemon == null) return false;
    try {
      final exe = KanshiWriteOptions.workspaceHelperCommand.split(' ').first;
      if (!await _processRunner.exists(exe)) return false;
      return await daemon.state() == WorkspaceDaemonState.enabled;
    } catch (_) {
      return false;
    }
  }

  /// Switches the helper service off when workspace placement is off.
  ///
  /// The sheet takes the service down together with placement, but a service
  /// left enabled from before that — or switched on by hand — would go on
  /// running after the window closes, for a feature that is off. Nothing
  /// that belongs to this app should be running then.
  Future<void> _stopHelperWhilePlacementOff() async {
    final daemon = _workspaceDaemon;
    if (daemon == null || workspaceMode.enabled) return;
    try {
      if (!daemon.isInstalled) return;
      if (await daemon.state() != WorkspaceDaemonState.enabled &&
          !await daemon.isRunning()) {
        return;
      }
      await daemon.setEnabled(false);
    } catch (e) {
      debugPrint('could not stop the workspace helper: $e');
    }
  }

  /// Whether an unknown screen on a known desk can be asked about: the
  /// helper that asks is installed, and the compositor is one it talks to.
  bool get supportsNewScreenQuestion =>
      _helperInstalled && monitors.writeOptions.injectSwayWorkspaceExec;

  /// Rewrites the config after one of the "unknown desks" settings changed,
  /// so the generated profiles in the file match the switches at once.
  Future<void> refreshGeneratedProfiles() async {
    config.writeOptions = _effectiveWriteOptions();
    if (!await config.generatedSectionDisagrees(_profiles)) return;
    await _flushSaveAndReload();
    notifyListeners();
  }

  /// Re-reads the helper's switch after the Workspaces sheet changed it, and
  /// rewrites the config when that adds or removes the helper line.
  ///
  /// [apply] false only updates what the next write will contain — for a
  /// caller that is about to write anyway and should not cause two reloads.
  Future<void> refreshWorkspaceHelper({bool apply = true}) async {
    final on = await _probeWorkspaceHelper();
    if (on == _workspaceHelperOn) return;
    _workspaceHelperOn = on;
    config.writeOptions = _effectiveWriteOptions();
    // With placement off no profile carries workspace lines, so there is no
    // line to add or take away.
    if (!apply || !config.writeOptions.injectSwayWorkspaceExec) return;
    await _flushSaveAndReload();
    notifyListeners();
  }

  /// Reads the live `workspace_number → output_name` mapping from the
  /// compositor, compares it to the mapping the active profile would
  /// produce, and reapplies the chained swaymsg command if they differ.
  /// Called after [init] to recover from cold-boot races where kanshi's
  /// own exec hook ran against a not-yet-settled output set.
  ///
  /// Best-effort: any failure (`getWorkspaceOutputs` throws, the chain
  /// returns non-zero) is logged and swallowed — this is a robustness
  /// nicety, not a correctness invariant. The next hotplug will re-run
  /// the chain via kanshi's own exec line in any case.
  /// [force] = true bypasses the live-state mismatch check and runs the
  /// chain unconditionally. Callers that just MUTATED the active profile
  /// (e.g. `setMirror`, profile switches) want this. The reload does re-run
  /// every `exec` line — kanshi 1.9 forgets its current profile on reload
  /// (`kanshi_reload_config`), which an earlier version of this comment
  /// denied — but those lines only say where a workspace is BORN, and sway
  /// keeps the first binding a session was given. Open workspaces stay where
  /// they are until something walks them. Force-apply does. The chain is idempotent enough that re-running
  /// is cheap (declarations no-op, focus dances end at ws 1).
  /// Records where the user's workspaces actually are, for this setup.
  ///
  /// Only in [WorkspaceManagementMode.learned]. M9 made this unconditional,
  /// on the theory that people express where they want their workspaces by
  /// putting them there. The theory is sound; running it over someone who
  /// asked for a distribution rule was not, and it had a feedback loop —
  /// a workspace with no binding opens under the cursor, and the next
  /// observation writes that down as a preference.
  ///
  /// Deliberately cautious about WHEN it learns, because learning the wrong
  /// moment cements the wrong answer — and this is the feature that was
  /// reported broken. It refuses unless:
  ///   * the user asked for their workspaces to be followed,
  ///   * a live compositor is there to be asked,
  ///   * a setup is active to attribute the observation to,
  ///   * the layout is NOT drifted, so the screens are where the setup says,
  ///   * every workspace it can see sits on an output this setup knows.
  /// Anything else means the observation describes a transient state.
  Future<bool> learnWorkspaceMap() async {
    // Not [_followsWorkspaceMap]: a custom map is nine deliberate choices, and
    // copying the live layout over them would let one stray window undo them.
    if (!_learnsWorkspaceMap) return false;
    if (!monitors.isLive) return false;
    final idx = _activeProfileIndex;
    if (idx == null) return false;
    if (hasLayoutDrift) return false;

    Map<int, String> live;
    try {
      live = await monitors.getWorkspaceOutputs();
    } catch (e) {
      debugPrint('learnWorkspaceMap: getWorkspaceOutputs failed: $e');
      return false;
    }
    if (_isDisposed || live.isEmpty) return false;

    final known = {
      for (final m in _profiles[idx].monitors)
        if (m.enabled && m.mirrorOf == null) _resolveOutputName(m.id),
    };
    final learned = <int, String>{};
    for (final entry in live.entries) {
      if (entry.key < 1) continue;
      if (!known.contains(entry.value)) return false;
      learned[entry.key] = entry.value;
    }
    if (learned.isEmpty) return false;

    final profile = _profiles[idx];
    if (_sameWorkspaceMap(profile.workspaceMap, learned)) return false;
    profile.workspaceMap = learned;
    // Not [_scheduleSave]: noticing where the workspaces are is the app's own
    // bookkeeping, and marking the session dirty for it would put "Not applied
    // yet" on a window the user has not touched.
    _saves.schedule(_profiles);
    notifyListeners();
    return true;
  }

  static bool _sameWorkspaceMap(Map<int, String>? a, Map<int, String> b) {
    if (a == null) return false;
    if (a.length != b.length) return false;
    for (final e in b.entries) {
      if (a[e.key] != e.value) return false;
    }
    return true;
  }

  Future<void> _verifyAndFixWorkspacePlacement({bool force = false}) async {
    if (_isDisposed) return;
    final activeIdx = _activeProfileIndex;
    if (activeIdx == null) return;
    await _workspaces.verifyAndFix(
      // The effective option, not the backend's raw capability: when the user
      // has workspace management off we must not touch the live layout.
      enabled: config.writeOptions.injectSwayWorkspaceExec,
      profileMonitors: _profiles[activeIdx].monitors,
      liveOutputs: _currentMonitors,
      distribution: config.writeOptions.workspaceDistribution,
      resolveConnector: _resolveOutputName,
      learnedMap: _followsWorkspaceMap
          ? _profiles[activeIdx].workspaceMap
          : null,
      // Every setup's opinion, not just this one's — the same list the config
      // file carries, so the app and the file cannot bind a workspace to two
      // different screens. See [workspaceHomes].
      homes: workspaceHomes(
        profiles: _profiles,
        distribution: config.writeOptions.workspaceDistribution,
        followProfileMap: _followsWorkspaceMap,
        maxWorkspaces: WorkspacePlacement.maxWorkspaces,
      ),
      force: force,
      isCancelled: () => _isDisposed,
      viaHelper: _workspaceHelperOn ? _placeThroughHelper : null,
    );
  }

  /// One pass of the workspace helper: declare for the screens that are on,
  /// and move the open workspaces that stand elsewhere. False when it could
  /// not be run, so the caller places them itself.
  Future<bool> _placeThroughHelper() async {
    final words = KanshiWriteOptions.workspaceHelperCommand.split(' ');
    final r = await _processRunner.run(
      words.first,
      const ['--once', '--move'],
      timeout: const Duration(seconds: 20),
    );
    return r.exitCode == 0;
  }

  /// How long the output set must stay unchanged before the hotplug pipeline
  /// re-runs against it.
  ///
  /// Docking does not produce one event, it produces a salvo: outputs appear
  /// one at a time as the dock enumerates them, and EDID can settle late.
  /// Every one of those events used to run the full pipeline — rehydrate,
  /// auto-switch, mirror reconcile, drift — against a half-connected set.
  ///
  /// The barrier is leading-edge WITH a trailing re-run: the first event is
  /// handled at once so screens appear immediately, further events inside the
  /// window are coalesced, and once the set holds still the pipeline runs once
  /// more against the complete set. Responsiveness is kept; the final state is
  /// computed from the whole picture.
  /// Forwarded to [LiveOutputs.settleWindow]; see there for why a dock salvo
  /// must not run the pipeline once per event.
  Duration get hotplugSettleWindow => _live.settleWindow;
  set hotplugSettleWindow(Duration v) => _live.settleWindow = v;

  /// First wait before re-reading an output that was just switched on or off,
  /// doubled on each of the following tries. Some compositors report the old
  /// state for a moment after accepting the command, and one read straight
  /// after it called a screen that did switch off "unchanged". Tests set it
  /// to [Duration.zero].
  Duration toggleConfirmBackoff = const Duration(milliseconds: 100);
  static const int _toggleConfirmTries = 5;

  void _subscribeHotplug() {
    _live.subscribe((change) {
      if (_isDisposed) return;
      _handleOutputsChanged(change);
    });
  }

  void _handleOutputsChanged(OutputsChanged change) {
    {
      final newOutputs = change.outputs;
      // Cancelling the subscription does NOT abort an in-flight handler;
      // the body must self-guard so a hotplug event delivered between
      // `dispose()` setting the flag and the runtime tearing the
      // listener down can't drive `notifyListeners` on a disposed
      // controller (debug assertion) or fire callbacks against widgets
      // that have already detached.
      if (_isDisposed) return;
      final added = change.added;
      final removed = change.removed;
      // Any in-flight drag becomes invalid the moment the connected set
      // changes — the layout it started in is no longer the layout it
      // would commit into. Cancel via the epoch token; the cancel helper
      // is a no-op when no drag is active.
      if (removed.isNotEmpty || added.isNotEmpty) {
        _cancelInFlightDrags();
      }
      _rehydrateProfilesAgainst(newOutputs);
      // Auto-switch takes precedence over the suggestion toast. We only
      // act on an *exact* match (every connected output claims a
      // distinct profile slot via id-then-manufacturer) so the user
      // doesn't get yanked out of a manually-chosen profile by a fuzzy
      // partial match. The suggestion path still covers fuzzy matches.
      final didAutoSwitch = _maybeAutoSwitchProfile();
      // Reconcile any wl-mirror processes against the new connected set —
      // a yanked source/destination ends naturally on its own, but a
      // re-attached mirror partner needs a respawn. setActiveProfile
      // already triggered a reconcile when we auto-switched; only fire
      // a fresh one when no switch happened.
      if (!didAutoSwitch) {
        // ignore: discarded_futures
        _reconcileMirrors();
        _maybeFireProfileSuggestion();
      }
      // Nothing saved describes the screens that are now plugged in, and what
      // is on the canvas is a setup we captured rather than one the user
      // picked — so re-point it at what is actually there. Without this,
      // docking into an unknown arrangement leaves them editing a layout that
      // is not in front of them. A profile they chose or edited is never
      // taken away from them: that is what the scratch check buys.
      if (!didAutoSwitch &&
          _activeIsScratch &&
          _findProfileMatchingCurrent() == null) {
        // ignore: discarded_futures
        ensureCurrentSetupMatches(persist: false);
      }
      // A fresh hotplug invalidates any prior dismissal of the drift
      // banner — the new live layout might genuinely diverge from the
      // active profile (the kanshi-daemon position-drop race) and the
      // user deserves another chance to see/repair it.
      _drift.resetDismissal();
      _recomputeDriftIssues();
      notifyListeners();
      _scheduleDriftAutoReapply();
      for (final id in added) {
        onHotplugToast?.call('$id connected');
      }
      for (final id in removed) {
        onHotplugToast?.call('$id disconnected');
      }
    }
  }

  /// Returns true when the listener actually switched profiles. The
  /// caller uses this to suppress the suggestion-toast (which would
  /// otherwise fire for a *different* fuzzy match the same hotplug
  /// event uncovered) and the redundant mirror-reconcile pass.
  bool _maybeAutoSwitchProfile() {
    if (autoSwitchProfileEnabled?.call() != true) return false;
    final since = _lastManualProfileSwitchAt;
    if (since != null &&
        DateTime.now().difference(since) < _suggestionCooldown) {
      return false;
    }
    final matchIdx = _findProfileMatchingCurrent();
    if (matchIdx == null) return false;
    if (matchIdx == _activeProfileIndex) return false;
    final name = _profiles[matchIdx].name;
    setActiveProfile(matchIdx, isManual: false);
    onAutoSwitchedProfile?.call(name);
    return true;
  }

  /// Releases what would outlive the process, and waits for it.
  ///
  /// Separate from [dispose] because it has to be awaited and [dispose] is a
  /// synchronous ChangeNotifier override. Called from the app's exit hook;
  /// see [MonitorService.shutdown] for what leaks without it.
  Future<void> shutdown() async {
    try {
      await monitors.shutdown();
    } catch (_) {/* best effort — we are on the way out */}
    dispose();
  }

  @override
  void dispose() {
    // Set the dispose flag FIRST so any in-flight async body that's
    // about to call `notifyListeners` or fire a callback bails out
    // before touching the post-dispose controller.
    if (_isDisposed) return;
    _isDisposed = true;
    _saves.dispose();
    _driftAutoReapplyTimer?.cancel();
    _liveApplyRefreshTimer?.cancel();
    _revertScheduler.cancelAll();
    safetyNet.cancelAll();
    _live.dispose();
    _identifyTimer?.cancel();
    _killIdentifyBanners();
    _killSafetyPrompts();
    mirrorRunner.removeListener(notifyListeners);
    _mirrors.dispose();
    // ignore: discarded_futures
    mirrorRunner.stopAll();
    super.dispose();
  }

  // ── Profile mutations ──────────────────────────────────────────────────
  Future<void> _loadConfig() async {
    _store.replaceAll(await config.loadProfiles());
    _activeProfileIndex = _findProfileMatchingCurrent() ??
        (_profiles.isNotEmpty ? 0 : null);
    notifyListeners();
  }

  /// Returns false when the outputs could not be read; the previous
  /// snapshot is kept in that case.
  Future<bool> refreshConnectedMonitors() async {
    if (!await _live.refresh()) return false;
    _rehydrateProfilesAgainst(_currentMonitors);
    _recomputeDriftIssues();
    notifyListeners();
    return true;
  }

  /// Walks every profile and refreshes the per-monitor `id`, `manufacturer`,
  /// `refresh` and `modes` from the connected outputs in [live]. Matches in
  /// two passes so identical-EDID dual-monitor setups (same make/model on
  /// two ports) do not all collapse onto the first connected output:
  ///   1. exact `id` match (Sway's per-port output name) wins first;
  ///   2. only the leftover, unmatched profile entries fall back to a
  ///      manufacturer-string match against the still-unclaimed live
  ///      outputs.
  /// Without the two-pass rule a profile with two "Samsung 2560×1440"
  /// entries would re-hydrate both from whichever live output appears
  /// first in the list, silently swapping mode lists between the two
  /// physical screens.
  void _rehydrateProfilesAgainst(List<MonitorTileData> live) {
    // The pass ordering lives in OutputMatcher.pair: descriptor, then
    // connector, then label, with each pass blind to what earlier passes
    // claimed. Running descriptor first is what lets a profile find its
    // monitor again after a reboot renumbered the ports.
    for (final profile in _profiles) {
      final pairs = OutputMatcher.pair(profile.monitors, live);
      pairs.forEach((entryIdx, liveIdx) {
        final pe = profile.monitors[entryIdx];
        final l = live[liveIdx];
        profile.monitors[entryIdx] = pe.copyWith(
          id: l.id,
          manufacturer: l.manufacturer,
          // Record the stable identity the moment we observe it. This is the
          // whole migration path for existing configs: nothing is ever
          // guessed from the stored label — which drops "Unknown" and so
          // would produce criteria kanshi never matches — only what a live
          // backend actually reported gets written back.
          edidDescriptor:
              l.edidDescriptor.isNotEmpty ? l.edidDescriptor : pe.edidDescriptor,
          refresh: l.refresh,
          modes: l.modes,
        );
      });
    }
  }

  /// Reconciles the active profile against the live outputs, creating a
  /// throwaway "Current Setup" when nothing matches. [persist] controls
  /// whether the resulting config is written to disk — it defaults to true
  /// for explicit callers, but [init] passes false: on launch we must NOT
  /// overwrite (and thereby risk re-applying) the user's working kanshi
  /// config when they haven't changed anything. The captured setup lives in
  /// memory and is persisted the moment the user makes a real edit.
  Future<void> ensureCurrentSetupMatches({bool persist = true}) async {
    // No outputs at all is not a desk, it is an answer that has not arrived —
    // `swaymsg` failing once at login, the socket busy, the compositor not up
    // yet. This would capture a setup with no screens in it, make it active,
    // and put an empty canvas over the profile that had just been loaded
    // correctly. There is nothing to reconcile against, so reconcile nothing.
    //
    // A desk whose screens are all switched OFF is a different thing: it is
    // still that desk, and the user needs to see it to switch one back on.
    if (_currentMonitors.isEmpty) return;
    final matchIdx = _findProfileMatchingCurrent();
    if (matchIdx != null) {
      _activeProfileIndex = matchIdx;
    } else {
      // COPY the live list. Handing `_currentMonitors` itself to the profile
      // aliased the compositor snapshot into the editor: every drag wrote
      // through the profile into what the app believed the compositor was
      // doing, so drift detection compared the live layout against itself
      // and could never report anything.
      final snapshot = List<MonitorTileData>.from(_currentMonitors);
      final idx = _scratchIndex;
      if (idx == -1) {
        _store.add(Profile(name: _freeSetupName(), monitors: snapshot),
            makeActive: true);
        _markScratch(_activeProfileIndex!);
      } else {
        // Still the untouched capture from this session, so it may be
        // re-pointed at whatever is plugged in now. The moment the user
        // changes anything its content stops matching the fingerprint, and
        // the next unknown setup gets its own number instead of overwriting
        // what they arranged.
        _store.setMonitors(idx, snapshot);
        _activeProfileIndex = idx;
        _markScratch(idx);
      }
    }

    final home = Platform.environment['HOME'] ?? '';
    if (home.isNotEmpty) {
      final marker = File('$home/.config/kanshi/current');
      try {
        await marker.create(recursive: true);
        await marker.writeAsString(activeProfile?.name ?? 'Current Setup');
      } catch (e) {
        debugPrint('failed to write current profile marker: $e');
      }
    }
    if (persist) _scheduleSave();
    _recomputeDriftIssues();
    notifyListeners();
  }

  /// Snapshot the current profile state onto the undo stack so the
  /// matching mutation can be rolled back. Pass [overrides] when the
  /// "before" state isn't simply the current state — e.g. a drag has
  /// already mutated the active profile to mid-drag positions and we
  /// want the snapshot to reflect the pre-drag rollback. Pushing also
  /// clears the redo stack: a fresh mutation invalidates any prior
  /// "forward" history.
  void _pushHistory(
    String label, {
    Map<String, MonitorTileData>? overrides,
  }) =>
      _history.push(_profiles, _activeProfileIndex, label,
          overrides: overrides);

  /// The profile this session captured because nothing matched the connected
  /// screens, together with the exact content it was captured with.
  ///
  /// The pair is what makes "the user has not touched this yet" answerable.
  /// Keying on the name alone looked equivalent and was not: `updateMonitor`
  /// (a rotation from the screen strip) mutates the active profile without
  /// going through the undo stack, so a name-keyed marker stayed armed and the
  /// next hotplug re-pointed the profile and threw the rotation away. And a
  /// name is not unique over time — delete `Setup 1`, let a capture take the
  /// freed name, then undo the delete, and the restored profile answers to a
  /// marker that was never about it. Comparing the CONTENT closes both: any
  /// mutation, by any path, through any number of call sites, releases the
  /// capture without that path having to know the mechanism exists.
  String? _scratchSetupName;
  String? _scratchFingerprint;

  /// Everything about a profile the user could have changed. Deliberately not
  /// `hashCode`: a collision here silently discards an edit.
  static String _fingerprint(Profile p) => [
        p.name,
        for (final m in p.monitors)
          '${m.id}|${m.x}|${m.y}|${m.width}|${m.height}|${m.scale}|'
              '${m.rotation}|${m.refresh}|${m.enabled}|${m.mirrorOf}',
      ].join(';');

  /// Index of the still-untouched capture, or -1 when there is none.
  int get _scratchIndex {
    final name = _scratchSetupName;
    if (name == null) return -1;
    final idx = _profiles.indexWhere((p) => p.name == name);
    if (idx == -1) return -1;
    return _fingerprint(_profiles[idx]) == _scratchFingerprint ? idx : -1;
  }

  /// True when what is on the canvas is a capture the user has not adopted —
  /// so re-pointing it at newly connected screens takes nothing away from
  /// them. False for any profile they chose, arranged, or restored.
  bool get _activeIsScratch {
    final i = _activeProfileIndex;
    if (i == null) return true;
    return i == _scratchIndex;
  }

  /// Records [index] as the untouched capture.
  void _markScratch(int index) {
    _scratchSetupName = _profiles[index].name;
    _scratchFingerprint = _fingerprint(_profiles[index]);
  }

  /// The lowest unused `Setup N`.
  ///
  /// Named rather than numbered-from-count so deleting `Setup 2` of three
  /// does not make the next capture collide with `Setup 3`. Names are the key
  /// the config file is edited by, so a collision is not a cosmetic problem:
  /// two profiles sharing a name resolve to one block on save.
  String _freeSetupName() {
    final taken = _profiles.map((p) => p.name).toSet();
    for (var n = 1;; n++) {
      final candidate = 'Setup $n';
      if (!taken.contains(candidate)) return candidate;
    }
  }

  /// Reverts the most recent mutation by replacing `_profiles` and the
  /// active index with the top of the undo stack, pushing the current
  /// state onto the redo stack so it can be replayed via [redo].
  /// Schedules a save and reload so the compositor catches up.
  Future<OpResult> undo() async {
    final entry = _history.undo(_currentSnapshot(''));
    if (entry == null) return const OpResult.err('Nothing to undo.');
    await _restoreSnapshot(entry);
    return OpResult.ok('Undone: ${entry.label}');
  }

  Future<OpResult> redo() async {
    final entry = _history.redo(_currentSnapshot(''));
    if (entry == null) return const OpResult.err('Nothing to redo.');
    await _restoreSnapshot(entry);
    return OpResult.ok('Redone: ${entry.label}');
  }

  HistoryEntry _currentSnapshot(String label) =>
      HistoryStack.snapshot(_profiles, _activeProfileIndex, label);

  Future<void> _restoreSnapshot(HistoryEntry entry) async {
    final activeChanged = _activeProfileIndex != entry.activeIndex;
    _store.replaceAll(entry.profiles, activeIndex: entry.activeIndex);
    // Undo and redo are the user managing their setups deliberately, so
    // nothing that comes back through here is still ours to re-point. The
    // content fingerprint alone would not settle this: a name is not unique
    // over time, and a profile deleted, re-captured under the freed name and
    // then restored can come back matching a marker that was never about it.
    // Whatever the restored state is, it is now the user's.
    _scratchSetupName = null;
    _scratchFingerprint = null;
    // If undoing rolled the user *back* to a different active profile
    // (e.g. they hit Undo on the auto-switch toast), arm the
    // suggestion-cooldown so a flaky cable wiggle doesn't immediately
    // bounce the auto-switcher right back to the profile we just
    // walked away from. Treat the undo itself as the user's "manual"
    // intent.
    if (activeChanged) {
      _lastManualProfileSwitchAt = DateTime.now();
    }
    // Cancel any in-flight drag — its rollback origin is no longer
    // valid against the restored profile shape.
    _cancelInFlightDrags();
    // Cancel any pending auto-revert from a custom-mode apply that may
    // have been undone away. Without this, a 15-second timer scheduled
    // by `applyCustomMode` would fire after an undo and re-apply a
    // pre-custom mode the user no longer expects.
    _revertScheduler.cancelAll();
    safetyNet.cancelAll();
    // Bypass the 600ms save debounce so the kanshictl reload fired
    // by _flushSaveAndReload reads the restored config, not whatever
    // a future debounced write would have produced.
    await _flushSaveAndReload();
    await _reconcileMirrors();
    notifyListeners();
  }

  /// Cancels the debounced save timer, writes the current `_profiles`
  /// to disk, and triggers a `kanshictl reload`. All best-effort: any
  /// failure surfaces as a stale config or non-restarted compositor,
  /// but the in-memory state is already consistent so the GUI keeps
  /// working. Used by every code path that needs the kanshi reload to
  /// see the just-written config (mirror / rank / undo / redo).
  Future<void> _flushSaveAndReload() async {
    await _saves.flush(_profiles);
    try {
      await monitors.restartCompositorProfileApply();
    } catch (_) {/* best effort */}
  }

  /// Switch to profile [index]. [isManual] is true for user-driven
  /// changes (sidebar click, suggestion-toast button) and false for
  /// the hotplug auto-switch path. Only manual switches arm the
  /// suggestion-cooldown so the auto-switch path doesn't accidentally
  /// silence its own future suggestions.
  void setActiveProfile(int index, {bool isManual = true}) {
    if (index < 0 || index >= _profiles.length) return;
    if (_activeProfileIndex != index) {
      _pushHistory("activate '${_profiles[index].name}'");
    }
    _activeProfileIndex = index;
    if (isManual) {
      _lastManualProfileSwitchAt = DateTime.now();
    }
    // A profile switch invalidates any in-flight drag — the layout it
    // started in is no longer the layout we'd commit into. Cancel via
    // the epoch token; the tile will snap back to its pre-drag origin.
    _cancelInFlightDrags();
    // The "revert custom mode" memory is per-output but profile-scoped in
    // intent — a custom mode applied while Profile A was active should not
    // be revertable from Profile B (the prior mode belongs to A's idea of
    // the layout). Drop the cache on every profile switch so the next
    // revert call surfaces a clean error instead of restoring something
    // surprising.
    _lastModeBeforeCustom.clear();
    _revertScheduler.cancelAll();
    // Drift is a comparison between the ACTIVE setup and the live screens, and
    // it is cached — so switching setups left the previous one's answer in
    // place. At a desk the app got wrong, clicking through saved setups
    // looking for the right one is the first thing anyone does, and every one
    // of them was shown without ghosts: an arrangement that might have nothing
    // to do with the screens in front of them, presented as if it fitted.
    _drift.resetDismissal();
    _recomputeDriftIssues();
    // Profile mirrors are per-profile: tear down everything that belongs
    // to the previous profile and let _reconcileMirrors stand up the new
    // ones. Do this even when the index is unchanged so a manual switch
    // back to the same profile heals any drift.
    // ignore: discarded_futures
    _reconcileMirrors();
    notifyListeners();
  }

  /// Rejects names that cannot survive a round trip through the kanshi
  /// config. Returns null when [name] is acceptable, otherwise the reason.
  ///
  /// The writer used to interpolate the name straight into
  /// `profile '<name>' {`, so an empty name produced `profile '' {` and a
  /// name containing a newline or a brace produced a file kanshi refuses to
  /// parse — at which point the daemon stops managing displays entirely and
  /// the GUI cannot read its own profiles back. Apostrophes and backslashes
  /// are not rejected: they are escaped by the writer and unescaped by the
  /// parser, because "Nico's Desk" is a name a person would reasonably type.
  static String? profileNameError(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'Profile name cannot be empty.';
    if (trimmed.length > 120) return 'Profile name is too long.';
    if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(trimmed)) {
      return 'Profile name cannot contain line breaks or control characters.';
    }
    if (trimmed.contains('{') || trimmed.contains('}')) {
      return 'Profile name cannot contain { or }.';
    }
    if (trimmed.startsWith('#')) {
      return 'Profile name cannot start with #.';
    }
    return null;
  }

  OpResult renameProfile(int index, String newName) {
    if (index < 0 || index >= _profiles.length) {
      return const OpResult.err('Profile index out of range.');
    }
    final invalid = profileNameError(newName);
    if (invalid != null) return OpResult.err(invalid);
    newName = newName.trim();
    final exists = _profiles.any((p) =>
        p.name.toLowerCase() == newName.toLowerCase() &&
        p != _profiles[index]);
    if (exists) {
      return const OpResult.err('Profile name already exists!');
    }
    _pushHistory("rename '${_profiles[index].name}' → '$newName'");
    _store.rename(index, newName);
    _scheduleSave();
    notifyListeners();
    return const OpResult.ok();
  }

  void deleteProfile(int index) {
    if (index < 0 || index >= _profiles.length) return;
    _pushHistory("delete '${_profiles[index].name}'");
    _store.removeAt(index);
    _scheduleSave();
    notifyListeners();
  }

  void createProfileFromCurrentSetup() {
    final captured = _currentMonitors.map((m) {
      return m.rotation % 180 == 0
          ? m.copyWith(orientation: 'landscape')
          : m.copyWith(
              width: m.height,
              height: m.width,
              orientation: 'portrait',
            );
    }).toList();

    // If this session already captured these screens as an untouched scratch
    // setup, "remember the screens I have now" means keep THAT one rather than
    // adding a second profile the user would have to tell apart from it. It is
    // still re-pointed at what is connected right now: the scratch may predate
    // a hotplug, and the button names the present, not when it was captured.
    final existing = _scratchIndex;

    _pushHistory('create profile');
    if (existing != -1) {
      // Adopted rather than re-captured: the fingerprint is deliberately NOT
      // refreshed, so from here this is a profile the user asked for and a
      // later hotplug will leave it alone.
      _store.setMonitors(existing, captured);
      _activeProfileIndex = existing;
      _scratchSetupName = null;
      _scratchFingerprint = null;
    } else {
      _store.add(Profile(name: _freeSetupName(), monitors: captured),
          makeActive: true);
    }
    _scheduleSave();
    notifyListeners();
  }

  // ── Monitor-level mutations within the active profile ──────────────────
  void updateMonitor(MonitorTileData updated) {
    if (_activeProfileIndex == null) return;
    final mons = _profiles[_activeProfileIndex!].monitors;
    final idx = mons.indexWhere((m) => m.id == updated.id);
    if (idx == -1) return;
    if (!mons[idx].enabled) return;
    final prevRotation = mons[idx].rotation;
    mons[idx] = updated;
    _scheduleSave();
    notifyListeners();
    // Rotation changes don't get a drag-end / commit callback — live-apply
    // them right away so the compositor matches the visual state.
    if (updated.rotation != prevRotation) {
      // Fire-and-forget; UI doesn't await this.
      // ignore: discarded_futures
      pushLiveApply(updated);
    }
  }

  /// Updates the scale of [id] and adjusts neighbours that were edge-snapped
  /// to it so they stay aligned. When [committing] is true (mouse-up / final
  /// commit), the new value rasters onto the nearest entry in
  /// [_scaleSnapValues] within tolerance — *unless* the user just left a
  /// snap value (tracked in [_lastSnappedScale]) and hasn't moved far
  /// enough away from it yet (direction-aware snapping). When false (during
  /// drag), no snap is applied so the user gets immediate, unfiltered
  /// feedback and never feels "stuck" near 1.0.
  void scaleMonitor(String id, double newScale, {bool committing = false}) {
    if (_activeProfileIndex == null) return;
    if (committing) {
      newScale = _maybeSnapScale(id, newScale);
    }
    newScale = double.parse(newScale.toStringAsFixed(2));

    final mons = [..._profiles[_activeProfileIndex!].monitors];
    final idx = mons.indexWhere((m) => m.id == id);
    if (idx == -1 || !mons[idx].enabled) return;
    // Only the commit step is undoable. Mid-slider drags would otherwise
    // pollute the undo stack with one entry per pixel, which makes the
    // user-facing semantics of Ctrl+Z unintuitive.
    if (committing) {
      _pushHistory('scale $id to ${newScale.toStringAsFixed(2)}');
    }

    // BFS over the *pre-change* edge graph: when monitor A moves, any
    // monitor B that was edge-snapped to A in the original layout has
    // to follow, and any C that was snapped to B follows B, and so on.
    // Without this, only the scaled tile's direct neighbours stay
    // flush; a 3-monitor chain (A → B → C) loses contact between B
    // and C the moment A's scale changes.
    final originals = [for (final m in mons) m];
    final centre = mons[idx];
    mons[idx] = centre.copyWith(scale: newScale);
    final visited = <int>{idx};
    final queue = <int>[idx];
    while (queue.isNotEmpty) {
      final ci = queue.removeAt(0);
      final origC = originals[ci];
      final newC = mons[ci];
      final origCRight = origC.x + origC.width / origC.scale;
      final origCBottom = origC.y + origC.height / origC.scale;
      final newCRight = newC.x + newC.width / newC.scale;
      final newCBottom = newC.y + newC.height / newC.scale;
      for (var i = 0; i < mons.length; i++) {
        if (visited.contains(i)) continue;
        final origOther = originals[i];
        var x = mons[i].x;
        var y = mons[i].y;
        var moved = false;
        if ((origOther.x - origCRight).abs() <= snapThreshold) {
          x = newCRight;
          moved = true;
        } else if (((origOther.x + origOther.width / origOther.scale) -
                    origC.x)
                .abs() <=
            snapThreshold) {
          x = newC.x - origOther.width / origOther.scale;
          moved = true;
        }
        if ((origOther.y - origCBottom).abs() <= snapThreshold) {
          y = newCBottom;
          moved = true;
        } else if (((origOther.y + origOther.height / origOther.scale) -
                    origC.y)
                .abs() <=
            snapThreshold) {
          y = newC.y - origOther.height / origOther.scale;
          moved = true;
        }
        if (moved) {
          mons[i] = mons[i].copyWith(x: x, y: y);
          visited.add(i);
          queue.add(i);
        }
      }
    }
    _store.setMonitors(_activeProfileIndex!, mons);
    _scheduleSave();
    notifyListeners();
  }

  void snapAndCommit(MonitorTileData dragged, MonitorTileData? rollbackTo) {
    if (_activeProfileIndex == null) return;
    final mons = [..._profiles[_activeProfileIndex!].monitors];
    final idx = mons.indexWhere((m) => m.id == dragged.id);
    if (idx == -1 || !mons[idx].enabled) return;
    // Push pre-drag state: snapshot reflects the rollback (what the
    // user would see if they had not dragged) so undo restores their
    // original layout, not the last mid-drag frame's position.
    _pushHistory(
      "move ${dragged.id}",
      overrides:
          rollbackTo != null ? {dragged.id: rollbackTo} : null,
    );
    // Only enabled, non-mirrored monitors are real snap / overlap
    // targets — disabled tiles and mirror tiles are rendered parked
    // beside the active cluster, not at their stored coordinates, so
    // snapping or overlap-checking against their raw position would
    // offer phantom targets the user cannot see.
    final activeOnly =
        mons.where((m) => m.enabled && m.mirrorOf == null).toList();
    final activeIdx = activeOnly.indexWhere((m) => m.id == dragged.id);
    final result = _drags.commitSnap(mons[idx], activeOnly, snapThreshold);
    mons[idx] = result.tile;
    activeOnly[activeIdx] = result.tile;
    if (LayoutMath.hasOverlap(result.tile, activeOnly, activeIdx) &&
        rollbackTo != null) {
      mons[idx] = rollbackTo;
    }
    _store.setMonitors(_activeProfileIndex!, mons);
    _drags.clearPreview();
    _scheduleSave();
    notifyListeners();
  }

  /// UI calls this when a fresh drag starts (mouse down on a tile). Resets
  /// the per-monitor alignment-escape memory so the user gets the full
  /// alignment hints again, and snapshots the canvas bounding box so the
  /// projection stays put while the user drags. Without the snapshot, the
  /// dragged tile pushing the bounding box outward (e.g. negative Y when
  /// stacked above origin) would re-scale and re-offset every other tile
  /// every frame.
  /// Returns the cancel-epoch the caller should compare against during
  /// the drag. If `controller.dragCancelEpoch` later differs, the drag
  /// has been invalidated externally (hotplug, profile switch) and the
  /// caller must treat the gesture as cancelled. The optional [rollback]
  /// snapshot captures the tile state at drag-start so a cancellation
  /// can restore the profile to what it was before the drag began.
  int beginDragSession(String id, [MonitorTileData? rollback]) {
    // Pin against the truly-independent active cluster only — mirror tiles
    // and disabled ones are parked, so a bounding box that included them
    // would freeze the canvas around phantom positions.
    final cluster = _activeProfileIndex == null
        ? const <MonitorTileData>[]
        : _profiles[_activeProfileIndex!]
            .monitors
            .where((m) => m.enabled && m.mirrorOf == null)
            .toList();
    // The dashed ghosts go into the pin as well. They are drawn with the same
    // projection, so the fit has to cover them — and it has to cover them for
    // the WHOLE gesture, frozen. Recomputing them per frame is worse than
    // leaving them out: dragging a tile onto where its screen really is makes
    // the drift fall under tolerance, the ghost disappears, the bounding box
    // collapses and the tile jumps out from under the cursor at the exact
    // moment it arrives.
    return _drags.begin(id, rollback, [...cluster, ...driftedLiveOutputs]);
  }

  /// Cancel every in-flight drag session: roll the profile back to each
  /// session's pre-drag snapshot, drop the alignment-escape state, free
  /// the pinned bounding box, and bump the cancel-epoch so any tile
  /// mid-gesture detects the invalidation and snaps back. No-op when
  /// there are no active sessions and no pinned bounds.
  void _cancelInFlightDrags() {
    final rollbacks = _drags.cancelAll();
    if (rollbacks.isEmpty || _activeProfileIndex == null) return;
    final mons = [..._profiles[_activeProfileIndex!].monitors];
    var dirty = false;
    rollbacks.forEach((id, origin) {
      final idx = mons.indexWhere((m) => m.id == id);
      if (idx == -1) return;
      mons[idx] = origin;
      dirty = true;
    });
    if (dirty) {
      _store.setMonitors(_activeProfileIndex!, mons);
    }
  }

  /// UI calls this when the drag ends (mouse up). Clears the session so the
  /// next grab is fresh and releases the layout pin so the canvas reflows
  /// to the post-drag state.
  void endDragSession(String id) => _drags.end(id);

  /// Computes the snap result for [dragged] without mutating any state and
  /// publishes the active snap lines so the UI can render guide lines while
  /// the drag is in progress. Tracks alignment-escape: if the user pulls
  /// the tile out of an active alignment snap twice within the same drag
  /// session, that axis's alignment magnet stays off until the next grab.
  void previewSnap(MonitorTileData dragged) {
    if (_activeProfileIndex == null) {
      _drags.clearPreview();
      return;
    }
    _drags.previewSnap(
      dragged,
      _profiles[_activeProfileIndex!]
          .monitors
          .where((m) => m.enabled && m.mirrorOf == null)
          .toList(),
      snapThreshold,
    );
  }

  void clearSnapPreview() => _drags.clearPreview();

  double _maybeSnapScale(String id, double raw) =>
      _drags.snapScale(id, raw, enabled: scaleSnapping);

  Future<void> rearrangeActiveLayout() async {
    if (_activeProfileIndex == null) return;
    final profile = _profiles[_activeProfileIndex!];
    final active = profile.monitors.where((m) => m.enabled).toList()
      ..sort((a, b) => a.x.compareTo(b.x));
    final inactive = profile.monitors.where((m) => !m.enabled).toList()
      ..sort((a, b) => a.x.compareTo(b.x));
    if (active.isEmpty) return;
    _pushHistory('rearrange layout');

    const spacing = 100.0;
    var currentX = 0.0;
    final rearranged = <MonitorTileData>[];
    double advance(MonitorTileData m) =>
        m.width / (m.scale == 0 ? 1.0 : m.scale);
    for (final m in active) {
      rearranged.add(m.copyWith(x: currentX, y: 0));
      currentX += advance(m) + spacing;
    }
    for (final m in inactive) {
      rearranged.add(m.copyWith(x: currentX, y: 0));
      currentX += advance(m) + spacing;
    }
    _store.setMonitors(_activeProfileIndex!, rearranged);
    _scheduleSave();
    notifyListeners();
    await _applyActiveProfileLive();
  }

  // ── Health checks ──────────────────────────────────────────────────────

  /// Best-effort environment sanity checks surfaced as a dismissible banner
  /// on launch. Returns a list of human-readable warnings (empty = all
  /// good). Never throws — a probe that itself fails is simply skipped.
  Future<List<String>> checkHealth() async {
    final warnings = <String>[];
    if (!monitors.isLive) {
      warnings.add(
          'No Wayland output tool (swaymsg/wlr-randr) detected — running as '
          'an offline profile editor. Changes won\'t reach a compositor.');
      return warnings;
    }
    // kanshi present?
    try {
      if (!await _processRunner.exists('kanshi')) {
        warnings.add(
            'kanshi is not installed — saved profiles won\'t be applied '
            'automatically. Install kanshi to get auto-switching.');
      } else {
        // kanshi running? (pgrep may be absent; treat probe failure as
        // "unknown" and stay quiet rather than cry wolf.)
        try {
          final r = await _processRunner.run('pgrep', ['-x', 'kanshi']);
          if (r.exitCode == 1) {
            warnings.add(
                'kanshi doesn\'t appear to be running — start it (e.g. via '
                'your sway config or its systemd service) so profiles apply.');
          }
        } catch (_) {/* pgrep missing — skip */}
      }
    } catch (_) {/* exists() failure — skip */}
    // wl-mirror needed for the mirror UX on Sway.
    if (monitors.supportsMirror) {
      try {
        if (!await mirrorRunner.isAvailable()) {
          warnings.add(
              'wl-mirror is not installed — monitor mirroring is unavailable.');
        }
      } catch (_) {/* skip */}
    }
    return warnings;
  }

  // ── Quick-layout presets ───────────────────────────────────────────────
  // All presets mutate the active profile in memory (overlap-safe) and
  // schedule a save; nothing reaches the compositor until the user hits
  // Apply, so a preset is a previewable suggestion, not a surprise.

  /// Lay every enabled output side-by-side, left-to-right, flush at y=0, and
  /// drop any mirroring — the classic "extend my desktop across all screens".

  /// Pushes the active profile's layout into the running compositor.
  ///
  /// The quick-layout presets and the rearrange action used to mutate the
  /// profile and call [_scheduleSave] only — and unlike [_flushSaveAndReload],
  /// _scheduleSave never asks kanshi to re-apply. So the tiles jumped, a green
  /// "Extended across all outputs." toast appeared, and the physical screens
  /// did not move until the next hotplug or reload. The one hint that could
  /// have explained it is suppressed in the default configuration, because
  /// `hasUnappliedEdits` is `!liveApply && _hasUnappliedEdits` and liveApply
  /// defaults to true.
  ///
  /// Best-effort by design: a failure is reported to the caller so it can say
  /// so, rather than being swallowed behind a success toast.
  Future<String?> _applyActiveProfileLive() async {
    if (!liveApply || !monitors.isLive) return null;
    final idx = _activeProfileIndex;
    if (idx == null) return null;
    final failures = <String>[];
    // The same geometry the config carries: a mirror destination is applied
    // a pointer-proof gap away from the screens that own the picture.
    final placed = MirrorGeometry.withDetachedDestinations(
      List.of(_profiles[idx].monitors),
    );
    for (final m in placed) {
      final target = _resolveOutputName(m.id);
      if (!_currentMonitors.any((c) => _matchesOutput(c.id, target))) continue;
      try {
        final r = m.enabled
            ? await monitors.apply(m.copyWith(id: target))
            : await monitors.disable(target);
        if (r.exitCode != 0) {
          failures.add('$target: ${r.stderr.toString().trim()}');
        }
      } catch (e) {
        failures.add('$target: $e');
      }
      if (_isDisposed) return null;
    }
    if (failures.isEmpty) return null;
    return failures.join('; ');
  }

  Future<OpResult> extendOutputs() async {
    final idx = _activeProfileIndex;
    if (idx == null) return const OpResult.err('No active profile.');
    final profile = _profiles[idx];
    final enabled = profile.monitors.where((m) => m.enabled).toList()
      ..sort((a, b) {
        final byX = a.x.compareTo(b.x);
        return byX != 0 ? byX : a.id.compareTo(b.id);
      });
    if (enabled.isEmpty) return const OpResult.err('No enabled output.');
    _pushHistory('extend outputs');
    final placed = <String, MonitorTileData>{};
    var cursorX = 0.0;
    for (final m in enabled) {
      placed[m.id] = m.copyWith(x: cursorX, y: 0, mirrorOf: null);
      cursorX += m.width / (m.scale == 0 ? 1.0 : m.scale);
    }
    _store.setMonitors(
        idx, [for (final m in profile.monitors) placed[m.id] ?? m]);
    _scheduleSave();
    notifyListeners();
    final failed = await _applyActiveProfileLive();
    if (failed != null) {
      return OpResult.err('Saved, but the compositor refused part of it: $failed');
    }
    return const OpResult.ok('Extended across all outputs.');
  }

  /// Make every other enabled output show the picture of one source: the
  /// built-in panel when there is one, otherwise the leftmost screen (see
  /// [MirrorGeometry.preferredSource]). Sway-only — wl-mirror drives the
  /// actual duplication on apply/reconcile.
  Future<OpResult> mirrorAll() async {
    if (!supportsMirror) {
      return const OpResult.err('Mirroring needs the Sway backend.');
    }
    final idx = _activeProfileIndex;
    if (idx == null) return const OpResult.err('No active profile.');
    final profile = _profiles[idx];
    final enabled = profile.monitors.where((m) => m.enabled).toList();
    if (enabled.length < 2) {
      return const OpResult.err('Need at least two enabled outputs to mirror.');
    }
    final primary = MirrorGeometry.preferredSource(enabled)!.id;
    if (mirrorMode == MirrorMode.window) {
      for (final m in enabled) {
        if (m.id == primary) continue;
        final r = await _openMirrorWindow(m.id, primary);
        if (!r.success) return r;
      }
      return OpResult.ok('Showing $primary on every other screen.');
    }
    _pushHistory('mirror all onto $primary');
    final updated = <String, MonitorTileData>{};
    for (final m in enabled) {
      updated[m.id] =
          m.copyWith(mirrorOf: m.id == primary ? null : primary);
    }
    _store.setMonitors(
        idx, [for (final m in profile.monitors) updated[m.id] ?? m]);
    _scheduleSave();
    notifyListeners();
    await _reconcileMirrors();
    final failed = await _applyActiveProfileLive();
    if (failed != null) {
      return OpResult.err('Saved, but the compositor refused part of it: $failed');
    }
    return OpResult.ok('Every screen now shows $primary.');
  }

  /// Enable only [keepId] and disable every other output — "laptop only" /
  /// "external only". Clears mirroring on the kept output. Refuses if
  /// [keepId] isn't a known output (would otherwise black everything out).
  Future<OpResult> useOnlyOutput(String keepId) async {
    final idx = _activeProfileIndex;
    if (idx == null) return const OpResult.err('No active profile.');
    final profile = _profiles[idx];
    if (!profile.monitors.any((m) => m.id == keepId)) {
      return OpResult.err('$keepId not in the active profile.');
    }
    _pushHistory('use only $keepId');
    _store.setMonitors(idx, [
        for (final m in profile.monitors)
          m.id == keepId
              ? m.copyWith(enabled: true, mirrorOf: null, x: 0, y: 0)
              : m.copyWith(enabled: false, mirrorOf: null),
      ]);
    _scheduleSave();
    notifyListeners();
    await _reconcileMirrors();
    final failed = await _applyActiveProfileLive();
    if (failed != null) {
      return OpResult.err('Saved, but the compositor refused part of it: $failed');
    }
    return OpResult.ok('Using only $keepId.');
  }

  // ── Settings application ───────────────────────────────────────────────

  /// Pushes the controller-backed preferences from [s] into the live
  /// objects. Called once at startup *before* [init] so the first config
  /// save already reflects them — it deliberately does NOT trigger a
  /// reload (init handles the initial apply). The settings UI uses the
  /// individual `set*` methods below for live changes instead.
  void applyStartupSettings(AppSettings s) {
    _settings = s;
    liveApply = s.liveApply;
    autoReapplyOnDrift = s.autoReapplyOnDrift;
    _mirrorScaling = s.mirrorScaling.arg;
    _lidSwitchOn = s.lidTurnsOffPanel;
    _workspaceDistribution = s.workspaceManagement.distribution;
    _followsWorkspaceMap = s.workspaceManagement.followsMap;
    _learnsWorkspaceMap = s.workspaceManagement.learns;
    mirrorRunner.scaling = _mirrorScaling;
    config.writeOptions = _effectiveWriteOptions();
  }

  /// The settings object the mode is mirrored into. Held from
  /// [applyStartupSettings] so [_persistWorkspaceMode] has somewhere to write.
  AppSettings? _settings;

  /// Writes the mode actually in force back to `settings.json`.
  ///
  /// The UI used to do this, at each of the places that could change the mode,
  /// and one of them got it wrong: dragging a workspace in the grid switches
  /// to "my own" inside the controller, and the file could still say
  /// `interleaved`. Nothing looks broken until the next launch, when the
  /// setting wins and quietly puts nine hand-placed numbers back on a pattern.
  ///
  /// Found on a real desk: the config carried the user's arrangement, the
  /// settings file carried a rule, and both had been written in the same
  /// second. So the mode is derived in one place and persisted from that same
  /// place — a caller can no longer forget, because there is nothing left for
  /// a caller to remember.
  Future<void> _persistWorkspaceMode() async {
    final s = _settings;
    if (s == null) return;
    final mode = workspaceMode;
    if (s.workspaceManagement == mode) return;
    s.workspaceManagement = mode;
    try {
      await s.save();
    } catch (e) {
      debugPrint('could not persist the workspace mode: $e');
    }
  }

  void setSnapDistance(double v) {
    _snapThreshold = v;
    notifyListeners();
  }

  void setScaleSnapping(bool v) {
    scaleSnapping = v;
    notifyListeners();
  }

  /// Toggle live apply at runtime. Switching ON immediately pushes the
  /// current (possibly staged) layout to the compositor so the screen and
  /// the GUI agree; switching OFF just starts staging future edits.
  Future<void> setLiveApply(bool v) async {
    if (liveApply == v) return;
    liveApply = v;
    if (v) {
      _hasUnappliedEdits = false;
      await reloadAndApply();
    }
    notifyListeners();
  }

  void setSafetyNetSeconds(int seconds) {
    safetyNet.window = Duration(seconds: seconds);
  }

  /// True while at least one safety-net revert has failed and the user is
  /// still sitting in the state it was supposed to undo.
  bool get hasFailedSafetyNetRevert => safetyNet.hasFailedRevert;

  /// Re-runs every safety-net revert that previously threw. Returns an
  /// error result naming what is still broken, so a failed retry cannot be
  /// mistaken for a successful one.
  Future<OpResult> retrySafetyNetReverts() async {
    if (!safetyNet.hasFailedRevert) {
      return const OpResult.ok('Nothing to undo.');
    }
    final stillFailing = await safetyNet.retryFailedReverts();
    notifyListeners();
    if (stillFailing.isEmpty) {
      return const OpResult.ok('Put your display back.');
    }
    return OpResult.err(
        'Could not undo: ${stillFailing.join(', ')}. Try re-applying the '
        'profile, or run `kanshictl reload`.');
  }

  void setCustomModeRevertSeconds(int seconds) {
    _revertScheduler.defaultDelay = Duration(seconds: seconds);
  }

  void setIdentifyBannerSeconds(int seconds) {
    identifyBannerDuration = Duration(seconds: seconds);
  }

  void setMaxBackups(int count) {
    config.maxBackups = count;
  }

  /// Change the wl-mirror scaling mode at runtime. Updates both the live
  /// MirrorRunner and the boot-fallback exec line in the kanshi config,
  /// then reloads and restarts the running mirrors so the new mode takes
  /// effect immediately.
  Future<void> setMirrorScaling(String scaling) async {
    if (_mirrorScaling == scaling) return;
    _mirrorScaling = scaling;
    mirrorRunner.scaling = scaling;
    config.writeOptions = _effectiveWriteOptions();
    await _flushSaveAndReload();
    // Restart live mirrors so they pick up the new --scaling: stop all and
    // let reconcile respawn them with the updated runner setting.
    await mirrorRunner.stopAll();
    await _reconcileMirrors();
    notifyListeners();
  }

  // ── Workspace management opt-in ────────────────────────────────────────

  /// Change the workspace-management mode at runtime. Recomputes the
  /// effective write options, rewrites the kanshi config (adding or dropping
  /// the `exec swaymsg "…"` line) and reloads kanshi. When turning management
  /// ON, force-applies the chain so the change lands immediately rather than
  /// only on the next profile activation.
  ///
  /// Turning it OFF removes the exec line and stops re-applying, but does
  /// NOT move workspaces back — there is no pre-management snapshot to
  /// restore to, so the current placement simply stays put until the user
  /// rearranges it themselves. No-op on backends that don't support it.
  ///
  /// Leaving a map-backed mode for a rule drops each setup's map, so the file
  /// stops carrying `# kanshi_gui:ws` lines that contradict the chain printed
  /// right below them. Moving BETWEEN the two map-backed modes keeps it: what
  /// was learned is the obvious starting point for editing by hand, and what
  /// was edited by hand is a perfectly good thing to go on following.
  ///
  /// Entering [WorkspaceManagementMode.custom] writes the picture the user
  /// was just looking at into the active setup's map. Without that, "my own"
  /// would start by silently resetting a `grouped` desk to the interleaved
  /// fallback — the one moment the mode has no opinion of its own is the one
  /// moment it must not invent one.
  Future<void> setWorkspaceMode(WorkspaceManagementMode mode) async {
    final dist = mode.distribution;
    if (_workspaceDistribution == dist &&
        _followsWorkspaceMap == mode.followsMap &&
        _learnsWorkspaceMap == mode.learns) {
      return;
    }
    // Seed "my own" from the picture on screen — but only when this setup has
    // nothing recorded yet. With a map already on file, seeding would
    // overwrite the user's own arrangement with whatever pattern they had
    // stepped through on the way back to it.
    final seed = mode == WorkspaceManagementMode.custom &&
            (activeProfile?.workspaceMap?.isEmpty ?? true)
        ? currentWorkspaceMap()
        : null;
    _workspaceDistribution = dist;
    _followsWorkspaceMap = mode.followsMap;
    _learnsWorkspaceMap = mode.learns;
    // Nothing is thrown away. Leaving a map-backed mode used to null every
    // setup's map, which was defensible while the only way to get one was to
    // be observed — and indefensible the moment a map could be nine
    // deliberate choices. A pattern takes precedence while it is selected;
    // choosing "my own" again finds the arrangement still there.
    final idx = _activeProfileIndex;
    if (seed != null && seed.isNotEmpty && idx != null) {
      _profiles[idx].workspaceMap = seed;
    }
    config.writeOptions = _effectiveWriteOptions();
    // Learn BEFORE anything is applied. Entering "keep them where I put them"
    // with no recorded map means `want` is the bare rule, and the force-apply
    // below would move every workspace onto it — the mode that promises not to
    // touch them would be the one that scattered them, and the observation
    // afterwards would then record the damage as the user's preference.
    if (mode.learns) await learnWorkspaceMap();
    // Before the config write, not after it. The config write is real I/O,
    // and the two files disagreeing for the length of it is exactly how a
    // crash — or a window closed at the wrong moment — leaves a setting that
    // contradicts the arrangement on disk.
    await _persistWorkspaceMode();
    await _flushSaveAndReload();
    if (dist != null && supportsWorkspaceManagement) {
      await _verifyAndFixWorkspacePlacement(force: true);
    }
    notifyListeners();
  }

  /// The mode the controller is running in, for the settings UI to show as
  /// selected. Derived rather than stored so it cannot drift from the three
  /// fields that actually decide behaviour.
  WorkspaceManagementMode get workspaceMode {
    if (_workspaceDistribution == null) return WorkspaceManagementMode.off;
    if (_learnsWorkspaceMap) return WorkspaceManagementMode.learned;
    if (_followsWorkspaceMap) return WorkspaceManagementMode.custom;
    return _workspaceDistribution == WorkspaceDistribution.grouped
        ? WorkspaceManagementMode.grouped
        : WorkspaceManagementMode.interleaved;
  }

  /// The screens the numeric workspaces are spread across, left to right.
  ///
  /// The active setup's screens rather than the live ones, because the setup
  /// is what gets written to the config and replayed on the next dock. Falls
  /// back to what is plugged in when no setup is active yet, so the grid can
  /// still show something on a first launch.
  List<WorkspaceRankEntry> workspaceScreens() {
    final source = activeMonitors.isNotEmpty ? activeMonitors : _currentMonitors;
    return resolveWorkspaceRanks([
      for (final m in source)
        if (m.enabled && m.mirrorOf == null) m,
    ]);
  }

  /// Where each workspace 1..9 lands right now, keyed by the output id the
  /// active setup spells it with — the same key space [Profile.workspaceMap]
  /// and the writer use, so a value handed back to [assignWorkspace] round
  /// trips.
  ///
  /// Empty when management is off or there are no screens: both are states
  /// where the app has no answer, and a made-up one would be rendered as if
  /// it were in force.
  Map<int, String> currentWorkspaceMap() {
    final dist = _workspaceDistribution;
    if (dist == null) return const {};
    final ranked = workspaceScreens();
    if (ranked.isEmpty) return const {};
    return resolveWorkspaceMap(
      ranked,
      maxWorkspaces: WorkspacePlacement.maxWorkspaces,
      distribution: dist,
      learned: _followsWorkspaceMap ? activeProfile?.workspaceMap : null,
    );
  }

  /// Puts one workspace on one screen, and switches to
  /// [WorkspaceManagementMode.custom] if a rule was in force.
  ///
  /// Moving a single number out of a pattern means the pattern no longer
  /// describes the desk, so the app stops pretending it does. The other eight
  /// are written down exactly where they already were — the switch is
  /// invisible in the grid, which is the point: the user moved one number and
  /// exactly one number moved.
  ///
  /// Whether [assignWorkspace] would do anything.
  ///
  /// Separate so a caller can decide, without awaiting, whether this move is
  /// going to happen. The settings file has to record "custom" *before* the
  /// config write starts, not after it finishes: the write is I/O, and a
  /// settings.json that still said `interleaved` while the config already
  /// carried a hand-made map would let the rule win on the next launch and
  /// discard the user's edit without a word.
  bool canAssignWorkspace(int ws, String outputId) {
    if (ws < 1 || ws > WorkspacePlacement.maxWorkspaces) return false;
    if (_activeProfileIndex == null) return false;
    if (!workspaceScreens().any((e) => e.id == outputId)) return false;
    final current = currentWorkspaceMap();
    return current.isNotEmpty && current[ws] != outputId;
  }

  /// Returns false when the move was refused (no active setup, management
  /// off, unknown screen) or was already true.
  Future<bool> assignWorkspace(int ws, String outputId) async {
    if (!canAssignWorkspace(ws, outputId)) return false;
    final idx = _activeProfileIndex!;
    final current = currentWorkspaceMap();

    _profiles[idx].workspaceMap = Map<int, String>.of(current)..[ws] = outputId;
    _followsWorkspaceMap = true;
    _learnsWorkspaceMap = false;
    // The fallback rule moves with the mode. Left behind, a desk that was on
    // `grouped` would keep grouped as the base for anything the map does not
    // name, while settings.json — and the next launch — says interleaved.
    _workspaceDistribution = WorkspaceManagementMode.custom.distribution;
    config.writeOptions = _effectiveWriteOptions();
    // Before the config write, so a crash between the two cannot leave a file
    // holding the user's arrangement while the setting says a rule.
    await _persistWorkspaceMode();
    await _flushSaveAndReload();
    if (supportsWorkspaceManagement) {
      await _verifyAndFixWorkspacePlacement(force: true);
    }
    notifyListeners();
    return true;
  }

  // ── Workspace rank ─────────────────────────────────────────────────────

  /// Set this monitor's left-to-right rank (0-indexed) for the
  /// interleaved Sway workspace distribution. Pass `null` to clear the
  /// override and fall back to the X-position derived rank. The change
  /// is persisted in the kanshi config (as a `# kanshi_gui:rank` comment)
  /// and a `kanshictl reload` is fired so the new workspace assignment
  /// takes effect immediately.
  Future<OpResult> setWorkspaceRank(String monitorId, int? rank) async {
    if (_activeProfileIndex == null) {
      return const OpResult.err('No active profile.');
    }
    final profile = _profiles[_activeProfileIndex!];
    final mons = [...profile.monitors];
    final idx = mons.indexWhere((m) => m.id == monitorId);
    if (idx == -1) {
      return OpResult.err('Output $monitorId not found in active profile.');
    }
    final enabledCount = mons.where((m) => m.enabled).length;
    if (rank != null && (rank < 0 || rank >= enabledCount)) {
      return OpResult.err(
          'Workspace position must be between 1 and $enabledCount.');
    }
    _pushHistory(
      rank == null
          ? 'clear workspace rank for $monitorId'
          : 'set $monitorId to workspace position ${rank + 1}',
    );
    // If another monitor already holds this rank, swap with it so all
    // ranks stay unique. Without the swap the writer's collision-resolver
    // would silently demote the other monitor to a derived rank, which is
    // surprising — explicit swap mirrors what the user likely meant.
    if (rank != null) {
      final clash = mons.indexWhere(
        (m) => m.id != monitorId && m.workspaceRank == rank,
      );
      if (clash != -1) {
        mons[clash] = mons[clash].copyWith(
          workspaceRank: mons[idx].workspaceRank,
        );
      }
    }
    mons[idx] = mons[idx].copyWith(workspaceRank: rank);
    _store.setMonitors(_activeProfileIndex!, mons);
    // Flush before reload to avoid a stale-config race in kanshi.
    await _flushSaveAndReload();
    notifyListeners();
    return OpResult.ok(
      rank == null
          ? '$monitorId workspace position cleared.'
          : '$monitorId now at workspace position ${rank + 1}.',
    );
  }

  // ── Mirror state ───────────────────────────────────────────────────────

  /// Toggle the mirror relationship of [destId]: pass [srcId] to make
  /// `destId` mirror `srcId`, or null to release the mirror. Validates
  /// against circular and chained mirrors (rejected as
  /// `OpResult.err`). The runner is asked to spawn / kill wl-mirror
  /// immediately; the kanshi config write is scheduled and a
  /// `kanshictl reload` is fired so kanshi knows about the change.
  Future<OpResult> setMirror(String destId, String? srcId) => _ops.run(() =>
      srcId != null && mirrorMode == MirrorMode.window
          ? _openMirrorWindow(destId, srcId)
          : _setMirrorImpl(destId, srcId));

  MirrorMode get mirrorMode => _settings?.mirrorMode ?? MirrorMode.managed;

  /// [MirrorMode.window]: opens wl-mirror showing [srcId] on [destId], and
  /// that is all.
  ///
  /// Nothing is written to the setup, no workspace is moved or made, and the
  /// process is started in a session of its own so it outlives this window
  /// and is never restarted by it. Closing the mirror window ends the mirror.
  Future<OpResult> _openMirrorWindow(String destId, String srcId) async {
    if (!supportsMirror) {
      return const OpResult.err('Mirroring needs the Sway backend.');
    }
    if (srcId == destId) {
      return const OpResult.err('A monitor cannot mirror itself.');
    }
    final dst = _resolveOutputName(destId);
    final src = _resolveOutputName(srcId);
    final fullscreen = _settings?.mirrorFullscreen ?? true;
    try {
      // A plain window opens wherever focus is, so send focus there first.
      if (!fullscreen) {
        await _processRunner.run('swaymsg', ['focus', 'output', dst]);
      }
      // Arguments go in as "$@", never pasted into the script: output names
      // come from the compositor and are not ours to trust with a shell.
      final r = await _processRunner.run('sh', [
        '-c',
        'setsid wl-mirror "\$@" >/dev/null 2>&1 &',
        'sh',
        '--scaling',
        _mirrorScaling,
        '--title',
        MirrorRunner.windowTitle,
        if (fullscreen) ...['--fullscreen-output', dst],
        src,
      ]);
      if (r.exitCode != 0) {
        return OpResult.err('Could not start wl-mirror: ${r.stderr}'.trim());
      }
    } catch (e) {
      return OpResult.err('Could not start wl-mirror: $e');
    }
    return OpResult.ok('Showing $srcId on $destId. Close the window to stop.');
  }

  /// Gives a mirror whose retry budget ran out another go.
  ///
  /// The budget stops a mirror whose source is unplugged from being
  /// relaunched every second; it also stops one that failed for a passing
  /// reason from ever coming back on its own. This is the user's way to say
  /// the reason has passed.
  Future<OpResult> retryMirror(String destId) => _ops.run(() async {
        mirrorRunner.clearFailure(destId);
        await _reconcileMirrors();
        if (mirrorRunner.activeDestinations.contains(destId)) {
          return OpResult.ok('Mirror on $destId restarted.');
        }
        return OpResult.err('Could not restart the mirror on $destId.');
      });

  Future<OpResult> _setMirrorImpl(String destId, String? srcId) async {
    if (!supportsMirror) {
      return const OpResult.err(
          'Mirror is only supported on the Sway backend.');
    }
    if (_activeProfileIndex == null) {
      return const OpResult.err('No active profile.');
    }
    final mons = [..._profiles[_activeProfileIndex!].monitors];
    final destIdx = mons.indexWhere((m) => m.id == destId);
    if (destIdx == -1) {
      return OpResult.err('Output $destId not found in active profile.');
    }
    if (!mons[destIdx].enabled) {
      return const OpResult.err(
          'Cannot mirror a disabled output — enable it first.');
    }

    if (srcId != null) {
      if (srcId == destId) {
        return const OpResult.err('A monitor cannot mirror itself.');
      }
      // The destination must not be feeding another screen either: A → B
      // with C already showing B would be a chain, which wl-mirror does not
      // follow (C would keep capturing B's now-mirrored output).
      final fedByDest = mons.where((m) => m.mirrorOf == destId).toList();
      if (fedByDest.isNotEmpty) {
        return OpResult.err(
            '$destId is shown on ${fedByDest.map((m) => m.id).join(', ')} '
            '— stop that mirror first.');
      }
      final srcIdx = mons.indexWhere((m) => m.id == srcId);
      if (srcIdx == -1) {
        return OpResult.err('Mirror source $srcId not found in profile.');
      }
      if (!mons[srcIdx].enabled) {
        return OpResult.err('Mirror source $srcId is disabled.');
      }
      // Reject chains and cycles: the source must not itself be a
      // mirror destination (would create a chain, which Sway/wl-mirror
      // do not handle), and there must not already be a mirror going
      // the other way (A→B + B→A is a cycle).
      if (mons[srcIdx].mirrorOf != null) {
        return OpResult.err(
            'Cannot chain mirrors — $srcId already mirrors '
            '${mons[srcIdx].mirrorOf}.');
      }
      if (mons.any((m) => m.id == srcId && m.mirrorOf == destId) ||
          mons[destIdx].mirrorOf == srcId) {
        // Latter half of the OR is the no-op identity — just rebind below.
      }
      // Check for a reverse-direction mirror from src→dest (would cycle).
      final reverse = mons.firstWhere(
        (m) => m.id == srcId,
        orElse: () => mons[destIdx],
      );
      if (reverse.mirrorOf == destId) {
        return const OpResult.err(
            'Refusing to set up a circular mirror.');
      }
    }

    _pushHistory(srcId == null
        ? 'stop $destId mirroring'
        : 'mirror $destId onto $srcId');
    mons[destIdx] = mons[destIdx].copyWith(mirrorOf: srcId);
    if (srcId == null) {
      // While mirrored, the screen was applied a pointer-proof gap away from
      // the others, and a config reload may have read that position back
      // into the model. A released screen belongs next to the others again.
      mons[destIdx] = MirrorGeometry.rejoined(
        mons[destIdx],
        mons.where((m) => m.enabled && m.mirrorOf == null),
      );
    }
    _store.setMonitors(_activeProfileIndex!, mons);

    // Flush the save *before* reconciling and reloading. The previous
    // 600 ms-debounced save plus immediate `kanshictl reload` had a
    // race window where kanshi could read a stale config (still
    // listing the prior mirror) and re-spawn the mirror we're about
    // to tear down. Now reconcile sees the fresh desired state and
    // kanshi reads it too.
    await _flushSaveAndReload();

    // Evacuate the soon-to-be-mirrored output BEFORE wl-mirror grabs
    // it. Without this, any window living on a workspace that was on
    // the destination output (including kanshi_gui itself) gets
    // visually buried under wl-mirror's fullscreen, with no way to
    // reach it. The save+reload above re-runs the kanshi exec only
    // when the matched profile actually changes — kanshictl reload
    // is a no-op for "same profile, different config", so we cannot
    // rely on it. Driving evacuation directly fixes both that case
    // and named / >9 workspaces that the writer's 1..9 chain misses.
    if (srcId != null) {
      final connectedIds = _currentMonitors.map((m) => m.id).toSet();
      final targets = mons
          .where((m) =>
              m.enabled && m.mirrorOf == null && m.id != destId)
          .map((m) => _resolveOutputName(m.id))
          .where(connectedIds.contains)
          .toList(growable: false);
      await _mirrors.evacuate(_resolveOutputName(destId), targets);
    }
    // Re-run the standard ws→output distribution: covers the un-mirror
    // case (destination is back in the ranking and needs workspaces
    // back) and rounds out the just-evacuated case. force-apply because
    // setMirror just changed the active profile's monitor set — kanshi
    // reloaded the new config but didn't re-fire its `exec swaymsg "..."`
    // chain (kanshi treats "same profile re-applied" as a no-op for
    // exec), so without forcing, sway's binding table keeps the OLD
    // ranks. Force makes the new declarations and force-moves land.
    await _verifyAndFixWorkspacePlacement(force: true);

    // Drive the live process state. _reconcileMirrors handles both
    // the "spawn new" and "kill old" cases by diffing against the
    // current desired set, plus a sweep of orphaned externals.
    // setMirror already evacuated above; tell reconcile to skip its
    // own evacuation pass so we don't redundantly IPC.
    await _reconcileMirrors(evacuateNewMirrors: false);

    notifyListeners();
    if (srcId == null) {
      return OpResult.ok('$destId is its own screen again.');
    }
    return OpResult.ok('$destId now shows $srcId.');
  }

  /// Diff the active profile's intended mirror set against MirrorRunner's
  /// running set, then start/stop wl-mirror processes to converge. Called
  /// from `setMirror`, `setActiveProfile`, hotplug, and `init`. Multiple
  /// concurrent calls are serialised through [_reconcileChain] — without
  /// the chain a hotplug-driven reconcile racing a profile-switch reconcile
  /// could read each other's half-installed `_entries[dst]` and kill a
  /// process the other had just spawned.
  Future<void> _reconcileMirrors({bool evacuateNewMirrors = true}) =>
      _mirrors.reconcile(
        supportsMirror: supportsMirror,
        profileMonitors: _activeProfileIndex == null
            ? const []
            : _profiles[_activeProfileIndex!].monitors,
        liveOutputs: _currentMonitors,
        resolveConnector: _resolveOutputName,
        evacuate: evacuateNewMirrors,
      );

  // ── Compositor-driven actions ──────────────────────────────────────────
  Future<OpResult> toggleEnabled(String id, bool enabled) =>
      _ops.run(() => _toggleEnabledImpl(id, enabled));

  Future<OpResult> _toggleEnabledImpl(String id, bool enabled) async {
    if (_activeProfileIndex == null) return const OpResult.err('No profile.');
    final mons = _profiles[_activeProfileIndex!].monitors;
    final idx = mons.indexWhere((m) => m.id == id);
    if (idx == -1) return const OpResult.err('Output not found.');

    // Hard-block: refuse if this would leave the user with zero outputs.
    if (!enabled && _wouldLockOutUser(idx)) {
      return const OpResult.err(
          'Cannot disable the last enabled output.');
    }

    final target = _resolveOutputName(id);
    // Only switching off needs the output in the live list. A compositor may
    // drop a switched-off output from its list altogether, and refusing to
    // switch it back on for that reason would leave the screen dark for good.
    if (!enabled && _currentModeForOutput(target) == null) {
      return OpResult.err('Output $target not found.');
    }

    try {
      if (!enabled) {
        final r = await monitors.disable(target);
        if (r.exitCode != 0) {
          return OpResult.err(
              'Could not toggle output $target: ${r.stderr}');
        }
      } else {
        final r1 = await monitors.enable(target);
        if (r1.exitCode != 0) {
          return OpResult.err(
              'Could not enable output $target: ${r1.stderr}');
        }
        final r2 = await monitors.apply(mons[idx]);
        if (r2.exitCode != 0) {
          return OpResult.err(
              'Enabled, but failed to set mode: ${r2.stderr}');
        }
      }
    } catch (e) {
      return OpResult.err('Error while toggling: $e');
    }

    final live = await _confirmOutputState(target, enabled);
    if (live) {
      _pushHistory(enabled ? 'enable $id' : 'disable $id');
      mons[idx] = mons[idx].copyWith(enabled: enabled);
      _scheduleSave();
      notifyListeners();
      // Guard a *disable* with a SafetyNet — re-enable on timeout.
      if (!enabled) {
        // Capture the OWNING profile by name, not the list, and not the
        // active index: both go stale during a 15-second countdown.
        final ownerProfile = _profiles[_activeProfileIndex!].name;
        await safetyNet.guard(
          key: 'toggle:$target',
          label: 'Disabled $target',
          doIt: () async {},
          revert: () async {
            final r1 = await monitors.enable(target);
            if (r1.exitCode != 0) {
              throw StateError('could not re-enable $target: ${r1.stderr}');
            }
            final restored = _updateMonitorIn(
                ownerProfile, id, (m) => m.copyWith(enabled: true));
            if (!restored) {
              throw StateError(
                  'turned $target back on, but the profile "$ownerProfile" '
                  'no longer holds it — the saved layout still says disabled');
            }
            final tile = _monitorIn(ownerProfile, id);
            if (tile != null) {
              final r2 = await monitors.apply(tile.copyWith(id: target));
              if (r2.exitCode != 0) {
                throw StateError(
                    'turned $target back on but could not restore its '
                    'layout: ${r2.stderr}');
              }
            }
          },
        );
      }
      return OpResult.ok(enabled
          ? 'Output enabled.'
          : 'Output disabled.');
    } else if (_live.lastError != null) {
      return OpResult.err(
          'Sent "${enabled ? 'enable' : 'disable'}" to $target, but could '
          'not read the outputs back to check it (${monitors.name}): '
          '${_live.lastError}');
    } else {
      return OpResult.err(
          '${monitors.name} accepted "${enabled ? 'enable' : 'disable'}" '
          'for $target, but still reports it '
          '${enabled ? 'off' : 'on'} - status unchanged.');
    }
  }

  /// Re-reads the outputs until [target] is in the [enabled] state, backing
  /// off between tries. An output that is gone from the list counts as off:
  /// some compositors stop listing an output once it is switched off, and
  /// looking only for "listed and off" reported that as a failure.
  Future<bool> _confirmOutputState(String target, bool enabled) async {
    final norm = _normalizeOutputId(target);
    var wait = toggleConfirmBackoff;
    for (var attempt = 0; attempt < _toggleConfirmTries; attempt++) {
      if (attempt > 0 && wait > Duration.zero) {
        await Future<void>.delayed(wait);
        wait *= 2;
      }
      if (!await refreshConnectedMonitors()) continue;
      final match =
          _currentMonitors.where((m) => _normalizeOutputId(m.id) == norm);
      final confirmed = enabled
          ? match.any((m) => m.enabled)
          : match.every((m) => !m.enabled);
      if (confirmed) return true;
    }
    return false;
  }

  /// Pushes the current state of [target] (position/scale/transform/mode)
  /// into the running compositor as a single apply call. Used after a
  /// drag/scale/rotate commit so the layout becomes "live" without
  /// requiring an explicit "Save & restart" click. No SafetyNet guard —
  /// the user sees the result immediately and can adjust by hand if it
  /// looks wrong.
  Future<OpResult> pushLiveApply(MonitorTileData target) =>
      _ops.run(() => _pushLiveApplyImpl(target));

  Future<OpResult> _pushLiveApplyImpl(MonitorTileData target) async {
    if (!monitors.isLive) return const OpResult.ok();
    // Staged mode: hold the change in memory (+ config) until Apply.
    if (!liveApply) return const OpResult.ok();
    if (!target.enabled) return const OpResult.ok();
    try {
      final resolved = _resolveOutputName(target.id);
      final r = await monitors.apply(target.copyWith(id: resolved));
      if (r.exitCode != 0) {
        return OpResult.err('Live apply failed: ${r.stderr}');
      }
      _scheduleLiveApplyRefresh();
      return const OpResult.ok();
    } catch (e) {
      return OpResult.err('Live apply error: $e');
    }
  }

  /// Schedules a `refreshConnectedMonitors()` shortly after a live-apply so
  /// the cached `_currentMonitors` — and the drift banner that depends on
  /// it — track Sway's actual post-apply state. Without this, an apply
  /// that succeeds but gets auto-arranged by the compositor leaves a stale
  /// snapshot in memory and the drift banner never surfaces.
  void _scheduleLiveApplyRefresh() {
    _liveApplyRefreshTimer?.cancel();
    _liveApplyRefreshTimer = Timer(postLiveApplyDelay, () {
      if (_isDisposed) return;
      // Best-effort; refreshConnectedMonitors swallows its own errors.
      // ignore: discarded_futures
      refreshConnectedMonitors();
    });
  }

  /// True if the active profile would have zero enabled outputs after
  /// disabling the monitor at [idx].
  /// True when disabling the output at [idx] would leave the user with no
  /// screen they can actually see.
  ///
  /// This used to count every *enabled* monitor in the profile, including
  /// ones that are not plugged in. A three-output "Home Office" profile used
  /// on the train — where only the laptop panel is live — therefore counted
  /// the two absent externals as "still enabled", let the block pass, and
  /// allowed the one physically present screen to be switched off. The guard
  /// has to reason about what the user can see, so it counts only outputs
  /// that are both enabled and connected.
  bool _wouldLockOutUser(int idx) {
    if (_activeProfileIndex == null) return false;
    final mons = _profiles[_activeProfileIndex!].monitors;
    // Offline editor (no live backend, nothing enumerated): there is no
    // screen to lock the user out of, and connectivity is unknowable. Fall
    // back to the profile-only count so editing a profile for hardware that
    // is not present still behaves.
    final liveKnown = _currentMonitors.isNotEmpty;
    var visibleLeft = 0;
    for (var i = 0; i < mons.length; i++) {
      if (i == idx) continue;
      if (!mons[i].enabled) continue;
      if (liveKnown && !monitorIsConnected(mons[i])) continue;
      visibleLeft++;
    }
    return visibleLeft == 0;
  }

  Future<OpResult> applyMode(String id, MonitorMode mode) =>
      _ops.run(() => _applyModeImpl(id, mode));

  Future<OpResult> _applyModeImpl(String id, MonitorMode mode) async {
    if (_activeProfileIndex == null) return const OpResult.err('No profile.');
    final mons = _profiles[_activeProfileIndex!].monitors;
    final idx = mons.indexWhere((m) => m.id == id);
    if (idx == -1) return const OpResult.err('Output not found.');
    final target = _resolveOutputName(id);
    final priorMode = MonitorMode(
      width: mons[idx].width,
      height: mons[idx].height,
      refresh: mons[idx].refresh,
    );
    final priorTile = mons[idx];

    if (mons[idx].enabled) {
      try {
        final r = await monitors.setMode(target, mode);
        if (r.exitCode != 0) {
          return OpResult.err('Failed to set mode: ${r.stderr}');
        }
      } catch (e) {
        return OpResult.err('Error setting mode: $e');
      }
      await refreshConnectedMonitors();
    }

    final rotation = mons[idx].rotation;
    final rotW = rotation % 180 == 0 ? mode.width : mode.height;
    final rotH = rotation % 180 == 0 ? mode.height : mode.width;
    _pushHistory(
        "set $id to ${mode.width.toInt()}x${mode.height.toInt()}@${_formatHz(mode.refresh)}");
    mons[idx] = mons[idx].copyWith(
      width: rotW,
      height: rotH,
      refresh: mode.refresh,
      resolution: '${rotW.toInt()}x${rotH.toInt()}',
      orientation: rotation % 180 == 0
          ? (mode.width >= mode.height ? 'landscape' : 'portrait')
          : (mode.width >= mode.height ? 'portrait' : 'landscape'),
    );
    _scheduleSave();
    notifyListeners();

    if (priorTile.enabled) {
      // The profile this mode belongs to, captured now. Resolving against
      // `_activeProfileIndex` when the timer fires would restore the old
      // mode into whatever profile the user had switched to by then.
      final ownerProfile = _profiles[_activeProfileIndex!].name;
      await safetyNet.guard(
        key: 'mode:$target',
        label: 'Mode change on $target',
        doIt: () async {},
        revert: () async {
          // Restore the prior mode at the compositor and in the profile.
          final r = await monitors.setMode(target, priorMode);
          if (r.exitCode != 0) {
            throw StateError(
                'could not put $target back to its previous mode: ${r.stderr}');
          }
          final restored =
              _updateMonitorIn(ownerProfile, priorTile.id, (_) => priorTile);
          if (!restored) {
            throw StateError(
                'restored the mode on $target, but the profile '
                '"$ownerProfile" no longer holds it — the saved layout still '
                'has the new mode');
          }
          await refreshConnectedMonitors();
        },
      );
    }
    return const OpResult.ok();
  }

  Future<OpResult> applyCustomMode(
    String id,
    double w,
    double h,
    double hz, {
    void Function(String, String)? onScheduledRevert,
  }) async {
    final target = _resolveOutputName(id);
    final current = _currentModeForOutput(target);
    if (current != null) {
      _lastModeBeforeCustom[target] = current;
    }
    try {
      final r = await monitors.applyCustomMode(target, w, h, hz);
      if (r.exitCode != 0) {
        return OpResult.err('Custom mode failed: ${r.stderr}');
      }
    } catch (e) {
      return OpResult.err('Custom mode failed: $e');
    }
    await refreshConnectedMonitors();

    if (_activeProfileIndex != null) {
      final mons = _profiles[_activeProfileIndex!].monitors;
      final idx = mons.indexWhere(
          (m) => _normalizeOutputId(m.id) == _normalizeOutputId(target));
      if (idx != -1) {
        _pushHistory(
            "custom mode for $id: ${w.toInt()}x${h.toInt()}@${_formatHz(hz)}");
        final rot = mons[idx].rotation;
        final rotW = rot % 180 == 0 ? w : h;
        final rotH = rot % 180 == 0 ? h : w;
        mons[idx] = mons[idx].copyWith(
          width: rotW,
          height: rotH,
          refresh: hz,
          resolution: '${rotW.toInt()}x${rotH.toInt()}',
          orientation: rot % 180 == 0
              ? (w >= h ? 'landscape' : 'portrait')
              : (w >= h ? 'portrait' : 'landscape'),
        );
        _scheduleSave();
        notifyListeners();
      }
    }
    final label = '${w.toInt()}x${h.toInt()}@${_formatHz(hz)}Hz';
    _revertScheduler.schedule(target, () => revertCustomMode(id));
    onScheduledRevert?.call(target, label);
    return OpResult.ok('Applied custom mode: $label on $target');
  }

  Future<OpResult> revertCustomMode(String id) async {
    final target = _resolveOutputName(id);
    final last = _lastModeBeforeCustom[target];
    if (last == null) {
      return const OpResult.err('No saved custom mode to revert.');
    }
    final r = await applyMode(id, last);
    _lastModeBeforeCustom.remove(target);
    _revertScheduler.cancel(target);
    if (!r.success) return r;
    return const OpResult.ok('Custom mode reverted.');
  }

  void keepCustomMode(String id) {
    _revertScheduler.cancel(_resolveOutputName(id));
  }

  Future<OpResult> enableAllOutputs() async {
    if (_isApplyingBatch) return const OpResult.err('Busy.');
    _isApplyingBatch = true;
    notifyListeners();
    try {
      final outputs = await monitors.getOutputs();
      var ok = 0;
      final failures = <String>[];
      for (final o in outputs) {
        try {
          final r = await monitors.enable(o.id);
          if (r.exitCode != 0) {
            final err = '${r.stderr}'.trim();
            failures.add(
                '${o.manufacturer} (${err.isEmpty ? 'Unknown error' : err})');
          } else {
            ok++;
          }
        } catch (e) {
          failures.add('${o.manufacturer} ($e)');
        }
      }
      await refreshConnectedMonitors();
      await ensureCurrentSetupMatches();
      if (outputs.isEmpty) return const OpResult.ok('No outputs found.');
      if (failures.isEmpty) {
        return OpResult.ok('All ${outputs.length} outputs were enabled successfully.');
      }
      return OpResult.ok(
          'Enabled: $ok/${outputs.length}. Errors: ${failures.join(', ')}');
    } catch (e) {
      return OpResult.err('Failed to enable outputs: $e');
    } finally {
      _isApplyingBatch = false;
      notifyListeners();
    }
  }

  /// Per-output positional differences (in logical sway-coord pixels) between
  /// the active profile and the applied layout, as of the last hotplug.
  /// Owned by [DriftMonitor]; see there for why it is cached rather than
  /// computed on read.
  List<String> get layoutDriftIssues => _drift.issues;

  /// The live outputs that are not where the active setup says they should
  /// be, so the canvas can draw them where they actually are instead of
  /// describing the difference in a sentence.
  List<MonitorTileData> get driftedLiveOutputs {
    if (!hasLayoutDrift) return const [];
    final profile = activeProfile;
    if (profile == null) return const [];
    final wanted = {
      for (final m in profile.monitors)
        if (m.enabled && m.mirrorOf == null) m.id: m,
    };
    return [
      for (final live in _currentMonitors)
        if (wanted[live.id] case final want?)
          if ((want.x - live.x).abs() > DriftMonitor.tolerance ||
              (want.y - live.y).abs() > DriftMonitor.tolerance)
            live,
    ];
  }

  void _recomputeDriftIssues() => _drift.recompute(
        isLive: monitors.isLive,
        activeProfile: activeProfile,
        liveOutputs: _currentMonitors,
      );

  /// True when the drift banner should currently be visible: there's an
  /// actual drift AND the user has not already dismissed it for this
  /// hotplug cycle. Cleared on the next hotplug so a new drift surfaces.
  bool get hasLayoutDrift => _drift.shouldSurface;

  /// Hides the drift banner for the current hotplug cycle without applying
  /// any change. The next hotplug event clears the dismissal so a new drift
  /// surfaces again.
  void dismissDriftBanner() {
    if (!_drift.shouldSurface) return;
    _drift.dismiss();
    notifyListeners();
  }

  /// Asks kanshi-daemon to reload its config and re-apply the matched
  /// profile. This is the canonical fix when a hotplug ended up with stale
  /// output positions — equivalent to running `kanshictl reload` by hand.
  /// Refreshes the live output cache so the drift banner immediately
  /// reflects the result.
  Future<OpResult> reapplyActiveProfile() async {
    if (!monitors.isLive) {
      return const OpResult.err(
          'Re-apply only available with a live compositor.');
    }
    // Go through the backend's reload chain (kanshictl → systemd user unit →
    // pkill + setsid restart) instead of shelling out to a bare
    // `kanshictl reload`. On a machine where kanshi is started straight from
    // the sway config — `exec_always … /usr/bin/kanshi -c …`, which is the
    // documented way to run it — there is no kanshictl socket to talk to and
    // the bare call simply fails, so the one-click "put my layout back"
    // button did nothing at all. Verified non-functional on the maintainer's
    // own machine.
    try {
      final r = await monitors.restartCompositorProfileApply();
      if (r.exitCode != 0) {
        final err = r.stderr.toString().trim();
        return OpResult.err(
            'Could not ask kanshi to re-apply${err.isEmpty ? '' : ': $err'}.');
      }
    } catch (e) {
      return OpResult.err('Could not ask kanshi to re-apply: $e');
    }
    await refreshConnectedMonitors();
    _drift.resetDismissal();
    notifyListeners();
    return const OpResult.ok('Layout re-applied.');
  }

  /// Settings toggle: enable/disable automatic `kanshictl reload` when a
  /// hotplug leaves the live layout drifted away from the active profile.
  void setAutoReapplyOnDrift(bool v) {
    if (autoReapplyOnDrift == v) return;
    autoReapplyOnDrift = v;
    notifyListeners();
  }

  /// Debounced auto-reapply: wait ~1.5s after a hotplug for kanshi-daemon
  /// to settle, then fire `kanshictl reload` if drift persists. Bails out
  /// silently if the user dismissed the banner or drift resolved itself.
  void _scheduleDriftAutoReapply() {
    _driftAutoReapplyTimer?.cancel();
    if (!autoReapplyOnDrift) return;
    if (!monitors.isLive) return;
    _driftAutoReapplyTimer = Timer(
      const Duration(milliseconds: 1500),
      () async {
        if (_isDisposed) return;
        if (!autoReapplyOnDrift) return;
        if (layoutDriftIssues.isEmpty) return;
        final r = await reapplyActiveProfile();
        debugPrint('drift auto-reapply: ${r.message ?? "ok"}');
      },
    );
  }

  /// Human-readable problems with the active profile that would make for a
  /// bad apply: no enabled output, or outputs that overlap. Used as a
  /// pre-apply dry-run and surfacable in the UI.
  List<String> validateActiveLayout() {
    final issues = <String>[];
    final idx = _activeProfileIndex;
    if (idx == null) return issues;
    final mons = _profiles[idx].monitors;
    if (mons.where((m) => m.enabled).isEmpty) {
      issues.add('No output is enabled.');
    }
    for (final (a, b) in LayoutMath.findOverlaps(mons)) {
      issues.add('$a and $b overlap.');
    }
    return issues;
  }

  /// If the active profile's outputs overlap, repack them in memory so the
  /// GUI and the about-to-be-written config agree (the writer also guards
  /// this, but fixing the model keeps the canvas truthful). Returns true if
  /// it changed anything.
  bool _resolveActiveOverlapsIfAny() {
    final idx = _activeProfileIndex;
    if (idx == null) return false;
    final mons = _profiles[idx].monitors;
    if (!LayoutMath.hasAnyOverlap(mons)) return false;
    _store.setMonitors(idx, LayoutMath.resolveOverlaps(mons));
    notifyListeners();
    return true;
  }

  Future<OpResult> reloadAndApply() => _ops.run(_reloadAndApplyImpl);

  Future<OpResult> _reloadAndApplyImpl() async {
    // Lockout guard: never apply a layout that would leave the user with no
    // visible output. The "last enabled output" rule already protects the
    // toggle path; this catches a profile that arrived disabled-only via
    // load / preset / undo.
    final issues = validateActiveLayout();
    final lockout = issues.firstWhere(
      (i) => i.contains('No output'),
      orElse: () => '',
    );
    if (lockout.isNotEmpty) {
      return OpResult.err('Refusing to apply: $lockout');
    }
    try {
      // Dry-run / auto-fix: never apply an overlapping layout.
      final autoArranged = _resolveActiveOverlapsIfAny();
      // Snapshot the *currently-applied* config (what's on disk right now)
      // BEFORE we overwrite it — that is the last layout the user could see.
      // The auto-revert must restore THAT, not the just-edited (possibly
      // unviewable) one. Null means there was no prior config (fresh
      // install): reverting then means removing what we wrote.
      String? prevRaw;
      try {
        prevRaw = await File(config.configPath).readAsString();
      } catch (_) {
        prevRaw = null;
      }

      await config.saveProfiles(_profiles);
      final r = await monitors.restartCompositorProfileApply();
      if (r.exitCode != 0) {
        return OpResult.err('kanshi restart failed: ${r.stderr}');
      }
      await refreshConnectedMonitors();
      await _loadConfig();
      // Same reason as in [reloadOnly]: re-reading the file must never leave
      // a setup on the canvas that does not describe the screens in front of
      // the user.
      await ensureCurrentSetupMatches(persist: false);
      _hasUnappliedEdits = false;

      // Arm the auto-revert safety net (opt-in, live backends only). If the
      // user can't see the new layout to click "Keep", the window elapses
      // and we restore the previously-applied config automatically. Off by
      // default — routine applies shouldn't pop a countdown.
      if (monitors.isLive && autoRevertOnApply) {
        await safetyNet.guard<void>(
          key: 'layout-apply',
          label: 'Display layout',
          doIt: () async {},
          revert: () async {
            try {
              final f = File(config.configPath);
              if (prevRaw != null) {
                await f.writeAsString(prevRaw);
              } else if (await f.exists()) {
                await f.delete();
              }
              await monitors.restartCompositorProfileApply();
              await _loadConfig();
              await refreshConnectedMonitors();
              await ensureCurrentSetupMatches(persist: false);
            } catch (e) {
              debugPrint('layout auto-revert failed: $e');
            }
            notifyListeners();
          },
        );
      }
      if (autoArranged) {
        return const OpResult.ok('Overlapping layout was auto-arranged and applied.');
      }
      return OpResult.ok(monitors.isLive && autoRevertOnApply
          ? 'Applied. Reverting automatically unless you keep it.'
          : 'Applied.');
    } catch (e) {
      return OpResult.err('Reload failed: $e');
    }
  }

  Future<OpResult> reloadOnly() async {
    try {
      await refreshConnectedMonitors();
      await _loadConfig();
      // Re-reading the file drops the in-memory capture of an unrecognised
      // desk, and [_loadConfig] then falls back to whatever setup happens to
      // be first in the config. So a refresh at a desk nothing describes put
      // someone else's arrangement on the canvas — three tiles for screens
      // that are not plugged in, and a dashed ghost for the one that is,
      // drawn wherever it really was. Capture what is actually there instead,
      // exactly as launching does.
      await ensureCurrentSetupMatches(persist: false);
      return const OpResult.ok('Outputs and profiles refreshed.');
    } catch (e) {
      return OpResult.err('Reload failed: $e');
    }
  }

  Future<OpResult> saveProfilesOnly() async {
    try {
      await config.saveProfiles(_profiles);
      return const OpResult.ok('Profiles saved.');
    } catch (e) {
      return OpResult.err('Save failed: $e');
    }
  }

  Future<OpResult> restartCompositorService() async {
    try {
      final r = await monitors.restartCompositorProfileApply();
      if (r.exitCode != 0) {
        return OpResult.err('Error: ${r.stderr}');
      }
      return const OpResult.ok('kanshi has been (re)started.');
    } catch (e) {
      return OpResult.err('Exception: $e');
    }
  }

  Future<OpResult> restoreBackupAndApply() async {
    try {
      final backup = await config.newestBackup();
      if (backup == null) {
        return const OpResult.err('No backup found.');
      }
      await backup.copy(config.configPath);
      // Adopt the restored file. Previously this called reloadAndApply(),
      // whose first act is `config.saveProfiles(_profiles)` — so the restored
      // backup was immediately overwritten by the in-memory profiles the user
      // was trying to get away from, and "Restore backup" restored nothing.
      config.invalidateInspectionCache();
      await _loadConfig();
      await refreshConnectedMonitors();
      await _saves.inspect();
      await ensureCurrentSetupMatches(persist: false);
      // Ask kanshi to apply the file we just put back, without rendering
      // anything over it.
      final r = await monitors.restartCompositorProfileApply();
      if (r.exitCode != 0) {
        final err = r.stderr.toString().trim();
        return OpResult.err(
            'Backup restored, but kanshi could not apply it'
            '${err.isEmpty ? '' : ': $err'}.');
      }
      await refreshConnectedMonitors();
      notifyListeners();
      return const OpResult.ok('Backup restored.');
    } catch (e) {
      return OpResult.err('Backup restore failed: $e');
    }
  }

  // ── Helpers exposed for UI ─────────────────────────────────────────────
  MonitorMode? currentModeForOutput(String id) =>
      _currentModeForOutput(_resolveOutputName(id));

  bool monitorIsConnected(MonitorTileData m) =>
      _currentMonitors.any((c) => _matchesOutput(c.id, m.id));

  /// Delegates to [ProfileStore]; see there for why deferred work must
  /// re-resolve rather than capture a list.
  MonitorTileData? _monitorIn(String profileName, String outputId) =>
      _store.monitorIn(profileName, outputId);

  bool _updateMonitorIn(
    String profileName,
    String outputId,
    MonitorTileData Function(MonitorTileData) update,
  ) {
    if (!_store.updateMonitorIn(profileName, outputId, update)) return false;
    _scheduleSave();
    notifyListeners();
    return true;
  }

  // ── Internals ──────────────────────────────────────────────────────────
  void _scheduleSave() {
    // Any scheduled save means the layout was edited; it isn't reflected in
    // the compositor until the next explicit Apply.
    _hasUnappliedEdits = true;
    _saves.schedule(_profiles);
  }

  // Thin aliases onto the domain module. Kept so the ~40 existing call sites
  // read the same as before while the logic itself lives somewhere testable.
  String _normalizeOutputId(String value) => OutputMatcher.normalize(value);

  bool _matchesOutput(String a, String b) => OutputMatcher.same(a, b);

  String _resolveOutputName(String idOrManufacturer) =>
      OutputMatcher.resolveConnector(idOrManufacturer, _currentMonitors);

  /// Score every profile against the currently connected outputs and
  /// return the best non-active fit, but only when it strictly beats
  /// the active profile's own score and clears [confidenceFloor].
  /// Confidence is `matchedScore / max(profileEnabled, currentEnabled)`,
  /// where each match contributes 1.0 for an exact id hit and 0.7 for
  /// a manufacturer-only fallback. Returns `null` when no profile
  /// clears the floor, or when the active profile is already an
  /// equal-or-better fit (the previously-shipped behaviour incorrectly
  /// suggested a 2/3-output profile while the user was on a 3/3-output
  /// active profile, because the active profile's confidence was never
  /// computed at all).
  ProfileSuggestion? findBestProfileSuggestion({
    double confidenceFloor = 0.5,
  }) {
    final currentEnabled =
        _currentMonitors.where((m) => m.enabled).toList();
    if (currentEnabled.isEmpty || _profiles.isEmpty) return null;
    final activeConfidence = _activeProfileIndex == null
        ? 0.0
        : _scoreProfileAgainstCurrent(
            _profiles[_activeProfileIndex!], currentEnabled).confidence;
    ProfileSuggestion? best;
    for (var i = 0; i < _profiles.length; i++) {
      if (i == _activeProfileIndex) continue;
      final scored = _scoreProfileAgainstCurrent(_profiles[i], currentEnabled);
      if (scored.totalOutputs == 0) continue;
      if (best == null || scored.confidence > best.confidence) {
        best = ProfileSuggestion(
          profileIndex: i,
          profileName: _profiles[i].name,
          confidence: scored.confidence,
          matchedOutputs: scored.matched,
          totalOutputs: scored.totalOutputs,
        );
      }
    }
    if (best == null) return null;
    if (best.confidence < confidenceFloor) return null;
    // The active profile already fits at least as well — switching
    // would either be a no-op or a regression. Don't pester the user.
    if (best.confidence <= activeConfidence) return null;
    return best;
  }

  /// Internal helper shared by [findBestProfileSuggestion] and the
  /// active-profile self-score path. Returns the matched-output count,
  /// the normalisation denominator and the resulting confidence.
  _ProfileScore _scoreProfileAgainstCurrent(
    Profile profile,
    List<MonitorTileData> currentEnabled,
  ) {
    final profileEnabled =
        profile.monitors.where((m) => m.enabled).toList();
    if (profileEnabled.isEmpty) {
      return const _ProfileScore(matched: 0, totalOutputs: 0, confidence: 0);
    }
    var score = 0.0;
    var matched = 0;
    final claimed = <int>{};
    for (final pm in profileEnabled) {
      var bestK = -1;
      var bestS = 0.0;
      for (var k = 0; k < currentEnabled.length; k++) {
        if (claimed.contains(k)) continue;
        final cm = currentEnabled[k];
        // Through [OutputMatcher] like every other identity question. This
        // scored a connector-name hit as a perfect match and never looked at
        // the recorded EDID, so the room that [profileMatchInfo] had just
        // refused could still be offered here as the setup to switch to.
        final double s;
        switch (OutputMatcher.strength(cm, pm)) {
          case MatchStrength.descriptor:
          case MatchStrength.connector:
            s = 1.0;
          case MatchStrength.label:
            s = 0.7;
          case null:
            continue;
        }
        if (s > bestS) {
          bestS = s;
          bestK = k;
        }
      }
      if (bestK != -1) {
        claimed.add(bestK);
        score += bestS;
        matched++;
      }
    }
    final denom = profileEnabled.length > currentEnabled.length
        ? profileEnabled.length
        : currentEnabled.length;
    return _ProfileScore(
      matched: matched,
      totalOutputs: denom,
      confidence: score / denom,
    );
  }

  void _maybeFireProfileSuggestion() {
    final cb = onProfileSuggestion;
    if (cb == null) return;
    final since = _lastManualProfileSwitchAt;
    if (since != null &&
        DateTime.now().difference(since) < _suggestionCooldown) {
      return;
    }
    final suggestion = findBestProfileSuggestion();
    if (suggestion == null) return;
    cb(suggestion);
  }

  /// Per-profile match status against the currently connected output
  /// set. The sidebar surfaces this as a coloured dot so the user can
  /// tell at a glance which profiles would auto-fire on dock vs which
  /// are missing outputs.
  ///
  /// Uses two-pass claim tracking (id-exact, then manufacturer
  /// fallback) — the same discipline as [_rehydrateProfilesAgainst]
  /// and [findBestProfileSuggestion]. Without claim tracking, two
  /// physically identical monitors with the same EDID-derived
  /// manufacturer string would both pile onto the same profile slot
  /// and a 1-Samsung profile would falsely look "full" against a
  /// 2-Samsung desk.
  ///
  /// Status semantics:
  ///   - [ProfileMatchStatus.full] — every profile slot is claimed by
  ///     a distinct connected output AND the counts are equal. This
  ///     is the condition the auto-switcher uses to decide whether to
  ///     fire.
  ///   - [ProfileMatchStatus.partial] — at least one profile slot is
  ///     claimed but it isn't a 1-to-1 match (counts differ or some
  ///     slots have no claimant).
  ///   - [ProfileMatchStatus.none] — zero profile slots find a match,
  ///     or the profile / connected set is empty.
  ProfileMatchInfo profileMatchInfo(int index) {
    if (index < 0 || index >= _profiles.length) {
      return const ProfileMatchInfo(
        status: ProfileMatchStatus.none,
        matched: 0,
        profileEnabled: 0,
        currentEnabled: 0,
        missing: [],
      );
    }
    final pEnabled =
        _profiles[index].monitors.where((m) => m.enabled).toList();
    final cEnabled = _currentMonitors.where((m) => m.enabled).toList();
    if (pEnabled.isEmpty || cEnabled.isEmpty) {
      return ProfileMatchInfo(
        status: ProfileMatchStatus.none,
        matched: 0,
        profileEnabled: pEnabled.length,
        currentEnabled: cEnabled.length,
        missing: [for (final m in pEnabled) m.id],
      );
    }
    // Through [OutputMatcher], which is the app's one answer to "are these
    // the same screen". This used to be a second, weaker matcher living here:
    // pass 1 compared connector names, pass 2 compared the manufacturer
    // string, and the recorded EDID descriptor was never consulted at all.
    //
    // That is the check that decides which desk you are at, and it is how a
    // saved office came to be declared active in a different room: two panels
    // of the same model, a different dock that handed out the same `DP-4` and
    // `DP-5`, and pass 1 called it a full match. The app then applied that
    // room's layout here and re-hydration overwrote the saved EDID serials
    // with these panels'. Fixing the strength order in one matcher while the
    // other one still guessed by port name would have fixed nothing.
    final pairs = OutputMatcher.pair(pEnabled, cEnabled);
    final matchedSlots = pairs.keys.toSet();
    final missing = <String>[
      for (var i = 0; i < pEnabled.length; i++)
        if (!matchedSlots.contains(i)) pEnabled[i].id,
    ];
    final ProfileMatchStatus status;
    if (matchedSlots.length == pEnabled.length &&
        pEnabled.length == cEnabled.length) {
      status = ProfileMatchStatus.full;
    } else if (matchedSlots.isEmpty) {
      status = ProfileMatchStatus.none;
    } else {
      status = ProfileMatchStatus.partial;
    }
    return ProfileMatchInfo(
      status: status,
      matched: matchedSlots.length,
      profileEnabled: pEnabled.length,
      currentEnabled: cEnabled.length,
      missing: missing,
    );
  }

  /// Find a profile whose enabled outputs match the currently
  /// connected set 1-to-1 — i.e. a [ProfileMatchStatus.full] match.
  /// Returns the first such profile in declaration order, or null
  /// when no profile is a complete fit.
  int? _findProfileMatchingCurrent() {
    if (_currentMonitors.where((m) => m.enabled).isEmpty) return null;
    for (var i = 0; i < _profiles.length; i++) {
      if (profileMatchInfo(i).status == ProfileMatchStatus.full) return i;
    }
    return null;
  }

  MonitorMode? _currentModeForOutput(String id) {
    final norm = _normalizeOutputId(id);
    final m =
        _currentMonitors.where((o) => _normalizeOutputId(o.id) == norm).toList();
    if (m.isEmpty) return null;
    return MonitorMode(
      width: m.first.width,
      height: m.first.height,
      refresh: m.first.refresh,
    );
  }

  String _formatHz(double hz) {
    final isInt = (hz - hz.round()).abs() < 0.01;
    return isInt ? hz.round().toString() : hz.toStringAsFixed(3);
  }

  bool wouldExceedBandwidth(List<MonitorTileData> mons) =>
      LayoutMath.totalPixelRate(mons) > 700000000;
}

/// Result of scoring one profile against the live output set. Internal
/// to the controller — promoted to a [ProfileSuggestion] only when the
/// confidence beats the active profile's own score.
class _ProfileScore {
  final int matched;
  final int totalOutputs;
  final double confidence;
  const _ProfileScore({
    required this.matched,
    required this.totalOutputs,
    required this.confidence,
  });
}

/// One profile-match candidate surfaced to the UI when the connected
/// output set fits a non-active profile better than the current one.
/// The controller never auto-switches; the UI typically renders this
/// as a SnackBar with a "Switch" action.
class ProfileSuggestion {
  final int profileIndex;
  final String profileName;
  /// 0..1 confidence — `matchedScore / max(profileEnabled, currentEnabled)`,
  /// where each match contributes 1.0 (exact id) or 0.7 (manufacturer
  /// fallback).
  final double confidence;
  /// How many of the profile's enabled outputs found a match in the
  /// current connected set.
  final int matchedOutputs;
  /// `max(profileEnabled, currentEnabled)` — denominator of [confidence].
  /// Used by the UI to render `"3 of 4 outputs"` style strings.
  final int totalOutputs;
  const ProfileSuggestion({
    required this.profileIndex,
    required this.profileName,
    required this.confidence,
    required this.matchedOutputs,
    required this.totalOutputs,
  });
}

/// At-a-glance compatibility of a saved profile with the currently
/// connected output set, surfaced as a coloured dot in the sidebar.
enum ProfileMatchStatus {
  /// Every profile slot has a distinct connected output AND the
  /// counts are equal — auto-switch would fire on this profile.
  full,
  /// At least one profile slot is matched but the fit isn't 1-to-1
  /// (counts differ or some slots have no claimant).
  partial,
  /// Zero profile slots find a match (or the profile / connected set
  /// is empty).
  none,
}

/// Result of [KanshiController.profileMatchInfo]. The sidebar uses
/// [status] for the dot colour and the rest of the fields to compose
/// a tooltip like "2 of 3 outputs connected — DP-2 missing".
class ProfileMatchInfo {
  final ProfileMatchStatus status;
  /// How many profile slots claimed a connected output.
  final int matched;
  /// Number of enabled monitors in the profile.
  final int profileEnabled;
  /// Number of enabled monitors currently connected.
  final int currentEnabled;
  /// Output ids from the profile that have no claimant in the
  /// current connected set (i.e. what's "missing" from the user's
  /// physical desk to make this profile a full match).
  final List<String> missing;
  const ProfileMatchInfo({
    required this.status,
    required this.matched,
    required this.profileEnabled,
    required this.currentEnabled,
    required this.missing,
  });
}

