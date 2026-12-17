// ---------------------------------------------------------------------------
// Datei:        test/system_access_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.17.12.00.00
//
// Beschreibung: Zugang eines Systems gegen einen simulierten Server: Anzeige
//               (Vaultwarden, Passwort, TOTP), Vaultwarden-Eintrag suchen und
//               nach Rückfrage zuordnen, Passwort/TOTP ändern; Knopf
//               „Zugang mit TOTP einrichten“ nach Fehler 866 in der Sicherung;
//               Vorschlag des passenden Eintrags übernehmen, Zahl der Einträge;
//               Proxmox (Token, ohne TOTP, Prüfung an Proxmox).
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/fritzbox_tools.dart';
import 'package:rimperio_app/screens/system_access.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final requests = <http.Request>[];
bool linked = false;
bool suggest = false;
const _err866 = 'X_AVM-DE_GetConfigFile: zusätzliche Bestätigung an der Box nötig '
    '[Box: Fehler 866 „second factor authentication required“, Benutzer „Philipp“]';
String runError = _err866;

Map<String, dynamic> _state() => {
      'secret': {
        'id': linked ? 5 : 4,
        'name': linked ? 'FRITZ!Box Homelab' : 'FRITZ!Box Homelab (RIMPERIO)',
        'backend': 'vaultwarden',
        'linked': linked,
        'external_id': linked ? 'c1' : 'own',
      },
      'vault_active': true,
      'readable': true,
      'has_password': true,
      'has_totp': linked,
      'username': 'Philipp',
      'message': '',
      'tested': true,
    };

Object? _route(http.Request r) {
  switch (r.url.path) {
    case '/api/vault/systems/fritzbox/1':
      if (r.method == 'PUT') {
        final b = jsonDecode(r.body) as Map;
        if (b['cipher_id'] == 'c1') linked = true;
      }
      return _state();
    case '/api/vault/systems/fritzbox/1/suggest':
      if (!suggest) return {'detail': 'Not Found'};
      return {
        'system': 'FRITZ!Box Homelab',
        'current': linked ? 'c1' : '',
        'best': {
          'id': 'c1',
          'name': 'FRITZ!Box Homelab',
          'username': 'Backup',
          'uri': 'http://192.168.10.1',
          'has_password': true,
          'has_totp': true,
          'folder': '',
          'organization': '',
          'score': 87,
          'why': ['Adresse passt', 'Name passt', 'mit TOTP'],
        },
        'items': [
          {'id': 'c1', 'name': 'FRITZ!Box Homelab', 'username': 'Backup', 'has_password': true, 'has_totp': true},
          {'id': 'c3', 'name': 'Fritz!Box User', 'username': 'Philipp', 'has_password': true, 'has_totp': false},
        ],
      };
    case '/api/vault/systems/pve/3':
      return {
        'secret': {'id': 9, 'name': 'Proxmox pve1', 'backend': 'vaultwarden', 'linked': false, 'external_id': 'p1'},
        'vault_active': false,
        'readable': true,
        'has_password': true,
        'has_totp': false,
        'username': 'root@pam!rimperio',
        'message': '',
        'tested': true,
      };
    case '/api/vault/items':
      return {
        'total': 40,
        'unreadable': 0,
        'items': [
          {'id': 'c1', 'name': 'FRITZ!Box Homelab', 'username': 'Philipp', 'uri': 'http://fritz.box',
           'has_password': true, 'has_totp': true, 'folder': 'Netzwerk', 'organization': ''},
          {'id': 'c2', 'name': 'Synology', 'username': 'admin', 'uri': '', 'has_password': true, 'has_totp': false,
           'folder': '', 'organization': ''},
        ],
      };
    case '/api/fritzbox/1/backups':
    case '/api/fritzbox/2/backups':
      return {
        'jobs': [
          {'id': 7, 'name': 'Homelab', 'kind': 'fritz_config', 'target': {'id': 1, 'name': 'NAS1'},
           'last_status': 'error', 'last_ok_at': null, 'running': false},
        ],
        'runs': [
          {'id': 3, 'job_id': 7, 'status': 'error', 'started_at': '2026-12-08T22:09:19Z', 'size_bytes': null,
           'detail': {}, 'error': runError},
        ],
        'export_secret_id': 12,
      };
  }
  return {'detail': 'unbekannt'};
}

Session _session({bool access = true}) {
  final client = MockClient((r) async {
    requests.add(r);
    return http.Response.bytes(utf8.encode(jsonEncode(_route(r))), 200, headers: {'content-type': 'application/json'});
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {
      'capabilities': ['fritzbox', 'fritzbox-full', 'backup-jobs', if (access) 'system-access'],
      'version': 'test',
    },
    'user': {'username': 'admin', 'is_admin': true, 'role': 'admin'},
  };
  return s;
}

Widget _wrap(Session s, Widget child) => SessionScope(
      session: s,
      child: MaterialApp(theme: RimTheme.dark(), home: child),
    );

void _big(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 4000);
  t.view.devicePixelRatio = 2.0;
  addTearDown(t.view.reset);
}

Iterable<http.Request> _sent(String method, String path) =>
    requests.where((r) => r.method == method && r.url.path == path);

