// Pure Dart. No Flutter, no dart:io — the helper is a separate binary and
// this is the part of it that decides things.

import 'dart:async';

import 'package:kanshi_gui/domain/output_identity.dart';
import 'package:kanshi_gui/domain/workspace_declared.dart';
import 'package:kanshi_gui/domain/workspace_layout.dart';
import 'package:kanshi_gui/domain/workspace_plan.dart';
import 'package:kanshi_gui/models/monitor_tile_data.dart';
import 'package:kanshi_gui/models/profiles.dart';
import 'package:kanshi_gui/services/app_settings.dart';

/// Everything the helper needs from the compositor, small enough to fake.
///
/// This interface exists because of an incident. The helper reacted to a
/// workspace being created by relocating it; relocating means focusing;
/// focusing away empties the previous one; sway collects an empty workspace;
/// the next command recreates it. 975 workspace events in three seconds on a
/// real desk, a third of a core, and a desktop nobody could use.
///
/// Seven hundred tests did not catch it, and could not have: every one of them
/// asserted on the strings the code produced, and this bug lives in what the
/// compositor does with them afterwards. So the deciding half moved behind
/// this interface, and the tests drive it with a sway that answers commands
/// with the events real sway would answer them with. See
/// test/fakes/fake_sway.dart.
abstract class SwayConnection {
  /// The subscribed event stream, already decoded.
  Stream<Map<String, dynamic>> events();

  /// `swaymsg -t get_outputs`, reduced to identity — geometry comes from the
  /// remembered setup, not from the live state.
  Future<List<MonitorTileData>> outputs();

  /// `swaymsg -t get_workspaces`, as workspace number → output name.
  Future<Map<int, String>> workspaceOutputs();

  /// The numeric workspace the user is looking at, or null when it has none.
  Future<int?> focusedWorkspace();

  /// `swaymsg -t get_workspaces` in full: every open workspace with its
  /// screen, whether it is shown and whether it holds windows.
  Future<List<OpenWorkspace>> workspaces();

  /// Sends one command. Returns false when it could not be delivered.
  Future<bool> run(String command);
}

/// The two files the helper reads, and the marker kanshi leaves behind.
abstract class DaemonEnvironment {
  Future<AppSettings> settings();
  Future<List<Profile>> profiles();

  /// `~/.current_kanshi_profile`, or null. A tie-break, never an instruction.
  Future<String?> markedProfile();

  /// Whether the kanshi config itself declares the workspaces, with
  /// `exec swaymsg workspace N output …` lines.
  ///
  /// It does when the app wrote it without the helper, and when an older
  /// version wrote it. kanshi runs those lines on every profile it applies,
  /// so sway's lists hold them whatever the helper notes — and the helper
  /// then keeps to the same fixed lists ([workspaceHomes]) instead of
  /// declaring the desk in front of it. One save in the app with the helper
  /// switched on takes the lines out.
  Future<bool> configDeclaresWorkspaces();
}

/// What placing the workspaces for the connected screens needs beyond sway
/// and the two files: the note of what sway was told, and the means to put
/// the screens back after a reload of sway. See
/// lib/domain/workspace_declared.dart.
abstract class PlacementHost {
  /// The note of this sway session; an empty one when there is none.
  Future<DeclaredNote> loadDeclared();

  Future<void> storeDeclared(DeclaredNote note);

  /// Whether the screens come back as they were after a reload of sway.
  ///
  /// A reload makes sway arrange its outputs from its own config again, and
  /// kanshi does not apply its profile again on its own. So the helper only
  /// reloads when it can tell kanshi to (`kanshictl`), or when no kanshi runs
  /// and the config sway reads is what set the screens up anyway.
  Future<bool> canReapplyDisplays();

  /// Has kanshi apply its profile again. Best effort.
  Future<void> reapplyDisplays();

  /// Injectable, so a test does not sit through the settling.
  Future<void> wait(Duration duration);
}

/// Why an apply was asked for. Only one of these may move a workspace that is
/// already open.
enum ApplyReason {
  /// The service just attached to a sway session.
  startup,

  /// A screen appeared or disappeared, or sway threw its workspace configs
  /// away. The one moment a flicker is expected anyway.
  outputsChanged,

