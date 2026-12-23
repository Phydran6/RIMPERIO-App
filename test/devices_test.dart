// ---------------------------------------------------------------------------
// Datei:        test/devices_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.22.22.52.19
//
// Beschreibung: Geräte: Das Aktionsblatt lässt sich bis zum letzten Eintrag
//               scrollen, auch auf kleinen Bildschirmen und mit großer Schrift.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/devices_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

Session _session() {
  final client = MockClient((r) async {
    final body = r.url.path == '/api/app/devices'
        ? {
            'items': [
              {
                'host': 'win01',
                'ip': '192.0.2.10',
                'os': 'Windows 11',
                'type': 'windows',
                'platform': 'windows',
                'agent_uid': 'pc1',
                'online': true,
                'rmm_online': true,
              },
            ],
          }
        : <String, Object?>{};
    return http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {
      'capabilities': ['ai-chat', 'remote-console', 'rdp', 'patch-installable'],
      'version': 'test',
    },
    'user': {'username': 'admin', 'is_admin': true, 'role': 'admin'},
  };
  return s;
}

void main() {
  for (final (name, size, scale) in [
    ('normaler Bildschirm', const Size(384, 833), 1.0),
    ('kleiner Bildschirm, große Schrift', const Size(360, 560), 1.6),
  ]) {
    testWidgets('Aktionsblatt bis „Updates“ erreichbar: $name', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1.0;
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearAllTestValues);
      await t.pumpWidget(SessionScope(
        session: _session(),
        child: MaterialApp(theme: RimTheme.dark(), home: const Scaffold(body: DevicesPage())),
      ));
      await t.pumpAndSettle();
      await t.tap(find.text('win01'));
      await t.pumpAndSettle();
      expect(find.text('Rechner'), findsOneWidget);

      final sheet = find.byType(BottomSheet);
      await t.drag(find.descendant(of: sheet, matching: find.byType(Scrollable)).first, const Offset(0, -1500));
      await t.pumpAndSettle();
      final updates = find.descendant(of: sheet, matching: find.text('Updates'));
      expect(updates.hitTestable(), findsOneWidget);
      expect(t.getRect(updates).bottom, lessThanOrEqualTo(size.height));
      expect(t.takeException(), isNull);
    });
  }
}
