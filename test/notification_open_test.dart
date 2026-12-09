// ---------------------------------------------------------------------------
// Datei:        test/notification_open_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.08.12.00.00
//
// Beschreibung: Benachrichtigung antippen → Meldung und System: Payload hin
//               und zurück, Ziel aus „target“ oder (ältere Server) aus den Daten.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rimperio_app/core/notifications.dart';
import 'package:rimperio_app/screens/notification_open.dart';

void main() {
  test('Payload: Meldung samt Ziel kommt zurück', () {
    final n = {'id': 7, 'title': 'NAS', 'target': {'kind': 'nas', 'id': 3}};
    final back = notificationFromPayload(notificationPayloadPrefix + jsonEncode(n));
    expect(back?['id'], 7);
    expect(targetOf(back!)?['kind'], 'nas');
    expect(notificationFromPayload(appUpdatePayload), isNull);
    expect(notificationFromPayload('n:{kaputt'), isNull);
  });

  test('Ziel: target vom Server, sonst aus den Daten', () {
    expect(targetOf({'target': {'kind': 'agent', 'id': 'u1'}})?['id'], 'u1');
    expect(targetOf({'data': {'agent_uid': 'u2', 'hostname': 'pc'}})?['kind'], 'agent');
    expect(targetOf({'category': 'patch', 'data': {'run_id': 4}})?['kind'], 'patch_run');
    expect(targetOf({'data': {'nas_id': 2}})?['kind'], 'nas');
    expect(targetOf({'action': 'rimperio_update'})?['kind'], 'server');
    expect(targetOf({'title': 'nichts'}), isNull);
    expect(targetLabel({'kind': 'agent', 'name': 'pc'}), 'Rechner pc öffnen');
  });
}
