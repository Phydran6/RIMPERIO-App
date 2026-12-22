// ---------------------------------------------------------------------------
// Datei:        lib/ui/yaml_editor.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.22.23.55.00
//
// Beschreibung: YAML anzeigen und bearbeiten: Farben, Zeilennummern, lange
//               Zeilen laufen seitlich weiter statt umzubrechen (sonst stimmt
//               die Einrückung optisch nicht), und eine Leiste mit den
//               Zeichen, die auf der Handytastatur umständlich sind.
// ---------------------------------------------------------------------------
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/yaml_text.dart';

const yamlStyle = TextStyle(fontFamily: 'monospace', fontSize: 13.5, height: 1.45);
const yamlBackground = Color(0xFF0B0F17);
const _plain = Color(0xFFE5E7EB);
const _key = Color(0xFF7CC4FF);
const _string = Color(0xFFA5D6A7);
const _variable = Color(0xFFE2C15C);
const _tag = Color(0xFFF2A65A);
const _comment = Color(0xFF7D8796);

final _linePattern = RegExp(r'''^(\s*(?:- +)*)("[^"]*"|'[^']*'|[^\s#:"'][^:#"']*)(:)(?=\s|$)''');
final _valuePattern = RegExp(r'''("(?:[^"\\]|\\.)*"|'[^']*')|(\$\{[^}]*\})|((?:^|(?<=\s))#.*$)|((?:^|(?<=\s))![a-z]+)''');

/// Färbt YAML ein. Der Text bleibt Zeichen für Zeichen gleich.
TextSpan yamlSpan(String text, [TextStyle? style]) {
  final spans = <TextSpan>[];
  void add(String s, Color c) {
    if (s.isNotEmpty) spans.add(TextSpan(text: s, style: TextStyle(color: c)));
  }

  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    var rest = lines[i];
    final k = _linePattern.firstMatch(rest);
    if (k != null) {
      add(k.group(1)!, _comment);
      add(k.group(2)!, _key);
      add(':', _comment);
      rest = rest.substring(k.end);
    }
    var pos = 0;
    for (final m in _valuePattern.allMatches(rest)) {
      add(rest.substring(pos, m.start), _plain);
      add(
          m[0]!,
          m[1] != null
              ? _string
              : m[2] != null
                  ? _variable
                  : m[3] != null
                      ? _comment
                      : _tag);
      pos = m.end;
    }
    add(rest.substring(pos), _plain);
    if (i < lines.length - 1) add('\n', _plain);
  }
  return TextSpan(style: style, children: spans);
}

class YamlEditingController extends TextEditingController {
  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) =>
      yamlSpan(text, style);
}

/// YAML nur zum Lesen, seitlich verschiebbar.
class YamlView extends StatelessWidget {
  const YamlView(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Text.rich(yamlSpan(text, yamlStyle), softWrap: false),
      );
}

class YamlEditor extends StatelessWidget {
  const YamlEditor({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.undo,
    this.fieldKey,
    this.readOnly = false,
    this.errorLine,
    this.hint = '',
  });
  final YamlEditingController controller;
  final FocusNode focusNode;
  final UndoHistoryController undo;
  final Key? fieldKey;
  final bool readOnly;

