// The two switches for a desk nobody set up, as the user sees them — and
// what the app does to the file and to sway's workspaces behind them.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kanshi_gui/domain/generated_profiles.dart';
import 'package:kanshi_gui/models/monitor_tile_data.dart';
import 'package:kanshi_gui/models/profiles.dart';
import 'package:kanshi_gui/services/app_settings.dart';
import 'package:kanshi_gui/services/config_service.dart';
import 'package:kanshi_gui/services/kanshi_config_writer.dart';
import 'package:kanshi_gui/services/workspace_daemon.dart';
import 'package:kanshi_gui/state/kanshi_controller.dart';
import 'package:kanshi_gui/widgets/advanced_sheet.dart';

import 'fakes/fake_mirror_runner.dart';
import 'fakes/fake_monitor_service.dart';
import 'fakes/fake_process_runner.dart';

MonitorTileData _mon(String id, double x) => MonitorTileData(
      id: id,
      manufacturer: 'Panel $id',
      edidDescriptor: 'Make $id Serial$id',
      x: x,
      y: 0,
      width: 1920,
      height: 1080,
      rotation: 0,
      refresh: 60,
      resolution: '1920x1080',
      orientation: 'landscape',
    );

const _helper = 'kanshi-gui-workspaced';
const _alone = 'A screen on its own always comes on';
const _ask = 'Ask about a screen I have not set up';

