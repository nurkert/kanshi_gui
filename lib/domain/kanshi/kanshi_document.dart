// Pure Dart. No Flutter, no dart:io.

import 'package:kanshi_gui/domain/generated_profiles.dart';
import 'package:kanshi_gui/domain/kanshi/scfg.dart';
import 'package:kanshi_gui/domain/workspace_declared.dart';

/// Edits a kanshi config in place, rather than re-rendering it.
///
/// This is the difference between "the app writes its own dialect" and "the
/// app edits the user's file". Only the directives kanshi_gui owns are
/// touched: the `output` lines of profiles it manages, and its own
/// `# kanshi_gui:…` annotations. Everything else — `include`, `alias`, global
/// `output` defaults, hand-written `exec` lines, `adaptive_sync`, comments,
/// blank lines, indentation, and any directive invented after this code was
/// written — passes through byte for byte, because it is emitted from the
/// source text rather than from a model.
class KanshiDocument {
  ScfgDocument doc;

  KanshiDocument(this.doc);

  static KanshiDocument parse(String source) =>
      KanshiDocument(ScfgDocument.parse(source));

  String render() => doc.render();

  /// Names of the profiles present, in file order. An unnamed profile is
  /// reported as the empty string.
  List<String> get profileNames => [
        for (final n in doc.nodes)
          if (n.name == 'profile') n.params.isEmpty ? '' : n.params.first,
      ];

  /// Replaces the `output` lines of the profile named [name].
  ///
  /// [outputLines] are complete source lines including indentation. Anything
  /// else inside the profile — exec lines, comments, directives this app does
  /// not model — keeps its position relative to the block, so a user's
  /// hand-written `exec` survives an edit to the geometry above it.
  ///
  /// [annotationPrefix] identifies the app's own comment annotations so they
  /// can be replaced wholesale; comments that are not ours are left alone.
  ///
  /// Returns false when no such profile exists.
  bool replaceOutputs(
    String name, {
    required List<String> outputLines,
    required List<String> annotationLines,
    String annotationPrefix = '# kanshi_gui:',
  }) {
    final idx = _indexOfProfile(name);
    if (idx == -1) return false;
    final node = doc.nodes[idx];

    final kept = <ScfgNode>[];
    // Comments the user wrote above an output line belong to that output, so
    // replacing the line must not take them with it. They are salvaged and
    // re-emitted above the new lines.
    final salvaged = <String>[];
    for (final child in node.children) {
      // Our own annotation comments parse as directive-less nodes; they are
      // replaced wholesale rather than accumulating a copy per save.
      if (_isOurs(child.rawLine, annotationPrefix)) {
        salvaged.addAll(_theirComments(child.leadingLines, annotationPrefix));
        continue;
      }
      if (child.name == 'output' && !child.hasBlock) {
        salvaged.addAll(_theirComments(child.leadingLines, annotationPrefix));
        continue;
      }
      // A braced output block is still an output directive. It is kept
      // because this app cannot express one, and dropping it would lose the
      // user's mode and position.
      kept.add(_withoutOurAnnotations(child, annotationPrefix));
    }

    final rebuilt = <ScfgNode>[
      for (var i = 0; i < outputLines.length; i++)
        _lineNode(outputLines[i], leading: i == 0 ? salvaged : const []),
      for (final line in annotationLines) _lineNode(line),
      ...kept,
    ];
    doc.nodes[idx] = node.copyWith(
      children: rebuilt,
      // Annotations that ended up after the last directive are ours to
      // replace too; anything else the user wrote there stays.
      trailingLines: [
        for (final line in node.trailingLines)
          if (!_isOurs(line, annotationPrefix)) line,
      ],
    );
    return true;
  }

  /// Replaces everything inside profile [name] that this app owns with
  /// [replacement], leaving everything else in place and in order.
  ///
  /// Ownership is deliberately explicit rather than "whatever we recognise":
  /// the app owns flat `output` directives, its own `# kanshi_gui:`
  /// annotations, and the `exec` lines it generates itself. A user's own
  /// `exec`, a braced `output { … }` block it cannot express, an
  /// `adaptive_sync` line and every other directive belong to the user and
  /// survive untouched — which is the entire difference between editing
  /// someone's file and overwriting it.
  ///
  /// [trailing] are the comment lines of the replacement that stand after
  /// its last directive. They are not children of anything, so without being
  /// handed over they were simply lost: a profile with no `exec` line at its
  /// end — every profile written for a compositor other than sway — kept its
  /// `# kanshi_gui:` annotations through the first save and dropped them at
  /// the second.
  bool replaceManagedChildren(
    String name,
    List<ScfgNode> replacement, {
    List<String> trailing = const [],
    String annotationPrefix = '# kanshi_gui:',
  }) {
    final idx = _indexOfProfile(name);
    if (idx == -1) return false;
    final node = doc.nodes[idx];

    final kept = <ScfgNode>[];
    final salvaged = <String>[];
    // Output directives the app is about to replace, by criteria, so any
    // parameter it does not model can be carried across.
    final oldOutputs = <String, ScfgNode>{};
    for (final child in node.children) {
      if (_isManaged(child, annotationPrefix)) {
        if (child.name == 'output' && child.params.isNotEmpty) {
          oldOutputs[child.params.first] = child;
        }
        salvaged.addAll(_theirComments(child.leadingLines, annotationPrefix));
        continue;
      }
      kept.add(_withoutOurAnnotations(child, annotationPrefix));
    }

    final rebuilt = <ScfgNode>[
      for (var i = 0; i < replacement.length; i++)
        _mergeForeignParams(
          i == 0 && salvaged.isNotEmpty
              ? replacement[i].copyWith(
                  leadingLines: [...salvaged, ...replacement[i].leadingLines])
              : replacement[i],
          oldOutputs,
        ),
      ...kept,
    ];
    doc.nodes[idx] = node.copyWith(
      children: rebuilt,
      trailingLines: [
        ...trailing,
        for (final line in node.trailingLines)
          if (!_isOurs(line, annotationPrefix)) line,
      ],
    );
    return true;
  }

