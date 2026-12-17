// Pure Dart. No Flutter, no dart:io — shared by the app and the helper.

/// Workspace placement as sway itself has to be told it, for the screens
/// that are connected right now.
///
/// This is the second scheme the app knows, and the one it uses whenever the
/// helper is there to carry it out. The first one ([workspaceHomes]) writes a
/// fixed preference list per workspace into the kanshi config, the same list
/// in every setup, because nothing runs after kanshi that could correct it.
/// It is right for most desks and wrong for two nested setups that disagree.
///
/// This one declares what is true for the desk in front of the user, and
/// keeps a note of what sway was told. The note is the point:
///
/// sway appends the screens of each `workspace N output …` to a list it only
/// clears when it reads its config, and opens the workspace on the first
/// screen of the whole list that is on. So once the screens change, a new
/// declaration can come too late — the old one still leads. Over IPC sway
/// does not say what is in its lists, so the helper notes them
/// ([DeclaredNote]). Where they lead elsewhere than the setup wants
/// ([DeclaredNote.misleads]) only a reload of sway helps, and the helper
/// does that, a bounded number of times.
///
/// The design is Sway Things' (`outputs/workspaces.rs`, `outputs/declared.rs`),
/// restated over this app's own plan.
library;

/// The screens of each workspace, most wanted first: connector names, as
/// sway's commands take them. Keyed by the workspace's name.
typedef WorkspaceLists = Map<String, List<String>>;

/// One workspace as `get_workspaces` reports it.
class OpenWorkspace {
  /// sway's `num`: the leading number of the name, or -1 for a name without.
  final int number;
  final String name;

  /// The connector of the screen it is on.
  final String output;

  /// Whether its screen shows it.
  final bool visible;
  final bool focused;

  /// No windows, tiled or floating.
  final bool empty;

  const OpenWorkspace({
    required this.number,
    required this.name,
    required this.output,
    this.visible = false,
    this.focused = false,
    this.empty = true,
  });

  /// Reads one entry of sway's `get_workspaces` reply; null for one without
  /// a name or a screen.
  static OpenWorkspace? fromJson(Map<String, dynamic> json) {
    final name = (json['name'] ?? '').toString();
    final output = (json['output'] ?? '').toString();
    if (name.isEmpty || output.isEmpty) return null;
    final num = json['num'];
    final representation = (json['representation'] ?? '').toString();
    final focus = json['focus'];
    return OpenWorkspace(
      number: num is int ? num : -1,
      name: name,
      output: output,
      visible: json['visible'] == true,
      focused: json['focused'] == true,
      // `representation` covers tiled windows only; `focus` lists every
      // child, floating ones included.
      empty: representation.isEmpty && (focus is! List || focus.isEmpty),
    );
  }
}

/// [value] as one quoted argument of a sway command, or null when it cannot
/// be one.
///
/// sway strips the quotes and then resolves backslash escapes, so a name with
/// a quote or a backslash would arrive as something else; control characters
/// would end the command. Connector names never carry any of these. A
/// workspace name the user chose might, and such a workspace is then reached
/// by its number or left alone.
String? swayQuoted(String value) {
  if (value.isEmpty) return null;
  if (RegExp(r'["\\\x00-\x1f\x7f]').hasMatch(value)) return null;
  return '"$value"';
}

/// [map] (workspace number → connector) with the other screens of [order]
/// after each workspace's own: where it goes while its own screen is gone,
/// and where it comes back from when the screen returns.
WorkspaceLists withFallbacks(Map<int, String> map, List<String> order) => {
      for (final entry in map.entries)
        '${entry.key}': [
          entry.value,
          for (final other in order)
            if (other != entry.value) other,
        ],
    };

/// [lists] reduced to the screens in [on], without the workspaces none of
/// whose screens is there.
WorkspaceLists onScreens(WorkspaceLists lists, Set<String> on) {
  final out = <String, List<String>>{};
  for (final entry in lists.entries) {
    final there = [
      for (final screen in entry.value)
        if (on.contains(screen)) screen,
    ];
    if (there.isNotEmpty) out[entry.key] = there;
  }
  return out;
}

