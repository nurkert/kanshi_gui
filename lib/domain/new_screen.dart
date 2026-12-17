// Pure Dart. No Flutter, no dart:io — the helper runs this without the app.

import 'package:kanshi_gui/domain/generated_profiles.dart';
import 'package:kanshi_gui/domain/kanshi/kanshi_document.dart';
import 'package:kanshi_gui/domain/mirror_geometry.dart';
import 'package:kanshi_gui/domain/output_identity.dart';
import 'package:kanshi_gui/domain/output_matcher.dart';
import 'package:kanshi_gui/domain/workspace_plan.dart';
import 'package:kanshi_gui/models/monitor_tile_data.dart';
import 'package:kanshi_gui/models/profiles.dart';

/// A screen nobody set up, plugged into a desk somebody did.
///
/// kanshi matches the generated profile for "one screen more"
/// (lib/domain/generated_profiles.dart) and starts the helper. This decides
/// whether there is a question to ask, and turns the answer into a setup of
/// its own — an ordinary profile in the kanshi config, in front of the
/// generated ones, so the next time the same screens are plugged in kanshi
/// applies it without asking anybody.

/// What the user can answer.
enum NewScreenAnswer { mirror, extend }

/// One unknown screen on a known desk.
class NewScreen {
  /// The remembered setup the other screens are.
  final Profile base;

  /// The screen that is in no setup with them, as sway reports it now.
  final MonitorTileData screen;

  /// The screen it would show the picture of: the built-in panel if there is
  /// one, else the leftmost. Null when none can be shown.
  final MonitorTileData? source;

  const NewScreen({required this.base, required this.screen, this.source});
}

/// Finds the question in [live], or null when there is none to ask.
///
/// There is one only for exactly one screen more than a remembered setup, and
/// only while that screen is on. A desk some setup already describes is
/// kanshi's to apply; two unknown screens at once are not a yes-or-no
/// question; and a desk no setup is part of is one for the app, where the
/// user arranges it.
NewScreen? findNewScreen(List<Profile> profiles, List<MonitorTileData> live) {
  if (live.length < 2) return null;
  for (final p in profiles) {
    if (profileMatchesLive(p, live)) return null;
  }
  for (final p in profiles) {
    if (p.monitors.isEmpty || p.monitors.length != live.length - 1) continue;
    final pairs = OutputMatcher.pair(p.monitors, live);
    if (pairs.length != p.monitors.length) continue;
    final known = pairs.values.toSet();
    final rest = [
      for (var i = 0; i < live.length; i++)
        if (!known.contains(i)) live[i],
    ];
    if (rest.length != 1 || !rest.single.enabled) return null;
    // What can be shown: a screen of the setup that is on and shows its own
    // content there. Placed as the setup places it, so "leftmost" means the
    // desk and not wherever sway put the screens a moment ago.
    final candidates = <MonitorTileData>[];
    for (final entry in pairs.entries) {
      final remembered = p.monitors[entry.key];
      final now = live[entry.value];
      if (!remembered.enabled || remembered.mirrorOf != null) continue;
      if (!now.enabled) continue;
      candidates.add(remembered.copyWith(id: now.id));
    }
    return NewScreen(
      base: p,
      screen: rest.single,
      source: MirrorGeometry.preferredSource(candidates),
    );
  }
  return null;
}

/// A name for the setup an answer makes, unlike any in [taken].
String newScreenSetupName(
  Profile base,
  MonitorTileData screen,
  NewScreenAnswer answer,
  Iterable<String> taken,
) {
  final label = screenLabel(screen);
  final stem = answer == NewScreenAnswer.mirror
      ? '${base.name} + $label (mirrored)'
      : '${base.name} + $label';
  final names = taken.toSet();
  if (!names.contains(stem)) return stem;
  for (var n = 2;; n++) {
    final candidate = '$stem $n';
    if (!names.contains(candidate)) return candidate;
  }
}

/// What to call [screen] in a sentence: its make and model where it reports
/// them, its connector otherwise. Without the serial number, which the
/// display label ends in and nobody reads.
String screenLabel(MonitorTileData screen) {
  final words = screen.manufacturer
      .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  final described = screen.edidDescriptor.trim().split(RegExp(r'\s+'));
  if (words.length > 1 && described.isNotEmpty && described.last == words.last) {
    words.removeLast();
  }
  final name = words.join(' ');
  if (name.isEmpty) return screen.id;
  return name.length > 32 ? '${name.substring(0, 31)}…' : name;
}

