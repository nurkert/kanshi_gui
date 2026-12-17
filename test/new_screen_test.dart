// One screen more than a remembered setup: whether there is a question, and
// what the answer turns into.

import 'package:flutter_test/flutter_test.dart';
import 'package:kanshi_gui/domain/generated_profiles.dart';
import 'package:kanshi_gui/domain/mirror_geometry.dart';
import 'package:kanshi_gui/domain/new_screen.dart';
import 'package:kanshi_gui/models/monitor_tile_data.dart';
import 'package:kanshi_gui/models/profiles.dart';
import 'package:kanshi_gui/services/kanshi_config_parser.dart';
import 'package:kanshi_gui/services/kanshi_config_writer.dart';

MonitorTileData _mon(
  String id,
  double x, {
  bool enabled = true,
  String? descriptor,
  double width = 1920,
  double height = 1080,
  double scale = 1.0,
  int rotation = 0,
  double refresh = 60,
  String? label,
}) =>
    MonitorTileData(
      id: id,
      manufacturer: label ?? 'Panel $id',
      edidDescriptor: descriptor ?? 'Make $id Serial$id',
      x: x,
      y: 0,
      width: width,
      height: height,
      scale: scale,
      rotation: rotation,
      refresh: refresh,
      resolution: '',
      orientation: 'landscape',
      enabled: enabled,
    );

/// The desk at home: the laptop, and a monitor on its right.
Profile home() => Profile(name: 'Home', monitors: [
      _mon('eDP-1', 0),
      _mon('DP-1', 1920, width: 2560, height: 1440),
    ]);

/// A projector, as sway reports it the moment it is plugged in.
MonitorTileData projector({bool enabled = true}) => _mon(
      'HDMI-A-1',
      4480,
      enabled: enabled,
      descriptor: 'Epson EB-U05 X4GK7901234',
      label: 'Epson EB-U05 X4GK7901234',
      refresh: 59.94,
    );

List<MonitorTileData> liveWith(MonitorTileData more) =>
    [...home().monitors, more];

String config() => KanshiConfigWriter.render(
      [home()],
      options: const KanshiWriteOptions(
        writeCurrentProfileMarker: true,
        injectSwayWorkspaceExec: true,
        useWorkspaceHelper: true,
        screenAloneComesOn: true,
        askAboutNewScreen: true,
      ),
      withGenerated: true,
    );

