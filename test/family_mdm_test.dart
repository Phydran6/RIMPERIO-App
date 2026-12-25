// ---------------------------------------------------------------------------
// Datei:        test/family_mdm_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.25.21.30.00
//
// Beschreibung: „Familie“ und „Mobilgeräte“ gegen einen simulierten Server:
//               Pause, mehr Zeit, Wunsch, Regeln, Befehle, Freigabe, Einladung.
//               Prüft die Anfragen, die rausgehen, und dass nichts abstürzt.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/family_page.dart';
import 'package:rimperio_app/screens/mdm_page.dart';
import 'package:rimperio_app/screens/notification_open.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final requests = <http.Request>[];
Map<String, dynamic> now = {};

Map<String, dynamic> _child(int id, String name) => {
      'id': id, 'name': name, 'color': 'pink', 'now': now, 'used': 72, 'limit': id == 1 ? 90 : null, 'requests': 0, 'holiday_until': '',
      'devices': [
        {'id': 1, 'kind': 'pc', 'label': '', 'name': 'PC · $name', 'minutes': 72, 'problem': id == 1 ? '' : 'Agent zu alt', 'hint': ''},
      ],
      'rules': {
        'days': {for (final d in familyDays.keys) d: {'from': '07:00', 'to': '20:00', 'limit': d == 'mon' ? 90 : null, 'off': d == 'sun'}},
        'always': [], 'learning': [], 'blocked': ['steam.exe'], 'app_limits': {'minecraft.exe': 30}, 'store': 'ask', 'web': 'adult',
        'sites_allowed': [],
      },
    };

final _device = {
  'id': 7, 'platform': 'ios', 'display_name': 'Mias iPhone', 'user_name': 'Mia', 'serial': 'C39', 'model': 'iPhone 16', 'os_version': '26.1',
  'status_label': 'verwaltet', 'channel_label': 'Gerät', 'supervised': true, 'compliance': 'violation', 'lost_mode': false, 'battery': 80,
  'storage_total': 128.0, 'storage_free': 64.2, 'last_seen_at': '2026-12-25T10:00:00', 'push_error': '',
  'compliance_detail': [{'label': 'Code gesetzt', 'state': 'violation', 'text': 'Kein Code'}],
  'policies': [{'name': 'Unser WLAN', 'status': 'installed', 'errors': []}],
  'commands': [
    {'key': 'lock', 'label': 'Sperren', 'hint': '', 'danger': false, 'blocked': '', 'fields': [
      {'name': 'message', 'label': 'Nachricht', 'type': 'text', 'required': true, 'hint': '', 'default': null},
    ]},
    {'key': 'wipe', 'label': 'Zurücksetzen', 'hint': 'Alles weg.', 'danger': true, 'blocked': '', 'fields': []},
    {'key': 'locate', 'label': 'Orten', 'hint': '', 'danger': false, 'blocked': 'Nur im Verloren-Modus', 'fields': []},
  ],
};

Object? _route(http.Request r) => switch (r.url.path) {
      '/api/family' || '/api/family/action' => {'children': [_child(1, 'Mia'), _child(2, 'Ben')], 'mode': 'home', 'can_manage': true},
      '/api/family/requests' => [
          {'id': 5, 'child_id': 1, 'child': 'Mia', 'text': 'Mia möchte 30 Minuten mehr.', 'data': {'minutes': 30, 'note': 'bitte'}, 'created_at': '2026-12-25T10:00:00Z'},
        ],
      '/api/family/children/1' || '/api/family/children/1/action' || '/api/family/children/1/rules' => _child(1, 'Mia'),
      '/api/family/children/1/usage' => {
          'days': [for (var d = 11; d < 25; d++) {'day': '2026-12-$d', 'minutes': d * 3}],
          'apps': [{'id': 'minecraft.exe', 'name': 'Minecraft', 'minutes': 60}],
        },
      '/api/family/children/1/apps' => [{'id': 'minecraft.exe', 'name': 'Minecraft'}, {'id': 'com.video', 'name': 'Video'}],
      '/api/mdm/devices' => [_device],
      '/api/mdm/devices/7' => _device,
      '/api/mdm/devices/7/apps' => [{'name': 'Karten', 'version': '1', 'managed': true, 'system': false, 'error': '', 'update_available': true}],
      '/api/mdm/devices/7/history' => {'commands': [{'label': 'Sperren', 'status': 'done', 'created_at': '2026-12-25T10:00:00'}], 'events': []},
      '/api/mdm/approvals' => [{'id': 3, 'label': 'Zurücksetzen', 'created_by': 'anna', 'own': false, 'device': _device}],
      '/api/mdm/enrollments' => {
          'url': 'https://rmm.test/api/mdm/enroll/abc',
          'qr': 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
        },
      _ => {'status': 'queued'},
    };

