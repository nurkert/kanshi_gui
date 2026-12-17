import 'dart:async';

import 'package:kanshi_gui/domain/workspace_declared.dart';
import 'package:kanshi_gui/models/monitor_tile_data.dart';
import 'package:kanshi_gui/services/workspace_daemon_core.dart';

/// A sway that keeps the three things the placement depends on and that a
/// command recorder cannot show: which screens each workspace was declared
/// for (appended, never cleared, until a reload), which workspace each screen
/// shows, and what sway does on its own when a workspace leaves a screen.
///
/// Modelled on sway 1.12:
///
///  * `workspace <name> output A B …` appends A, B to that name's list.
///  * A workspace that does not exist is created on the first screen of its
///    list that is on, else on the screen with the focus.
///  * `move workspace to output X` moves the focused workspace. The screen it
///    left shows another of its workspaces, or — with none left — a new one
///    with the lowest free number. An empty workspace that is no longer shown
///    is collected.
///  * `reload` empties every list.
class FakeDesk implements SwayConnection {
  FakeDesk({required this.live});

  List<MonitorTileData> live;

  /// name → (screen, has windows), in creation order.
  final Map<String, ({String output, bool windows})> open = {};

  /// screen → the workspace it shows.
  final Map<String, String> shown = {};
  String? focused;

  /// What sway was told, per workspace name.
  final Map<String, List<String>> lists = {};

  final List<String> commands = [];
  int reloads = 0;

  /// Whether `reload` reaches sway.
  bool reloadWorks = true;

  Set<String> get _on => {
        for (final m in live)
          if (m.enabled) m.id,
      };

  /// Opens [name] with windows on [output] and has that screen show it.
  void put(String name, String output, {bool windows = true, bool focus = false}) {
    open[name] = (output: output, windows: windows);
    shown[output] = name;
    if (focus || focused == null) focused = name;
  }

  /// The user presses the key of a workspace: sway decides where it is born.
  String userOpens(String name) {
    _focus(name);
    return open[name]!.output;
  }

  @override
  Stream<Map<String, dynamic>> events() => const Stream.empty();

  @override
  Future<List<MonitorTileData>> outputs() async => live;

  @override
  Future<Map<int, String>> workspaceOutputs() async => {
        for (final e in open.entries)
          if (_number(e.key) > 0) _number(e.key): e.value.output,
      };

  @override
  Future<int?> focusedWorkspace() async {
    final f = focused;
    return f == null || _number(f) < 1 ? null : _number(f);
  }

  @override
  Future<List<OpenWorkspace>> workspaces() async => [
        for (final e in open.entries)
          OpenWorkspace(
            number: _number(e.key),
            name: e.key,
            output: e.value.output,
            visible: shown[e.value.output] == e.key,
            focused: focused == e.key,
            empty: !e.value.windows,
          ),
      ];

  @override
  Future<bool> run(String command) async {
    commands.add(command);
    for (final part in command.split(';')) {
      if (!_step(part.trim())) return false;
    }
    return true;
  }

  bool _step(String part) {
    if (part == 'reload') {
      if (!reloadWorks) return false;
      lists.clear();
      reloads++;
      return true;
    }
    final declared =
        RegExp(r'^workspace "([^"]+)" output (.+)$').firstMatch(part);
    if (declared != null) {
      lists.putIfAbsent(declared.group(1)!, () => []).addAll([
        for (final m in RegExp(r'"([^"]+)"').allMatches(declared.group(2)!))
          m.group(1)!,
      ]);
      return true;
    }
    final byNumber =
        RegExp(r'^workspace --no-auto-back-and-forth number (\d+)$')
            .firstMatch(part);
    if (byNumber != null) {
      final number = int.parse(byNumber.group(1)!);
      final existing = open.keys.where((n) => _number(n) == number);
      _focus(existing.isEmpty ? '$number' : existing.first);
      return true;
    }
    final byName =
        RegExp(r'^workspace --no-auto-back-and-forth "([^"]+)"$')
            .firstMatch(part);
    if (byName != null) {
      _focus(byName.group(1)!);
      return true;
    }
    final focusOutput = RegExp(r'^focus output "([^"]+)"$').firstMatch(part);
    if (focusOutput != null) {
      final ws = shown[focusOutput.group(1)!];
      if (ws != null) focused = ws;
      return true;
    }
    final move =
        RegExp(r'''^move workspace to output ["']?(.*?)["']?$''').firstMatch(part);
    if (move != null) {
      _move(move.group(1)!);
      return true;
    }
    throw StateError('FakeDesk does not know: $part');
  }

  void _focus(String name) {
    if (!open.containsKey(name)) {
      open[name] = (output: _birthplace(name), windows: false);
    }
    final output = open[name]!.output;
    final was = shown[output];
    shown[output] = name;
    focused = name;
    if (was != null && was != name) _collect(was);
  }

  void _move(String target) {
    final name = focused;
    if (name == null || !_on.contains(target)) return;
    final ws = open[name]!;
    final from = ws.output;
    if (from == target) return;
    open[name] = (output: target, windows: ws.windows);
    final was = shown[target];
    shown[target] = name;
    if (was != null) _collect(was);
    // The screen it left: another of its workspaces, or a new one.
    final left = open.entries.where((e) => e.value.output == from);
    if (left.isNotEmpty) {
      shown[from] = left.first.key;
    } else {
      var fresh = 1;
      while (open.keys.any((n) => _number(n) == fresh)) {
        fresh++;
      }
      open['$fresh'] = (output: from, windows: false);
      shown[from] = '$fresh';
    }
  }

  /// An empty workspace no screen shows any more is gone.
  void _collect(String name) {
    final ws = open[name];
    if (ws == null || ws.windows) return;
    if (shown.containsValue(name) || focused == name) return;
    open.remove(name);
  }

  String _birthplace(String name) {
    for (final screen in lists[name] ?? const <String>[]) {
      if (_on.contains(screen)) return screen;
    }
    final here = focused == null ? null : open[focused]?.output;
    return here ?? _on.first;
  }

  static int _number(String name) =>
      int.tryParse(RegExp(r'^\d+').stringMatch(name) ?? '') ?? -1;
}

/// The note and the way back after a reload, in memory.
class FakePlacementHost implements PlacementHost {
  FakePlacementHost({this.canReapply = true});

  DeclaredNote note = DeclaredNote();
  bool canReapply;
  int reapplied = 0;

  /// Runs when kanshi is told to put the screens back.
  void Function()? onReapply;

  @override
  Future<DeclaredNote> loadDeclared() async => DeclaredNote(
        lists: {
          for (final e in note.lists.entries) e.key: [...e.value],
        },
        reloads: [...note.reloads],
      );

  @override
  Future<void> storeDeclared(DeclaredNote stored) async => note = stored;

  @override
  Future<bool> canReapplyDisplays() async => canReapply;

  @override
  Future<void> reapplyDisplays() async {
    reapplied++;
    onReapply?.call();
  }

  @override
  Future<void> wait(Duration duration) async {}
}