void main() {
  group('whether there is a question', () {
    test('one unknown screen on a known desk: yes, shown from the panel', () {
      final found = findNewScreen([home()], liveWith(projector()))!;
      expect(found.base.name, 'Home');
      expect(found.screen.id, 'HDMI-A-1');
      expect(found.source!.id, 'eDP-1');
    });

    test('without a panel, the leftmost screen of the setup is shown', () {
      final desk = Profile(name: 'Desk', monitors: [
        _mon('DP-2', 2560),
        _mon('DP-1', 0),
      ]);
      // sway lists them the other way round and has not arranged them yet.
      final live = [
        _mon('DP-2', 0),
        _mon('DP-1', 1920),
        projector(),
      ];
      expect(findNewScreen([desk], live)!.source!.id, 'DP-1');
    });

    test('a desk some setup describes is kanshi\'s to apply', () {
      final all = Profile(name: 'With projector', monitors: liveWith(projector()));
      expect(findNewScreen([home(), all], liveWith(projector())), isNull);
    });

    test('two unknown screens are not a yes-or-no question', () {
      expect(
        findNewScreen([home()], [...liveWith(projector()), _mon('DP-9', 9000)]),
        isNull,
      );
    });

    test('nor is a screen that is off, or a desk no setup is part of', () {
      expect(findNewScreen([home()], liveWith(projector(enabled: false))),
          isNull);
      expect(findNewScreen([home()], [_mon('DP-7', 0), projector()]), isNull);
      expect(findNewScreen([], liveWith(projector())), isNull);
    });

    test('a screen the setup switches off is not one to show', () {
      final docked = Profile(name: 'Docked', monitors: [
        _mon('eDP-1', 0, enabled: false),
        _mon('DP-1', 0),
      ]);
      final live = [
        _mon('eDP-1', 0, enabled: false),
        _mon('DP-1', 0),
        projector(),
      ];
      expect(findNewScreen([docked], live)!.source!.id, 'DP-1');
    });
  });

  group('the answer becomes a setup', () {
    NewScreen found() => findNewScreen([home()], liveWith(projector()))!;

    test('extend: the desk as remembered, the new screen on its right', () {
      final out = addNewScreenSetup(
        config(),
        found: found(),
        answer: NewScreenAnswer.extend,
        name: 'Home + Epson EB-U05',
        useMirrorLauncher: true,
      )!;
      final setups = KanshiConfigParser.parse(out);
      expect(setups.map((p) => p.name), ['Home', 'Home + Epson EB-U05']);
      final made = setups.last;
      expect(made.monitors.map((m) => m.id),
          containsAll(['eDP-1', 'DP-1', 'HDMI-A-1']));
      final screen = made.monitors.firstWhere((m) => m.id == 'HDMI-A-1');
      // Right of the monitor's right edge (1920 + 2560), overlapping nothing.
      expect(screen.x, 4480);
      expect(screen.enabled, isTrue);
      expect(screen.mirrorOf, isNull);
      expect(screen.edidDescriptor, 'Epson EB-U05 X4GK7901234');
      expect(screen.refresh, closeTo(59.94, 0.001));
      // The known screens are exactly as remembered.
      expect(made.monitors.firstWhere((m) => m.id == 'DP-1').x, 1920);
      // kanshi matches the new screen by what it is, not where it is plugged.
      expect(out, contains('output "Epson EB-U05 X4GK7901234" enable'));
      expect(out, isNot(contains('wl-mirror')));
      expect(out, isNot(contains('kanshi-gui-mirror')));
    });

    test('the copy places its own workspaces and names itself', () {
      final out = addNewScreenSetup(
        config(),
        found: found(),
        answer: NewScreenAnswer.extend,
        name: 'Home + Epson EB-U05',
        useMirrorLauncher: true,
      )!;
      final block = out.substring(out.indexOf("profile 'Home + Epson"));
      // The helper works the placement out from the setup it finds.
      expect(block, contains('exec kanshi-gui-workspaced --from-kanshi'));
      // Not the lines that describe two screens' worth of workspaces.
      expect(block, isNot(contains('# Workspaces')));
      expect(block,
          contains('exec echo "Home + Epson EB-U05" > ~/.current_kanshi_profile'));
      expect('.current_kanshi_profile'.allMatches(block), hasLength(1));
      // The original is untouched.
      final original =
          out.substring(out.indexOf("profile 'Home'"), out.indexOf("profile 'Home + "));
      expect(original, contains('# Workspaces 1 to 9'));
      expect(original, contains('exec echo "Home" > ~/.current_kanshi_profile'));
    });

    test('mirror: out of the pointer\'s reach, noted and started', () {
      final out = addNewScreenSetup(
        config(),
        found: found(),
        answer: NewScreenAnswer.mirror,
        name: 'Home + Epson EB-U05 (mirrored)',
        useMirrorLauncher: true,
        mirrorScaling: 'fill',
      )!;
      final made = KanshiConfigParser.parse(out).last;
      final screen = made.monitors.firstWhere((m) => m.id == 'HDMI-A-1');
      expect(screen.mirrorOf, 'eDP-1');
      expect(screen.x, 4480 + MirrorGeometry.pointerGap);
      expect(out, contains('exec kanshi-gui-mirror "HDMI-A-1" "eDP-1" fill'));
    });

    test('without the launcher it starts wl-mirror itself', () {
      final out = addNewScreenSetup(
        config(),
        found: found(),
        answer: NewScreenAnswer.mirror,
        name: 'M',
        useMirrorLauncher: false,
        mirrorScaling: 'fit; rm -rf ~',
      )!;
      expect(
        out,
        contains('exec wl-mirror --scaling fit '
            '--fullscreen-output "HDMI-A-1" "eDP-1"'),
      );
    });

    test('the generated section is taken out for the caller to put back', () {
      final out = addNewScreenSetup(
        config(),
        found: found(),
        answer: NewScreenAnswer.extend,
        name: 'N',
        useMirrorLauncher: true,
      )!;
      expect(config(), contains(generatedMarker));
      expect(out, isNot(contains(generatedMarker)));
      expect(out, isNot(contains('kanshi_gui-new-')));
    });

    test('a second screen of a model the setup has goes by its connector', () {
      final twin = Profile(name: 'Twin', monitors: [
        _mon('DP-1', 0, descriptor: 'Acme U27 Unknown'),
      ]);
      final live = [
        _mon('DP-1', 0, descriptor: 'Acme U27 Unknown'),
        _mon('DP-2', 1920, descriptor: 'Acme U27 Unknown'),
      ];
      final out = addNewScreenSetup(
        KanshiConfigWriter.render([twin]),
        found: findNewScreen([twin], live)!,
        answer: NewScreenAnswer.extend,
        name: 'Twin + Acme U27',
        useMirrorLauncher: true,
      )!;
      // kanshi cannot tell the two apart by description.
      expect(out, contains("output 'DP-2' enable"));
    });

    test('a rotated, scaled screen is written as its physical mode', () {
      final tall = _mon('HDMI-A-1', 4480,
          width: 1440,
          height: 2560,
          rotation: 90,
          scale: 1.5,
          descriptor: 'Dell U2720Q ABC');
      final out = addNewScreenSetup(
        config(),
        found: findNewScreen([home()], liveWith(tall))!,
        answer: NewScreenAnswer.extend,
        name: 'T',
        useMirrorLauncher: true,
      )!;
      expect(
          out,
          contains('output "Dell U2720Q ABC" enable scale 1.50 '
              'mode 2560x1440@60Hz transform 90 position 4480,0'));
      final back = KanshiConfigParser.parse(out)
          .last
          .monitors
          .firstWhere((m) => m.edidDescriptor == 'Dell U2720Q ABC');
      expect((back.width, back.height, back.rotation), (1440.0, 2560.0, 90));
    });

    test('a setup that is not in the file by name is not guessed at', () {
      expect(
        addNewScreenSetup(
          "profile 'Something else' {\n    output 'eDP-1' enable\n}\n",
          found: found(),
          answer: NewScreenAnswer.extend,
          name: 'N',
          useMirrorLauncher: true,
        ),
        isNull,
      );
    });
  });

  group('what it is called', () {
    test('after the desk and the screen, and unlike any other', () {
      final p = projector();
      expect(newScreenSetupName(home(), p, NewScreenAnswer.extend, ['Home']),
          'Home + Epson EB-U05');
      expect(
          newScreenSetupName(home(), p, NewScreenAnswer.mirror, ['Home']),
          'Home + Epson EB-U05 (mirrored)');
      expect(
        newScreenSetupName(home(), p, NewScreenAnswer.extend,
            ['Home', 'Home + Epson EB-U05']),
        'Home + Epson EB-U05 2',
      );
    });

    test('a screen that says nothing about itself goes by its port', () {
      expect(screenLabel(_mon('DP-3', 0, label: '')), 'DP-3');
    });

    test('a name with an apostrophe still reads back', () {
      final out = addNewScreenSetup(
        config(),
        found: findNewScreen([home()], liveWith(projector()))!,
        answer: NewScreenAnswer.extend,
        name: "Nico's desk + beamer",
        useMirrorLauncher: true,
      )!;
      expect(KanshiConfigParser.parse(out).last.name, "Nico's desk + beamer");
    });
  });
}
