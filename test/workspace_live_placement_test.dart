// Placing the workspaces for the desk in front of the user: what the helper
// does when kanshi starts it from a profile's `exec` line.
//
// Driven with a sway that keeps what it was told (test/fakes/fake_desk.dart),
// because the failure this scheme exists for lives there and nowhere else:
// sway appends the screens of every `workspace N output …` to a list it only
// clears when it reads its config, so the first desk of a session goes on
// deciding where a workspace is born at every desk after it.

import 'package:flutter_test/flutter_test.dart';
import 'package:kanshi_gui/domain/workspace_declared.dart';
import 'package:kanshi_gui/models/monitor_tile_data.dart';
import 'package:kanshi_gui/models/profiles.dart';
import 'package:kanshi_gui/services/app_settings.dart';
import 'package:kanshi_gui/services/workspace_daemon_core.dart';

import 'fakes/fake_desk.dart';
import 'fakes/fake_sway.dart' show FakeEnvironment;

MonitorTileData _mon(String id, double x, {bool enabled = true}) =>
    MonitorTileData(
      id: id,
      manufacturer: 'Panel $id',
      edidDescriptor: 'Make $id Serial$id',
      x: x,
      y: 0,
      width: 1920,
      height: 1080,
      scale: 1.0,
      rotation: 0,
      refresh: 60,
      resolution: '1920x1080',
      orientation: 'landscape',
      enabled: enabled,
    );

/// Home: the laptop on the left, a monitor on its right.
List<MonitorTileData> home() => [_mon('eDP-1', 0), _mon('DP-1', 1920)];

/// The office: a monitor on the LEFT of the laptop.
List<MonitorTileData> office() => [_mon('HDMI-A-1', 0), _mon('eDP-1', 1920)];

List<MonitorTileData> three() =>
    [_mon('eDP-1', 0), _mon('DP-1', 1920), _mon('HDMI-A-1', 3840)];