  /// The app changed its mind — a pattern, a dragged number, a rewritten
  /// config. Says where things belong from now on; never moves what is open.
  configChanged,

  /// kanshi applied a profile and started this helper from the profile's
  /// `exec` line.
  ///
  /// kanshi does that at the right moment — after the compositor has
  /// confirmed every output, not a guessed second and a half into a dock —
  /// but it does it for every reason at once: a dock, a login, and every
  /// `kanshictl reload`, which the app sends on each save. Only the first two
  /// change the screens, so whether this may move open workspaces is decided
  /// by the caller, which remembers the screens it saw last, and handed in as
  /// `screensChanged`. A save therefore only declares, exactly like
  /// [configChanged].
  profileApplied,
}

/// The helper's decisions, with the compositor and the filesystem held at
/// arm's length.
class WorkspaceDaemonCore {
  final SwayConnection sway;
  final DaemonEnvironment env;
  final void Function(String message) log;

  /// Set for `--dry-run`: everything is worked out, nothing is sent.
  final bool dryRun;

  /// Taken around the send so the app and the helper cannot walk the
  /// workspaces at the same time. Injectable so tests need no filesystem.
  final Future<bool> Function(Future<void> Function())? withApplyLock;

  /// Whether some process holds the apply lock right now — the app walking
  /// the workspaces, or this helper's own chain still being executed.
  ///
  /// Every `move` sway emits while that is true was sent by software, not
  /// pressed by a person. Without this, the app's repair after a mirror
  /// change — moving five workspaces in one second — read as five decisions
  /// by the user, and the helper stopped placing those five for the rest of
  /// the session. Null means "cannot tell", and the plan comparison in
  /// [noteMove] is all there is.
  final bool Function()? applyInFlight;

  /// The note of what sway was told, and the way back after a reload. With
  /// one — and a kanshi config that does not declare the workspaces itself —
  /// the helper declares the desk in front of it; without, it keeps to the
  /// fixed lists of [workspaceHomes].
  final PlacementHost? host;

  WorkspaceDaemonCore({
    required this.sway,
    required this.env,
    this.log = _ignore,
    this.dryRun = false,
    this.withApplyLock,
    this.applyInFlight,
    this.host,
  });

  static void _ignore(String _) {}

  /// Commands actually sent, in order. The loop test counts these.
  final List<String> sent = [];

  /// When each recent apply happened, for [_runaway].
  final List<DateTime> _applies = [];

  /// How many applies in a minute is too many. Docking produces one, a reload
  /// one, a settings change one — a dozen is far above any real desk.
  static const int applyCeiling = 12;

  /// How long before the same workspace may be corrected again.
  ///
  /// A correction that works needs no repeat: the workspace is on its screen
  /// and the next switch to it agrees. A correction that does NOT work — a
  /// target sway cannot resolve, a screen that went away between the plan and
  /// the command — would otherwise fire on every single workspace switch for
  /// the rest of the session.
  static const Duration correctionCooldown = Duration(seconds: 10);

  /// Ceiling for corrections, counted separately from applies: switching
  /// briskly through nine workspaces in a session with stale bindings is
  /// legitimate and would otherwise trip the apply ceiling and leave the desk
  /// half repaired.
  static const int correctionCeiling = 20;

  /// The placement the last [apply] worked out. Held so a correction costs a
  /// map lookup rather than reading two files and asking sway what it has.
  WorkspacePlan? _plan;

  /// Visible for tests: what the helper currently believes.
  WorkspacePlan? get plan => _plan;

  final Map<int, DateTime> _correctedAt = {};
  final List<DateTime> _corrections = [];

  /// The workspace of the most recent focus event, recorded the moment the
  /// event arrives rather than when the correction reaches the front of the
  /// queue.
  ///
  /// A repair chain focuses all nine workspaces on its way through, so nine
  /// focus events land while the chain is still running and every one of them
  /// describes a workspace that the chain is about to move. Acting on them
  /// would mean nine pointless commands after every dock. Only the last focus
  /// still describes where the user actually is.
  int? _latestFocus;

  /// Called synchronously as the event is read, before anything is queued.
  void noteFocus(int workspace) => _latestFocus = workspace;

