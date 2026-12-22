// ---------------------------------------------------------------------------
// Datei:        test/containers_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.22.23.55.00
//
// Beschreibung: Zusatzdienste gegen einen simulierten Server: Open WebUI mit
//               laufender und neuer Version, „Was ist neu?“, Update mit
//               Sicherungsfrage (Auftrag läuft, dann fertig) und „Auf Updates
//               prüfen“ mit force=true. Baudatum statt „Version unbekannt“.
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
var jobStatus = '';

Map<String, dynamic> _openwebui() => {
      'name': 'rimperio-ext-openwebui', 'component': 'openwebui', 'role': 'KI-Oberfläche',
      'image': 'ghcr.io/open-webui/open-webui:main', 'running': true, 'state': 'running',
      'critical': false, 'origin': 'upstream', 'can_update': true, 'update_available': true,
      'update_error': '', 'installed': '0.6.32', 'latest': '0.6.34', 'newer': true,
      'release_url': 'https://github.com/open-webui/open-webui/releases/tag/v0.6.34',
      'release_name': 'v0.6.34', 'published_at': '2026-12-01T10:00:00Z',
      'notes': '### Neu\n- Schnellere Chats', 'job': null,
    };

List<Map<String, dynamic>> _jobs() => jobStatus.isEmpty
    ? []
    : [
        {
          'component': 'openwebui', 'status': jobStatus, 'step': jobStatus == 'running' ? 'pull' : jobStatus,
          'message': jobStatus == 'running' ? 'Neues Image wird geholt …' : 'openwebui läuft jetzt mit dem neueren Image.',
          'started_at': 1.0, 'pre_backup': {'created': true, 'message': "Sicherung 'x' wurde vorher angelegt."},
        }
      ];

http.Response _json(Object data, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(data)), status, headers: {'content-type': 'application/json'});

Session _session() {
  final client = MockClient((r) async {
    requests.add(r);
    switch (r.url.path) {
      case '/api/app/server/containers':
        return _json({
          'available': true, 'summary': '1 von 2 fremden Images haben ein Update.',
          'pending': ['rimperio-ext-openwebui'],
          'items': [
            _openwebui(),
            {
              'name': 'rimperio-ext-caddy', 'component': 'caddy', 'role': 'Reverse Proxy', 'image': 'caddy:2-alpine',
              'running': true, 'critical': true, 'origin': 'upstream', 'can_update': true,
              'update_available': false, 'installed': '2.9.1', 'latest': '2.9.1', 'newer': false,
              'release_url': 'https://github.com/caddyserver/caddy/releases', 'notes': '',
            },
          ],
          'own': [
            {'name': 'rimperio-app-backend', 'component': 'backend', 'role': 'API', 'running': true},
          ],
          'jobs': _jobs(),
        });
      case '/api/app/server/containers/openwebui/update':
        jobStatus = 'running';
        return _json(_jobs().first, 202);
      case '/api/app/server/containers/jobs':
        jobStatus = 'done';
        return _json({'jobs': _jobs()});
    }
    return _json({'detail': 'unbekannt'}, 404);
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {'capabilities': ['server-containers', 'server-update'], 'version': '0.24.0'},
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
    jobStatus = '';
  });

  testWidgets('Zusatzdienste: Version, Neuigkeiten, Update im Hintergrund', (t) async {
    t.view.physicalSize = const Size(1080, 3200);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);

    await t.pumpWidget(_wrap(_session(), const ContainersPage()));
    await t.pumpAndSettle();

    expect(find.text('1 Dienst kann aktualisiert werden'), findsOneWidget);
    expect(find.text('Open WebUI'), findsOneWidget);
    expect(find.text('Version 0.6.32'), findsOneWidget);
    expect(find.text('0.6.34 erschienen'), findsOneWidget);
    expect(find.text('Caddy'), findsOneWidget);
    expect(find.text('neueste'), findsOneWidget);
    expect(find.text('backend'), findsOneWidget);

    // Was ist neu? zeigt die Release-Notizen.
    await t.tap(find.text('Was ist neu?'));
    await t.pumpAndSettle();
    expect(find.textContaining('Schnellere Chats'), findsOneWidget);
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();

    // Aktualisieren: Rückfrage mit Sicherung, dann läuft der Auftrag.
    await t.tap(find.widgetWithText(FilledButton, 'Jetzt aktualisieren'));
    await t.pumpAndSettle();
    expect(find.text('Open WebUI aktualisieren?'), findsOneWidget);
    expect(find.text('0.6.32 → 0.6.34'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Aktualisieren'));
    await t.pump();
    await t.pump();
    final post = requests.lastWhere((r) => r.url.path.endsWith('/openwebui/update'));
    expect(jsonDecode(post.body), {'confirm': 'openwebui', 'backup': true});
    expect(find.text('Update läuft…'), findsOneWidget);

    // Der Server meldet "fertig" – die Seite holt den Stand neu (force).
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    await t.pumpAndSettle();
    expect(find.text('Update fertig'), findsOneWidget);
    expect(requests.last.url.queryParameters['force'], 'true');
  });

  test('Image ohne Versionsnummer zeigt das Baudatum', () {
    expect(containerVersionText({'installed': '1.6.0', 'build_date': '2026-12-22T12:00:00Z'}), 'Version 1.6.0');
    expect(
        containerVersionText({'installed': '', 'build_date': '2026-12-20T12:00:00.795258389Z', 'base': 'HAProxy 3.4.10'}),
        'Stand 20.12.2026 (HAProxy 3.4.10)');
    expect(containerVersionText({'installed': ''}), 'Version unbekannt');
  });

  testWidgets('Auf Updates prüfen fragt am Zwischenspeicher vorbei', (t) async {
    await t.pumpWidget(_wrap(_session(), const ContainersPage()));
    await t.pumpAndSettle();
    expect(requests.single.url.queryParameters.containsKey('force'), isFalse);
    await t.tap(find.byTooltip('Auf Updates prüfen'));
    await t.pumpAndSettle();
    expect(requests.last.url.queryParameters['force'], 'true');
  });
}
