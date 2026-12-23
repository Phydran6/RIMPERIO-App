// ---------------------------------------------------------------------------
// Datei:        lib/core/yaml_text.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.22.23.55.00
//
// Beschreibung: Textarbeit an Compose-YAML, ohne den Text neu zu schreiben:
//               in Abschnitte zerlegen, einen Abschnitt oder Eintrag an der
//               richtigen Stelle einfügen, Zeilen ein- und ausrücken, beim
//               Zeilenumbruch passend einrücken. Ob das Ergebnis gilt, prüft
//               der Server mit docker compose config.
// ---------------------------------------------------------------------------
import 'package:flutter/services.dart';

/// So verdeckt der Server Passwörter in der wirksamen Einstellung.
const yamlMask = '••••••';

final _keyLine = RegExp(r'''^("[^"]*"|'[^']*'|[^\s#:"'\-][^:]*):(?:\s+(.*))?$''');

int _indentOf(String line) => line.length - line.trimLeft().length;

bool _isContent(String line) {
  final t = line.trimLeft();
  return t.isNotEmpty && !t.startsWith('#');
}

String _unquote(String key) =>
    key.length > 1 && (key[0] == '"' || key[0] == "'") ? key.substring(1, key.length - 1) : key.trim();

/// Ein Schlüssel mit allem, was darunter steht. [start] und [end] (exklusiv)
/// sind Zeilennummern ab 0 im zerlegten Text.
class YamlBlock {
  const YamlBlock(this.key, this.start, this.end, this.lines, this.inline);
  final String key;
  final int start;
  final int end;
  final List<String> lines;

  /// Was hinter dem Doppelpunkt steht (ohne Kommentar).
  final String inline;

  String get text => lines.join('\n');
  List<String> get body => lines.sublist(1);
  bool get isList => body.where(_isContent).take(1).any((l) => RegExp(r'^\s*-(\s|$)').hasMatch(l));
  bool get isMap => !isList && inline.isEmpty && body.any(_isContent);
  bool get masked => text.contains(yamlMask);

  /// Einrückung der Einträge darunter.
  int get childIndent => _indentOf(body.firstWhere(_isContent, orElse: () => '  '));

  /// Einträge einer Zuordnung wie `environment`, Zeilennummern im ganzen Text.
  List<YamlBlock> get entries => isMap ? _split(lines, childIndent, 1, start) : const [];
}

List<YamlBlock> _split(List<String> lines, int indent, int from, int offset) {
  final out = <YamlBlock>[];
  int? begin;
  void close(int end) {
    if (begin == null) return;
    // Leerzeilen und Kommentare vor dem nächsten Schlüssel gehören nicht dazu.
    var e = end;
    while (e > begin! + 1 && !_isContent(lines[e - 1])) {
      e--;
    }
    final m = _keyLine.firstMatch(lines[begin!].trimLeft())!;
    final inline = (m.group(2) ?? '').replaceFirst(RegExp(r'(^|\s)#.*$'), '').trim();
    out.add(YamlBlock(_unquote(m.group(1)!), offset + begin!, offset + e, lines.sublist(begin!, e), inline));
    begin = null;
  }

  for (var i = from; i < lines.length; i++) {
    final l = lines[i];
    if (_isContent(l) && _indentOf(l) == indent && _keyLine.hasMatch(l.trimLeft())) {
      close(i);
      begin = i;
    }
  }
  close(lines.length);
  return out;
}

/// Die Abschnitte der obersten Ebene.
List<YamlBlock> yamlBlocks(String text) => _split(text.split('\n'), 0, 0, 0);

YamlBlock? _find(List<YamlBlock> blocks, String key) => blocks.where((b) => b.key == key).firstOrNull;

/// Setzt die Schreibmarke ans Ende des Abschnitts vor Zeile [end]. Bewusst
/// keine Markierung: der erste Tastendruck würde den Abschnitt löschen.
TextEditingValue _caret(List<String> lines, int end) => TextEditingValue(
    text: lines.join('\n'),
    selection: TextSelection.collapsed(offset: lines.sublist(0, end).join('\n').length));

/// Hängt einen neuen Abschnitt an. Gibt es ihn schon, springt die Schreibmarke dorthin.
TextEditingValue yamlAddBlock(String text, List<String> block) {
  final existing = _find(yamlBlocks(text), yamlBlocks(block.join('\n')).first.key);
  final lines = text.split('\n');
  if (existing != null) return _caret(lines, existing.end);
  while (lines.isNotEmpty && lines.last.trim().isEmpty) {
    lines.removeLast();
  }
  return _caret([...lines, ...block, ''], lines.length + block.length);
}

