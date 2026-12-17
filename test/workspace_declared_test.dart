// The pure half of placing the workspaces for the screens that are on: the
// note of what sway was told, the commands, and the lines a profile carries
// in the kanshi config to say what its placement comes to.

import 'package:flutter_test/flutter_test.dart';
import 'package:kanshi_gui/domain/kanshi/kanshi_document.dart';
import 'package:kanshi_gui/domain/workspace_declared.dart';

OpenWorkspace _ws(String name, String output,
        {bool visible = false, bool focused = false, bool empty = false}) =>
    OpenWorkspace(
      number: int.tryParse(RegExp(r'^\d+').stringMatch(name) ?? '') ?? -1,
      name: name,
      output: output,
      visible: visible,
      focused: focused,
      empty: empty,
    );

void main() {
  group('the note', () {
    test('the first screen told leads until sway reads its config', () {
      final note = DeclaredNote();
      final two = {
        '2': ['DP-2', 'DP-1'],
      };
      expect(note.misleads(two, {'DP-1', 'DP-2'}), isFalse);
      note.add(two);
      expect(note.misleads(two, {'DP-1', 'DP-2'}), isFalse);
      // Another screen between them: 2 belongs there now, but sway has it
      // after DP-2.
      final three = {
        '2': ['DP-3', 'DP-1', 'DP-2'],
      };
      final on = {'DP-1', 'DP-2', 'DP-3'};
      expect(note.misleads(three, on), isTrue);
      note.add(three);
      expect(note.misleads(three, on), isTrue);
      expect(note.lists['2'], ['DP-2', 'DP-1', 'DP-3']);
      // Back to two, nothing is wrong; with the one that led gone, DP-1
      // leads where DP-3 is wanted.
      expect(note.misleads(two, {'DP-1', 'DP-2'}), isFalse);
      expect(note.misleads(three, {'DP-1', 'DP-3'}), isTrue);
      note.clear();
      note.add(three);
      expect(note.misleads(three, on), isFalse);
    });

    test('is of one sway only, and survives being written down', () {
      final note = DeclaredNote()
        ..add({
          '1:web': ['DP-1', 'eDP-1'],
          '2': ['eDP-1'],
        });
      expect(note.mayReload(DateTime(2026, 12, 17, 9)), isTrue);
      final text = note.serialise('/run/user/1000/sway-ipc.a.sock');
      final back = DeclaredNote.parse(text, '/run/user/1000/sway-ipc.a.sock');
      expect(back.lists, note.lists);
      expect(back.reloads, note.reloads);
      // Another session's note says nothing about this one.
      expect(DeclaredNote.parse(text, '/run/user/1000/sway-ipc.b.sock').lists,
          isEmpty);
      expect(DeclaredNote.parse(null, 'x').lists, isEmpty);
      expect(DeclaredNote.parse('garbage', 'x').lists, isEmpty);
    });

    test('sway is not reloaded again and again', () {
      final note = DeclaredNote();
      final t0 = DateTime(2026, 12, 17, 9);
      for (var i = 0; i < 3; i++) {
        expect(note.mayReload(t0.add(Duration(seconds: i))), isTrue);
      }
      expect(note.mayReload(t0.add(const Duration(seconds: 5))), isFalse);
      // What sway forgets at a reload is not when that was.
      note.clear();
      expect(note.mayReload(t0.add(const Duration(seconds: 5))), isFalse);
      expect(note.mayReload(t0.add(DeclaredNote.reloadWindow)), isTrue);
    });
  });

  group('the commands', () {
    test('fallbacks follow the order of the screens', () {
      final lists = withFallbacks({2: 'C'}, ['A', 'B', 'C']);
      expect(lists['2'], ['C', 'A', 'B']);
      final sent = placingCommands(lists,
          on: {'A', 'B', 'C'}, open: const [], move: true);
      expect(sent.commands, ['workspace "2" output "C" "A" "B"']);
      expect(sent.moved, isEmpty);
    });

    test('an open workspace elsewhere is moved and the focus comes back', () {
      final sent = placingCommands(
        {
          '1': ['B', 'A'],
        },
        on: {'A', 'B'},
        open: [_ws('1', 'A', visible: true, focused: true)],
        move: true,
      );
      expect(sent.commands, [
        'workspace "1" output "B" "A"',
        'workspace --no-auto-back-and-forth number 1',
        'move workspace to output "B"',
        'workspace --no-auto-back-and-forth number 1',
      ]);
      expect(sent.moved, [1]);
    });

    test('a name that cannot be one argument is never sent', () {
      expect(swayQuoted('1:web'), '"1:web"');
      expect(swayQuoted('a"b'), isNull);
      expect(swayQuoted(r'a\b'), isNull);
      expect(swayQuoted('a\nb'), isNull);
      final lists = withOpenNames({
        '1': ['A', 'B'],
      }, [
        _ws('1:we"b', 'A'),
      ]);
      expect(lists.keys, ['1']);
      // The workspace is still reached, by its number.
      final sent = placingCommands(
        {
          '1': ['B', 'A'],
        },
        on: {'A', 'B'},
        open: [_ws('1:we"b', 'A', visible: true, focused: true)],
        move: true,
      );
      expect(sent.commands.join('\n'), isNot(contains('we"b')));
      expect(sent.moved, [1]);
    });

    test('a screen showing another one\'s empty workspace shows its own', () {
      final lists = withFallbacks(
          {1: 'A', 2: 'B', 3: 'C', 4: 'A', 5: 'B', 6: 'C'}, ['A', 'B', 'C']);
      List<String> own(List<OpenWorkspace> open) => showingOwnCommands(lists,
          shown: ['A', 'B', 'C'], on: {'A', 'B', 'C'}, open: open, count: 6);
      // sway gave B the empty workspace 1, which is A's: B shows its lowest
      // own one, and the focus goes back to where it was.
      expect(
        own([
          _ws('4', 'A', visible: true, focused: true),
          _ws('1', 'B', visible: true, empty: true),
          _ws('3', 'C', visible: true, empty: true),
        ]),
        [
          'focus output "B"',
          'workspace --no-auto-back-and-forth number 2',
          'workspace --no-auto-back-and-forth number 4',
        ],
      );
      // Every screen shows one of its own, or one with windows: nothing.
      expect(
        own([
          _ws('1', 'A', visible: true, focused: true, empty: true),
          _ws('4', 'B', visible: true),
          _ws('3', 'C', visible: true, empty: true),
        ]),
        isEmpty,
      );
    });

    test('a screen with no workspace of its own shows one past the last', () {
      // Everything on A: B and C show the numbers after the placed ones.
      final lists = withFallbacks({1: 'A', 2: 'A', 3: 'A'}, ['A', 'B', 'C']);
      final sent = showingOwnCommands(
        lists,
        shown: ['A', 'B', 'C'],
        on: {'A', 'B', 'C'},
        open: [
          _ws('1', 'A', visible: true),
          _ws('2', 'B', visible: true, focused: true, empty: true),
          _ws('9', 'C', visible: true, empty: true),
        ],
        count: 3,
      );
      expect(sent, [
        'focus output "B"',
        'workspace --no-auto-back-and-forth number 5',
        'focus output "B"',
      ]);
    });

    test('sway\'s reply is read: empty means no window, floating included',
        () {
      final tiled = OpenWorkspace.fromJson({
        'num': 3,
        'name': '3',
        'output': 'DP-1',
        'visible': true,
        'focused': false,
        'representation': 'H[foot]',
        'focus': [12],
      })!;
      expect(tiled.empty, isFalse);
      final floating = OpenWorkspace.fromJson({
        'num': 4,
        'name': '4',
        'output': 'DP-1',
        'representation': '',
        'focus': [13],
      })!;
      expect(floating.empty, isFalse);
      final nothing = OpenWorkspace.fromJson({
        'num': 5,
        'name': '5',
        'output': 'DP-1',
        'representation': null,
        'focus': <int>[],
      })!;
      expect(nothing.empty, isTrue);
      expect(OpenWorkspace.fromJson({'name': '', 'output': 'DP-1'}), isNull);
    });
  });

  group('the lines in the config', () {
    final lines = placementCommentLines(
      rule: 'round robin, left to right',
      map: {1: 'eDP-1', 2: 'DP-1', 3: 'eDP-1', 4: 'DP-1'},
      screens: ['eDP-1', 'DP-1'],
      label: (id) => id == 'DP-1' ? 'Acme "Wide" 34\nX' : id,
    );

    test('say which workspaces go on which screen', () {
      expect(lines, [
        '# Workspaces 1 to 4: round robin, left to right',
        '#   1 3 on "eDP-1"',
        // A label cannot end the comment or the quotes around it.
        '#   2 4 on "Acme \'Wide\' 34 X"',
      ]);
      expect(lines.every(isPlacementComment), isTrue);
    });

    test('a comment of the user\'s is never taken for one', () {
      for (final theirs in [
        '# Workspaces are placed by hand here',
        '# my desk at home',
        '#   1 3 on the left',
        '# 1 3 on "eDP-1"',
      ]) {
        expect(isPlacementComment(theirs), isFalse, reason: theirs);
      }
    });

    test('a save replaces them instead of adding a second copy', () {
      const before = '''
profile 'Home' {
    # mine, about the panel
    output 'eDP-1' enable
    # Workspaces 1 to 4: a block per screen, left to right
    #   1 2 on "eDP-1"
    #   3 4 on "DP-1"
    exec kanshi-gui-workspaced --from-kanshi
    # mine, at the end
}
''';
      final doc = KanshiDocument.parse(before);
      final fresh = KanshiDocument.parse('''
profile 'Home' {
    output 'eDP-1' enable
${lines.map((l) => '    $l').join('\n')}
    exec kanshi-gui-workspaced --from-kanshi
}
''').doc.nodes.single.children;
      expect(doc.replaceManagedChildren('Home', fresh), isTrue);
      final out = doc.render();
      expect('# Workspaces'.allMatches(out), hasLength(1));
      expect(out, contains('round robin'));
      expect(out, isNot(contains('a block per screen')));
      expect(out, contains('# mine, about the panel'));
      expect(out, contains('# mine, at the end'));
      // And again: nothing accumulates.
      final again = KanshiDocument.parse(out)
        ..replaceManagedChildren('Home', fresh);
      expect(again.render(), out);
    });
  });
}
