// ---------------------------------------------------------------------------
// Datei:        test/container_config_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.17.20.40.00
//
// Beschreibung: Einstellungen eines Zusatzdienstes gegen einen simulierten
//               Server: YAML laden, prüfen (Fehler von docker compose wird
//               angezeigt), speichern und anwenden – der Auftrag erscheint
//               danach auf der Zusatzdienste-Seite. Ohne Fähigkeit
//               „container-config“ gibt es den Hinweis auf das Server-Update.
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
          'content': 'mem_limit: 1g\n', 'customized': true, 'template': '# Vorlage\n',
          'effective': 'image: postgres:17-alpine\nmem_limit: 1g\n', 'effective_error': '',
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
      'version': capable ? '0.37.0' : '0.36.1',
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
    await t.tap(find.text('Wirksam'));
    await t.pumpAndSettle();
    expect(find.textContaining('image: postgres:17-alpine'), findsOneWidget);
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
    expect(find.textContaining('RIMPERIO 0.37.0 oder neuer'), findsOneWidget);
    expect(requests.where((r) => r.url.path.endsWith('/config')), isEmpty);
  });
}