Session _session({List<String> caps = const ['family', 'mdm']}) {
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: MockClient((r) async {
    requests.add(r);
    return http.Response.bytes(utf8.encode(jsonEncode(_route(r))), 200, headers: {'content-type': 'application/json'});
  }));
  s.bootstrap = {
    'server': {'capabilities': caps, 'version': 'test'},
    'user': {'username': 'admin', 'is_admin': true, 'role': 'admin'},
  };
  return s;
}

Future<void> _show(WidgetTester t, Widget page) async {
  t.view.physicalSize = const Size(1080, 6400);
  t.view.devicePixelRatio = 2.5;
  addTearDown(t.view.reset);
  requests.clear();
  now = {'mode': 'open', 'reason': '', 'until': 4102444800, 'left': 18};
  await t.pumpWidget(SessionScope(session: _session(), child: MaterialApp(theme: RimTheme.dark(), home: page)));
  await t.pumpAndSettle();
}

/// Letzte schreibende Anfrage: „POST /pfad“ und Inhalt.
List<Object?> _sent() {
  final r = requests.lastWhere((r) => r.method != 'GET');
  return ['${r.method} ${r.url.path}', jsonDecode(r.body)];
}

void main() {
  test('Texte', () {
    expect(fmtMinutes(45), '45 Min.');
    expect(fmtMinutes(120), '2 Std.');
    expect(fmtMinutes(95), '1 Std. 35 Min.');
    final at = DateTime(2026, 12, 26, 7);
    expect(fmtUntil(at.millisecondsSinceEpoch ~/ 1000, DateTime(2026, 12, 25, 22)), 'morgen, 07:00 Uhr');
    expect(fmtUntil(at.millisecondsSinceEpoch ~/ 1000, DateTime(2026, 12, 23)), 'Samstag, 07:00 Uhr');
    expect(nowText({'mode': 'blocked', 'reason': 'pause', 'until': 0}).$3, 'bis jemand weitermachen lässt');
  });

  testWidgets('Familie: Pause für alle, mehr Zeit, Wunsch', (t) async {
    await _show(t, const FamilyPage());
    expect(find.text('Heute 1 Std. 12 Min. von 1 Std. 30 Min.'), findsOneWidget);
    expect(find.text('Ein Gerät braucht Aufmerksamkeit'), findsOneWidget);
    await t.tap(find.text('Pause für alle'));
    await t.pumpAndSettle();
    expect(_sent(), ['POST /api/family/action', {'do': 'pause', 'minutes': 0}]);
    await t.tap(find.text('Mehr Zeit').first);
    await t.pumpAndSettle();
    await t.tap(find.text('+ 30 Min.'));
    await t.pumpAndSettle();
    expect(_sent(), ['POST /api/family/children/1/action', {'do': 'extra', 'minutes': 30}]);
    await t.tap(find.text('Erlauben'));
    await t.pumpAndSettle();
    await t.tap(find.text('15 Min.'));
    await t.pumpAndSettle();
    expect(_sent(), ['POST /api/family/requests/5', {'approve': true, 'minutes': 15}]);
  });

  testWidgets('Kind: Tag für alle Schultage, Apps, Webfilter', (t) async {
    await _show(t, const FamilyChildPage(id: 1));
    expect(find.text('07:00 bis 20:00 Uhr, höchstens 1 Std. 30 Min.'), findsOneWidget);
    expect(find.text('keine Gerätezeit'), findsOneWidget);
    await t.tap(find.text('Montag'));
    await t.pumpAndSettle();
    await t.tap(find.text('Für Montag bis Freitag'));
    await t.tap(find.text('Speichern'));
    await t.pumpAndSettle();
    final days = ((_sent().last as Map)['rules'] as Map)['days'] as Map;
    expect(days.keys, ['mon', 'tue', 'wed', 'thu', 'fri']);
    expect(days['fri'], {'from': '07:00', 'to': '20:00', 'limit': 90, 'off': false});

    await t.tap(find.text('Apps und Programme'));
    await t.pumpAndSettle();
    expect(find.text('steam.exe'), findsOneWidget);
    await t.tap(find.byTooltip('Regel für Video'));
    await t.pumpAndSettle();
    await t.tap(find.text('Nie erlaubt').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Speichern'));
    await t.pumpAndSettle();
    expect((_sent().last as Map)['rules'],
        {'blocked': ['steam.exe', 'com.video'], 'always': [], 'learning': [], 'app_limits': {'minecraft.exe': 30}});
    await t.tap(find.text('Webfilter'));
    await t.pumpAndSettle();
    await t.tap(find.text('aus'));
    await t.pumpAndSettle();
    expect((_sent().last as Map)['rules'], {'web': 'off'});
  });

  testWidgets('Mobilgeräte: Freigabe, Befehl mit Angabe, Zurücksetzen mit Namen', (t) async {
    await _show(t, const MdmPage());
    await t.tap(find.text('Freigeben'));
    await t.pumpAndSettle();
    await t.tap(find.text('Freigeben').last);
    await t.pumpAndSettle();
    expect(_sent().first, 'POST /api/mdm/approvals/3/approve');
    await t.tap(find.text('Mias iPhone'));
    await t.pumpAndSettle();
    expect(find.text('Kein Code'), findsOneWidget);
    expect(find.text('Nur im Verloren-Modus'), findsOneWidget);
    await t.tap(find.text('Sperren'));
    await t.pumpAndSettle();
    await t.tap(find.text('Senden'));
    await t.pumpAndSettle();
    expect(find.text('Bitte ausfüllen'), findsOneWidget);
    await t.enterText(find.byType(TextFormField), 'Bitte melden');
    await t.tap(find.text('Senden'));
    await t.pumpAndSettle();
    expect(_sent(), ['POST /api/mdm/devices/7/commands', {'kind': 'lock', 'values': {'message': 'Bitte melden'}, 'confirm': ''}]);
    await t.tap(find.text('Zurücksetzen'));
    await t.pumpAndSettle();
    await t.tap(find.text('Senden'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'mias iphone');
    await t.pump();
    await t.tap(find.text('Ausführen'));
    await t.pumpAndSettle();
    expect(_sent().last, {'kind': 'wipe', 'values': <String, Object?>{}, 'confirm': 'Mias iPhone'});
    await t.tap(find.text('Apps'));
    await t.pumpAndSettle();
    expect(find.text('Karten'), findsOneWidget);
  });

  testWidgets('Einladung mit QR-Code', (t) async {
    await _show(t, const MdmInvitePage());
    await t.tap(find.text('Privates Android, Daten getrennt'));
    await t.pumpAndSettle();
    await t.tap(find.text('Einladung anlegen'));
    await t.pumpAndSettle();
    expect(_sent().last, {'platform': 'android', 'channel': 'work', 'ownership': 'personal', 'user_name': ''});
    expect(find.text('https://rmm.test/api/mdm/enroll/abc'), findsOneWidget);
  });

  testWidgets('Meldung führt zum Kind', (t) async {
    await _show(t, const Scaffold(body: Text('Start')));
    final context = t.element(find.text('Start'));
    openTarget(context, {'kind': 'family', 'id': 1});
    await t.pumpAndSettle();
    expect(find.byType(UsageBars), findsOneWidget);
    expect(targetLabel({'kind': 'mdm', 'name': 'Mias iPhone'}), 'Mobilgerät Mias iPhone öffnen');
  });
}