  /// Workspaces the user has moved themselves.
  ///
  /// sway has a `move workspace to output` binding of its own, and someone who
  /// presses it has said something more specific than any rule the app holds.
  /// Correcting them back would be a fight they cannot win — the rule answers
  /// again on every visit — so the first time a workspace is moved by someone
  /// other than us, it stops being ours to place for the rest of the session.
  final Set<int> _movedByHand = <int>{};

  /// The workspace this helper is moving right now, so its own `move` event is
  /// not read as the user's — with a deadline, because a command that never
  /// reaches sway produces no event to consume the mark, and the next real
  /// move of that workspace would be swallowed as ours.
  int? _movingOurselves;
  DateTime? _movingSince;

  /// How long a sent move may still claim the next `move` event. Long enough
  /// for the round trip, far shorter than anyone reaches for a keybinding.
  static const Duration _ownMoveWindow = Duration(seconds: 3);

  /// True while one of this helper's own commands is with the compositor.
  bool _sending = false;

  /// Runs [send] under the apply lock (when there is one) with [_sending]
  /// raised for its duration. Returns false when someone else held the lock.
  Future<bool> _sendLocked(Future<void> Function() send) async {
    _sending = true;
    try {
      final lock = withApplyLock;
      if (lock == null) {
        await send();
        return true;
      }
      return await lock(send);
    } finally {
      _sending = false;
    }
  }

  /// A screen appeared or disappeared and the placement is being worked out
  /// again. Until it is, the cached plan describes the previous desk — and
  /// correcting against it would drag workspaces back onto the screen they
  /// just came off. Docking settles over seconds, not milliseconds.
  bool _replanning = false;

  /// Called when a replan is scheduled, and again when it has finished.
  // ignore: avoid_positional_boolean_parameters
  void replanPending(bool pending) => _replanning = pending;

  /// One `move` event. Returns true when it was read as the user's own doing.
  ///
  /// Three things emit `move` and only one of them is a decision:
  ///
  ///  * this helper, which knows what it just sent;
  ///  * sway, relocating workspaces onto a screen that just appeared — which
  ///    it does from the bindings, so it happens on every dock. Measured: it
  ///    logged "workspace 3 was moved by hand" while plugging a dock in, and
  ///    would then have stopped placing workspace 3 for the session;
  ///  * the user, on their own keybinding.
  ///
  /// The first is excluded by memory, the second by only counting moves that
  /// land a workspace somewhere the plan does NOT put it. A move onto its own
  /// screen is not an override, it is agreement — which also covers the app's
  /// repair chain, running in another process where no memory would reach.
  bool noteMove(int workspace, String output, {DateTime? now}) {
    final at = now ?? DateTime.now();
    if (_movingOurselves == workspace) {
      final since = _movingSince;
      _movingOurselves = null;
      _movingSince = null;
      if (since != null && at.difference(since) <= _ownMoveWindow) return false;
    }
    if (_replanning) return false;
    // Our own chain first, then the file: while this process holds the apply
    // lock, probing it would — with POSIX record locks, which is what Dart
    // takes on Linux — release our own hold the moment the probe closes.
    if (_sending) return false;
    if (applyInFlight?.call() == true) return false;
    final want = _plan?.map[workspace];
    if (want == null || want == output) return false;
    if (!_movedByHand.add(workspace)) return true;
    log('workspace $workspace was moved by hand to $output, not $want; '
        'leaving it be from now on');
    return true;
  }

  Future<void> _queue = Future<void>.value();

  /// Runs [action] after everything already queued.
  ///
  /// Both things the helper does end in a command, and both are reached from
  /// handlers that do not wait for each other. Interleaving two command
  /// streams into one compositor produces a state neither of them asked for —
  /// and the "does the live layout disagree" question, asked halfway through
  /// someone else's moves, gets an answer that was never true.
  Future<void> serialised(Future<void> Function() action) {
    final next = _queue.then((_) async {
      try {
        await action();
      } catch (e) {
        log('step failed: $e');
      }
    });
    _queue = next;
    return next;
  }

