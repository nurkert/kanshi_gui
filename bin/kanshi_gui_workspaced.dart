// The workspace helper.
//
// kanshi already re-applies the `exec swaymsg "…"` chain on every profile
// activation, and the GUI repairs the placement when you open it. Between
// those two there is a gap, and it is the gap people actually live in:
//
//   * `kanshi(5)` says exec commands "are executed asynchronously and their
//     order may not be preserved", so on a cold boot that chain races sway's
//     output discovery. An output sway does not know by name yet has its
//     `output 'X'` target dropped without an error, and the workspaces land
//     wherever they were created.
//   * sway's `cmd_workspace` APPENDS to a workspace's output list and never
//     clears it, and `workspace_get_initial_output` takes the first entry
//     that resolves. So a workspace bound to the laptop panel before you
//     docked stays on the laptop panel for the rest of the session, however
//     often the correct binding is declared afterwards.
//
// Neither is fixable from a config file. Both are trivial for something that
// is *there* — watching, with the answer already computed. This binary is
// that: it re-applies at login and on every hotplug, and re-declares after a
// `swaymsg reload` wipes the workspace configs.
//
// It deliberately does NOT react to individual workspaces opening. It did, and
// that fed itself: relocating a workspace means focusing it, focusing away
// leaves it empty, sway garbage-collects an empty workspace, and the next
// command recreates it — 975 workspace events in three seconds on a real desk.
// A helper must not answer events its own commands produce.
//
// It is a separate executable rather than a mode of the GUI because a Flutter
// binary drags a GTK window and a rendering engine behind it. Compiled from
// the same domain code the app uses, so the two cannot disagree about where
// workspace 9 belongs.
//
// Opt-in, per user, and off until someone turns it on: see WorkspaceDaemon.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kanshi_gui/domain/generated_profiles.dart';
import 'package:kanshi_gui/domain/kanshi/kanshi_document.dart';
import 'package:kanshi_gui/domain/lid_policy.dart';
import 'package:kanshi_gui/domain/new_screen.dart';
import 'package:kanshi_gui/domain/output_identity.dart';
import 'package:kanshi_gui/domain/output_matcher.dart';
import 'package:kanshi_gui/domain/output_transform.dart';
import 'package:kanshi_gui/domain/workspace_declared.dart';
import 'package:kanshi_gui/domain/workspace_plan.dart';
import 'package:kanshi_gui/models/monitor_tile_data.dart';
import 'package:kanshi_gui/models/profiles.dart';
import 'package:kanshi_gui/services/app_settings.dart';
import 'package:kanshi_gui/services/kanshi_config_parser.dart';
import 'package:kanshi_gui/services/lid_switch.dart';
import 'package:kanshi_gui/services/workspace_apply_lock.dart';
import 'package:kanshi_gui/services/workspace_daemon_core.dart';

/// How long the output set must stay unchanged before the placement is
/// re-applied. Docking is a salvo, not an event: outputs appear one at a time
/// as the dock enumerates them and EDID settles late, and kanshi needs its
/// own moment to switch profiles afterwards. Acting on the first event would
/// compute an answer for half a desk.
const _settle = Duration(milliseconds: 1500);

/// Sway is not necessarily up when the user session is. Rather than failing
/// and leaving `systemctl --user status` showing a dead unit, wait — this is
/// a service whose whole job is to be there before the user needs it.
const _swayPoll = Duration(seconds: 3);

/// How long a single `swaymsg` may take before it is killed. Matches the
/// app's own [ProcessRunner.defaultTimeout] for the same commands.
const _swaymsgDeadline = Duration(seconds: 5);

Future<void> main(List<String> args) async {
  if (args.contains('--help') || args.contains('-h')) {
    stdout.writeln(_usage);
    return;
  }
  final once = args.contains('--once');
  final dryRun = args.contains('--dry-run');
  // Decisions are logged unless asked not to. They are rare — one line per
  // dock, per reload, per correction — and a helper that moved nothing for
  // a week with an empty journal is a helper nobody can debug. `-v` is kept
  // so old unit files and habits still work; a dry run always speaks.
  final verbose = dryRun ||
      args.contains('--verbose') ||
      args.contains('-v') ||
      !(args.contains('--quiet') || args.contains('-q'));

  if (args.contains('--from-kanshi')) {
    await _fromKanshi(verbose: verbose, dryRun: dryRun);
    return;
  }
  if (args.contains('--new-display')) {
    await _newDisplay(verbose: verbose, dryRun: dryRun);
    return;
  }
  final lidAt = args.indexOf('--lid');
  if (lidAt >= 0) {
    final word = lidAt + 1 < args.length ? args[lidAt + 1] : null;
    final reported = LidState.fromArgument(word);
    if (word != null && !word.startsWith('-') && reported == null) {
      stderr.writeln('kanshi-gui-workspaced: --lid takes open or closed, '
          'not "$word".');
      exitCode = 2;
      return;
    }
    await _lid(reported: reported, verbose: verbose, dryRun: dryRun);
    return;
  }
  if (once) {
    // Waits for the apply lock: a pass somebody asked for by name should
    // happen, not step aside for a run that started a moment earlier.
    final daemon = _Daemon(verbose: verbose, dryRun: dryRun, waitForLock: true);
    final sock = await _findSocket();
    if (sock == null) {
      stderr.writeln('kanshi-gui-workspaced: no sway socket found.');
      exitCode = 1;
      return;
    }
    await daemon.attach(sock);
    await daemon.core.apply(args.contains('--move')
        ? ApplyReason.outputsChanged
        : ApplyReason.startup);
    return;
  }
  final daemon = _Daemon(verbose: verbose, dryRun: dryRun);
  // One helper per session. Systemd starts one, but the binary is on PATH
  // and nothing stopped a second from running beside it, each answering the
  // same events with its own idea of the right moment.
  final singleton = WorkspaceApplyLock(WorkspaceApplyLock.singletonLock);
  if (!singleton.tryHold()) {
    stderr.writeln(
        'kanshi-gui-workspaced: another one is already running; stepping aside.');
    return;
  }
  await daemon.run();
}

