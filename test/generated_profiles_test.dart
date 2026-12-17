// The profiles the app derives from the setups: a screen alone, and one
// screen more. They have to be in the file, last, and nowhere in the app.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kanshi_gui/domain/generated_profiles.dart';
import 'package:kanshi_gui/models/monitor_tile_data.dart';
import 'package:kanshi_gui/models/profiles.dart';
import 'package:kanshi_gui/services/config_service.dart';
import 'package:kanshi_gui/services/kanshi_config_parser.dart';
import 'package:kanshi_gui/services/kanshi_config_writer.dart';

MonitorTileData _mon(String id, double x,
        {bool enabled = true, String? descriptor}) =>
    MonitorTileData(
      id: id,
      manufacturer: 'Panel $id',
      edidDescriptor: descriptor ?? 'Make $id Serial$id',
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

/// Docked: the panel is switched off, two monitors are on.
Profile docked() => Profile(name: 'Desk', monitors: [
      _mon('eDP-1', 0, enabled: false),
      _mon('DP-1', 0),
      _mon('DP-2', 1920),
    ]);

void main() {
  workspaceListsSpanEverySetup();
  group('a screen alone', () {
    test('every screen of a setup gets a profile that switches it on', () {
      final out = renderGeneratedProfiles([docked()],
          alone: true, askNewScreen: false);
      // The panel the docked setup switches off is the one that matters.
      expect(out, contains('    output "Make eDP-1 SerialeDP-1" enable'));
      expect(out, contains('    output "Make DP-1 SerialDP-1" enable'));
      expect(aloneProfilePrefix.allMatches(out), hasLength(3));
      expect(out, startsWith(generatedMarker));
      expect(out, isNot(contains(newScreenProfilePrefix)));
    });

    test('not for a screen that has a setup of its own', () {
      final out = renderGeneratedProfiles([
        docked(),
        Profile(name: 'Laptop', monitors: [_mon('eDP-1', 0)]),
      ], alone: true, askNewScreen: false);
      expect(out, isNot(contains('"Make eDP-1 SerialeDP-1" enable')));
      expect(aloneProfilePrefix.allMatches(out), hasLength(2));
    });

    test('a screen without a description is named by its connector', () {
      final out = renderGeneratedProfiles([
        Profile(name: 'A', monitors: [
          _mon('eDP-1', 0, descriptor: ''),
          _mon('DP-1', 1920),
        ]),
      ], alone: true, askNewScreen: false);
      expect(out, contains("    output 'eDP-1' enable"));
    });

    test('the same setups give the same text, whatever their order', () {
      final a = renderGeneratedProfiles([
        docked(),
        Profile(name: 'Other', monitors: [_mon('HDMI-A-1', 0), _mon('DP-9', 9)]),
      ], alone: true, askNewScreen: true);
      final b = renderGeneratedProfiles([
        docked(),
        Profile(name: 'Other', monitors: [_mon('HDMI-A-1', 0), _mon('DP-9', 9)]),
      ], alone: true, askNewScreen: true);
      expect(a, b);
    });
  });

  group('one screen more', () {
    test('each setup gets its screens, a wildcard and the helper', () {
      final out = renderGeneratedProfiles([docked()],
          alone: false, askNewScreen: true);
      final block = out.substring(out.indexOf('profile '));
      expect(block.split('\n').map((l) => l.trim()).toList(), [
        startsWith("profile '$newScreenProfilePrefix"),
        // No directives: nothing about the known screens changes.
        'output "Make DP-1 SerialDP-1"',
        'output "Make DP-2 SerialDP-2"',
        'output "Make eDP-1 SerialeDP-1"',
        'output *',
        'exec kanshi-gui-workspaced --new-display',
        '}',
        '',
      ]);
    });

    test('two setups of the same screens ask once', () {
      final out = renderGeneratedProfiles([
        docked(),
        Profile(name: 'Desk, panel on', monitors: [
          _mon('eDP-1', 3840),
          _mon('DP-1', 0),
          _mon('DP-2', 1920),
        ]),
      ], alone: false, askNewScreen: true);
      expect(newScreenProfilePrefix.allMatches(out), hasLength(1));
    });

    test('nothing at all when both are off, or there are no setups', () {
      expect(
          renderGeneratedProfiles([docked()],
              alone: false, askNewScreen: false),
          isEmpty);
      expect(renderGeneratedProfiles([], alone: true, askNewScreen: true),
          isEmpty);
    });
  });

  group('in the app', () {
    final text = '${KanshiConfigWriter.render([docked()])}'
        '${renderGeneratedProfiles([docked()], alone: true, askNewScreen: true)}';

    test('they are not setups', () {
      final read = KanshiConfigParser.parse(text);
      expect(read.map((p) => p.name), ['Desk']);
    });

    test('and not something the app failed to read', () {
      final d = KanshiConfigParser.diagnose(text);
      expect(d.lossDescription, isNull);
      expect(d.profilesInFile, 1);
      expect(d.outputsInFile, 3);
    });
  });

  group('in the file', () {
    late Directory tmp;
    late ConfigService cfg;
    const options = KanshiWriteOptions(
      screenAloneComesOn: true,
      askAboutNewScreen: true,
    );

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('generated_');
      cfg = ConfigService(
        configPath: '${tmp.path}/config',
        backupPrefix: '${tmp.path}/backups/config.bak',
        writeOptions: options,
      );
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    String read() => File('${tmp.path}/config').readAsStringSync();

    test('they come last, so every setup wins over them', () async {
      await cfg.saveProfiles([docked()]);
      final first = read();
      expect(first.indexOf(generatedMarker),
          greaterThan(first.indexOf("profile 'Desk'")));
      // A setup made later is appended to the file — and still precedes them.
      await cfg.saveProfiles([
        docked(),
        Profile(name: 'Laptop', monitors: [_mon('eDP-1', 0)]),
      ]);
      final second = read();
      expect(second.indexOf(generatedMarker),
          greaterThan(second.indexOf("profile 'Laptop'")));
      expect(generatedMarker.allMatches(second), hasLength(1));
      // The laptop has a setup of its own now: its fallback is gone.
      expect(aloneProfilePrefix.allMatches(second), hasLength(2));
    });

    test('a save that changes nothing writes the same bytes', () async {
      await cfg.saveProfiles([docked()]);
      final first = read();
      await cfg.saveProfiles(KanshiConfigParser.parse(first));
      expect(read(), first);
      expect(await cfg.generatedSectionDisagrees([docked()]), isFalse);
    });

    test('what the user wrote around them stays', () async {
      File('${tmp.path}/config').writeAsStringSync('''
# my kanshi config
include ~/.config/kanshi/work.conf

profile handmade {
    output DP-7 enable position 0,0
    exec notify-send hello
}
# a note at the very end
''');
      await cfg.saveProfiles([
        ...KanshiConfigParser.parse(read()),
        docked(),
      ]);
      final out = read();
      expect(out, contains('# my kanshi config'));
      expect(out, contains('include ~/.config/kanshi/work.conf'));
      expect(out, contains('exec notify-send hello'));
      expect(out, contains('# a note at the very end'));
      expect(out.indexOf(generatedMarker),
          greaterThan(out.indexOf("profile 'Desk'")));
      // Twice more: the note does not wander and nothing doubles.
      await cfg.saveProfiles(KanshiConfigParser.parse(out));
      final again = read();
      await cfg.saveProfiles(KanshiConfigParser.parse(again));
      expect(read(), again);
      expect('# a note at the very end'.allMatches(again), hasLength(1));
      expect(generatedMarker.allMatches(again), hasLength(1));
    });

    test('switched off, a save takes them out again', () async {
      await cfg.saveProfiles([docked()]);
      expect(read(), contains(generatedMarker));
      cfg.writeOptions = const KanshiWriteOptions();
      expect(await cfg.generatedSectionDisagrees([docked()]), isTrue);
      // Any change makes the save happen; the section goes with it.
      await cfg.saveProfiles([
        Profile(name: 'Desk', monitors: [
          _mon('eDP-1', 0, enabled: false),
          _mon('DP-1', 0),
          _mon('DP-2', 2000),
        ]),
      ]);
      final out = read();
      expect(out, isNot(contains('kanshi_gui-alone')));
      expect(out, isNot(contains(generatedMarker)));
      expect(out, contains("profile 'Desk'"));
    });

    test('a file from before has none, and that is noticed', () async {
      File('${tmp.path}/config')
          .writeAsStringSync(KanshiConfigWriter.render([docked()]));
      expect(await cfg.generatedSectionDisagrees([docked()]), isTrue);
    });
  });
}

// Kept beside the other "what a save writes" tests: the fixed workspace
// lists have to span every setup also when the file already exists and each
// profile is rendered on its own into it.
void workspaceListsSpanEverySetup() {
  test('without the helper, a save into an existing file names every '
      'screen a workspace could live on', () async {
    final tmp = Directory.systemTemp.createTempSync('homes_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final cfg = ConfigService(
      configPath: '${tmp.path}/config',
      backupPrefix: '${tmp.path}/backups/config.bak',
      writeOptions: const KanshiWriteOptions(injectSwayWorkspaceExec: true),
    );
    final setups = [
      Profile(name: 'Desk', monitors: [_mon('DP-1', 0), _mon('DP-2', 1920)]),
      Profile(name: 'Laptop', monitors: [_mon('eDP-1', 0)]),
    ];
    await cfg.saveProfiles(setups);
    final fresh = File('${tmp.path}/config').readAsStringSync();
    // Move a screen, so the second save edits the file in place.
    await cfg.saveProfiles([
      Profile(name: 'Desk', monitors: [_mon('DP-1', 0), _mon('DP-2', 2000)]),
      setups.last,
    ]);
    final edited = File('${tmp.path}/config').readAsStringSync();
    List<String> bindings(String text) => [
          for (final line in text.split('\n'))
            if (line.trim().startsWith('exec swaymsg workspace ')) line.trim(),
        ];
    expect(bindings(edited), bindings(fresh));
    expect(
      bindings(edited).first,
      allOf(contains('Make DP-1 SerialDP-1'), contains('Make eDP-1 SerialeDP-1')),
    );
  });
}
