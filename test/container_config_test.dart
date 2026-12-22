// ---------------------------------------------------------------------------
// Datei:        test/container_config_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.22.23.55.00
//
// Beschreibung: Einstellungen eines Zusatzdienstes gegen einen simulierten
//               Server: YAML laden, prüfen (Fehler von docker compose wird
//               angezeigt), speichern und anwenden – der Auftrag erscheint
//               danach auf der Zusatzdienste-Seite. Ohne Fähigkeit
//               „container-config“ gibt es den Hinweis auf das Server-Update.
//               „Ändern“ übernimmt Abschnitte in die Anpassung.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/containers_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final requests = <http.Request>[];
var customized = true;
var applied = false;

http.Response _json(Object data, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(data)), status, headers: {'content-type': 'application/json'});

Map<String, dynamic> _job() => {
      'component': 'postgres', 'kind': 'config', 'status': 'running', 'step': 'apply',
      'message': 'Container wird mit der neuen Einstellung neu erzeugt …', 'started_at': 1.0,
    };

Session _session({bool capable = true}) {
  final client = MockClient((r) async {
    requests.add(r);
    switch ('${r.method} ${r.url.path}') {
      case 'GET /api/app/server/containers':
        return _json({
          'available': true, 'pending': [],
          'items': [
            {
              'name': 'rimperio-ext-postgres', 'component': 'postgres', 'role': 'Datenbank',
              'image': 'postgres:17-alpine', 'running': true, 'critical': true, 'origin': 'upstream',
              'can_update': true, 'update_available': false, 'installed': '17.2', 'latest': '',
              'newer': false, 'notes': '', if (capable) 'can_configure': true,
            },
          ],
          'own': [],
          'jobs': applied ? [_job()] : [],
        });
      case 'GET /api/app/server/containers/postgres/config':
        return _json({
          'component': 'postgres', 'service': 'postgres', 'file': 'docker-compose.override.yml',
          'content': customized ? 'mem_limit: 1g\n' : '', 'customized': customized, 'template': '# Vorlage\n',
          'effective': 'image: postgres:17-alpine\nmem_limit: 1g\ncontainer_name: rimperio-ext-postgres\n'
              'environment:\n  TZ: UTC\n  POSTGRES_PASSWORD: ••••••\n'
              'ports:\n- 127.0.0.1:5432:5432\n', 'effective_error': '',
          'critical': true, 'hints': ['Listen werden ergänzt.'],
        });
      case 'POST /api/app/server/containers/postgres/config/check':
        return _json({'detail': "Compose lehnt die Einstellung ab: invalid size: 'viel'"}, 422);
      case 'PUT /api/app/server/containers/postgres/config':
        applied = true;
        return _json({'saved': true, 'customized': true, 'job': _job(), 'message': 'Gespeichert'});
      case 'GET /api/app/server/containers/jobs':
        return _json({'jobs': [_job()]});
    }
    return _json({'detail': 'unbekannt'}, 404);
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {
      'capabilities': ['server-containers', if (capable) 'container-config'],
      'version': capable ? '0.39.0' : '0.36.1',
    },
    'user': {'username': 'admin', 'is_admin': true, 'role': 'admin'},
  };
  return s;
}

Widget _wrap(Session s, Widget child) => SessionScope(
      session: s,
      child: MaterialApp(theme: RimTheme.dark(), home: child),
    );

void main() {
  setUp(() {
    requests.clear();
    applied = false;
    customized = true;
  });

  testWidgets('Einstellungen: laden, prüfen, speichern und anwenden', (t) async {
    t.view.physicalSize = const Size(1080, 3200);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);

    await t.pumpWidget(_wrap(_session(), const ContainersPage()));
    await t.pumpAndSettle();
    await t.tap(find.text('Einstellungen'));
    await t.pumpAndSettle();

    expect(find.text('PostgreSQL – Einstellungen'), findsOneWidget);
    final editor = find.byKey(const Key('config-editor'));
    expect(t.widget<TextField>(editor).controller!.text, 'mem_limit: 1g\n');

    // Wirksame Einstellung ansehen.
    await t.tap(find.text('Aktuell'));
    await t.pumpAndSettle();
    expect(find.textContaining('image: postgres:17-alpine', findRichText: true), findsOneWidget);
    await t.tap(find.text('Anpassung'));
    await t.pumpAndSettle();

    // Prüfen: der Server lehnt ab, die Meldung steht unter dem Feld.
    await t.enterText(editor, 'mem_limit: viel\n');
    await t.tap(find.text('Prüfen'));
    await t.pumpAndSettle();
    final check = requests.lastWhere((r) => r.url.path.endsWith('/config/check'));
    expect(jsonDecode(check.body), {'content': 'mem_limit: viel\n'});
    expect(find.textContaining('invalid size'), findsOneWidget);

    // Speichern und anwenden: Rückfrage (Kern-Dienst), dann zurück zur Liste mit Auftrag.
    await t.enterText(editor, 'mem_limit: 2g\n');
    await t.tap(find.text('Speichern und anwenden'));
    await t.pumpAndSettle();
    expect(find.textContaining('kurz nicht erreichbar'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Anwenden'));
    await t.pump();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final put = requests.lastWhere((r) => r.method == 'PUT');
    expect(jsonDecode(put.body), {'content': 'mem_limit: 2g\n', 'apply': true});
    expect(find.text('PostgreSQL – Einstellungen'), findsNothing);
    expect(find.text('Einstellung wird angewendet…'), findsOneWidget);
  });

  testWidgets('Ohne Anpassung: Aktuelles zuerst, Abschnitte übernehmen', (t) async {
    customized = false;
    t.view.physicalSize = const Size(1080, 3200);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);

    await t.pumpWidget(_wrap(_session(), const ContainersPage()));
    await t.pumpAndSettle();
    await t.tap(find.text('Einstellungen'));
    await t.pumpAndSettle();

    final editor = find.byKey(const Key('config-editor'));
    String text() => t.widget<TextField>(editor).controller!.text;
    expect(editor, findsNothing);
    expect(find.byKey(const Key('change-container_name')), findsNothing);

    // Listen ersetzen, statt sie zu verdoppeln.
    await t.tap(find.byKey(const Key('change-ports')));
    await t.pumpAndSettle();
    expect(text(), 'ports: !override\n- 127.0.0.1:5432:5432\n');

    // Umgebung: nur die gewählte Variable, Geheimnisse gar nicht.
    await t.tap(find.text('Aktuell'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('change-environment')));
    await t.pumpAndSettle();
    expect(t.widget<ListTile>(find.widgetWithText(ListTile, 'POSTGRES_PASSWORD')).enabled, isFalse);
    await t.tap(find.widgetWithText(ListTile, 'TZ'));
    await t.pumpAndSettle();
    expect(text(), 'ports: !override\n- 127.0.0.1:5432:5432\nenvironment:\n  TZ: UTC\n');

    // Baustein landet unter dem vorhandenen Schlüssel.
    await t.tap(find.byTooltip('Baustein einfügen'));
    await t.pumpAndSettle();
    await t.tap(find.text('Port zusätzlich öffnen'));
    await t.pumpAndSettle();
    expect(text(), startsWith('ports: !override\n- 127.0.0.1:5432:5432\n- "127.0.0.1:8081:80"\nenvironment:'));
    expect(t.takeException(), isNull);
  });

  testWidgets('Schmales Handy mit Tastatur: nichts läuft über', (t) async {
    t.view.physicalSize = const Size(720, 1280);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);

    await t.pumpWidget(_wrap(_session(), const ContainersPage()));
    await t.pumpAndSettle();
    await t.tap(find.text('Einstellungen'));
    await t.pumpAndSettle();
    final editor = find.byKey(const Key('config-editor'));
    await t.tap(editor);
    t.view.viewInsets = const FakeViewPadding(bottom: 600);
    await t.pumpAndSettle();
    expect(find.text('Speichern und anwenden'), findsNothing);
    expect(find.byTooltip('Einrücken'), findsOneWidget);

    // Die Tastatur geht auf und zu, während das Menü offen ist: der Baustein
    // kommt trotzdem an, und der Editor bleibt derselbe.
    final state = t.state(find.byType(EditableText));
    await t.tap(find.byTooltip('Baustein einfügen'));
    await t.pumpAndSettle();
    t.view.viewInsets = FakeViewPadding.zero;
    await t.pumpAndSettle();
    await t.tap(find.text('Umgebungsvariable'));
    await t.pumpAndSettle();
    expect(t.widget<TextField>(editor).controller!.text, 'mem_limit: 1g\nenvironment:\n  TZ: Europe/Berlin\n');
    expect(t.state(find.byType(EditableText)), same(state));
    expect(t.widget<TextField>(editor).focusNode!.hasFocus, isTrue);

    // Lange Zeilen brechen nicht um: das Feld wird breiter als der Schirm.
    await t.enterText(editor, 'command: ${'x' * 200}\n');
    await t.pumpAndSettle();
    expect(t.getSize(editor).width, greaterThan(1000));
    expect(t.takeException(), isNull);
  });

  testWidgets('Ungespeicherte Änderung: Zurück fragt nach', (t) async {
    t.view.physicalSize = const Size(1080, 3200);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);

    await t.pumpWidget(_wrap(_session(), const ContainersPage()));
    await t.pumpAndSettle();
    await t.tap(find.text('Einstellungen'));
    await t.pumpAndSettle();
    expect(find.text('PostgreSQL – Einstellungen'), findsOneWidget);
    await t.enterText(find.byKey(const Key('config-editor')), 'mem_limit: 3g\n');
    await t.pump();
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('Änderungen verwerfen?'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Verwerfen'));
    await t.pumpAndSettle();
    expect(find.text('PostgreSQL – Einstellungen'), findsNothing);
    expect(requests.where((r) => r.method == 'PUT'), isEmpty);
  });

  testWidgets('Älterer Server: Hinweis auf das Server-Update', (t) async {
    t.view.physicalSize = const Size(1080, 3200);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);

    await t.pumpWidget(_wrap(_session(capable: false), const ContainersPage()));
    await t.pumpAndSettle();
    await t.tap(find.text('Einstellungen'));
    await t.pumpAndSettle();
    expect(find.textContaining('RIMPERIO 0.39.0 oder neuer'), findsOneWidget);
    expect(requests.where((r) => r.url.path.endsWith('/config')), isEmpty);
  });
}