/// [lists] with one more entry per open workspace that carries a name beside
/// its number (`1:web`).
///
/// sway matches `workspace <name> output` by the whole name, so a workspace
/// called `1:web` is not covered by a declaration for `1`. Only the open ones
/// can be known — which is enough, because a named workspace gets its name
/// from the command that opens it, and that command names the screen's list
/// the moment it is declared here.
WorkspaceLists withOpenNames(WorkspaceLists lists, List<OpenWorkspace> open) {
  final out = <String, List<String>>{...lists};
  for (final ws in open) {
    if (ws.number < 1 || ws.name == '${ws.number}') continue;
    final wanted = lists['${ws.number}'];
    if (wanted == null || swayQuoted(ws.name) == null) continue;
    out[ws.name] = wanted;
  }
  return out;
}

/// What [placingCommands] worked out.
class Placing {
  /// The commands, in order. Sent as one message, so nobody else's command
  /// comes between a focus and the move after it.
  final List<String> commands;

  /// The workspaces that are moved, by number.
  final List<int> moved;

  const Placing(this.commands, this.moved);

  bool get isEmpty => commands.isEmpty;
}

/// The sway commands that put the workspaces of [lists] where they belong.
///
/// Two halves, and only the first is unconditional:
///
///  * `workspace N output A B C` for every workspace, with the screens of
///    [on]. It touches nothing that exists. With one screen on there is
///    nothing to declare: every workspace opens there anyway, and sway would
///    keep that screen as the first choice when others join.
///  * With [move]: each OPEN workspace that stands elsewhere is focused and
///    moved, and then every screen is handed back the workspace it showed,
///    the focused one last. Nothing that is not open is touched, so no
///    workspace is created by the walk and none is collected behind it.
///
/// [leave] are the workspaces the user moved by hand; they are declared and
/// never moved.
Placing placingCommands(
  WorkspaceLists lists, {
  required Set<String> on,
  required List<OpenWorkspace> open,
  required bool move,
  Set<int> leave = const {},
}) {
  final there = onScreens(lists, on);
  final commands = <String>[];
  final names = there.keys.toList()..sort(_byNumberThenName);
  if (on.length > 1) {
    for (final name in names) {
      final workspace = swayQuoted(name);
      final screens = [for (final s in there[name]!) swayQuoted(s)];
      if (workspace == null || screens.contains(null)) continue;
      commands.add('workspace $workspace output ${screens.join(' ')}');
    }
  }
  final moved = <int>[];
  if (move) {
    final byNumber = [...open]..sort((a, b) => a.number.compareTo(b.number));
    for (final ws in byNumber) {
      if (ws.number < 1 || leave.contains(ws.number)) continue;
      final home = there['${ws.number}']?.first;
      final target = home == null ? null : swayQuoted(home);
      if (home == null || target == null || ws.output == home) continue;
      // By number, so a workspace called `1:web` is reached too.
      commands
        ..add('workspace --no-auto-back-and-forth number ${ws.number}')
        ..add('move workspace to output $target');
      moved.add(ws.number);
    }
    if (moved.isNotEmpty) {
      for (final ws in open.where((w) => w.visible && !w.focused)) {
        final back = _focusCommand(ws);
        if (back != null) commands.add(back);
      }
      for (final ws in open.where((w) => w.focused)) {
        final back = _focusCommand(ws);
        if (back != null) commands.add(back);
      }
    }
  }
  return Placing(commands, moved);
}