/// Fügt einen Eintrag (ohne Einrückung) unter [key] ein; legt [key] bei Bedarf
/// an. Gibt es den Eintrag schon, springt die Schreibmarke dorthin.
TextEditingValue yamlAddEntry(String text, String key, List<String> entry) {
  final block = _find(yamlBlocks(text), key);
  if (block == null) {
    return yamlAddBlock(text, ['$key:', for (final l in entry) '  $l']);
  }
  final lines = text.split('\n');
  final isItem = entry.first.startsWith('- ');
  // Andere Form als erwartet (z. B. „ports: []“): nicht hineinpfuschen.
  final open = block.inline.isEmpty || block.inline.startsWith('!override');
  final fits = !block.body.any(_isContent) || (isItem ? block.isList : block.isMap || !block.isList);
  if (!open || !fits) return _caret(lines, block.end);
  if (!isItem) {
    final name = _keyLine.firstMatch(entry.first)?.group(1);
    final children = _split(block.lines, block.childIndent, 1, block.start);
    final there = name == null ? null : _find(children, _unquote(name));
    if (there != null) return _caret(lines, there.end);
  }
  final pad = ' ' * block.childIndent;
  lines.insertAll(block.end, [for (final l in entry) '$pad$l']);
  return _caret(lines, block.end + entry.length);
}

/// Listen, die Compose ohnehin ersetzt statt ergänzt.
const _replacedAnyway = {'command', 'entrypoint'};

/// Übernimmt einen Abschnitt der wirksamen Einstellung in die Anpassung.
/// Listen bekommen `!override`, sonst stünde danach jeder Eintrag doppelt da.
TextEditingValue yamlAdopt(String text, YamlBlock block) {
  final lines = [...block.lines];
  if (block.isList && block.inline.isEmpty && !_replacedAnyway.contains(block.key)) {
    lines[0] = '${block.key}: !override';
  }
  return yamlAddBlock(text, lines);
}

/// Rückt die markierten Zeilen um zwei Leerzeichen ein oder aus.
TextEditingValue yamlIndent(TextEditingValue v, {bool out = false}) {
  final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
  final from = sel.start == 0 ? 0 : v.text.lastIndexOf('\n', sel.start - 1) + 1;
  // Endet die Markierung am Zeilenanfang, zählt diese Zeile nicht mehr mit.
  final last = sel.end > sel.start && v.text[sel.end - 1] == '\n' ? sel.end - 1 : sel.end;
  final nl = v.text.indexOf('\n', last);
  final to = nl < 0 ? v.text.length : nl;
  var start = sel.start, end = sel.end, pos = from;
  final result = <String>[];
  for (final line in v.text.substring(from, to).split('\n')) {
    final n = out ? -_indentOf(line).clamp(0, 2) : 2;
    int moved(int original, int current) {
      if (n == 0 || original < pos) return current;
      return current + (n < 0 ? -(original - pos).clamp(0, -n) : n);
    }

    start = moved(sel.start, start);
    end = moved(sel.end, end);
    result.add(out ? line.substring(-n) : '  $line');
    pos += line.length + 1;
  }
  return TextEditingValue(
    text: v.text.replaceRange(from, to, result.join('\n')),
    selection: TextSelection(baseOffset: start, extentOffset: end),
  );
}

/// Setzt [s] an die Schreibmarke (ersetzt die Markierung).
TextEditingValue yamlInsert(TextEditingValue v, String s, {int? caret}) {
  final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
  return TextEditingValue(
    text: v.text.replaceRange(sel.start, sel.end, s),
    selection: TextSelection.collapsed(offset: sel.start + (caret ?? s.length)),
  );
}

/// Zeilenumbruch rückt passend ein, Tabulatoren (in YAML verboten) werden zu
/// Leerzeichen.
class YamlInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    var v = newValue;
    if (v.text.contains('\t')) {
      int shift(int o) => o < 0 ? o : o + '\t'.allMatches(newValue.text.substring(0, o)).length;
      v = TextEditingValue(
        text: v.text.replaceAll('\t', '  '),
        selection: TextSelection(
            baseOffset: shift(v.selection.baseOffset), extentOffset: shift(v.selection.extentOffset)),
      );
    }
    final old = oldValue.selection;
    final at = v.selection.baseOffset;
    if (!old.isValid || !v.selection.isCollapsed || at < 1 || v.text[at - 1] != '\n') return v;
    // Nur ein einzelner getippter Umbruch, kein eingefügter Text.
    if (at - 1 != old.start || v.text != oldValue.text.replaceRange(old.start, old.end, '\n')) return v;

    final before = v.text.substring(0, at - 1);
    final line = before.substring(before.lastIndexOf('\n') + 1);
    final rest = v.text.substring(at);
    final pad = ' ' * _indentOf(line);
    final item = RegExp(r'^\s*- +(.*)$').firstMatch(line);
    final code = line.replaceFirst(RegExp(r'\s+#.*$'), '').trimRight();
    String add;
    if (RegExp(r':(\s+!(override|reset))?$').hasMatch(code)) {
      // Unter dem Schlüssel steht schon eine nicht eingerückte Liste: mitziehen.
      add = item == null && rest.startsWith('\n$pad- ') ? '$pad- ' : '$pad${item == null ? '  ' : '    '}';
    } else if (item != null) {
      add = _keyLine.hasMatch(item.group(1)!) ? '$pad  ' : '$pad- ';
    } else {
      add = pad;
    }
    return TextEditingValue(
      text: v.text.replaceRange(at, at, add),
      selection: TextSelection.collapsed(offset: at + add.length),
    );
  }
}
