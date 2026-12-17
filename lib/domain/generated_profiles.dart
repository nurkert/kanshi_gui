// Pure Dart. No Flutter, no dart:io — shared by the app and the helper.

import 'package:kanshi_gui/domain/output_identity.dart';
import 'package:kanshi_gui/models/monitor_tile_data.dart';
import 'package:kanshi_gui/models/profiles.dart';

/// The kanshi profiles this app derives from the remembered setups rather
/// than from anything the user arranged.
///
/// kanshi only acts when a profile matches exactly the screens connected.
/// That leaves two moments where it does nothing at all, and both are moments
/// somebody is looking at a desk that does not work:
///
///  * **A screen alone.** A docked setup that switches the laptop panel off
///    leaves it off when the dock goes — no profile matches the panel on its
///    own, so nothing switches it back on, and the session has no screen.
///    For every screen of every setup that has no single-screen setup of its
///    own there is a profile here that switches it on when it is the only one
///    connected.
///  * **One screen more.** A projector plugged into a known desk matches no
///    profile either. For every setup there is a profile here with that
///    setup's screens and `output *`, which kanshi matches with exactly one
///    screen more. It changes nothing about the screens; it only starts the
///    helper, which asks once — mirror or extend — and writes the answer down
///    as an ordinary setup. See lib/domain/new_screen.dart.
///
/// kanshi applies the first profile in the file that matches, so these go
/// LAST: every setup the user made wins over them. They are rewritten on
/// every save and never shown as setups ([isGeneratedProfileName]).
///
/// Both ideas are Sway Things' (`outputs/profiles.rs`: "a display alone" and
/// "a new display asks once").

/// Marks the start of the generated section. Every comment line in it starts
/// with the app's own annotation prefix, so a save can tell them from a
/// comment the user wrote just above.
const String generatedMarker = '# kanshi_gui:generated';

const String aloneProfilePrefix = 'kanshi_gui-alone-';
const String newScreenProfilePrefix = 'kanshi_gui-new-';

/// What the profile for one screen more runs. Plain words only — kanshi hands
/// it to /bin/sh.
const String newScreenCommand = 'kanshi-gui-workspaced --new-display';

/// Whether a profile called [name] is one of the generated ones: not a setup,
/// never shown, never matched against the desk by the app or the helper.
bool isGeneratedProfileName(String name) =>
    name.startsWith(aloneProfilePrefix) ||
    name.startsWith(newScreenProfilePrefix);

/// The generated section for [profiles], as config text; empty when there is
/// nothing to generate.
///
/// [alone] and [askNewScreen] switch the two kinds on. The second needs the
/// helper on this machine and a compositor it can talk to, which the caller
/// knows and this does not.
String renderGeneratedProfiles(
  List<Profile> profiles, {
  required bool alone,
  required bool askNewScreen,
}) {
  final setups = [
    for (final p in profiles)
      if (p.monitors.isNotEmpty && !isGeneratedProfileName(p.name)) p,
  ];
  final blocks = <String>[];

  if (alone) {
    // A screen that already has a setup of its own needs no fallback: that
    // setup says how it runs alone, and it comes first in the file.
    final covered = {
      for (final p in setups)
        if (p.monitors.length == 1) _identity(p.monitors.single),
    };
    final screens = <String, OutputCriteria>{};
    for (final p in setups) {
      for (final m in p.monitors) {
        final id = _identity(m);
        if (id.isEmpty || covered.contains(id)) continue;
        screens.putIfAbsent(id, () => _criteriaAlone(m));
      }
    }
    final ids = screens.keys.toList()..sort();
    for (var i = 0; i < ids.length; i++) {
      final criteria = screens[ids[i]]!;
      blocks.add([
        if (i == 0) ...[
          '# kanshi_gui: A screen alone: on. A laptop panel that a docked',
          '# kanshi_gui: setup switches off comes back when the dock goes.',
        ],
        "profile '$aloneProfilePrefix${_hash(ids[i])}' {",
        '    output ${criteria.configForm} enable',
        '}',
      ].join('\n'));
    }
  }

  if (askNewScreen) {
    final seen = <String>{};
    var first = true;
    for (final p in setups) {
      final criteria = chooseOutputCriteria(
        p.monitors.map((m) => m.id),
        (id) {
          final m = p.monitors.firstWhere((e) => e.id == id);
          return m.edidDescriptor.isEmpty ? null : m.edidDescriptor;
        },
      );
      final forms = [
        for (final m in p.monitors)
          (criteria[m.id] ?? OutputCriteria.connector(m.id)).configForm,
      ]..sort();
      final key = forms.join('\n');
      if (!seen.add(key)) continue;
      blocks.add([
        if (first) ...[
          '# kanshi_gui: One screen more than a setup above: kanshi_gui asks',
          '# kanshi_gui: once whether it shows the same picture or extends',
          '# kanshi_gui: the desktop, and remembers the answer as a setup.',
        ],
        "profile '$newScreenProfilePrefix${_hash(key)}' {",
        for (final form in forms) '    output $form',
        '    output *',
        '    exec $newScreenCommand',
        '}',
      ].join('\n'));
      first = false;
    }
  }

  if (blocks.isEmpty) return '';
  return [
    '$generatedMarker — rewritten on every save. Your own profiles go above:',
    '# kanshi_gui: kanshi takes the first one that fits.',
    blocks.join('\n\n'),
    '',
  ].join('\n');
}

/// What makes two entries in two setups the same physical screen: the EDID
/// description when there is one, the connector otherwise.
String _identity(MonitorTileData m) =>
    m.edidDescriptor.isNotEmpty ? m.edidDescriptor : m.id.trim();

OutputCriteria _criteriaAlone(MonitorTileData m) =>
    m.edidDescriptor.isNotEmpty && isConfigSafeCriteria(m.edidDescriptor)
        ? OutputCriteria.description(m.edidDescriptor)
        : OutputCriteria.connector(m.id.trim());

/// FNV-1a, 32 bit, as eight hex digits: a name that stays the same while the
/// screens do, so a save that changes nothing rewrites nothing.
String _hash(String value) {
  var hash = 0x811c9dc5;
  for (final unit in value.codeUnits) {
    hash ^= unit & 0xff;
    hash = (hash * 0x01000193) & 0xffffffff;
    hash ^= unit >> 8;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}