void main() {
  setUp(() {
    requests.clear();
    linked = false;
    suggest = false;
    runError = _err866;
  });

  testWidgets('Zugang: Vaultwarden-Eintrag suchen und zuordnen', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const SystemAccessPage(kind: 'fritzbox', id: 1, name: 'Homelab')));
    await t.pumpAndSettle();
    expect(find.text('FRITZ!Box Homelab (RIMPERIO)'), findsOneWidget);
    expect(find.text('keins'), findsOneWidget);

    await t.enterText(find.widgetWithText(TextField, 'Suchen: Name, Benutzer, Adresse'), 'fritz');
    await t.tap(find.byTooltip('Suchen'));
    await t.pumpAndSettle();
    expect(_sent('GET', '/api/vault/items').single.url.queryParameters['q'], 'fritz');
    expect(find.text('Synology'), findsOneWidget);

    await t.tap(find.text('Zuordnen').first);
    await t.pumpAndSettle();
    expect(find.text('Eintrag zuordnen?'), findsOneWidget);
    await t.tap(find.widgetWithText(FilledButton, 'Zuordnen'));
    await t.pumpAndSettle();
    final put = _sent('PUT', '/api/vault/systems/fritzbox/1').single;
    expect(jsonDecode(put.body), {'cipher_id': 'c1', 'test': true});
    expect(find.text('Vaultwarden · zugeordnet'), findsOneWidget);
    expect(find.text('benutzt'), findsOneWidget);
  });

  testWidgets('Zugang: Vorschlag aus Vaultwarden übernehmen', (t) async {
    _big(t);
    suggest = true;
    await t.pumpWidget(_wrap(_session(), const SystemAccessPage(kind: 'fritzbox', id: 1, name: 'Homelab')));
    await t.pumpAndSettle();
    expect(find.text('Vorschlag aus Vaultwarden'), findsOneWidget);
    expect(find.textContaining('Benutzer Backup · mit TOTP'), findsOneWidget);
    expect(find.text('Fritz!Box User'), findsOneWidget); // andere bleiben wählbar
    await t.tap(find.text('Übernehmen'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Zuordnen'));
    await t.pumpAndSettle();
    expect(jsonDecode(_sent('PUT', '/api/vault/systems/fritzbox/1').single.body), {'cipher_id': 'c1', 'test': true});
    expect(find.text('Zugeordnet ist der passende Eintrag'), findsOneWidget);
    expect(find.text('Übernehmen'), findsNothing);
  });

  testWidgets('Zugang Proxmox: Token im Tresor, ohne TOTP, vorher an Proxmox geprüft', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const SystemAccessPage(kind: 'pve', id: 3, name: 'pve1')));
    await t.pumpAndSettle();
    expect(find.text('Token-ID / Benutzer'), findsOneWidget);
    expect(find.text('root@pam!rimperio'), findsWidgets); // Anzeige und Hinweis im Feld
    expect(find.text('TOTP (Einmalkennwort)'), findsNothing);
    expect(find.textContaining('TOTP-Schlüssel'), findsNothing);
    await t.enterText(find.widgetWithText(TextField, 'Neues Token-Geheimnis / Passwort'), 'neu-geheim');
    await t.tap(find.text('Prüfen und speichern'));
    await t.pumpAndSettle();
    expect(jsonDecode(_sent('PUT', '/api/vault/systems/pve/3').single.body), {'test': true, 'password': 'neu-geheim'});
    expect(find.text('Zugang gespeichert. Anmeldung an Proxmox geprüft.'), findsOneWidget);
  });

  testWidgets('Zugang: Suche nennt die Zahl der Einträge', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const SystemAccessPage(kind: 'fritzbox', id: 1, name: 'Homelab')));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Suchen'));
    await t.pumpAndSettle();
    expect(find.text('2 von 40 Anmelde-Einträgen'), findsOneWidget);
  });

  testWidgets('Zugang: Passwort und TOTP ändern', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const SystemAccessPage(kind: 'fritzbox', id: 1, name: 'Homelab')));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Neues Passwort'), 'neu!');
    await t.enterText(find.widgetWithText(TextField, 'TOTP-Schlüssel (Einrichtungsschlüssel oder otpauth://)'),
        'JBSW Y3DP EHPK 3PXP');
    await t.tap(find.text('Prüfen und speichern'));
    await t.pumpAndSettle();
    final put = _sent('PUT', '/api/vault/systems/fritzbox/1').single;
    expect(jsonDecode(put.body), {'test': true, 'password': 'neu!', 'totp': 'JBSW Y3DP EHPK 3PXP'});
  });

  testWidgets('Sicherung: nach Fehler 866 Knopf zum Zugang', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(), const FritzBackupPage(id: 1, name: 'Homelab')));
    await t.pumpAndSettle();
    expect(find.text('Zugang mit TOTP einrichten'), findsOneWidget);
    await t.tap(find.text('Zugang mit TOTP einrichten'));
    await t.pumpAndSettle();
    expect(find.text('Zugang · Homelab'), findsOneWidget);
  });

  testWidgets('Sicherung: auch nach abgelaufener Bestätigung an der Box (ohne „866“)', (t) async {
    _big(t);
    // Server 0.19.1+: Weg über die Taste lief ab - Meldung ohne „866“
    runError = 'X_AVM-DE_GetConfigFile: an der Box nicht bestätigt – eine Taste an der Box drücken';
    await t.pumpWidget(_wrap(_session(), const FritzBackupPage(id: 2, name: 'Homelab')));
    await t.pumpAndSettle();
    expect(find.text('Zugang mit TOTP einrichten'), findsOneWidget);
  });

  testWidgets('Sicherung: ohne system-access kein Knopf', (t) async {
    _big(t);
    await t.pumpWidget(_wrap(_session(access: false), const FritzBackupPage(id: 1, name: 'Homelab')));
    await t.pumpAndSettle();
    expect(find.text('Zugang mit TOTP einrichten'), findsNothing);
  });
}
