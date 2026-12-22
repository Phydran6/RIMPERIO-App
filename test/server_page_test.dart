// ---------------------------------------------------------------------------
// Datei:        test/server_page_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.22.23.58.00
//
// Beschreibung: RIMPERIO-Server gegen einen simulierten Server: „Auf GitHub
//               ansehen“ öffnet das passende Release, die Zusatzdienste stehen
//               nicht mehr hier, sondern als eigener Abschnitt unter „Mehr“.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/more_page.dart';
import 'package:rimperio_app/screens/server_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

Session _session() {
  final client = MockClient((r) async {
    final data = r.url.path == '/api/app/server/update'
        ? {
            'installed': '0.62.1', 'available': '0.62.1', 'update_available': false, 'host_access': true,
            'reason': 'Der installierte Stand entspricht GitHub.', 'target_ref': 'v0.62.1', 'notes': '',
          }
        : {'detail': 'unbekannt'};
    return http.Response.bytes(utf8.encode(jsonEncode(data)), data.containsKey('detail') ? 404 : 200,
        headers: {'content-type': 'application/json'});
  });
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: client);
  s.bootstrap = {
    'server': {'capabilities': ['server-containers', 'server-update'], 'version': '0.62.1'},
    'user': {'username': 'admin', 'is_admin': true, 'role': 'admin'},
  };
  return s;
}

Widget _wrap(Widget child) => SessionScope(
      session: _session(),
      child: MaterialApp(theme: RimTheme.dark(), home: child),
    );

void main() {
  test('GitHub-Adresse: Release bei Tag, sonst die Liste', () {
    const base = 'https://github.com/Phydran6/RIMPERIO-Server/releases';
    expect(serverReleaseUri('v0.62.1').toString(), '$base/tag/v0.62.1');
    expect(serverReleaseUri('main').toString(), base);
    expect(serverReleaseUri(null).toString(), base);
    expect(serverReleaseUri('v1/../../x').toString(), base);
  });

  testWidgets('RIMPERIO-Server: Absprung zu GitHub, keine Zusatzdienste', (t) async {
    final opened = <String>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
      opened.add('${(c.arguments as Map)['url']}');
      return true;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    await t.pumpWidget(_wrap(const ServerPage()));
    await t.pumpAndSettle();
    expect(find.text('Zusatzdienste'), findsNothing);
    await t.tap(find.text('Auf GitHub ansehen'));
    await t.pumpAndSettle();
    expect(opened, ['https://github.com/Phydran6/RIMPERIO-Server/releases/tag/v0.62.1']);
  });

  testWidgets('Mehr: Zusatzdienste als eigener Abschnitt', (t) async {
    t.view.physicalSize = const Size(1080, 6400);
    t.view.devicePixelRatio = 2.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_wrap(const Scaffold(body: MorePage())));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('RIMPERIO-Server'), findsOneWidget);
    expect(find.textContaining(RegExp('zusatzdienste', caseSensitive: false)), findsOneWidget);
    expect(find.text('Open WebUI, n8n, Portainer & Co.'), findsOneWidget);
  });
}