/// The commands that have each screen show a workspace of its own.
///
/// sway gives a screen whose workspace moved away the next free number, and
/// that number may be another screen's: `$mod+2` would then lead to the wrong
/// screen for as long as the empty workspace stays up. Seen only after the
/// moves, so this is a second message.
///
/// A screen of [shown] (those that take workspaces, in order) that shows an
/// EMPTY workspace whose home is another screen switches to the lowest one
/// that is its own; a screen with none of its own (all on one screen) shows
/// the first number after [count]. Then the focus goes back to where it was.
/// Nothing when every screen shows one of its own, or windows.
List<String> showingOwnCommands(
  WorkspaceLists lists, {
  required List<String> shown,
  required Set<String> on,
  required List<OpenWorkspace> open,
  required int count,
}) {
  final there = onScreens(lists, on);
  String? home(OpenWorkspace ws) =>
      (there[ws.name] ?? there['${ws.number}'])?.first;
  final numbers = [
    for (final name in there.keys)
      if (int.tryParse(name) != null) int.parse(name),
  ]..sort();

  final commands = <String>[];
  String? focusedScreen;
  for (var i = 0; i < shown.length; i++) {
    final screen = shown[i];
    final target = swayQuoted(screen);
    if (target == null) continue;
    final visible = open.where((w) => w.visible && w.output == screen);
    if (visible.isEmpty) continue;
    final ws = visible.first;
    final belongs = home(ws);
    if (!(ws.empty && belongs != null && belongs != screen)) continue;
    final own = numbers.where((n) => there['$n']!.first == screen);
    final number = own.isEmpty ? count + 1 + i : own.first;
    commands
      ..add('focus output $target')
      ..add('workspace --no-auto-back-and-forth number $number');
    if (ws.focused) focusedScreen = target;
  }
  if (commands.isEmpty) return commands;
  if (focusedScreen != null) {
    commands.add('focus output $focusedScreen');
  } else {
    for (final ws in open.where((w) => w.focused)) {
      final back = _focusCommand(ws);
      if (back != null) commands.add(back);
    }
  }
  return commands;
}

String? _focusCommand(OpenWorkspace ws) {
  if (ws.number > 0) {
    return 'workspace --no-auto-back-and-forth number ${ws.number}';
  }
  final name = swayQuoted(ws.name);
  return name == null ? null : 'workspace --no-auto-back-and-forth $name';
}

int _byNumberThenName(String a, String b) {
  final na = _leadingNumber(a);
  final nb = _leadingNumber(b);
  if (na != nb) return na.compareTo(nb);
  return a.compareTo(b);
}

int _leadingNumber(String name) =>
    int.tryParse(RegExp(r'^\d+').stringMatch(name) ?? '') ?? 1 << 30;

/// What sway was told about the screens of the workspaces since it last read
/// its config, for one sway session.
class DeclaredNote {
  /// How often sway is reloaded for the workspaces within [reloadWindow] at
  /// most. Where the screens never come to rest, or something else moves
  /// them after each reload, it would never end.
  static const int reloadCeiling = 3;
  static const Duration reloadWindow = Duration(seconds: 60);

  /// Per workspace, the screens in the order sway was told them.
  final WorkspaceLists lists;

  /// When sway was reloaded for the workspaces lately, in seconds since 1970.
  final List<int> reloads;

  DeclaredNote({WorkspaceLists? lists, List<int>? reloads})
      : lists = lists ?? {},
        reloads = reloads ?? [];

  /// The note in [text] if it is of the sway with the socket [session]; an
  /// empty one otherwise. The first line is the socket, the second the times
  /// of the reloads, and each other one a workspace and its screens with tabs
  /// between them.
  static DeclaredNote parse(String? text, String session) {
    if (text == null) return DeclaredNote();
    final lines = text.split('\n');
    if (lines.isEmpty || lines.first != session) return DeclaredNote();
    final reloads = [
      for (final word in (lines.length > 1 ? lines[1] : '').split(' '))
        if (int.tryParse(word) != null) int.parse(word),
    ];
    final lists = <String, List<String>>{};
    for (final line in lines.skip(2)) {
      final parts = line.split('\t');
      if (parts.length < 2 || parts.first.isEmpty) continue;
      lists[parts.first] = parts.sublist(1);
    }
    return DeclaredNote(lists: lists, reloads: reloads);
  }