void main() {
  late FakeDesk sway;
  late FakeEnvironment env;
  late FakePlacementHost host;
  late List<String> log;
  late WorkspaceDaemonCore core;

  WorkspaceDaemonCore build({bool dryRun = false}) => WorkspaceDaemonCore(
        sway: sway,
        env: env,
        host: host,
        log: log.add,
        dryRun: dryRun,
      );

  setUp(() {
    sway = FakeDesk(live: home());
    env = FakeEnvironment(
      mode: WorkspaceManagementMode.interleaved,
      knownProfiles: [
        Profile(name: 'Home', monitors: home()),
        Profile(name: 'Office', monitors: office()),
        Profile(name: 'Three', monitors: three()),
        Profile(name: 'Laptop', monitors: [_mon('eDP-1', 0)]),
      ],
    );
    host = FakePlacementHost();
    log = [];
    core = build();
  });

  group('declaring', () {
    test('each workspace gets its screen first and the others after it',
        () async {
      sway.live = three();
      await core.apply(ApplyReason.startup);
      expect(sway.lists['1'], ['eDP-1', 'DP-1', 'HDMI-A-1']);
      expect(sway.lists['2'], ['DP-1', 'eDP-1', 'HDMI-A-1']);
      expect(sway.lists['3'], ['HDMI-A-1', 'eDP-1', 'DP-1']);
      expect(sway.lists.keys, hasLength(9));
      // One message: nobody else's command comes in between.
      expect(sway.commands, hasLength(1));
      expect(host.note.lists['2'], ['DP-1', 'eDP-1', 'HDMI-A-1']);
    });

    test('a workspace whose screen is gone is born on the next one', () async {
      sway.live = three();
      sway.put('1', 'eDP-1', focus: true);
      await core.apply(ApplyReason.startup);
      // The third screen goes; nothing is declared anew.
      sway.live = home();
      expect(sway.userOpens('3'), 'eDP-1');
      // And it comes back: sway reads the same list from the top.
      sway.live = three();
      sway.open.remove('3');
      expect(sway.userOpens('6'), 'HDMI-A-1');
    });

    test('with one screen on there is nothing to declare', () async {
      sway.live = [_mon('eDP-1', 0)];
      await core.apply(ApplyReason.startup);
      // sway would keep the panel as the first choice when others join.
      expect(sway.commands, isEmpty);
      expect(host.note.lists, isEmpty);
    });

    test('a screen that is connected but off is not one to go to', () async {
      sway.live = [_mon('eDP-1', 0, enabled: false), _mon('DP-1', 1920)];
      env.knownProfiles = [Profile(name: 'Home', monitors: home())];
      await core.apply(ApplyReason.startup);
      expect(sway.commands, isEmpty, reason: 'one screen on');
    });

    test('a workspace with a name beside its number is declared by it too',
        () async {
      sway.put('1:web', 'eDP-1', focus: true);
      await core.apply(ApplyReason.startup);
      expect(sway.lists['1:web'], ['eDP-1', 'DP-1']);
      expect(sway.lists['1'], ['eDP-1', 'DP-1']);
    });

    test('a dry run sends and notes nothing', () async {
      core = build(dryRun: true);
      await core.apply(ApplyReason.outputsChanged);
      expect(sway.commands, isEmpty);
      expect(host.note.lists, isEmpty);
      expect(log.join('\n'), contains('would send: workspace "1" output'));
    });
  });

  group('an older declaration that leads elsewhere', () {
    /// The morning: home, then the office, in one sway session.
    Future<void> homeThenOffice() async {
      sway.put('1', 'eDP-1', focus: true);
      await core.apply(ApplyReason.profileApplied, screensChanged: true);
      sway.live = office();
    }

    test('sway is reloaded, and the workspace is born where it belongs',
        () async {
      await homeThenOffice();
      await core.apply(ApplyReason.profileApplied, screensChanged: true);

      expect(sway.reloads, 1);
      expect(host.reapplied, 1, reason: 'kanshi puts the screens back');
      // What sway has now is the office alone.
      expect(sway.lists['2'], ['eDP-1', 'HDMI-A-1']);
      expect(sway.lists['1'], ['HDMI-A-1', 'eDP-1']);
      sway.open.remove('3');
      expect(sway.userOpens('3'), 'HDMI-A-1');
      expect(log.join('\n'), contains('reloading sway so it forgets'));
    });

    test('without the reload it is born on the screen of the first desk',
        () async {
      // The bug itself, pinned: this is what a declaration alone comes to.
      await homeThenOffice();
      final off = WorkspaceDaemonCore(
        sway: sway,
        env: _NoReload(env),
        host: host,
        log: log.add,
      );
      await off.apply(ApplyReason.profileApplied, screensChanged: true);
      expect(sway.reloads, 0);
      // Home put 3 on the laptop; the office wants it on the left monitor.
      expect(sway.userOpens('3'), 'eDP-1');
      expect(log.join('\n'), contains('switched off'));
    });

    test('coming back to a desk seen before needs no reload', () async {
      await homeThenOffice();
      await core.apply(ApplyReason.profileApplied, screensChanged: true);
      expect(sway.reloads, 1);
      // Undocked, then the office again.
      sway.live = [_mon('eDP-1', 0)];
      await core.apply(ApplyReason.profileApplied, screensChanged: true);
      sway.live = office();
      await core.apply(ApplyReason.profileApplied, screensChanged: true);
      expect(sway.reloads, 1);
    });

    test('not when kanshi could not put the screens back', () async {
      await homeThenOffice();
      host.canReapply = false;
      await core.apply(ApplyReason.profileApplied, screensChanged: true);
      expect(sway.reloads, 0);
      expect(log.join('\n'), contains('no kanshictl'));
      // It still declares: the fallbacks and the moves are worth having.
      expect(sway.lists['1'], containsAllInOrder(['eDP-1', 'HDMI-A-1']));
    });

    test('at most three times a minute', () async {
      final t0 = DateTime(2026, 12, 17, 9);
      sway.put('1', 'eDP-1', focus: true);
      var live = home();
      for (var i = 0; i < 6; i++) {
        sway.live = live;
        await core.apply(ApplyReason.profileApplied,
            screensChanged: true, now: t0.add(Duration(seconds: i)));
        live = live.first.id == 'eDP-1' ? office() : home();
      }
      expect(sway.reloads, DeclaredNote.reloadCeiling);
      expect(log.join('\n'), contains('3 times within a minute'));
      // A minute later it may again.
      sway.live = live;
      await core.apply(ApplyReason.profileApplied,
          screensChanged: true, now: t0.add(const Duration(seconds: 90)));
      expect(sway.reloads, DeclaredNote.reloadCeiling + 1);
    });

    test('a reload that does not reach sway leaves the note as it was',
        () async {
      await homeThenOffice();
      final before = host.note.lists['1'];
      sway.reloadWorks = false;
      await core.apply(ApplyReason.profileApplied, screensChanged: true);
      expect(host.note.lists['1'], before);
      expect(host.reapplied, 0);
    });

    test('a dry run says it would reload and does not', () async {
      await homeThenOffice();
      core = build(dryRun: true);
      await core.apply(ApplyReason.profileApplied, screensChanged: true);
      expect(sway.reloads, 0);
      expect(log.join('\n'), contains('would reload sway'));
    });

    test('the screens may come back different after the reload', () async {
      await homeThenOffice();
      // kanshi switches the panel off at this desk once it is asked again.
      host.onReapply = () => sway.live = [
            _mon('HDMI-A-1', 0),
            _mon('eDP-1', 1920, enabled: false),
          ];
      await core.apply(ApplyReason.profileApplied, screensChanged: true);
      expect(sway.reloads, 1);
      // One screen on: nothing declared for a panel that is off.
      expect(sway.lists, isEmpty);
    });
  });

  group('sway forgetting on its own', () {
    test('a reload somebody else caused voids the note', () async {
      await core.apply(ApplyReason.startup);
      expect(host.note.lists, isNotEmpty);
      await core.swayForgot();
      expect(host.note.lists, isEmpty);
    });

    test('the reload this helper sent does not', () async {
      sway.put('1', 'eDP-1', focus: true);
      await core.apply(ApplyReason.profileApplied, screensChanged: true);
      sway.live = office();
      await core.apply(ApplyReason.profileApplied, screensChanged: true);
      expect(sway.reloads, 1);
      // The `reload` event that answers it arrives afterwards.
      await core.swayForgot();
      expect(host.note.lists['1'], ['HDMI-A-1', 'eDP-1'],
          reason: 'what was declared since the reload is what sway has');
      // The next one is somebody else's again.
      await core.swayForgot();
      expect(host.note.lists, isEmpty);
    });
  });

  group('moving', () {
    test('only what is open and stands elsewhere, and the focus comes back',
        () async {
      sway.live = three();
      sway
        ..put('1', 'eDP-1')
        ..put('2', 'eDP-1')
        ..put('6', 'eDP-1', focus: true);
      await core.apply(ApplyReason.profileApplied, screensChanged: true);

      expect(await sway.workspaceOutputs(),
          containsPair(2, 'DP-1'));
      expect(await sway.workspaceOutputs(), containsPair(6, 'HDMI-A-1'));
      expect(await sway.workspaceOutputs(), containsPair(1, 'eDP-1'));
      expect(sway.focused, '6');
      // Nothing was created by walking numbers nobody had open.
      expect(sway.open.keys.toSet(), {'1', '2', '6'});
      final first = sway.commands.first;
      expect(first, contains('workspace --no-auto-back-and-forth number 2'));
      expect(first, isNot(contains('number 9')));
    });

    test('a save — the same screens — declares and moves nothing', () async {
      sway
        ..put('1', 'eDP-1')
        ..put('2', 'eDP-1', focus: true);
      await core.apply(ApplyReason.profileApplied);
      expect(sway.commands.single, isNot(contains('move workspace')));
      expect(await sway.workspaceOutputs(), containsPair(2, 'eDP-1'));
    });

    test('a screen left with another one\'s empty workspace shows its own',
        () async {
      // 2 stands on the laptop, alone there, and belongs on the monitor,
      // which shows an empty 3. Moving 2 away makes sway give the laptop the
      // lowest free number — 1 is free, and it is the laptop's own, so this
      // desk comes out right. Put 1 on the monitor to make sway pick wrongly.
      sway
        ..put('1', 'DP-1', windows: false)
        ..put('2', 'eDP-1', focus: true);
      await core.apply(ApplyReason.outputsChanged);
      // 1 was moved home to the laptop, 2 to the monitor.
      expect(await sway.workspaceOutputs(), containsPair(1, 'eDP-1'));
      expect(await sway.workspaceOutputs(), containsPair(2, 'DP-1'));
      for (final screen in sway.shown.entries) {
        final number = int.parse(screen.value);
        expect(core.plan!.map[number], screen.key,
            reason: '${screen.key} shows ${screen.value}');
      }
    });

    test('a workspace the user moved by hand is declared and left', () async {
      sway
        ..put('1', 'eDP-1', focus: true)
        ..put('2', 'DP-1');
      await core.apply(ApplyReason.startup);
      // $mod+Shift+arrow: 2 goes to the laptop, against the plan.
      sway.open['2'] = (output: 'eDP-1', windows: true);
      expect(core.noteMove(2, 'eDP-1'), isTrue);
      await core.apply(ApplyReason.outputsChanged);
      expect(await sway.workspaceOutputs(), containsPair(2, 'eDP-1'));
    });
  });

  group('a config that still declares the workspaces itself', () {
    test('keeps the helper on the fixed lists, so the two agree', () async {
      env.staticBindings = true;
      sway.put('1', 'eDP-1', focus: true);
      // The fixed scheme speaks the older dialect; FakeDesk does not know it,
      // which is the point: nothing of the new scheme may be sent.
      await expectLater(
        core.apply(ApplyReason.startup),
        throwsA(isA<StateError>().having(
            (e) => e.message, 'command', contains("workspace 1 output '"))),
      );
      expect(host.note.lists, isEmpty);
    });
  });
}

/// The same environment with reloading sway switched off in the settings.
class _NoReload implements DaemonEnvironment {
  _NoReload(this._inner);
  final FakeEnvironment _inner;

  @override
  Future<AppSettings> settings() async =>
      (await _inner.settings())..workspaceReloadsSway = false;

  @override
  Future<List<Profile>> profiles() => _inner.profiles();

  @override
  Future<String?> markedProfile() => _inner.markedProfile();

  @override
  Future<bool> configDeclaresWorkspaces() => _inner.configDeclaresWorkspaces();
}