  /// Puts one workspace back on its screen, and touches nothing else.
  ///
  /// Called when the user switches to a workspace that is not where the setup
  /// says it lives. That happens for two reasons, and neither is fixable from
  /// the declarations alone: a session that started before this version has
  /// stale `workspace N output X` bindings in it that only a logout clears,
  /// and no single fixed preference list can be right for two nested setups
  /// that disagree — see [workspaceHomes].
  ///
  /// The command is one `move workspace to output`, on the workspace the user
  /// is already looking at, so nothing is taken away from them: they asked for
  /// this workspace, and it arrives on the screen they put it on. See
  /// [classifySwayEvent] for the measurement showing this cannot feed itself.
  Future<void> correct(int workspace, String liveOutput, {DateTime? now}) async {
    final plan = _plan;
    if (plan == null) return;
    if (_replanning) return;
    if (_movedByHand.contains(workspace)) return;
    if (_latestFocus != null && _latestFocus != workspace) return;
    final want = plan.map[workspace];
    if (want == null || want == liveOutput) return;

    final at = now ?? DateTime.now();
    final last = _correctedAt[workspace];
    if (last != null && at.difference(last) < correctionCooldown) return;
    _corrections.removeWhere((t) => at.difference(t) > const Duration(minutes: 1));
    if (_corrections.length >= correctionCeiling) {
      log('too many corrections in a minute — standing down until it settles');
      return;
    }

    // The event said where the workspace was when it was focused. Between
    // then and now the user may have moved on, and `move workspace to output`
    // acts on whatever is focused NOW — so it would drag a workspace nobody
    // asked about. One round trip buys the guarantee that the thing we are
    // about to move is the thing we decided to move.
    final int? focused;
    try {
      focused = await sway.focusedWorkspace();
    } catch (e) {
      log('correction: could not confirm the focused workspace: $e');
      return;
    }
    if (focused != workspace) return;

    _correctedAt[workspace] = at;
    _corrections.add(at);
    final target = plan.criteria[want] ?? OutputCriteria.connector(want);
    final command = 'move workspace to output ${target.swayExecForm}';
    log('workspace $workspace is on $liveOutput, not $want — moving it');
    if (dryRun) {
      log('would send: $command');
      return;
    }
    Future<void> send() async {
      sent.add(command);
      _movingOurselves = workspace;
      _movingSince = at;
      await sway.run(command);
    }

    if (!await _sendLocked(send)) {
      // A full apply is in flight and is on its way to the same end state.
      // Forget the cooldown so the next switch tries again if it was not.
      _correctedAt.remove(workspace);
      _corrections.remove(at);
      log('another apply is in flight; leaving it to them');
    }
  }

  /// How often a repair that did not take is sent again before the helper
  /// leaves the desk alone until the next screen change.
  static const int repairRetryCeiling = 2;

  int _repairRetries = 0;

  /// Asks the desk whether the last repair took, and repairs once more when
  /// it did not. Returns true when it sent another repair.
  ///
  /// A repair is a chain of `move workspace to output X`, and sway refuses a
  /// move onto a screen it has not switched on yet. Docking is exactly the
  /// moment that happens: the helper's plan is ready after a second and a
  /// half, kanshi is still setting modes on the new screens, and every move
  /// aimed at them is dropped with an error the helper never reads. The desk
  /// then stays wrong for the whole session, and nothing says so. This is
  /// the check that says so — and gives it one more go.
  Future<bool> verifyRepair({DateTime? now}) async {
    final plan = _plan;
    if (plan == null) return false;
    if (_replanning) return false;
    final actual = await sway.workspaceOutputs();
    final wrong = <String>[
      for (final e in actual.entries)
        if (plan.map[e.key] != null &&
            plan.map[e.key] != e.value &&
            !_movedByHand.contains(e.key))
          '${e.key} on ${e.value}, wanted ${plan.map[e.key]}',
    ];
    if (wrong.isEmpty) {
      _repairRetries = 0;
      log('placement verified: every workspace is on its screen');
      return false;
    }
    if (_repairRetries >= repairRetryCeiling) {
      log('placement still wrong after $repairRetryCeiling repairs '
          '(${wrong.join('; ')}); leaving it until the next screen change');
      return false;
    }
    _repairRetries += 1;
    log('repair did not take (${wrong.join('; ')}); '
        'repairing again, $_repairRetries of $repairRetryCeiling');
    await apply(ApplyReason.outputsChanged, now: now);
    return true;
  }