const _usage = '''
kanshi-gui-workspaced — keeps sway workspaces on the screens kanshi_gui
remembers: at login, whenever you plug a screen in, and after a sway reload.

  --once      apply the current setup's placement and exit: say where each
              workspace belongs, moving nothing that is open
  --once --move
              the same, and move the open workspaces that stand elsewhere
  --from-kanshi
              what kanshi runs after applying a profile: place the
              workspaces once and exit. Moves open ones only when the
              screens changed since the last run, so a reload after a
              save in the app only declares. Applies the lid rule
              (see --lid) first. Logs to the journal
              (`journalctl --user -t kanshi-gui-workspaced`)
  --lid [open|closed]
              the laptop lid. With a state, what sway's lid binding runs
              when the lid moves; without one, what kanshi runs after
              applying a profile, reading the lid from ACPI. Switches the
              built-in screen off while the lid is closed and another
              screen is on, and back on when it opens. Does nothing
              unless that is switched on in kanshi_gui (Advanced → Lid)
  --new-display
              what kanshi runs when one screen more than a remembered setup
              is plugged in: asks once, through a desktop notification,
              whether the new screen shows the same picture or extends the
              desktop, and writes the answer into the kanshi config as a
              setup of its own. Does nothing without an answer, while
              kanshi_gui is open, or when that is switched off in its
              settings (asksAboutNewScreen)
  --dry-run   work out the placement and print it, changing nothing
  -q          say nothing (decisions are logged by default; see
              `journalctl --user -u kanshi-gui-workspaces`)
  -h          this text

It also puts ONE workspace right when you switch to it and it is on the wrong
screen — a single `move workspace to output`, on the workspace already in
front of you. That is the only time it moves anything you are looking at, and
it is needed because sway keeps the first `workspace N output X` it was given
in a session and ignores every later one.

If you move a workspace to another screen yourself, it stops placing that one
for the rest of the session. Yours wins.

Reads ~/.config/kanshi-gui/settings.json and the kanshi config. Does nothing
at all unless workspace placement is switched on in kanshi_gui.
''';

class _Daemon {
  final bool verbose;

  /// Works everything out and sends nothing. The one honest way to answer
  /// "what would this do to my desk" without doing it.
  final bool dryRun;

  _Daemon({
    required this.verbose,
    this.dryRun = false,
    void Function(String message)? sink,
    bool waitForLock = false,
  }) : _sink = sink {
    core = WorkspaceDaemonCore(
      sway: _SwaymsgConnection(this),
      env: _FileEnvironment(this),
      log: _log,
      dryRun: dryRun,
      withApplyLock: waitForLock
          ? _waitForApplyLock
          : (action) =>
              WorkspaceApplyLock(WorkspaceApplyLock.applyLock).guard(action),
      // Only the long-running helper reads `move` events.
      applyInFlight: waitForLock ? null : _applyLockIsHeld,
      host: _RuntimeHost(this),
    );
  }

  /// Where [_log] goes instead of stdout, when set.
  final void Function(String message)? _sink;

  /// The apply lock for a run started by kanshi: waited for, not skipped.
  ///
  /// The long-running helper skips when the lock is held, because whoever
  /// holds it is on the way to the same answer. A run started by kanshi may
  /// be carrying a newer one — kanshi starts it after the reload that follows
  /// every save, often while the app is still placing workspaces for that
  /// same save — so it waits its turn. Bounded, so a stuck holder cannot pile
  /// processes up behind it.
  static Future<bool> _waitForApplyLock(Future<void> Function() action) =>
      WorkspaceApplyLock(WorkspaceApplyLock.applyLock).guardWaiting(action);

  /// Everything that decides anything lives here, and is driven by a fake
  /// sway in test/workspace_daemon_loop_test.dart. This file is the wiring.
  late final WorkspaceDaemonCore core;

  final _eventStream = StreamController<Map<String, dynamic>>.broadcast();

  String? _sock;
  Timer? _settleTimer;

  void _log(String message) {
    final sink = _sink;
    if (sink != null) {
      sink(message);
      return;
    }
    if (verbose) stdout.writeln('kanshi-gui-workspaced: $message');
  }

  /// Whether the app (or this helper's own send) holds the apply lock. A
  /// probe: taken and released at once, never kept.
  static bool _applyLockIsHeld() {
    final probe = WorkspaceApplyLock(WorkspaceApplyLock.applyLock);
    if (!probe.tryHold()) return true;
    probe.release();
    return false;
  }

  Future<void> attach(String sock) async => _sock = sock;

  Future<void> run() async {
    // A clean exit matters more here than in a short-lived process: the
    // subscribe subprocess is a CHILD, and Dart does not take children down
    // with it. Under systemd the cgroup kill covers that, but a helper anyone
    // can also run by hand must not leave a swaymsg behind every time it is
    // stopped with ^C.
    for (final signal in [ProcessSignal.sigterm, ProcessSignal.sigint]) {
      signal.watch().listen((_) {
        _stopping = true;
        _closeSession();
        exit(0);
      });
    }

    unawaited(_watchTheFiles());
    _watchMyself();

    // One process, many sway sessions: a user who logs out and back in keeps
    // the same systemd user manager, so the loop outlives any single socket.
    while (!_stopping) {
      final started = DateTime.now();
      if (_ownBinaryChanged()) {
        // dpkg replaced the file under a running process, or removed it. A
        // process keeps its own executable image alive through both, so
        // without this the machine goes on running the version that was
        // uninstalled half an hour ago — still moving workspaces after
        // `apt remove`, and still carrying the bug an upgrade just fixed.
        // Exiting hands the decision back to systemd: `Restart=always`
        // brings up the new binary, and after a removal there is nothing to
        // bring up and the unit stays down.
        _log('the binary under me changed; exiting so systemd can restart');
        _closeSession();
        exit(0);
      }
      final sock = await _findSocket();
      if (sock != null) {
        _sock = sock;
        _log('attached to $sock');
        await _session();
        _log('sway went away');
        _settleTimer?.cancel();
      }
      // The floor is the whole point, and it is outside the `sock == null`
      // branch on purpose. A sway that died without cleaning up leaves its
      // socket file on disk: _findSocket keeps returning that path, every
      // connection to it fails instantly, _session returns in microseconds,
      // and the loop spins a core flat for as long as the stale file exists.
      // Sleeping the remainder of the poll interval costs nothing when a
      // session really did run for hours.
      final elapsed = DateTime.now().difference(started);
      if (elapsed < _swayPoll) {
        await Future<void>.delayed(_swayPoll - elapsed);
      }
    }
  }