  String serialise(String session) {
    final buffer = StringBuffer()
      ..writeln(session)
      ..writeln(reloads.join(' '));
    for (final entry in lists.entries) {
      // Neither sway's output names nor a numbered workspace carry a tab or
      // a line break, but a name of the user's might.
      if (entry.key.contains(RegExp(r'[\t\n]'))) continue;
      buffer.writeln([entry.key, ...entry.value].join('\t'));
    }
    return buffer.toString();
  }

  /// Adds [more] as sway does: at the end, and what it has already is not
  /// moved.
  void add(WorkspaceLists more) {
    for (final entry in more.entries) {
      final known = lists.putIfAbsent(entry.key, () => <String>[]);
      for (final screen in entry.value) {
        if (!known.contains(screen)) known.add(screen);
      }
    }
  }

  /// sway read its config: its lists are empty again.
  void clear() => lists.clear();

  /// The workspaces of [wanted] sway would open on another screen than the
  /// first one there, with the screens [on] — as `name: led by X, wanted Y`.
  List<String> misled(WorkspaceLists wanted, Set<String> on) {
    final out = <String>[];
    for (final entry in wanted.entries) {
      if (entry.value.isEmpty) continue;
      final known = lists[entry.key];
      if (known == null) continue;
      final leads = known.where(on.contains);
      if (leads.isEmpty || leads.first == entry.value.first) continue;
      out.add('${entry.key}: sway has ${leads.first} first, '
          'wanted ${entry.value.first}');
    }
    return out;
  }

  bool misleads(WorkspaceLists wanted, Set<String> on) =>
      misled(wanted, on).isNotEmpty;

  /// Whether sway may be reloaded for the workspaces at [now]; notes that it
  /// is.
  bool mayReload(DateTime now) {
    final seconds = now.millisecondsSinceEpoch ~/ 1000;
    reloads.removeWhere(
        (time) => (seconds - time).abs() >= reloadWindow.inSeconds);
    if (reloads.length >= reloadCeiling) return false;
    reloads.add(seconds);
    return true;
  }
}

/// What a profile's comment block in the kanshi config says about its
/// workspaces: a heading, then one line per screen.
///
///     # Workspaces 1 to 9: round robin, left to right
///     #   1 4 7 on "eDP-1"
///     #   2 5 8 on "Samsung Electric Company S34J55x H4LR500240"
///
/// For people. Nothing reads it back: the placement itself is carried out by
/// the helper from the setup, and these lines only show what that comes to.
/// [isPlacementComment] recognises them so a save replaces them.
List<String> placementCommentLines({
  required String rule,
  required Map<int, String> map,
  required List<String> screens,
  required String Function(String screen) label,
}) {
  if (map.isEmpty) return const [];
  final numbers = map.keys.toList()..sort();
  final lines = <String>[
    '# Workspaces ${numbers.first} to ${numbers.last}: $rule',
  ];
  for (final screen in screens) {
    final own = [
      for (final n in numbers)
        if (map[n] == screen) n,
    ];
    if (own.isEmpty) continue;
    lines.add('#   ${own.join(' ')} on "${_commentSafe(label(screen))}"');
  }
  return lines;
}

/// Whether [line] is one of [placementCommentLines]' own.
bool isPlacementComment(String line) {
  final trimmed = line.trim();
  return _placementHeading.hasMatch(trimmed) ||
      _placementScreen.hasMatch(trimmed);
}

final RegExp _placementHeading = RegExp(r'^# Workspaces \d+ to \d+: \S');
final RegExp _placementScreen = RegExp(r'^#   \d+(?: \d+)* on ".*"$');

/// A comment is a line: nothing that would end it or look like a directive.
String _commentSafe(String value) =>
    value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').replaceAll('"', "'");