/// The kanshi config [source] with the setup for [found] and [answer] added.
///
/// The new profile is the remembered one, line for line, plus the new
/// screen: to the right of the others for [NewScreenAnswer.extend], and for
/// [NewScreenAnswer.mirror] a pointer-proof distance away with the mirror
/// noted and started the way the app writes it. Nothing else in the file is
/// touched, except that the generated section is taken out — the caller puts
/// a fresh one back with [renderGeneratedProfiles], which now knows the new
/// setup too.
///
/// [useMirrorLauncher] says whether `kanshi-gui-mirror` is on this machine.
/// Returns null when the remembered setup is not in [source] by name, or the
/// screen cannot be written safely.
String? addNewScreenSetup(
  String source, {
  required NewScreen found,
  required NewScreenAnswer answer,
  required String name,
  required bool useMirrorLauncher,
  String mirrorScaling = 'fit',
}) {
  final doc = KanshiDocument.parse(source);
  final lines = doc.profileBodyLines(found.base.name);
  if (lines == null) return null;

  final screen = found.screen;
  final descriptor = screen.edidDescriptor;
  // The same rule the writer applies: a description wherever the screen
  // supplies one that no other screen of this setup shares.
  final shared = found.base.monitors.any((m) => m.edidDescriptor == descriptor);
  final criteria = descriptor.isNotEmpty &&
          !shared &&
          isConfigSafeCriteria(descriptor)
      ? OutputCriteria.description(descriptor)
      : OutputCriteria.connector(screen.id);
  if (!isConfigSafeCriteria(screen.id)) return null;

  // Right of everything the setup has, mirror destinations included, so the
  // new screen overlaps nothing whatever stands there.
  var right = 0.0;
  for (final m in found.base.monitors) {
    if (!m.enabled) continue;
    final edge = m.x + m.width / (m.scale <= 0 ? 1 : m.scale);
    if (edge > right) right = edge;
  }
  final mirrors = answer == NewScreenAnswer.mirror;
  final source_ = found.source;
  if (mirrors && source_ == null) return null;
  final x = (right + (mirrors ? MirrorGeometry.pointerGap : 0)).ceil();

  // The mode line is the physical mode; `width`/`height` carry the rotated
  // extent (see MonitorTileData).
  final landscape = screen.rotation % 180 == 0;
  final w = (landscape ? screen.width : screen.height).round();
  final h = (landscape ? screen.height : screen.width).round();
  final scale = screen.scale <= 0 ? 1.0 : screen.scale;
  final transform = screen.rotation % 360 == 0
      ? 'normal'
      : '${screen.rotation % 360}';
  final mode = w > 0 && h > 0
      ? ' mode ${w}x$h@${_hz(screen.refresh > 0 ? screen.refresh : 60)}Hz'
      : '';

  String annotation(String value) => value
      .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')
      .replaceAll("'", r"\'");

  // The new screen goes with the others, after the last `output` line the
  // setup has; what the app notes about it goes to the end.
  final kept = [
    for (final line in lines)
      // The marker names the setup kanshi applied; the copy has its own.
      if (!line.contains('.current_kanshi_profile')) line,
  ];
  final lastOutput =
      kept.lastIndexWhere((line) => line.trimLeft().startsWith('output '));
  final block = <String>[
    '',
    "profile '${_escapeName(name)}' {",
    ...kept.take(lastOutput + 1),
    '    output ${criteria.configForm} enable '
        'scale ${scale.toStringAsFixed(2)}$mode '
        'transform $transform position $x,0',
    ...kept.skip(lastOutput + 1),
    if (criteria.isDescription)
      "    # kanshi_gui:port '${annotation(criteria.value)}'='${screen.id}'",
    if (screen.manufacturer.isNotEmpty && screen.manufacturer != screen.id)
      "    # kanshi_gui:edid '${annotation(screen.id)}'"
          "='${annotation(screen.manufacturer)}'",
    if (mirrors) ...[
      "    # kanshi_gui:mirror '${annotation(screen.id)}'"
          "='${annotation(source_!.id)}'",
      if (isShellSafeCriteria(screen.id) && isShellSafeCriteria(source_.id))
        useMirrorLauncher
            ? '    exec kanshi-gui-mirror "${screen.id}" "${source_.id}" '
                '${_scaling(mirrorScaling)}'
            : '    exec wl-mirror --scaling ${_scaling(mirrorScaling)} '
                '--fullscreen-output "${screen.id}" "${source_.id}"',
    ],
    if (lines.any((l) => l.contains('.current_kanshi_profile')) &&
        shellSafeText(name).isNotEmpty)
      '    exec echo "${shellSafeText(name)}" > ~/.current_kanshi_profile',
    '}',
  ];

  doc.removeGeneratedProfiles();
  doc.appendProfile(block);
  return doc.render();
}

String _scaling(String value) =>
    RegExp(r'^[a-z]+$').hasMatch(value) ? value : 'fit';

/// The refresh rate exactly as the screen reports it, without trailing
/// zeros. kanshi looks a mode up by this value; a rate rounded to a whole
/// number names no mode on a screen that runs at 59.94 Hz.
String _hz(double hz) {
  final text = hz.toStringAsFixed(3);
  return text.contains('.')
      ? text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')
      : text;
}

/// The inverse of what the parser undoes; the same rule as
/// `KanshiConfigWriter.escapeProfileName`, which the helper cannot import
/// (it hangs on dart:ui through the layout code).
String _escapeName(String name) => name
    .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')
    .replaceAll('\\', r'\\')
    .replaceAll("'", r"\'");
