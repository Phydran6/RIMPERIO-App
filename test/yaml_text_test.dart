// ---------------------------------------------------------------------------
// Datei:        test/yaml_text_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.22.23.55.00
//
// Beschreibung: Textarbeit an Compose-YAML: Abschnitte, Einfügen, Einrücken,
//               Zeilenumbruch; die Einfärbung verändert den Text nicht.
// ---------------------------------------------------------------------------
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rimperio_app/core/yaml_text.dart';
import 'package:rimperio_app/ui/yaml_editor.dart';

const _caddy = r'''
image: caddy:${CADDY_VERSION:-2}-alpine
ports:
- mode: ingress
  target: 80
- mode: ingress
  target: 443
environment:
  TZ: Europe/Berlin
  LANG: "eine sehr lange
    Zeile"
networks:
  rimperio:
    aliases:
    - caddy
''';

/// „|“ steht für die Schreibmarke.
TextEditingValue _at(String s) =>
    TextEditingValue(text: s.replaceFirst('|', ''), selection: TextSelection.collapsed(offset: s.indexOf('|')));

String _show(TextEditingValue v) => v.text.replaceRange(v.selection.start, v.selection.start, '|');

String _enter(String s) => _show(YamlInputFormatter().formatEditUpdate(_at(s), yamlInsert(_at(s), '\n')));

void main() {
  test('Abschnitte und Einträge', () {
    final b = yamlBlocks(_caddy);
    expect(b.map((e) => e.key), ['image', 'ports', 'environment', 'networks']);
    expect(b[0].inline, r'caddy:${CADDY_VERSION:-2}-alpine');
    expect(b[1].isList, isTrue);
    expect(b[2].entries.map((e) => e.key), ['TZ', 'LANG']);
    expect(b[2].entries.last.lines.length, 2);
    expect(b[3].isMap, isTrue);
  });

  test('Liste übernehmen: mit !override, zweites Mal nur hinspringen', () {
    final ports = yamlBlocks(_caddy)[1];
    final v = yamlAdopt('mem_limit: 1g\n', ports);
    expect(v.text, startsWith('mem_limit: 1g\nports: !override\n- mode: ingress\n'));
    expect(_show(v), endsWith('  target: 443|\n'));
    expect(yamlAdopt(v.text, ports).text, v.text);
  });

  test('Eintrag einfügen: passende Einrückung, keine Dopplung', () {
    expect(yamlAddEntry('', 'environment', ['TZ: UTC']).text, 'environment:\n  TZ: UTC\n');
    const env = 'environment:\n    A: 1\n\nmem_limit: 1g\n';
    expect(yamlAddEntry(env, 'environment', ['TZ: UTC']).text, 'environment:\n    A: 1\n    TZ: UTC\n\nmem_limit: 1g\n');
    final again = yamlAddEntry(env, 'environment', ['A: 2']);
    expect(again.text, env);
    expect(_show(again), startsWith('environment:\n    A: 1|\n'));
    expect(yamlAddEntry('ports: []\n', 'ports', ['- "1:1"']).text, 'ports: []\n');
    expect(yamlAddEntry('environment:\n- A=1\n', 'environment', ['TZ: UTC']).text, 'environment:\n- A=1\n');
  });

  test('Ein- und ausrücken', () {
    expect(_show(yamlIndent(_at('a:\nb|: 1'))), 'a:\n  b|: 1');
    expect(_show(yamlIndent(_at('a:\n  b|: 1'), out: true)), 'a:\nb|: 1');
    expect(_show(yamlIndent(_at('a:\n|b: 1'), out: true)), 'a:\n|b: 1');
    expect(_show(yamlIndent(_at('| b'), out: true)), '|b');
    expect(_show(yamlIndent(_at('b|'), out: true)), 'b|');
    const two = TextEditingValue(text: 'a\nb\nc', selection: TextSelection(baseOffset: 0, extentOffset: 4));
    final r = yamlIndent(two);
    expect(r.text, '  a\n  b\nc');
    expect(yamlIndent(r, out: true).text, two.text);
  });

  test('Zeilenumbruch rückt ein', () {
    expect(_enter('environment:|'), 'environment:\n  |');
    expect(_enter('ports: !override|'), 'ports: !override\n  |');
    expect(_enter('ports:|\n- "1:1"'), 'ports:\n- |\n- "1:1"');
    expect(_enter('  TZ: UTC|'), '  TZ: UTC\n  |');
    expect(_enter('  - "80:80"|'), '  - "80:80"\n  - |');
    expect(_enter('- target: 80|'), '- target: 80\n  |');
  });

  test('Tabulator wird zu Leerzeichen', () {
    final v = YamlInputFormatter().formatEditUpdate(_at('a:\n|'), yamlInsert(_at('a:\n|'), '\tb'));
    expect(_show(v), 'a:\n  b|');
  });

  test('Einfärben lässt den Text unverändert', () {
    const t = '$_caddy# Notiz\nx: !override\n  - "a # b" # c\n\n';
    expect(yamlSpan(t).toPlainText(), t);
  });
}