  /// True once a termination signal has been seen, so the loop stops instead
  /// of racing the exit.
  bool _stopping = false;

  /// Identity of this executable when the daemon started, for
  /// [_ownBinaryChanged]. Null when it cannot be read, which disables the
  /// check rather than making it fire constantly.
  final FileStat? _ownBinary = _statSelf();

  static FileStat? _statSelf() {
    try {
      final f = File(Platform.resolvedExecutable);
      return f.existsSync() ? f.statSync() : null;
    } catch (_) {
      return null;
    }
  }

  bool _ownBinaryChanged() {
    final was = _ownBinary;
    if (was == null) return false;
    final now = _statSelf();
    if (now == null) return true; // removed
    return now.modified != was.modified || now.size != was.size;
  }

  /// The subscribe subprocess of the session in progress.
  Process? _subscriber;

  void _closeSession() {
    _selfCheck?.cancel();
    _selfCheck = null;
    _settleTimer?.cancel();
    _settleTimer = null;
    _configTimer?.cancel();
    _configTimer = null;
    _verifyTimer?.cancel();
    _verifyTimer = null;
    core.replanPending(false);
    _subscriber?.kill(ProcessSignal.sigterm);
    _subscriber = null;
  }

  /// Notices an upgrade or a removal, on a timer of its own.
  ///
  /// This check used to live at the top of the main loop, which sounds right
  /// and never ran: the loop body blocks inside [_session] for the entire
  /// length of a sway session, so the top of the loop is reached roughly once
  /// per login. Installing 2.1.1 over 2.1.0 left the previous binary running
  /// with the previous bugs, and the only thing that revealed it was looking
  /// at the pid afterwards.
  ///
  /// A minute is plenty: nothing goes wrong while the old process is still
  /// running, it just is not the version the user installed.
  void _watchMyself() {
    _selfCheck = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!_ownBinaryChanged()) return;
      _log('the binary under me changed; exiting so systemd can restart');
      _closeSession();
      exit(0);
    });
  }

  Timer? _selfCheck;

  /// Debounce for a changed settings or kanshi config file. Deliberately not
  /// the settle timer — see [_watchTheFiles].
  Timer? _configTimer;

  /// The look back at the desk after a repair. See
  /// [WorkspaceDaemonCore.verifyRepair] for why one is needed.
  Timer? _verifyTimer;

  /// Long enough for kanshi to finish switching the new screens on, short
  /// enough that a desk left wrong is put right before anyone starts
  /// working on it.
  static const _verifyAfter = Duration(seconds: 3);

  void _scheduleVerify() {
    _verifyTimer?.cancel();
    _verifyTimer = Timer(_verifyAfter, () {
      unawaited(core.serialised(() async {
        // A repair that was sent again gets looked at again.
        if (await core.verifyRepair()) _scheduleVerify();
      }));
    });
  }

  /// Re-plans when the app changes its mind.
  ///
  /// Everything is re-read on each apply, but an apply only happens on a sway
  /// event — so choosing a different pattern in the GUI took effect for the
  /// running session (the app applies it directly) and then sat unnoticed
  /// here until the next hotplug. A workspace opened in between went to the
  /// old place. Watching the two files closes that gap, and costs one inotify
  /// watch.
  ///
  /// The DIRECTORY, not the file: both are written by writing a temp file and
  /// renaming it over the target, which replaces the inode and would leave a
  /// watch on the old one pointing at nothing.
  Future<void> _watchTheFiles() async {
    final home = Platform.environment['HOME'] ?? '';
    if (home.isEmpty) return;
    // The kanshi config can live somewhere else entirely — settings.json may
    // name a path. Watching only the default meant an edit to a custom config
    // was picked up on the next hotplug and not before.
    final custom = (await AppSettings.load()).kanshiConfigPath;
    final dirs = <String>{
      '$home/.config/kanshi-gui',
      '$home/.config/kanshi',
      if (custom != null && custom.isNotEmpty && custom.contains('/'))
        custom.substring(0, custom.lastIndexOf('/')),
    };
    for (final dir in dirs) {
      try {
        final d = Directory(dir);
        if (!d.existsSync()) continue;
        d.watch(events: FileSystemEvent.all).listen((e) {
          final name = e.path.split('/').last;
          final watched = name == 'settings.json' ||
              name == 'config' ||
              (custom != null && e.path == custom);
          if (!watched) return;
          // Its OWN timer. Sharing the settle timer with the hotplug path
          // meant a settings write landing mid-dock cancelled the replan —
          // and the replan is what clears the flag that holds corrections
          // back, so it stayed held for the rest of the session and no
          // workspace was ever put right again.
          _configTimer?.cancel();
          // A file changed, not a screen. Never move anything that is open.
          _configTimer = Timer(
            const Duration(milliseconds: 400),
            () => unawaited(
                core.serialised(() => core.apply(ApplyReason.configChanged))),
          );
        }, onError: (Object _) {/* watch died; events still drive us */});
      } catch (e) {
        _log('cannot watch $dir: $e');
      }
    }
  }

  /// Follows one sway session until its socket closes.
  Future<void> _session() async {
    await core.serialised(() => core.apply(ApplyReason.startup));
    final Process proc;
    try {
      proc = await Process.start(
        'swaymsg',
        ['-t', 'subscribe', '-m', '["output","workspace"]'],
        environment: {'SWAYSOCK': _sock!},
      );
    } catch (e) {
      // swaymsg missing while a socket exists. Uncaught, this threw out of
      // run() and killed the process — which systemd then restarted, which
      // threw again: a crash loop that fills the journal and never explains
      // itself. There is nothing to do but wait; the caller's poll interval
      // handles the pacing.
      _log('cannot subscribe to sway events: $e');
      return;
    }
    _subscriber = proc;
    try {
      final done = Completer<void>();
      proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_onEvent, onDone: () {
        if (!done.isCompleted) done.complete();
      }, onError: (Object _) {
        if (!done.isCompleted) done.complete();
      });
      // Drained so a chatty swaymsg cannot fill its pipe buffer and wedge.
      proc.stderr.drain<void>().ignore();
      await done.future;
      await proc.exitCode;
    } finally {
      // The stream can end without the process having exited — an error on
      // stdout, a decode failure. Going round the loop then would start a
      // second subscriber and abandon this one, once per iteration, forever.
      proc.kill(ProcessSignal.sigterm);
      if (identical(_subscriber, proc)) _subscriber = null;
    }
  }

  void _onEvent(String line) {
    Map<String, dynamic> event;
    try {
      event = jsonDecode(line) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    _eventStream.add(event);
    // sway read its config again and forgot what it was told about the
    // workspaces: the note of it is void from this moment, not from when the
    // replan below gets round to it.
    if (event['change'] == 'reload') {
      unawaited(core.serialised(core.swayForgot));
    }
    final verdict = classifySwayEvent(event);
    switch (verdict.action) {
      case SwayEventAction.none:
        return;
      case SwayEventAction.correct:
        core.noteFocus(verdict.workspace!);
        // Not coalesced and not delayed. The user is looking at this
        // workspace right now; a second and a half later they have already
        // started working on the wrong screen.
        unawaited(core.serialised(
            () => core.correct(verdict.workspace!, verdict.output!)));
        return;
      case SwayEventAction.userMoved:
        // sway emits `move` for our own corrections too; the core tells the
        // two apart because it knows what it just sent.
        core.noteMove(verdict.workspace!, verdict.output!);
        return;
      case SwayEventAction.replan:
        // Docking is a salvo, not an event. Coalesce it, and let kanshi
        // finish switching profiles before asking what the desk looks like.
        //
        // Corrections are held for the whole of that window. Until the new
        // placement is worked out the cached plan still describes the desk
        // that was just unplugged, and a focus event arriving mid-dock would
        // be answered by dragging the workspace back onto a screen the user
        // has just moved away from.
        core.replanPending(true);
        _settleTimer?.cancel();
        _settleTimer = Timer(_settle, () {
          unawaited(core.serialised(() async {
            try {
              await core.apply(ApplyReason.outputsChanged);
            } finally {
              core.replanPending(false);
            }
            _scheduleVerify();
          }));
        });
        return;
    }
  }

  // ── sway ──────────────────────────────────────────────────────────────

  MonitorTileData _output(Map<String, dynamic> o) {
    String clean(Object? raw) {
      final s = (raw ?? '').toString().trim();
      return s.toLowerCase() == 'unknown' ? '' : s;
    }

    final label = [clean(o['make']), clean(o['model']), clean(o['serial'])]
        .where((s) => s.isNotEmpty)
        .join(' ');
    // Geometry as it runs now. The placement never reads it — that comes
    // from the remembered setup — but a screen nobody set up has no setup to
    // take it from (see `--new-display`).
    final mode = o['current_mode'];
    double of(Object? map, String key) =>
        map is Map && map[key] is num ? (map[key] as num).toDouble() : 0;
    final rotation =
        rotationFromSwayTransform((o['transform'] ?? 'normal').toString());
    final landscape = rotation % 180 == 0;
    final mw = of(mode, 'width');
    final mh = of(mode, 'height');
    final scale = o['scale'] is num ? (o['scale'] as num).toDouble() : 1.0;
    final hz = of(mode, 'refresh') / 1000.0;
    return MonitorTileData(
      id: o['name'].toString().trim(),
      manufacturer: label,
      edidDescriptor: composeKanshiDescriptor(
            make: (o['make'] ?? '').toString(),
            model: (o['model'] ?? '').toString(),
            serial: (o['serial'] ?? '').toString(),
          ) ??
          '',
      x: of(o['rect'], 'x'),
      y: of(o['rect'], 'y'),
      width: landscape ? mw : mh,
      height: landscape ? mh : mw,
      scale: scale > 0 ? scale : 1.0,
      rotation: rotation,
      refresh: hz > 0 ? hz : 60,
      resolution: '',
      orientation: landscape ? 'landscape' : 'portrait',
      enabled: o['active'] == true,
    );
  }

  /// One short-lived `swaymsg`, with a deadline.
  ///
  /// The deadline is not decoration. A compositor that stops answering leaves
  /// the call pending forever; every hotplug and every workspace opened after
  /// that queues another one behind it, and the daemon becomes a pile of
  /// stuck subprocesses that never reports anything wrong. Five seconds is
  /// what the app's own [ProcessRunner] allows these same commands.
  Future<String?> _swaymsg(List<String> args) async {
    final sock = _sock;
    if (sock == null) return null;
    Process? proc;
    try {
      proc = await Process.start('swaymsg', args,
          environment: {'SWAYSOCK': sock});
      final out = proc.stdout.transform(utf8.decoder).join();
      final err = proc.stderr.transform(utf8.decoder).join();
      final code = await proc.exitCode.timeout(_swaymsgDeadline);
      if (code != 0) {
        _log('swaymsg ${args.join(' ')} failed: ${await err}');
        return null;
      }
      return await out;
    } on TimeoutException {
      _log('swaymsg ${args.join(' ')} did not answer in $_swaymsgDeadline');
      proc?.kill(ProcessSignal.sigkill);
      return null;
    } catch (e) {
      _log('swaymsg unavailable: $e');
      return null;
    }
  }
}