void main() {
  late Directory tmp;
  late KanshiController c;
  late AppSettings settings;
  late FakeProcessRunner runner;
  late FakeMonitorService monitors;

  Future<void> start(
    WidgetTester tester, {
    required bool helperInstalled,
    bool helperSwitchedOn = false,
    WorkspaceManagementMode mode = WorkspaceManagementMode.off,
    String? existing,
  }) async {
    await tester.runAsync(() async {
      tmp = Directory.systemTemp.createTempSync('unknown_desks_');
      final unit = File('${tmp.path}/${WorkspaceDaemon.unit}')
        ..writeAsStringSync('[Unit]\n');
      monitors = FakeMonitorService(
        writeOptions: KanshiWriteOptions.swayDefaults,
        outputs: [_mon('eDP-1', 0), _mon('DP-1', 1920)],
      );
      runner = FakeProcessRunner(
        installed: {if (helperInstalled) _helper, 'systemctl'},
        responses: {
          'systemctl --user is-enabled ${WorkspaceDaemon.unit}': ProcessResult(
              0, 0, helperSwitchedOn ? 'enabled\n' : 'disabled\n', ''),
        },
      );
      settings = AppSettings(filePath: '${tmp.path}/s.json')
        ..workspaceManagement = mode;
      c = KanshiController(
        monitors: monitors,
        config: ConfigService(
          configPath: '${tmp.path}/kanshi/config',
          backupPrefix: '${tmp.path}/backups/config.bak',
          writeOptions: monitors.writeOptions,
        ),
        mirrorRunner: FakeMirrorRunner(),
        processRunner: runner,
        workspaceDaemon:
            WorkspaceDaemon(runner: runner, searchPaths: [unit.path]),
      );
      c.applyStartupSettings(settings);
      if (existing != null) {
        File('${tmp.path}/kanshi/config')
          ..createSync(recursive: true)
          ..writeAsStringSync(existing);
      }
      await c.init();
      // A first launch keeps its setup in memory until something saves it.
      if (existing == null) await c.config.saveProfiles(c.profiles.toList());
    });
    addTearDown(() {
      c.dispose();
      tmp.deleteSync(recursive: true);
    });
  }

  String config() => File('${tmp.path}/kanshi/config').readAsStringSync();

  Future<void> openSheet(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AdvancedSheet(controller: c, settings: settings),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('both are there, on, and take up room on the screen',
      (tester) async {
    await start(tester, helperInstalled: true);
    await openSheet(tester);
    expect(find.text('Unknown desks'), findsOneWidget);
    for (final title in [_alone, _ask]) {
      final tile = find.widgetWithText(SwitchListTile, title);
      expect(tile, findsOneWidget);
      expect(tester.widget<SwitchListTile>(tile).value, isTrue);
      // In the tree is not on the screen: measure it.
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      final size = tester.getSize(tile);
      expect(size.width, greaterThan(200), reason: title);
      expect(size.height, greaterThan(20), reason: title);
      final text = tester.getRect(find.text(title));
      expect(text.width, greaterThan(100), reason: title);
      expect(tester.getRect(find.byType(AdvancedSheet)).overlaps(text), isTrue,
          reason: title);
    }
  });

  testWidgets('on sway it says, once and quietly, where new work happens',
      (tester) async {
    await start(tester, helperInstalled: true);
    await openSheet(tester);
    final note = find.textContaining('sway-things.org');
    expect(note, findsOneWidget);
    await tester.ensureVisible(note);
    await tester.pumpAndSettle();
    expect(tester.getSize(note).height, greaterThan(10));
  });

  testWidgets('without the helper there is nobody to ask, and no switch',
      (tester) async {
    await start(tester, helperInstalled: false);
    await openSheet(tester);
    expect(find.widgetWithText(SwitchListTile, _alone), findsOneWidget);
    expect(find.widgetWithText(SwitchListTile, _ask), findsNothing);
    // And the file names no program the machine does not have.
    await tester.runAsync(() => c.config.saveProfiles(c.profiles.toList()));
    expect(config(), contains(aloneProfilePrefix));
    expect(config(), isNot(contains(newScreenProfilePrefix)));
    expect(config(), isNot(contains(_helper)));
  });

  testWidgets('a save writes the fallbacks, last in the file', (tester) async {
    await start(tester, helperInstalled: true);
    final text = config();
    expect(text.indexOf(generatedMarker),
        greaterThan(text.lastIndexOf("profile '${c.profiles.last.name}'")));
    expect(text, contains(newScreenCommand));
    // They are not setups.
    expect(c.profiles.map((p) => p.name).where(isGeneratedProfileName),
        isEmpty);
  });

  testWidgets('a config from before gets them at the first launch',
      (tester) async {
    // What 2.4 wrote for this desk: no generated section.
    final before = KanshiConfigWriter.render([
      Profile(name: 'Desk', monitors: [_mon('eDP-1', 0), _mon('DP-1', 1920)]),
    ], options: KanshiWriteOptions.swayDefaults.copyWith(
        injectSwayWorkspaceExec: false));
    expect(before, isNot(contains(generatedMarker)));
    await start(tester, helperInstalled: true, existing: before);
    final text = config();
    expect(text, contains(generatedMarker));
    expect(text.indexOf(generatedMarker),
        greaterThan(text.indexOf("profile 'Desk'")));
    expect(c.profiles.map((p) => p.name), ['Desk']);
  });

  testWidgets('switching one off takes it out of the file and the settings',
      (tester) async {
    await start(tester, helperInstalled: true);
    await openSheet(tester);
    expect(config(), contains(aloneProfilePrefix));
    final tile = find.widgetWithText(SwitchListTile, _alone);
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(tile);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(settings.screenAloneComesOn, isFalse);
    expect(tester.widget<SwitchListTile>(tile).value, isFalse);
    expect(config(), isNot(contains(aloneProfilePrefix)));
    // The other one is untouched.
    expect(config(), contains(newScreenProfilePrefix));
    expect(File('${tmp.path}/s.json').readAsStringSync(),
        contains('"screenAloneComesOn":false'));
  });

  testWidgets('with the helper on, placing the workspaces is the helper\'s',
      (tester) async {
    await start(
      tester,
      helperInstalled: true,
      helperSwitchedOn: true,
      mode: WorkspaceManagementMode.interleaved,
    );
    // The app asked the helper for one pass and declared nothing itself: a
    // second voice would put entries into sway's lists that the helper's
    // note of them does not know.
    expect(
      runner.calls.where((call) => call.first == _helper).toList(),
      anyElement(equals([_helper, '--once', '--move'])),
    );
    expect(monitors.workspaceChainCalls, isEmpty);
    // And the file carries the one line, with the placement in words.
    final text = config();
    expect(text, contains('exec $_helper --from-kanshi'));
    expect(text, isNot(contains('exec swaymsg workspace')));
    expect(text, contains('# Workspaces 1 to 9: round robin, left to right'));
  });

  testWidgets('if the helper cannot run, the app places them itself',
      (tester) async {
    await tester.runAsync(() async {
      tmp = Directory.systemTemp.createTempSync('unknown_desks_');
      final unit = File('${tmp.path}/${WorkspaceDaemon.unit}')
        ..writeAsStringSync('[Unit]\n');
      monitors = FakeMonitorService(
        writeOptions: KanshiWriteOptions.swayDefaults,
        outputs: [_mon('eDP-1', 0), _mon('DP-1', 1920)],
      );
      runner = FakeProcessRunner(
        installed: {_helper, 'systemctl'},
        responses: {
          'systemctl --user is-enabled ${WorkspaceDaemon.unit}':
              ProcessResult(0, 0, 'enabled\n', ''),
          '$_helper --once --move': ProcessResult(0, 1, '', 'no sway socket'),
        },
      );
      settings = AppSettings(filePath: '${tmp.path}/s.json')
        ..workspaceManagement = WorkspaceManagementMode.interleaved;
      c = KanshiController(
        monitors: monitors,
        config: ConfigService(
          configPath: '${tmp.path}/kanshi/config',
          backupPrefix: '${tmp.path}/backups/config.bak',
          writeOptions: monitors.writeOptions,
        ),
        mirrorRunner: FakeMirrorRunner(),
        processRunner: runner,
        workspaceDaemon:
            WorkspaceDaemon(runner: runner, searchPaths: [unit.path]),
      );
      c.applyStartupSettings(settings);
      await c.init();
    });
    addTearDown(() {
      c.dispose();
      tmp.deleteSync(recursive: true);
    });
    expect(monitors.workspaceChainCalls, isNotEmpty);
  });
}