  static bool _sameMap(Map<int, String>? a, Map<int, String>? b) {
    if (a == null || b == null) return false;
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (b[e.key] != e.value) return false;
    }
    return true;
  }

  bool _runaway(DateTime now) {
    _applies.removeWhere((t) => now.difference(t) > const Duration(minutes: 1));
    if (_applies.length >= applyCeiling) {
      log('too many applies in a minute — standing down until it settles');
      return true;
    }
    _applies.add(now);
    return false;
  }

  /// Decides what one event means. Output changes and sway discarding its
  /// workspace configs are the only things the helper answers; see
  /// [classifySwayEvent] for why that list is so short.
  ApplyReason? reasonFor(Map<String, dynamic> event) =>
      classifySwayEvent(event).action == SwayEventAction.replan
          ? ApplyReason.outputsChanged
          : null;

  /// Works out where the numbers go and tells sway, if there is anything to
  /// tell it.
  ///
  /// [screensChanged] only means something for [ApplyReason.profileApplied];
  /// see there.
  Future<void> apply(
    ApplyReason reason, {
    DateTime? now,
    bool screensChanged = false,
  }) async {
    if (_runaway(now ?? DateTime.now())) return;

    final settings = await env.settings();
    final mode = settings.workspaceManagement;
    if (!mode.enabled) {
      // Also drops the cached plan: a correction fired against a placement the
      // user has since switched off would be the one thing this service must
      // never do.
      _plan = null;
      log('placement is switched off');
      return;
    }

    final live = await sway.outputs();
    if (live.isEmpty) return;
    final profiles = await env.profiles();
    if (profiles.isEmpty) return;

    final plan = planWorkspaces(
      profiles: profiles,
      live: live,
      distribution: mode.distribution,
      followProfileMap: mode.followsMap,
      preferProfileName: await env.markedProfile(),
    );
    if (plan == null) {
      _plan = null;
      log('no remembered setup matches these screens');
      return;
    }
    // Keyed on the placement, not on the setup's name. The app can change
    // where a workspace belongs without renaming anything — and while the
    // helper still held the old plan, the app's own repair chain moving that
    // workspace to its NEW screen looked like a decision by the user, after
    // which the helper stopped placing it. Comparing the map catches that:
    // the plan it was recorded against no longer exists.
    if (!_sameMap(_plan?.map, plan.map)) {
      _movedByHand.clear();
      _repairRetries = 0;
    }
    _plan = plan;

    final host = this.host;
    if (host != null && !await env.configDeclaresWorkspaces()) {
      await _applyLive(
        host,
        plan,
        live,
        reason: reason,
        screensChanged: screensChanged,
        mayReload: settings.workspaceReloadsSway,
        now: now ?? DateTime.now(),
      );
      return;
    }

    // Which half runs is the difference between invisible and disruptive.
    //
    // Declaring costs nothing and touches nothing that exists. The other half
    // walks the workspaces, focusing each in turn, because that is the only
    // way sway will relocate one — and a background service that does that
    // while someone is working has taken their screen away from them.
    //
    // So it needs BOTH a reason and permission: the live layout has to
    // actually disagree, AND the trigger has to be a screen appearing, which
    // is the one moment a flicker is expected anyway.
    final actual = await sway.workspaceOutputs();
    final disagrees = actual.entries.any((e) {
      final want = plan.map[e.key];
      return want != null && want != e.value;
    });
    final disturb = disagrees &&
        (reason == ApplyReason.outputsChanged ||
            (reason == ApplyReason.profileApplied && screensChanged));

    final command = disturb
        // Handed back to whatever the user was on, instead of dropping them
        // on workspace 1. And carrying `homes`, because the chain's first half
        // IS a declaration: without it this path re-emitted one screen per
        // workspace — the exact shape sway keeps forever and ignores every
        // correction to — from the one code path that runs on every dock.
        ? buildWorkspaceChain(plan.map,
            criteria: plan.criteria,
            returnFocusTo: await sway.focusedWorkspace(),
            homes: plan.homes.isEmpty ? null : plan.homes)
        : plan.declarations;
    if (command == null) return;

    log('${plan.profile.name}: ${disturb ? 'repairing' : 'declaring'} '
        '${plan.map.entries.map((e) => '${e.key}→${e.value}').join(' ')}');
    if (dryRun) {
      log('would send: $command');
      return;
    }
    Future<void> send() async {
      sent.add(command);
      await sway.run(command);
    }

    if (!await _sendLocked(send)) {
      // Someone else is mid-apply. They are on their way to the same end
      // state, and two walks interleaved end wherever the last one landed.
      log('another apply is in flight; leaving it to them');
    }
  }
  // ── Declaring the desk in front of the user ─────────────────────────────

  /// How long the screens must report the same thing to count as set up
  /// after a reload of sway, and how long that is waited for at most.
  static const Duration _still = Duration(milliseconds: 700);
  static const Duration _patience = Duration(seconds: 4);
  static const Duration _look = Duration(milliseconds: 100);

  /// When this helper last reloaded sway, so the `reload` event that answers
  /// it is not read as somebody else's. See [swayForgot].
  DateTime? _reloadedAt;
  static const Duration _ownReloadWindow = Duration(seconds: 15);

  /// sway read its config again, and with it forgot every screen it was told
  /// for a workspace. The note is void.
  ///
  /// Called by the long-running helper the moment it sees the event; a run
  /// started by kanshi cannot see one. What that costs is described at
  /// [_applyLive].
  Future<void> swayForgot() async {
    final host = this.host;
    if (host == null || dryRun) return;
    // The reload this helper sent itself a moment ago: its lists were cleared
    // before it, and what was declared since is what sway has now.
    final own = _reloadedAt;
    _reloadedAt = null;
    if (own != null && DateTime.now().difference(own) < _ownReloadWindow) {
      return;
    }
    Future<void> forget() async {
      final note = await host.loadDeclared();
      if (note.lists.isEmpty) return;
      note.clear();
      await host.storeDeclared(note);
    }

    if (!await _sendLocked(forget)) {
      // Whoever holds the lock reloaded sway themselves and cleared it.
      log('another apply is in flight; leaving the note to them');
    }
  }

  /// Places the workspaces for the screens that are on, as Sway Things does.
  ///
  /// Every workspace is declared with its own screen first and the others
  /// after it, so one whose screen goes away moves to the next and comes
  /// back when it returns. What sway was told is noted; where the note says
  /// an older declaration still leads a workspace elsewhere, sway is reloaded
  /// first — the only thing that clears its lists — and kanshi puts the
  /// screens back.
  ///
  /// The note can run ahead of sway: a reload nobody told this helper about
  /// (the user's own, with no long-running helper to see it) empties sway's
  /// lists and leaves the note standing. The cost is one reload that was not
  /// needed, at the next change of desk, after which both agree again. It
  /// never runs behind, which is the direction that would place wrongly.
  Future<void> _applyLive(
    PlacementHost host,
    WorkspacePlan first,
    List<MonitorTileData> liveAtFirst, {
    required ApplyReason reason,
    required bool screensChanged,
    required bool mayReload,
    required DateTime now,
  }) async {
    Future<void> work() async {
      var plan = first;
      var live = liveAtFirst;
      Set<String> onOf(List<MonitorTileData> outputs) => {
            for (final m in outputs)
              if (m.enabled) m.id,
          };
      var on = onOf(live);
      var open = await sway.workspaces();
      var lists = withOpenNames(withFallbacks(plan.map, plan.order), open);
      var note = await host.loadDeclared();

      final misled = note.misled(onScreens(lists, on), on);
      if (misled.isNotEmpty) {
        if (!mayReload) {
          log('sway would open a workspace on the wrong screen '
              '(${misled.join('; ')}); reloading sway for it is switched off');
        } else if (!await host.canReapplyDisplays()) {
          log('sway would open a workspace on the wrong screen '
              '(${misled.join('; ')}), and only a reload of sway clears that; '
              'not reloading, because kanshi could not be told to put the '
              'screens back afterwards (no kanshictl)');
        } else if (dryRun) {
          log('would reload sway: ${misled.join('; ')}');
        } else if (!note.mayReload(now)) {
          log('sway would open a workspace on the wrong screen '
              '(${misled.join('; ')}), but it was reloaded '
              '${DeclaredNote.reloadCeiling} times within a minute already; '
              'leaving it until the screens settle');
        } else {
          log('sway would open a workspace on the wrong screen '
              '(${misled.join('; ')}); reloading sway so it forgets');
          final before = DeclaredNote(
              lists: {
                for (final e in note.lists.entries) e.key: [...e.value],
              },
              reloads: [...note.reloads]);
          note.clear();
          await host.storeDeclared(note);
          sent.add('reload');
          _reloadedAt = DateTime.now();
          if (!await sway.run('reload')) {
            _reloadedAt = null;
            // sway still has what it was told.
            await host.storeDeclared(before);
            log('the reload did not reach sway; leaving the desk as it is');
            return;
          }
          await host.reapplyDisplays();
          live = await _settled(host, live);
          if (live.isEmpty) return;
          final again = planWorkspaces(
            profiles: await env.profiles(),
            live: live,
            distribution:
                (await env.settings()).workspaceManagement.distribution,
            followProfileMap:
                (await env.settings()).workspaceManagement.followsMap,
            preferProfileName: await env.markedProfile(),
          );
          if (again == null) {
            _plan = null;
            log('no remembered setup matches the screens after the reload');
            return;
          }
          plan = again;
          _plan = again;
          on = onOf(live);
          open = await sway.workspaces();
          lists = withOpenNames(withFallbacks(plan.map, plan.order), open);
          note = await host.loadDeclared();
        }
      }

      // Moving needs both a reason and permission, as in the other scheme:
      // a screen appeared, the one moment a flicker is expected anyway.
      final disturb = reason == ApplyReason.outputsChanged ||
          (reason == ApplyReason.profileApplied && screensChanged);
      final placing = placingCommands(
        lists,
        on: on,
        open: open,
        move: disturb,
        leave: _movedByHand,
      );
      log('${plan.profile.name}: '
          '${placing.moved.isEmpty ? 'declaring' : 'moving ${placing.moved.join(' ')} and declaring'} '
          '${plan.map.entries.map((e) => '${e.key}→${e.value}').join(' ')}');
      if (placing.isEmpty) return;
      final command = placing.commands.join('; ');
      if (dryRun) {
        log('would send: $command');
        return;
      }
      // Noted before sending: sway keeps the first ones also where a later
      // command fails.
      if (on.length > 1) {
        note.add(onScreens(lists, on));
        await host.storeDeclared(note);
      }
      sent.add(command);
      await sway.run(command);
      if (placing.moved.isEmpty) return;

      // sway gave a screen that lost its workspace the next free number,
      // which may be another screen's: seen only now, so a second message.
      final own = showingOwnCommands(
        lists,
        shown: [
          for (final screen in plan.order)
            if (on.contains(screen)) screen,
        ],
        on: on,
        open: await sway.workspaces(),
        count: plan.map.keys.fold<int>(0, (a, b) => a > b ? a : b),
      );
      if (own.isEmpty) return;
      final second = own.join('; ');
      sent.add(second);
      await sway.run(second);
    }

    if (!await _sendLocked(work)) {
      log('another apply is in flight; leaving it to them');
    }
  }

  /// Waits until the screens stand after a reload of sway: sway arranges
  /// them from its own config first, and kanshi puts them back a moment
  /// later. Returns them as they are then; [fallback] when sway stops
  /// answering.
  Future<List<MonitorTileData>> _settled(
    PlacementHost host,
    List<MonitorTileData> fallback,
  ) async {
    var waited = Duration.zero;
    var still = Duration.zero;
    String? last;
    var live = fallback;
    while (waited < _patience) {
      await host.wait(_look);
      waited += _look;
      final now = await sway.outputs();
      if (now.isEmpty) continue;
      live = now;
      final print = outputFingerprint(now);
      if (print == last) {
        still += _look;
        if (still >= _still) break;
      } else {
        last = print;
        still = Duration.zero;
      }
    }
    return live;
  }
}