  /// Output directives this app models. Anything else on an `output` line
  /// belongs to the user and is carried across when the line is rewritten.
  static const _modelledOutputKeys = {
    'enable',
    'disable',
    'scale',
    'mode',
    'transform',
    'position',
  };

  /// Re-attaches parameters the app does not model to a rewritten line.
  ///
  /// `output X enable adaptive_sync on` is one directive, not two: replacing
  /// the geometry would otherwise silently drop the adaptive-sync setting,
  /// which is a real preference the app simply has no field for. It cannot
  /// round-trip what it does not model unless it copies it across verbatim.
  static ScfgNode _mergeForeignParams(
    ScfgNode fresh,
    Map<String, ScfgNode> oldOutputs,
  ) {
    if (fresh.name != 'output' || fresh.params.isEmpty) return fresh;
    final old = oldOutputs[fresh.params.first];
    if (old == null) return fresh;

    final extra = <String>[];
    var i = 1;
    while (i < old.params.length) {
      final key = old.params[i];
      if (_modelledOutputKeys.contains(key)) {
        i += (key == 'enable' || key == 'disable') ? 1 : 2;
        continue;
      }
      // An unmodelled directive: take it and its value when it has one.
      extra.add(key);
      if (i + 1 < old.params.length &&
          !_modelledOutputKeys.contains(old.params[i + 1])) {
        extra.add(old.params[i + 1]);
        i += 2;
      } else {
        i += 1;
      }
    }
    if (extra.isEmpty) return fresh;
    return fresh.copyWith(
      params: [...fresh.params, ...extra],
      rawLine: '${fresh.rawLine} ${extra.join(' ')}',
    );
  }

  /// Whether this app wrote [child], and may therefore replace it.
  static bool _isManaged(ScfgNode child, String annotationPrefix) {
    if (_isOurs(child.rawLine, annotationPrefix)) return true;
    // A braced output block is NOT ours: the app cannot express one, so it
    // was written by hand and dropping it would lose the user's mode.
    if (child.name == 'output' && !child.hasBlock) return true;
    if (child.name != 'exec') return false;
    // The exec lines the writer generates, and only those. A user's own exec
    // — the reason this distinction exists — stays where they put it.
    final body = child.rawLine.trim();
    // The workspace chain is recognised by its shape, not by the number it
    // ends on. It used to be matched on the literal `workspace number 1`,
    // which a chain built from an observed map that happened not to include
    // workspace 1 does not contain — so the app failed to recognise its own
    // line, kept it, and wrote a second one beside it. Two exec chains giving
    // sway contradictory homes is worse than either of them.
    // Since 2.1.1 the workspace bindings are one `exec swaymsg workspace N
    // output …` per line instead of one `;`-joined chain — kanshi hands exec
    // lines to /bin/sh, which ate the separators. Both shapes have to be
    // recognised: the old one so an existing config gets replaced rather than
    // doubled, the new one so the app keeps recognising what it wrote today.
    return RegExp(r'^(?:exec\s+)?swaymsg\s+workspace\s+\d+\s+output\s')
            .hasMatch(body) ||
        (body.contains('workspace number ') &&
            body.contains('move workspace to output')) ||
        body.contains('workspace number 1') ||
        body.contains('.current_kanshi_profile') ||
        body.contains('wl-mirror') ||
        // The mirror launcher (2.3.4) does not carry the substring
        // `wl-mirror`; without this the app would not recognise its own
        // line and write a second one beside it on every save.
        body.contains('kanshi-gui-mirror') ||
        // The workspace helper, started by kanshi after a profile applies.
        // Recognised for the same reason, and so that switching the helper
        // off takes the line out again instead of leaving it behind.
        body.contains('kanshi-gui-workspaced');
  }

  /// Appends a whole profile, source text and all.
  void appendProfile(List<String> lines) {
    final sub = ScfgDocument.parse(lines.join('\n'));
    doc.nodes.addAll(sub.nodes);
  }