  /// Zeile (ab 1), die der Server beanstandet hat.
  final int? errorLine;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final strut = StrutStyle.fromTextStyle(yamlStyle, forceStrutHeight: true);
    return ColoredBox(
      color: yamlBackground,
      child: LayoutBuilder(
        builder: (context, box) => ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final painter = TextPainter(
              text: TextSpan(text: controller.text.isEmpty ? ' ' : controller.text, style: yamlStyle),
              textDirection: TextDirection.ltr,
              textScaler: scaler,
              strutStyle: strut,
            )..layout();
            final textWidth = painter.width;
            final lineHeight = painter.preferredLineHeight;
            painter.dispose();
            final lines = '\n'.allMatches(controller.text).length + 1;
            final gutter = scaler.scale(9.0) * math.max(2, '$lines'.length) + 16;
            final width = math.max(box.maxWidth - gutter, textWidth + 48);
            // Leere Fläche unter dem Text gehört zum Feld: antippen genügt.
            final minLines = math.max(1, ((box.maxHeight - 24) / lineHeight).floor());
            return SingleChildScrollView(
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 12),
                  child: SizedBox(
                    width: gutter,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text.rich(
                        TextSpan(children: [
                          for (var i = 1; i <= lines; i++)
                            TextSpan(
                              text: i == lines ? '$i' : '$i\n',
                              style: i == errorLine
                                  ? const TextStyle(color: Color(0xFFFF6B6B), fontWeight: FontWeight.bold)
                                  : null,
                            ),
                        ]),
                        textAlign: TextAlign.right,
                        softWrap: false,
                        strutStyle: strut,
                        style: yamlStyle.copyWith(color: const Color(0xFF566072)),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: width,
                      child: TextField(
                        key: fieldKey,
                        controller: controller,
                        focusNode: focusNode,
                        undoController: undo,
                        readOnly: readOnly,
                        inputFormatters: [YamlInputFormatter()],
                        minLines: minLines,
                        maxLines: null,
                        scrollPhysics: const NeverScrollableScrollPhysics(),
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.none,
                        autocorrect: false,
                        enableSuggestions: false,
                        smartQuotesType: SmartQuotesType.disabled,
                        smartDashesType: SmartDashesType.disabled,
                        style: yamlStyle.copyWith(color: _plain),
                        strutStyle: strut,
                        cursorColor: _variable,
                        decoration: InputDecoration(
                          filled: false,
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: const EdgeInsets.fromLTRB(4, 12, 24, 12),
                          hintText: hint,
                          hintMaxLines: 6,
                          hintStyle: yamlStyle.copyWith(color: _comment),
                        ),
                      ),
                    ),
                  ),
                ),
              ]),
            );
          },
        ),
      ),
    );
  }
}

/// Ein- und ausrücken, rückgängig, Sonderzeichen. [leading] steht vorn.
class YamlToolbar extends StatelessWidget {
  const YamlToolbar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.undo,
    this.enabled = true,
    this.leading,
  });
  final YamlEditingController controller;
  final FocusNode focusNode;
  final UndoHistoryController undo;
  final bool enabled;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    void edit(TextEditingValue v) {
      controller.value = v;
      focusNode.requestFocus();
    }

    Widget sign(String label, String text, {int? caret}) => TextButton(
          onPressed: enabled ? () => edit(yamlInsert(controller.value, text, caret: caret)) : null,
          style: TextButton.styleFrom(minimumSize: const Size(44, 44), padding: EdgeInsets.zero),
          child: Text(label, style: const TextStyle(fontFamily: 'monospace', fontSize: 17)),
        );

    return TextFieldTapRegion(
      child: SizedBox(
        height: 48,
        child: ListView(scrollDirection: Axis.horizontal, children: [
          if (leading != null) leading!,
          IconButton(
            tooltip: 'Ausrücken',
            icon: const Icon(Icons.format_indent_decrease_rounded),
            onPressed: enabled ? () => edit(yamlIndent(controller.value, out: true)) : null,
          ),
          IconButton(
            tooltip: 'Einrücken',
            icon: const Icon(Icons.format_indent_increase_rounded),
            onPressed: enabled ? () => edit(yamlIndent(controller.value)) : null,
          ),
          ValueListenableBuilder<UndoHistoryValue>(
            valueListenable: undo,
            builder: (_, u, __) => Row(children: [
              IconButton(
                tooltip: 'Rückgängig',
                icon: const Icon(Icons.undo_rounded),
                onPressed: enabled && u.canUndo ? undo.undo : null,
              ),
              IconButton(
                tooltip: 'Wiederholen',
                icon: const Icon(Icons.redo_rounded),
                onPressed: enabled && u.canRedo ? undo.redo : null,
              ),
            ]),
          ),
          sign(':', ': '),
          sign('-', '- '),
          sign('""', '""', caret: 1),
          sign(r'${}', r'${}', caret: 2),
        ]),
      ),
    );
  }
}