/// Finds sway's IPC socket without relying on the environment.
///
/// `SWAYSOCK` is exported into sway's own children, and a systemd user
/// service is not one of them unless the session was careful to import it —
/// which is exactly the kind of setup step that makes a helper feel broken.
/// The socket is named predictably in the runtime directory, so look there.
/// The real compositor, behind the interface the core is tested against.
class _SwaymsgConnection implements SwayConnection {
  _SwaymsgConnection(this._daemon);
  final _Daemon _daemon;

  @override
  Stream<Map<String, dynamic>> events() => _daemon._eventStream.stream;

  @override
  Future<List<MonitorTileData>> outputs() async {
    final raw = await _daemon._swaymsg(['-t', 'get_outputs']);
    if (raw == null) return const [];
    try {
      final list = jsonDecode(raw) as List;
      return [
        for (final o in list.cast<Map<String, dynamic>>())
          if ((o['name'] ?? '').toString().trim().isNotEmpty) _daemon._output(o),
      ];
    } catch (e) {
      _daemon._log('cannot read outputs: $e');
      return const [];
    }
  }

  @override
  Future<Map<int, String>> workspaceOutputs() async {
    final raw = await _daemon._swaymsg(['-t', 'get_workspaces']);
    if (raw == null) return const {};
    try {
      return {
        for (final w in (jsonDecode(raw) as List).cast<Map<String, dynamic>>())
          if (w['num'] is int && w['num'] as int > 0)
            w['num'] as int: (w['output'] ?? '').toString(),
      };
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<int?> focusedWorkspace() async {
    final raw = await _daemon._swaymsg(['-t', 'get_workspaces']);
    if (raw == null) return null;
    try {
      for (final w in (jsonDecode(raw) as List).cast<Map<String, dynamic>>()) {
        if (w['focused'] == true) {
          final n = w['num'];
          return n is int && n > 0 ? n : null;
        }
      }
    } catch (_) {/* malformed reply — do not guess where the user is */}
    return null;
  }

  @override
  Future<List<OpenWorkspace>> workspaces() async {
    final raw = await _daemon._swaymsg(['-t', 'get_workspaces']);
    if (raw == null) return const [];
    try {
      return [
        for (final w in (jsonDecode(raw) as List).cast<Map<String, dynamic>>())
          if (OpenWorkspace.fromJson(w) case final ws?) ws,
      ];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<bool> run(String command) async =>
      await _daemon._swaymsg([command]) != null;
}

/// The note of what sway was told and the way back after a reload, on the
/// real machine. See lib/domain/workspace_declared.dart.
class _RuntimeHost implements PlacementHost {
  _RuntimeHost(this._daemon);
  final _Daemon _daemon;

  /// Beside the sway socket it describes, and gone with the login.
  File get _file => File('$_runtimeDir/kanshi-gui-workspace-displays');

  @override
  Future<DeclaredNote> loadDeclared() async {
    final sock = _daemon._sock;
    if (sock == null) return DeclaredNote();
    try {
      return DeclaredNote.parse(await _file.readAsString(), sock);
    } catch (_) {
      return DeclaredNote();
    }
  }

  @override
  Future<void> storeDeclared(DeclaredNote note) async {
    final sock = _daemon._sock;
    if (sock == null) return;
    try {
      Directory(_runtimeDir).createSync(recursive: true);
      final tmp = File('${_file.path}.$pid');
      await tmp.writeAsString(note.serialise(sock));
      await tmp.rename(_file.path);
    } catch (_) {
      // Without the note the workspaces are placed as before, and a screen
      // that leads wrongly is seen at the next reload.
    }
  }

  @override
  Future<bool> canReapplyDisplays() async =>
      !await _kanshiRuns() || _onPath('kanshictl');

  @override
  Future<void> reapplyDisplays() async {
    if (!await _kanshiRuns()) return;
    await _reloadKanshi(_daemon._log);
  }

  @override
  Future<void> wait(Duration duration) => Future<void>.delayed(duration);
}

String get _runtimeDir =>
    Platform.environment['XDG_RUNTIME_DIR'] ??
    '/tmp/kanshi-gui-${Platform.environment['USER'] ?? 'user'}';

/// Whether a program called [name] is on PATH.
bool _onPath(String name) {
  for (final dir in (Platform.environment['PATH'] ?? '').split(':')) {
    if (dir.isEmpty) continue;
    if (File('$dir/$name').existsSync()) return true;
  }
  return false;
}

Future<bool> _kanshiRuns() async {
  try {
    return (await Process.run('pgrep', ['-x', 'kanshi'])).exitCode == 0;
  } catch (_) {
    return false;
  }
}

/// Has kanshi read its config again and apply the profile that fits. Only
/// through kanshictl: a `SIGHUP` reloads kanshi 1.3 and later and ENDS the
/// ones before it, and a helper must not be what takes kanshi down.
Future<bool> _reloadKanshi(void Function(String message) log) async {
  if (!_onPath('kanshictl')) {
    log('kanshictl is not installed; kanshi reads its config at the next '
        'login');
    return false;
  }
  try {
    final r = await Process.run('kanshictl', ['reload'])
        .timeout(const Duration(seconds: 5));
    if (r.exitCode == 0) return true;
    log('kanshictl reload failed: ${'${r.stderr}'.trim()}');
  } catch (e) {
    log('kanshictl reload did not answer: $e');
  }
  return false;
}

/// Where the kanshi config is: the path the settings name, or kanshi's own.
Future<String> _kanshiConfigPath() async {
  final s = await AppSettings.load();
  return s.kanshiConfigPath?.isNotEmpty == true
      ? s.kanshiConfigPath!
      : '${Platform.environment['HOME']}/.config/kanshi/config';
}

/// The two files on disk, behind the interface the core is tested against.
class _FileEnvironment implements DaemonEnvironment {
  _FileEnvironment(this._daemon);
  final _Daemon _daemon;

  @override
  Future<AppSettings> settings() => AppSettings.load();

  @override
  Future<bool> configDeclaresWorkspaces() async {
    try {
      final raw = await File(await _kanshiConfigPath()).readAsString();
      return raw.split('\n').any((line) {
        final trimmed = line.trim();
        // One binding per line, and the `;`-joined chain before 2.1.1.
        return trimmed.startsWith('exec swaymsg workspace ') ||
            trimmed.startsWith('exec swaymsg "workspace ');
      });
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<Profile>> profiles() async {
    final path = await _kanshiConfigPath();
    try {
      return KanshiConfigParser.parse(await File(path).readAsString());
    } catch (e) {
      _daemon._log('cannot read $path: $e');
      return const [];
    }
  }

  @override
  Future<String?> markedProfile() async {
    try {
      final f = File('${Platform.environment['HOME']}/.current_kanshi_profile');
      if (!await f.exists()) return null;
      final name = (await f.readAsString()).trim();
      return name.isEmpty ? null : name;
    } catch (_) {
      return null;
    }
  }
}

Future<String?> _findSocket() async {
  final env = Platform.environment['SWAYSOCK'] ?? '';
  if (env.isNotEmpty && File(env).existsSync()) return env;

  final dirs = <String>[
    if ((Platform.environment['XDG_RUNTIME_DIR'] ?? '').isNotEmpty)
      Platform.environment['XDG_RUNTIME_DIR']!,
  ];
  if (dirs.isEmpty) {
    // No XDG_RUNTIME_DIR (a bare `su`, a container): fall back to whatever
    // /run/user holds. Sockets there are per-uid and only ours is readable.
    try {
      dirs.addAll(Directory('/run/user')
          .listSync()
          .whereType<Directory>()
          .map((d) => d.path));
    } catch (_) {/* nothing to fall back to */}
  }

  final found = <FileSystemEntity>[];
  for (final d in dirs) {
    try {
      found.addAll(Directory(d).listSync().where((e) {
        final name = e.uri.pathSegments.last;
        return name.startsWith('sway-ipc.') && name.endsWith('.sock');
      }));
    } catch (_) {/* unreadable runtime dir */}
  }
  if (found.isEmpty) return null;
  // Newest wins: a crashed session can leave a stale socket behind, and the
  // one belonging to the sway the user is looking at is the recent one.
  found.sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
  return found.first.path;
}

// ── Started by kanshi ─────────────────────────────────────────────────────

/// One run, started by kanshi from a profile's `exec` line.
///
/// kanshi runs its exec lines only once the compositor has confirmed every
/// output of the profile (`config_handle_succeeded` in kanshi 1.9), which is
/// the moment the long-running helper has to guess at with a settle timer.
/// It also runs them on every `kanshictl reload` — so on every save in the
/// app — and a save must not rearrange a desk. What tells the two apart is
/// whether the screens changed since the last run, remembered per sway
/// session in the runtime directory.
Future<void> _fromKanshi({required bool verbose, required bool dryRun}) async {
  final log = _journalLog(verbose: verbose, echo: dryRun);
  final daemon =
      _Daemon(verbose: verbose, dryRun: dryRun, sink: log, waitForLock: true);
  final sock = await _findSocket();
  if (sock == null) {
    log('started by kanshi, but no sway socket found; nothing to place');
    return;
  }
  await daemon.attach(sock);
  // The lid first, so the workspaces are placed on the screens that stay on.
  await _applyLid(daemon, sock,
      trigger: LidTrigger.profileApplied, log: log, dryRun: dryRun);
  final live = await daemon.core.sway.outputs();
  if (live.isEmpty) return;
  final seen = _LastScreens(sock);
  final now = outputFingerprint(live);
  final changed = seen.read() != now;
  await daemon.core
      .apply(ApplyReason.profileApplied, screensChanged: changed);
  if (!dryRun) seen.write(now);
  // A repair is a chain of moves, and one look afterwards costs a single
  // `get_workspaces`. The same check the long-running helper makes, for the
  // same reason: a move sway refused leaves no error anyone reads.
  if (daemon.core.sent.any((c) => c.contains('move workspace to output'))) {
    await Future<void>.delayed(const Duration(seconds: 2));
    await daemon.core.verifyRepair();
  }
}

// ── One screen more ───────────────────────────────────────────────────────

/// One run, started by kanshi from the generated profile that matches a
/// remembered setup with one screen more. See lib/domain/new_screen.dart.
///
/// kanshi does not wait for an `exec`, so waiting two minutes for an answer
/// here holds nothing up.
Future<void> _newDisplay({required bool verbose, required bool dryRun}) async {
  final log = _journalLog(verbose: verbose, echo: dryRun);
  final settings = await AppSettings.load();
  if (!settings.asksAboutNewScreen) return;
  final daemon = _Daemon(verbose: verbose, dryRun: dryRun, sink: log);
  final sock = await _findSocket();
  if (sock == null) {
    log('new screen: no sway socket found; nothing to ask');
    return;
  }
  await daemon.attach(sock);
  // The app has its own way of taking a desk it does not know, with the
  // screens in front of the user. Two questions about one screen is one too
  // many.
  try {
    if ((await Process.run('pgrep', ['-x', 'kanshi_gui'])).exitCode == 0) {
      log('new screen: kanshi_gui is open; leaving it to the app');
      return;
    }
  } catch (_) {/* no pgrep: ask */}

  // A dock's screens come one after the other; ask about the desk that is
  // there once they stand.
  var live = await _standing(daemon);
  if (live.isEmpty) return;
  final configPath = await _kanshiConfigPath();
  List<Profile> profiles() {
    try {
      return KanshiConfigParser.parse(File(configPath).readAsStringSync());
    } catch (e) {
      log('new screen: cannot read $configPath: $e');
      return const [];
    }
  }

  final found = findNewScreen(profiles(), live);
  if (found == null) {
    log('new screen: nothing to ask — the screens are a remembered setup, '
        'or not one screen more than one');
    return;
  }
  final label = screenLabel(found.screen);
  final source = found.source;
  if (source == null || !_onPath('wl-mirror')) {
    // Extending is what happens anyway; without a way to mirror there is no
    // choice to offer.
    log('new screen $label: not asking — '
        '${source == null ? 'no screen to show on it' : 'wl-mirror is not installed'}');
    return;
  }
  if (!_onPath('kanshictl')) {
    // The answer is written into kanshi's config, and kanshictl is how the
    // helper learns whether kanshi could apply it. Without that, a setup
    // kanshi cannot apply would sit in front of every other profile for
    // these screens with nobody the wiser.
    log('new screen $label: not asking — kanshictl is not installed');
    return;
  }
  if (!await _notificationsTakeActions()) {
    log('new screen $label: not asking — no notification service that '
        'offers buttons (notify-send with --action, and a daemon with '
        '"actions")');
    return;
  }

  // One question per plug-in. kanshi runs this again whenever it applies the
  // profile again (a reload after a save, say), and sway gives an output a
  // new id each time it is plugged in.
  final asked = File('$_runtimeDir/kanshi-gui-new-screen');
  final mark = '$sock\t${found.screen.id}\t${await _outputId(daemon, found.screen.id)}';
  try {
    if (asked.readAsStringSync().trim() == mark) {
      log('new screen $label: asked already');
      return;
    }
  } catch (_) {/* never asked */}
  final lock = WorkspaceApplyLock('kanshi-gui-new-screen.lock');
  if (!lock.tryHold()) {
    log('new screen $label: another run is asking');
    return;
  }
  try {
    final sourceLabel = screenLabel(source);
    if (dryRun) {
      log('would ask: "$label" — mirror $sourceLabel or extend the desktop?');
      return;
    }
    try {
      asked.writeAsStringSync(mark);
    } catch (_) {/* asked again after a reload, at worst */}
    log('new screen $label on ${found.base.name}: asking');
    final answer = await _ask(
      'New screen: $label',
      'Show the same picture as $sourceLabel, or extend the desktop? '
          'kanshi_gui remembers the answer for these screens.',
    );
    if (answer == null) {
      log('new screen $label: no answer; nothing changed');
      return;
    }

    // The desk may have changed while the question stood there.
    live = await daemon.core.sway.outputs();
    final again = findNewScreen(profiles(), live);
    if (again == null ||
        again.screen.id != found.screen.id ||
        again.base.name != found.base.name) {
      log('new screen $label: the screens changed meanwhile; nothing changed');
      return;
    }
    final String text;
    try {
      text = File(configPath).readAsStringSync();
    } catch (e) {
      log('new screen: cannot read $configPath: $e');
      return;
    }
    final name = newScreenSetupName(again.base, again.screen, answer,
        KanshiDocument.parse(text).profileNames);
    final added = addNewScreenSetup(
      text,
      found: again,
      answer: answer,
      name: name,
      useMirrorLauncher: _onPath('kanshi-gui-mirror'),
      mirrorScaling: settings.mirrorScaling.arg,
    );
    if (added == null) {
      log('new screen $label: could not be written as a setup; open '
          'kanshi_gui to arrange it');
      return;
    }
    final doc = KanshiDocument.parse(added)
      ..appendText(renderGeneratedProfiles(
        KanshiConfigParser.parse(added),
        alone: settings.screenAloneComesOn,
        askNewScreen: true,
      ));
    if (!_writeConfig(configPath, doc.render(), log)) return;
    // kanshi reads the file again and applies the first profile that fits —
    // the new one, which starts the mirror and places the workspaces.
    if (await _reloadKanshi(log)) {
      log('new screen $label: ${answer.name}, remembered as "$name"');
      return;
    }
    // kanshi could not apply it (a mode the screen does not offer after all,
    // say). Left in the file, the setup would be the first that fits these
    // screens from now on and fail every time; the file goes back to what it
    // was, and the screens stay as they are.
    if (_writeConfig(configPath, text, log)) {
      await _reloadKanshi((_) {});
      log('new screen $label: kanshi could not apply the new setup; the '
          'config is as it was. Open kanshi_gui to arrange the screen');
    }
  } finally {
    lock.release();
  }
}

/// The outputs once they have reported the same thing for a second and a
/// half; at most ten seconds, then as they are.
Future<List<MonitorTileData>> _standing(_Daemon daemon) async {
  const look = Duration(milliseconds: 250);
  var waited = Duration.zero;
  var still = Duration.zero;
  String? last;
  var live = const <MonitorTileData>[];
  while (waited < const Duration(seconds: 10)) {
    final now = await daemon.core.sway.outputs();
    if (now.isNotEmpty) {
      live = now;
      final print = outputFingerprint(now);
      if (print == last) {
        still += look;
        if (still >= const Duration(milliseconds: 1500)) break;
      } else {
        last = print;
        still = Duration.zero;
      }
    }
    await Future<void>.delayed(look);
    waited += look;
  }
  return live;
}

/// sway's id of the output called [name]: new each time it is plugged in.
Future<String> _outputId(_Daemon daemon, String name) async {
  final raw = await daemon._swaymsg(['-t', 'get_outputs']);
  if (raw == null) return '';
  try {
    for (final o in (jsonDecode(raw) as List).cast<Map<String, dynamic>>()) {
      if ('${o['name']}'.trim() == name) return '${o['id'] ?? ''}';
    }
  } catch (_) {/* no id: the connector alone tells the plug-ins apart */}
  return '';
}

/// Whether a notification can carry buttons here: a notify-send that takes
/// `--action` (libnotify 0.7.10), and a notification daemon that lists
/// "actions" among what it can do. Where the second cannot be asked (no
/// gdbus), the first is taken as enough.
Future<bool> _notificationsTakeActions() async {
  try {
    final help = await Process.run('notify-send', ['--help']);
    if (!'${help.stdout}'.contains('--action')) return false;
  } catch (_) {
    return false;
  }
  if (!_onPath('gdbus')) return true;
  try {
    final r = await Process.run('gdbus', [
      'call',
      '--session',
      '--dest',
      'org.freedesktop.Notifications',
      '--object-path',
      '/org/freedesktop/Notifications',
      '--method',
      'org.freedesktop.Notifications.GetCapabilities',
    ]).timeout(const Duration(seconds: 5));
    return r.exitCode == 0 && '${r.stdout}'.contains("'actions'");
  } catch (_) {
    return false;
  }
}

/// Asks with a notification that carries two buttons, and waits for one of
/// them. Null for a notification that was closed, timed out, or could not be
/// shown.
Future<NewScreenAnswer?> _ask(String title, String body) async {
  const wait = Duration(minutes: 2);
  Process? proc;
  try {
    proc = await Process.start('notify-send', [
      '--app-name=kanshi_gui',
      '--icon=kanshi_gui',
      '--expire-time=${wait.inMilliseconds}',
      '--action=mirror=Mirror',
      '--action=extend=Extend',
      title,
      body,
    ]);
    proc.stderr.drain<void>().ignore();
    final out = await proc.stdout
        .transform(utf8.decoder)
        .join()
        .timeout(wait + const Duration(seconds: 10));
    return switch (out.trim()) {
      'mirror' => NewScreenAnswer.mirror,
      'extend' => NewScreenAnswer.extend,
      _ => null,
    };
  } on TimeoutException {
    proc?.kill(ProcessSignal.sigterm);
    return null;
  } catch (_) {
    return null;
  }
}

/// Writes the kanshi config the way the app does: the file as it was goes to
/// the backups first, the new one is written beside it and renamed over it.
bool _writeConfig(
    String path, String content, void Function(String message) log) {
  try {
    final file = File(path);
    final backups = Directory('${file.parent.path}/backups');
    backups.createSync(recursive: true);
    if (file.existsSync()) {
      file.copySync(
          '${backups.path}/config.bak.${DateTime.now().millisecondsSinceEpoch}');
    }
    final tmp = File('$path.tmp.$pid');
    tmp.writeAsStringSync(content, flush: true);
    tmp.renameSync(path);
    return true;
  } catch (e) {
    log('could not write $path: $e');
    return false;
  }
}

// ── The lid ───────────────────────────────────────────────────────────────

/// One run for the lid: from sway's binding ([reported] set) or from kanshi's
/// exec line after a profile was applied ([reported] null).
Future<void> _lid({
  required LidState? reported,
  required bool verbose,
  required bool dryRun,
}) async {
  final log = _journalLog(verbose: verbose, echo: dryRun);
  final daemon = _Daemon(verbose: verbose, dryRun: dryRun, sink: log);
  final sock = await _findSocket();
  if (sock == null) {
    log('lid: no sway socket found; nothing to do');
    return;
  }
  await daemon.attach(sock);
  await _applyLid(
    daemon,
    sock,
    trigger: reported == null ? LidTrigger.profileApplied : LidTrigger.lidMoved,
    reported: reported,
    log: log,
    dryRun: dryRun,
  );
}

/// Applies the lid rule once. See lib/domain/lid_policy.dart for the rule.
///
/// Serialised on its own lock: the lid closing while kanshi applies a profile
/// starts both a binding run and an exec run, and each must see the other's
/// result rather than the state both started from.
Future<void> _applyLid(
  _Daemon daemon,
  String sock, {
  required LidTrigger trigger,
  LidState? reported,
  required void Function(String message) log,
  required bool dryRun,
}) async {
  if (!(await AppSettings.load()).lidTurnsOffPanel) {
    // Said only when the lid moved: kanshi runs the helper line on every
    // apply, and a switched-off feature has nothing to report there.
    if (reported != null) log('lid ${reported.name}; the lid rule is off');
    return;
  }
  final ran = await WorkspaceApplyLock(WorkspaceApplyLock.lidLock)
      .guardWaiting(() async {
    final memory = LidMemory(sock).read();
    if (reported != null) memory.lid = reported;
    final live = await daemon.core.sway.outputs();
    if (live.isEmpty) return;
    final decision = decideLid(
      lid: reported ?? readLidState(remembered: memory.lid),
      trigger: trigger,
      live: live,
      switchedOff: memory.switchedOff,
      mirrorDestinations: await _mirrorDestinations(daemon, live),
    );
    if (decision.changesAnything || reported != null) log(decision.reason);
    if (dryRun) {
      for (final id in decision.switchOff) {
        log('would send: ${LidDecision.command(id, on: false)}');
      }
      for (final id in decision.switchOn) {
        log('would send: ${LidDecision.command(id, on: true)}');
      }
      return;
    }
    final off = {...decision.switchedOff};
    for (final id in decision.switchOff) {
      // A panel sway refused to switch off is not one the lid switched off.
      if (!await daemon.core.sway.run(LidDecision.command(id, on: false))) {
        off.remove(id);
      }
    }
    for (final id in decision.switchOn) {
      // Kept, so the next lid opening tries again.
      if (!await daemon.core.sway.run(LidDecision.command(id, on: true))) {
        off.add(id);
      }
    }
    memory
      ..switchedOff = off
      ..write();
  }, timeout: const Duration(seconds: 5));
  if (!ran) log('lid: another lid run did not finish; leaving it to that one');
}

/// The screens the active setup mirrors another screen onto. They show a
/// picture, not a desktop, so they do not count as a screen to take over —
/// and a panel mirrored onto a projector must stay on for the projector to
/// show anything.
Future<Set<String>> _mirrorDestinations(
    _Daemon daemon, List<MonitorTileData> live) async {
  final profile = matchProfile(
    await daemon.core.env.profiles(),
    live,
    preferProfileName: await daemon.core.env.markedProfile(),
  );
  if (profile == null) return const {};
  return {
    for (final m in profile.monitors)
      if (m.mirrorOf != null) OutputMatcher.resolveConnector(m.id, live),
  };
}

/// Where a run started by kanshi reports.
///
/// Always through `logger`, which files the lines under the name the
/// service's lines carry, so `journalctl --user -t kanshi-gui-workspaced`
/// shows both. stdout is no place for them: it is whatever kanshi's was. It
/// used to be chosen whenever stdout was a terminal, and on a sway started
/// from a console login it is — `/dev/tty1`, a screen nobody looks at while
/// sway is on it — so the first live run logged every decision there and the
/// journal showed nothing. A kanshi under a systemd unit is no better: its
/// journal stream carries kanshi's name, not this one.
///
/// [echo] also prints, for a run by hand (`--dry-run`), and stdout is the
/// fallback when there is no `logger`.
void Function(String message) _journalLog({
  required bool verbose,
  required bool echo,
}) {
  return (message) {
    if (!verbose) return;
    var logged = false;
    try {
      logged = Process.runSync(
              'logger', ['-t', 'kanshi-gui-workspaced', message]).exitCode ==
          0;
    } catch (_) {/* no logger: stdout below */}
    if (echo || !logged) stdout.writeln('kanshi-gui-workspaced: $message');
  };
}

/// The screens the previous run started by kanshi saw.
///
/// Kept with the sway socket's path, so a new sway session — a new socket —
/// counts as a change even when the same screens are plugged in: the first
/// run of a login may repair.
class _LastScreens {
  _LastScreens(this.socket);

  final String socket;

  static String get _dir =>
      Platform.environment['XDG_RUNTIME_DIR'] ??
      '/tmp/kanshi-gui-${Platform.environment['USER'] ?? 'user'}';

  File get _file => File('$_dir/kanshi-gui-workspaces.screens');

  String? read() {
    try {
      final raw = _file.readAsStringSync();
      final nl = raw.indexOf('\n');
      if (nl < 0 || raw.substring(0, nl) != socket) return null;
      return raw.substring(nl + 1);
    } catch (_) {
      return null;
    }
  }

  void write(String fingerprint) {
    try {
      Directory(_dir).createSync(recursive: true);
      // Renamed into place: two runs started by one reload must not leave a
      // half-written file for the next one to compare against.
      final tmp = File('${_file.path}.$pid');
      tmp.writeAsStringSync('$socket\n$fingerprint');
      tmp.renameSync(_file.path);
    } catch (_) {/* not remembered: the next run treats it as a change */}
  }
}