  /// The source lines inside profile [name], comments included, or null when
  /// it is not there. Without the lines that describe its workspaces: they
  /// are true of this profile's screens and of no copy with one more.
  List<String>? profileBodyLines(String name) {
    final idx = _indexOfProfile(name);
    if (idx == -1) return null;
    final node = doc.nodes[idx];
    final text = ScfgDocument([...node.children],
            trailingLines: [...node.trailingLines])
        .render();
    final lines = text.split('\n');
    if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
    return [
      for (final line in lines)
        if (!isPlacementComment(line)) line,
    ];
  }

  /// Takes the generated profiles out — a screen alone, one screen more —
  /// with the comment lines the app wrote above them. A comment of the
  /// user's that ended up above one stays, at the end of the file.
  ///
  /// Returns how many profiles went. See lib/domain/generated_profiles.dart.
  int removeGeneratedProfiles({String annotationPrefix = '# kanshi_gui:'}) {
    final kept = <ScfgNode>[];
    final theirs = <String>[];
    var removed = 0;
    for (final node in doc.nodes) {
      final generated = node.name == 'profile' &&
          node.params.isNotEmpty &&
          isGeneratedProfileName(node.params.first);
      if (!generated) {
        kept.add(node);
        continue;
      }
      removed++;
      theirs.addAll(_theirComments(node.leadingLines, annotationPrefix));
    }
    final trailing = [
      for (final line in doc.trailingLines)
        if (!_isOurs(line, annotationPrefix)) line,
    ];
    if (removed == 0 && trailing.length == doc.trailingLines.length) return 0;
    // The blank lines that separated the section from the last setup would
    // otherwise pile up, one more per save.
    while (trailing.isNotEmpty && trailing.last.trim().isEmpty) {
      trailing.removeLast();
    }
    doc = ScfgDocument(kept, trailingLines: [...theirs, ...trailing]);
    return removed;
  }

  /// Appends [text] — whole profiles with their comments — at the very end,
  /// after a blank line. For the generated section, which has to come last.
  void appendText(String text) {
    if (text.trim().isEmpty) return;
    final sub = ScfgDocument.parse(text);
    if (sub.nodes.isEmpty) return;
    final first = sub.nodes.first;
    // Whatever stood after the last profile stays in front of the section.
    final lead = [...doc.trailingLines];
    if (doc.nodes.isNotEmpty && (lead.isEmpty || lead.last.trim().isNotEmpty)) {
      lead.add('');
    }
    doc = ScfgDocument([
      ...doc.nodes,
      first.copyWith(leadingLines: [...lead, ...first.leadingLines]),
      ...sub.nodes.skip(1),
    ], trailingLines: [...sub.trailingLines]);
  }

  /// Removes the profile named [name]. Returns false when it is not there.
  bool removeProfile(String name) {
    final idx = _indexOfProfile(name);
    if (idx == -1) return false;
    doc.nodes.removeAt(idx);
    return true;
  }

  /// True when the document holds anything this app cannot re-create from its
  /// model, so a caller can tell "I edited your file" from "I rewrote it".
  bool get hasForeignContent {
    for (final node in doc.nodes) {
      if (node.name != 'profile') return true;
      if (node.params.isEmpty) return true; // unnamed profile
      for (final child in node.children) {
        if (child.name == 'output' && child.hasBlock) return true;
        if (child.name == '...output') return true;
      }
    }
    return false;
  }

  int _indexOfProfile(String name) => doc.nodes.indexWhere(
        (n) =>
            n.name == 'profile' &&
            (n.params.isEmpty ? '' : n.params.first) == name,
      );

  /// Drops the leading comment lines this app wrote, so they are replaced
  /// rather than accumulating one copy per save. Comments that are not ours
  /// stay exactly where the user put them.
  static ScfgNode _withoutOurAnnotations(ScfgNode node, String prefix) {
    if (node.leadingLines.isEmpty) return node;
    final kept = [
      for (final line in node.leadingLines)
        if (!_isOurs(line, prefix)) line,
    ];
    return kept.length == node.leadingLines.length
        ? node
        : node.copyWith(leadingLines: kept);
  }

  /// The app's own comment lines: its `# kanshi_gui:` annotations, and the
  /// lines that say which workspaces go on which screen. The second kind
  /// carries no prefix so that it reads as plain words; it is recognised by
  /// its exact shape instead. See [placementCommentLines].
  static bool _isOurs(String line, String prefix) =>
      line.trimLeft().startsWith(prefix) || isPlacementComment(line);

  /// The comment lines in [lines] that this app did not write.
  static List<String> _theirComments(List<String> lines, String prefix) => [
        for (final line in lines)
          if (!_isOurs(line, prefix) && line.trim().isNotEmpty) line,
      ];

  static ScfgNode _lineNode(String line, {List<String> leading = const []}) {
    final (name, params) = ScfgDocument.tokenise(line);
    return ScfgNode(
        name: name, params: params, rawLine: line, leadingLines: leading);
  }
}
