// ---------------------------------------------------------------------------
// Datei:        test/mdm_backup_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.20.19.00
//
// Beschreibung: Sicherungen der Handys gegen einen simulierten Server: „Alles
//               sichern“ und einzelne Schalter, Zustand je Handy, jetzt
//               sichern, Stände, Apps, Bilder und Dateien zurückholen oder
//               löschen, alles auf ein anderes Handy übertragen, älterer
//               Server. Prüft die Anfragen, die rausgehen.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/api.dart';
import 'package:rimperio_app/core/server_address.dart';
import 'package:rimperio_app/core/session.dart';
import 'package:rimperio_app/screens/backup_job_edit_page.dart';
import 'package:rimperio_app/screens/mdm_backup_page.dart';
import 'package:rimperio_app/screens/mdm_files_page.dart';
import 'package:rimperio_app/screens/mdm_restore_page.dart';
import 'package:rimperio_app/ui/scope.dart';
import 'package:rimperio_app/ui/theme.dart';

final requests = <http.Request>[];

/// Was der simulierte Server gerade weiß.
Map<String, dynamic> settings = {}, papa = {}, neu = {}, alt = {};
Map<String, dynamic>? order;
List<Map<String, dynamic>> copies = [];
int failNext = 0;

const kinds = [
  {'key': 'contacts', 'label': 'Kontakte', 'text': 'Namen, Nummern, Adressen'},
  {'key': 'calendar', 'label': 'Kalender', 'text': 'Termine und Erinnerungen'},
  {'key': 'calls', 'label': 'Anrufliste', 'text': 'Wer wann angerufen hat, keine Gespräche'},
  {'key': 'sms', 'label': 'SMS', 'text': 'Textnachrichten, ohne Bilder'},
  {'key': 'wallpaper', 'label': 'Hintergrundbild', 'text': 'Start- und Sperrbildschirm'},
  {'key': 'settings', 'label': 'Einstellungen', 'text': 'Helligkeit, Töne, Internet'},
];
const everything = ['contacts', 'calendar', 'calls', 'sms', 'wallpaper', 'settings'];

String ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, dynamic> _brief(String key, String state, {String text = '', String error = ''}) => {
      'key': key, 'label': kinds.firstWhere((k) => k['key'] == key)['label'], 'state': state, 'error': error, 'text': text,
      'at': text.isEmpty ? null : ago(const Duration(hours: 3)),
    };

Map<String, dynamic> _phone(int id, String name, {String user = '', bool enrolled = true, int apps = 0, int present = 0, int deleted = 0, bool all = true, String media = 'ok', List data = const [], String? at}) => {
      'device_id': id, 'name': name, 'user_name': user, 'child': false, 'apps': apps, 'backups': apps, 'used': apps * 5e7 + present * 2e6,
      'last': at == null ? {} : {'at': at, 'saved': apps, 'failed': [], 'error': '', 'access': true}, 'problem': '',
      'active': enrolled, 'supported': true, 'ready': true, 'enrolled': enrolled,
      'media': {'active': enrolled, 'all': all, 'state': media, 'problem': media == 'grant' ? 'Am Handy noch nicht erlaubt.' : '', 'present': present, 'deleted': deleted, 'used': present * 2e6},
      'data': data, 'transfer': null,
    };

void _reset() {
  requests.clear();
  order = null;
  copies = [];
  failNext = 0;
  settings = {
    'mode': 'home', 'app_backup': true, 'backup_files': true, 'backup_media': true, 'backup_all_files': true, 'backup_data': [...everything],
    'backup_self': true, 'backup_keep': 3, 'backup_quota_gb': 20, 'backup_media_gb': 100, 'backup_media_days': 90,
  };
  papa = _phone(8, 'Papas Handy', user: 'Papa', apps: 12, present: 1203, deleted: 4, at: ago(const Duration(hours: 3)), media: 'grant', data: [
    _brief('contacts', 'ok', text: '214 Kontakte'),
    _brief('calendar', 'grant'),
    _brief('calls', 'error', text: '90 Anrufe', error: 'Android gibt die Liste gerade nicht heraus.'),
    _brief('sms', 'ok', text: '318 SMS'),
    _brief('wallpaper', 'empty', error: 'Auf dem Handy gibt es davon nichts.'),
    _brief('settings', 'ok', text: '41 Einstellungen'),
  ]);
  neu = _phone(10, 'Neues Handy', user: 'Oma');
  alt = _phone(11, 'Altes Handy', user: 'Oma', enrolled: false, apps: 1, present: 1, at: ago(const Duration(days: 9)), data: [_brief('contacts', 'disabled', text: 'ein Kontakt')]);
}

Map<String, dynamic> _file(int id, String name, {String folder = 'DCIM/Camera', String kind = 'image', bool gone = false, bool replaced = false}) => {
      'id': id, 'path': '$folder/$name', 'name': name, 'folder': folder, 'kind': kind, 'size': 2400000, 'modified': DateTime(2026, 12, 1, 9, 5).millisecondsSinceEpoch,
      'preview': kind == 'image', 'deleted_at': gone ? ago(const Duration(days: 2)) : null, 'replaced': replaced,
    };

Map<String, dynamic> _media(Map<String, String> q) {
  final gone = q['deleted'] == 'true', offset = int.parse(q['offset']!), limit = int.parse(q['limit']!);
  final all = [
    if (q['what'] == 'files') _file(900, 'Rechnung.pdf', folder: 'Download', kind: 'file')
    else if (gone) ...[_file(501, 'katze.jpg', gone: true), _file(502, 'strand.mp4', kind: 'video', gone: true, replaced: true)]
    else for (var n = 0; n < 70; n++) _file(100 + n, 'bild$n.jpg'),
  ].where((f) => '${f['path']}'.toLowerCase().contains((q['q'] ?? '').toLowerCase())).toList();
  return {
    'active': true, 'all': true, 'state': 'ok', 'problem': '', 'present': 1203, 'deleted': 4, 'used': 2406000000, 'days': 90, 'quota_gb': 100,
    'total': all.length, 'rows': all.skip(offset).take(limit).toList(),
  };
}

Map<String, dynamic> _version(int id, String kind, String text, int days, {bool same = true}) => {
      'id': id, 'kind': kind, 'label': 'Kontakte', 'count': 214, 'text': text, 'size': 48000, 'note': '',
      'created_at': DateTime(2026, 12, 20 - days, 8, 30).toUtc().toIso8601String(), 'seen_at': DateTime(2026, 12, 20 - (same ? days : 0), 8, 30).toUtc().toIso8601String(),
    };

Object? _route(http.Request r) {
  final path = r.url.path, body = r.body.isEmpty ? const {} : jsonDecode(r.body) as Map;
  switch ('${r.method} $path') {
    case 'GET /api/mdm/org':
      return {'settings': settings};
    case 'PUT /api/mdm/org':
      settings = {...settings, ...(body['settings'] as Map).cast<String, dynamic>()};
      return {'settings': settings};
    case 'GET /api/mdm/backups':
      return {'mode': settings['mode'], 'kinds': kinds, 'devices': [papa, {...neu, 'transfer': order}, alt]};
    case 'GET /api/mdm/devices/8/data':
      return {
        'active': true, 'on': true, 'ready': true, 'used': 96000,
        'kinds': [
          for (final k in kinds)
            {
              'key': k['key'], 'label': k['label'], 'private': true, 'attended': k['key'] == 'sms', 'state': 'ok', 'error': '',
              'versions': [
                if (k['key'] == 'contacts') ...[_version(31, 'contacts', '214 Kontakte', 1, same: false), _version(30, 'contacts', '213 Kontakte', 4)],
                if (k['key'] == 'sms') _version(50, 'sms', '318 SMS', 1),
              ],
            },
        ],
      };
    case 'POST /api/mdm/data/31/restore':
      return {'text': 'Das Handy holt den Stand jetzt.'};
    case 'POST /api/mdm/data/50/restore':
      return {'text': 'Am Handy erscheint gleich ein Hinweis. Dort antippen.'};
    case 'GET /api/mdm/devices/8/backups':
      return {
        ...papa, 'last': {...papa['last'] as Map, 'failed': [{'package': 'org.kaputt', 'name': 'Kaputt', 'text': 'Datei nicht lesbar'}]},
        'rows': [
          {'id': 4, 'package': 'com.whatsapp', 'name': 'WhatsApp', 'version': '2.26', 'size': 90000000, 'permissions': 3, 'files': 2, 'complete': true, 'note': '', 'created_at': ago(const Duration(days: 1))},
          {'id': 3, 'package': 'com.whatsapp', 'name': 'WhatsApp', 'version': '2.25', 'size': 88000000, 'permissions': 3, 'files': 0, 'complete': true, 'note': '', 'created_at': ago(const Duration(days: 9))},
          {'id': 5, 'package': 'org.karten', 'name': 'Karten', 'version': '1', 'size': 1000000, 'permissions': 0, 'files': 0, 'complete': false, 'note': '', 'created_at': ago(const Duration(days: 1))},
        ],
      };
    case 'GET /api/mdm/devices/8/media':
      return _media(r.url.queryParameters);
    case 'GET /api/mdm/devices/11/transfer':
    case 'GET /api/mdm/devices/8/transfer':
      final same = path.contains('/11/');
      return {
        'reason': '', 'same_person': same, 'manual': true, 'apps': {'count': 1, 'size': 50000000}, 'files': {'count': 1, 'size': 2400000}, 'running': order,
        'data': [
          {..._version(40, 'contacts', 'ein Kontakt', 1), 'possible': same},
          if (!same) {..._version(42, 'sms', '318 SMS', 1), 'label': 'SMS', 'possible': false, 'reason': 'Braucht „RIMPERIO Verwaltung“ ab 1.11.0.'},
          {..._version(41, 'settings', '41 Einstellungen', 1), 'label': 'Einstellungen', 'possible': true},
        ],
      };
    case 'POST /api/mdm/devices/11/transfer':
      order = {'id': 77, 'kind': 'device_restore', 'status': 'queued', 'result': {}, 'payload': {'from': 11, 'name': 'Altes Handy'}};
      return {'text': ['Am Handy erscheint gleich ein Hinweis.', '41 Einstellungen werden zurückgestellt.']};
    case 'GET /api/mdm/devices/8/jobs':
      return {'jobs': copies, 'runs': [], 'parts': []};
    case 'GET /api/backups/targets':
      return [{'id': 5, 'name': 'HiDrive', 'kind': 'webdav', 'kind_label': 'WebDAV', 'enabled': true}];
    case 'GET /api/backups/jobs':
      return copies;
    case 'POST /api/backups/jobs':
      copies = [{...body.cast<String, dynamic>(), 'id': 6, 'targets': [{'id': 5, 'name': 'HiDrive', 'kind': 'webdav'}], 'running': false, 'last_status': null, 'last_ok_at': null}];
      return copies.single;
    case 'DELETE /api/mdm/commands/77':
      order = null;
  }
  return {'ok': true, 'status': 'queued'};
}

final _dot = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

/// [old]: Server vor 0.86.0, [sms]: ab 0.87.0.
Session _session({bool old = false, bool sms = true}) {
  final s = Session();
  s.server = ServerAddress.parse('https://rmm.test');
  s.api = Api(s.server!, token: 'x', client: MockClient((r) async {
    requests.add(r);
    if (r.url.path.endsWith('/thumb')) return http.Response.bytes(_dot, 200, headers: {'content-type': 'image/jpeg'});
    if (failNext > 0 && r.method != 'GET') {
      failNext--;
      return http.Response.bytes(utf8.encode('{"detail": "Das geht gerade nicht."}'), 409, headers: {'content-type': 'application/json'});
    }
    return http.Response.bytes(utf8.encode(jsonEncode(_route(r))), 200, headers: {'content-type': 'application/json'});
  }));
  s.bootstrap = {
    'server': {'capabilities': ['mdm', 'mdm-app-backup', if (!old) ...['mdm-data-backup', if (sms) 'mdm-sms-backup', 'backup-mobile', 'backup-multi-target']], 'version': 'test'},
    'user': {'username': 'admin', 'is_admin': true, 'role': 'admin'},
  };
  return s;
}

Future<void> _show(WidgetTester t, Widget page, {bool old = false, bool sms = true}) async {
  t.view.physicalSize = const Size(1080, 5000);
  t.view.devicePixelRatio = 2.5;
  addTearDown(t.view.reset);
  await t.pumpWidget(SessionScope(session: _session(old: old, sms: sms), child: MaterialApp(theme: RimTheme.dark(), home: page)));
  await t.pumpAndSettle();
}

/// Letzte schreibende Anfrage: „POST /pfad“ und Inhalt.
List<Object?> _sent() {
  final r = requests.lastWhere((r) => r.method != 'GET');
  return ['${r.method} ${r.url.path}', r.body.isEmpty ? null : jsonDecode(r.body)];
}

Future<void> _tap(WidgetTester t, Object what) async {
  await t.tap(what is Finder ? what : find.text('$what'));
  await t.pumpAndSettle();
}

void main() {
  setUp(_reset);

  test('Was fehlt noch?', () {
    expect(backupGaps(settings, kinds), isEmpty);
    expect(backupGaps({'app_backup': true, 'backup_files': true, 'backup_media': true, 'backup_data': ['calls']}, kinds),
        ['alle übrigen Dateien', 'Kontakte', 'Kalender', 'SMS', 'Hintergrundbild', 'Einstellungen']);
    final open = backupTrouble(papa);
    expect(open.consent, ['Kalender', 'Bilder und Dateien']);
    expect(open.other, ['Anrufliste: Android gibt die Liste gerade nicht heraus.']);
    expect(backupTrouble(neu).other, isEmpty);
    // Was die Person am Handy ausgeschaltet hat, ist kein Fehler.
    final chosen = backupTrouble({...neu, 'media': {'active': true, 'state': 'part', 'problem': 'Nur Bilder.'}, 'data': [_brief('calls', 'off', error: 'Am Handy ausgeschaltet.')]});
    expect([...chosen.consent, ...chosen.other], isEmpty);
  });

  testWidgets('Alle Handys: alles auf einmal einschalten', (t) async {
    settings = {...settings, 'backup_media': false, 'backup_all_files': false, 'backup_data': <String>[]};
    await _show(t, const MdmBackupsPage());
    expect(find.textContaining('Noch nicht dabei: Bilder und Videos, alle übrigen Dateien, Kontakte'), findsOneWidget);
    expect(find.textContaining('nicht mehr verbunden'), findsOneWidget);
    await _tap(t, 'Alles sichern');
    expect(find.textContaining('Ohne dieses Ja bleibt es aus.'), findsOneWidget);
    await _tap(t, 'Einschalten');
    expect(_sent(), ['PUT /api/mdm/org', {'settings': {'app_backup': true, 'backup_files': true, 'backup_media': true, 'backup_all_files': true, 'backup_data': everything}}]);
    expect(find.text('Alles sichern'), findsNothing);

    await _tap(t, 'Papas Handy');
    expect(find.text('Gesichert vor 3 h'), findsOneWidget);
  });

  testWidgets('Ein Handy: Zustand je Art, jetzt sichern', (t) async {
    await _show(t, const MdmBackupPage(id: 8, name: 'Papas Handy'));
    expect(find.text('Am Handy noch erlauben'), findsOneWidget);
    expect(find.textContaining('Kalender, Bilder und Dateien: Dazu fehlt das Ja der Person.'), findsOneWidget);
    expect(find.text('214 Kontakte · vor 3 h'), findsOneWidget);
    expect(find.text('318 SMS · vor 3 h'), findsOneWidget);
    expect(find.text('Am Handy noch nicht erlaubt'), findsOneWidget);
    expect(find.text('Auf dem Handy gibt es davon nichts.'), findsOneWidget);
    expect(find.textContaining('Letzter Stand: 90 Anrufe · vor 3 h'), findsOneWidget);
    expect(find.text('1.203 vom Handy · 4 dort schon gelöscht · 2.2 GB\nAm Handy noch nicht erlaubt'), findsOneWidget);

    await _tap2(t, 'Jetzt sichern');
    expect(_sent().first, 'POST /api/mdm/devices/8/backups/run');
    expect(find.textContaining('Beauftragt.'), findsOneWidget);
    papa = {...papa, 'last': {...papa['last'] as Map, 'at': ago(Duration.zero)}};       // das Handy ist fertig
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(find.textContaining('Beauftragt.'), findsNothing);
    expect(find.text('Gesichert gerade eben'), findsOneWidget);
  });

  testWidgets('Kontakte: Stand zurückholen, löschen', (t) async {
    await _show(t, const MdmBackupPage(id: 8, name: 'Papas Handy'));
    await _tap(t, 'Kontakte');
    expect(find.text('19.12.2026, 08:30, unverändert bis 20.12.2026, 08:30'), findsOneWidget);
    await _tap(t, '214 Kontakte');
    expect(find.textContaining('Dazu kommt nur, was am Handy fehlt.'), findsWidgets);
    await _tap(t, 'Zurückholen');
    expect(_sent(), ['POST /api/mdm/data/31/restore', {}]);
    expect(find.text('Das Handy holt den Stand jetzt.'), findsOneWidget);

    await _tap(t, find.byTooltip('Mehr').last);
    await _tap(t, 'Vom Server löschen');
    await _tap(t, 'Löschen');
    expect(_sent(), ['DELETE /api/mdm/data/30', null]);
    await _tap(t, 'Alle Stände löschen');
    await _tap(t, 'Löschen');
    expect(requests.lastWhere((r) => r.method == 'DELETE').url.toString(), endsWith('/api/mdm/devices/8/data?kind=contacts'));
  });

  testWidgets('SMS: zurück geht es am Handy weiter', (t) async {
    await _show(t, const MdmDataPage(id: 8, name: 'Papas Handy', kind: 'sms', title: 'SMS'));
    await _tap(t, '318 SMS');
    expect(find.textContaining('nur, wenn die Person am Handy zustimmt'), findsWidgets);
    await _tap(t, 'Zurückholen');
    expect(_sent(), ['POST /api/mdm/data/50/restore', {}]);
    expect(find.text('Es geht am Handy weiter'), findsOneWidget);
    expect(find.text('Am Handy erscheint gleich ein Hinweis. Dort antippen.'), findsOneWidget);
    await _tap(t, 'Verstanden');
    expect(find.text('Es geht am Handy weiter'), findsNothing);
  });

  testWidgets('SMS brauchen einen neueren Server', (t) async {
    await _show(t, const MdmBackupSetupPage());
    expect(find.widgetWithText(SwitchListTile, 'SMS'), findsOneWidget);
    expect(find.textContaining('ab RIMPERIO 0.87.0'), findsNothing);
    await _show(t, const SizedBox());
    await _show(t, const MdmBackupSetupPage(), sms: false);
    expect(find.textContaining('ab RIMPERIO 0.87.0'), findsOneWidget);
  });

  testWidgets('Einrichtung: ein Schalter, eine Zahl, Fehler', (t) async {
    settings = {...settings, 'backup_data': ['contacts', 'settings'], 'backup_all_files': false};
    await _show(t, const MdmBackupSetupPage());
    Finder row(String title) => find.widgetWithText(SwitchListTile, title);
    bool on(String title) => t.widget<SwitchListTile>(row(title)).value;
    await _tap(t, row('Kalender'));
    expect(_sent().last, {'settings': {'backup_data': ['contacts', 'calendar', 'settings']}});
    await _tap(t, row('Kontakte'));
    expect(_sent().last, {'settings': {'backup_data': ['calendar', 'settings']}});
    await _tap(t, row('Alle Dateien'));
    expect(_sent().last, {'settings': {'backup_all_files': true, 'backup_media': true}});
    expect(t.widget<SwitchListTile>(row('Bilder und Videos')).onChanged, isNull);     // steckt in „Alle Dateien“
    await _tap(t, 'Am Handy Gelöschtes behalten');
    await _tap(t, '1 Jahr');
    expect(_sent().last, {'settings': {'backup_media_days': 365}});

    failNext = 1;
    await _tap(t, row('Dateien der Apps'));
    expect(find.text('Das geht gerade nicht.'), findsOneWidget);
    expect(on('Dateien der Apps'), isTrue);                                            // gilt weiter, was der Server hat
    await _tap(t, row('Handys sichern'));
    expect(on('Handys sichern'), isFalse);
    expect(t.widget<SwitchListTile>(row('Kontakte')).onChanged, isNull);
  });

  testWidgets('Apps: älteren Stand zurückspielen, löschen', (t) async {
    await _show(t, const MdmAppBackupsPage(id: 8, name: 'Papas Handy'));
    expect(find.text('Eine App nicht vollständig gesichert'), findsOneWidget);
    expect(find.textContaining('2 Stände'), findsOneWidget);
    await _tap(t, 'Karten 1');
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Zurückholen')).onPressed, isNull);   // Dateien fehlen
    await t.tapAt(const Offset(10, 10));
    await t.pumpAndSettle();
    await _tap(t, 'WhatsApp 2.26');
    await _tap(t, find.widgetWithText(FilledButton, 'Zurückholen').last);
    expect(find.text('Version 2.25, gesichert ${relativeDays(9)}'), findsOneWidget);
    await _tap(t, 'Wiederherstellen');
    expect(_sent(), ['POST /api/mdm/backups/3/restore', {'app': true, 'permissions': true, 'files': false, 'replace': false}]);
    await _tap(t, 'WhatsApp 2.26');
    await _tap(t, find.byTooltip('Vom Server löschen').first);
    await _tap(t, 'Löschen');
    expect(_sent().first, 'DELETE /api/mdm/backups/4');
  });

  testWidgets('Umzug: vom alten Handy aufs neue, abbrechen', (t) async {
    await _show(t, const MdmTransferPage(from: 11));
    expect(find.text('Bitte beide Handys auswählen.'), findsOneWidget);
    await _tap(t, find.byType(DropdownButtonFormField<int>).last);
    expect(find.textContaining('Altes Handy (Oma)'), findsOneWidget);                 // steht nur unter „Von“
    await _tap(t, find.text('Neues Handy (Oma)').last);
    expect(find.textContaining('Android fragt am neuen Handy bei jeder App einmal nach.'), findsOneWidget);
    await _tap(t, find.widgetWithText(CheckboxListTile, 'Apps'));
    await _tap(t, 'Auf „Neues Handy“ übertragen');
    expect(_sent(), ['POST /api/mdm/devices/11/transfer', {'device_id': 10, 'apps': false, 'files': true, 'data': ['contacts', 'settings']}]);
    expect(find.textContaining('41 Einstellungen werden zurückgestellt.'), findsOneWidget);
    await _tap(t, 'Verstanden');
    expect(find.text('Übertragung auf „Neues Handy“'), findsOneWidget);
    order = {...order!, 'status': 'sent', 'result': {'text': '1 von 1 Dateien'}};
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(find.textContaining('Stand: 1 von 1 Dateien'), findsOneWidget);
    await _tap(t, 'Abbrechen');
    await _tap(t, 'Nicht weiter übertragen');
    expect(_sent().first, 'DELETE /api/mdm/commands/77');
    expect(find.text('Auf „Neues Handy“ übertragen'), findsOneWidget);
  });

  testWidgets('Umzug: Persönliches nur zur selben Person', (t) async {
    await _show(t, const MdmTransferPage(from: 8, to: 10));
    final contacts = t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'Kontakte'));
    expect((contacts.value, contacts.onChanged), (false, null));
    expect(find.textContaining('Nur auf ein Handy derselben Person.'), findsOneWidget);
    expect(find.text('Braucht „RIMPERIO Verwaltung“ ab 1.11.0.'), findsOneWidget);     // den Grund nennt der Server
    expect(t.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, 'Einstellungen')).value, isTrue);
  });

  testWidgets('Bilder: gelöschtes zurückholen, auch auf ein anderes Handy; löschen', (t) async {
    await _show(t, const MdmFilesPage(id: 8, name: 'Papas Handy'));
    expect(requests.firstWhere((r) => r.url.path.endsWith('/media')).url.queryParameters, containsPair('deleted', 'false'));
    expect(requests.where((r) => r.url.path.endsWith('/thumb')), isNotEmpty);
    await _tap(t, 'Dort gelöscht (4)');
    await t.longPress(find.bySemanticsLabel('katze.jpg'));
    await t.pumpAndSettle();
    await _tap(t, find.bySemanticsLabel('strand.mp4'));
    expect(find.text('2 ausgewählt'), findsOneWidget);
    await _tap(t, 'Aufs Handy zurückholen');
    expect(find.text('dieses Handy'), findsOneWidget);
    await _tap(t, 'Neues Handy');
    expect(_sent(), ['POST /api/mdm/devices/8/media/restore', {'ids': [501, 502], 'device_id': 10}]);

    await _tap(t, find.bySemanticsLabel('strand.mp4'));                               // Auswahl ist wieder leer: öffnet die Datei
    expect(find.text('Am Handy ersetzt'), findsOneWidget);
    expect(find.text('In voller Größe ansehen'), findsNothing);
    await _tap(t, 'Vom Server löschen');
    expect(find.textContaining('Danach gibt es sie nirgends mehr.'), findsOneWidget);
    await _tap(t, 'Löschen');
    expect(_sent(), ['POST /api/mdm/devices/8/media/delete', {'ids': [502]}]);
  });

  testWidgets('Dateien: suchen, nachladen, andere Dateien', (t) async {
    await _show(t, const MdmFilesPage(id: 8, name: 'Papas Handy'));
    Iterable<Map<String, String>> asked() => requests.where((r) => r.url.path.endsWith('/media')).map((r) => r.url.queryParameters);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await t.pumpAndSettle();
    expect(asked().last['offset'], '60');
    await t.drag(find.byType(CustomScrollView), const Offset(0, 6000));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'bild7');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect((asked().last['q'], asked().last['offset']), ('bild7', '0'));
    expect(find.bySemanticsLabel('bild7.jpg'), findsOneWidget);
    await t.enterText(find.byType(TextField), '');
    await t.pump(const Duration(milliseconds: 400));
    await _tap(t, 'Andere Dateien');
    expect(find.text('Rechnung.pdf'), findsOneWidget);
  });

  testWidgets('Älterer Server: nur Apps, dazu der Hinweis', (t) async {
    await _show(t, Builder(builder: (context) => TextButton(onPressed: () => MdmBackupPage.open(context, 8, 'Papas Handy'), child: const Text('auf'))), old: true);
    await _tap(t, 'auf');
    expect(find.textContaining('RIMPERIO 0.86.0 oder neuer'), findsOneWidget);
    await _tap(t, 'Jetzt sichern');
    expect(_sent().first, 'POST /api/mdm/devices/8/backups/run');
    expect(requests.where((r) => r.url.path == '/api/mdm/backups'), isEmpty);
  });

  testWidgets('Enterprise: hier gibt es das nicht', (t) async {
    settings = {...settings, 'mode': 'company'};
    await _show(t, const MdmBackupsPage());
    expect(find.text('Nur für Familien'), findsOneWidget);
    expect(find.text('Papas Handy'), findsNothing);
  });

  testWidgets('Zweite Kopie: Auftrag für das Handy anlegen, laufen lassen', (t) async {
    await _show(t, const MdmBackupPage(id: 8, name: 'Papas Handy'));
    await _tap(t, 'An einen weiteren Ort sichern');
    expect(find.text('Papas Handy'), findsWidgets);
    expect(find.text('Was von einem Handy kommt, geht nur verschlüsselt an andere Orte.'), findsOneWidget);
    await _tap(t, 'Bilder und Dateien mitnehmen');
    await _tap(t, find.widgetWithText(FilledButton, 'Anlegen'));
    final body = _sent()[1] as Map;
    expect(_sent().first, 'POST /api/backups/jobs');
    expect([body['kind'], body['source'], body['encrypt'], body['target_ids'], body['keep_last']], ['mdm_device', {'device_id': 8, 'media': false}, true, [5], 2]);
    expect(body['schedule'], {'tz': 'Europe/Berlin', 'type': 'weekly', 'time': '03:00', 'days': [6]});
    // Zurück beim Handy steht der Auftrag da.
    expect(find.text('Noch nicht gelaufen'), findsOneWidget);
    await _tap(t, find.byTooltip('Jetzt sichern'));
    expect(_sent().first, 'POST /api/backups/jobs/6/run');
  });

  testWidgets('Zweite Kopie: Stand und Fehler', (t) async {
    copies = [
      {'id': 6, 'name': 'Papa', 'kind': 'mdm_device', 'targets': [{'id': 5, 'name': 'HiDrive'}, {'id': 4, 'name': 'NAS'}], 'running': false, 'last_status': 'error', 'last_ok_at': ago(const Duration(days: 2))},
    ];
    await _show(t, const MdmBackupPage(id: 8, name: 'Papas Handy'));
    expect(find.text('HiDrive, NAS'), findsOneWidget);
    expect(find.textContaining('Letzter Versuch fehlgeschlagen · zuletzt vor 2'), findsOneWidget);
    // Für „gibt es schon“: dieselbe Quelle wird erkannt.
    expect(BackupJobEditPage.sameSource({'kind': 'mdm_device', 'source': {'device_id': 8}}, BackupJobEditPage.phoneTemplate(8, 'Papas Handy')), isTrue);
    expect(BackupJobEditPage.sameSource({'kind': 'mdm_device', 'source': {'device_id': 9}}, BackupJobEditPage.phoneTemplate(8, 'Papas Handy')), isFalse);
  });
}

/// Wie [_tap], aber ohne auf das Ende zu warten – es dreht sich noch etwas.
Future<void> _tap2(WidgetTester t, String what) async {
  await t.tap(find.text(what));
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
}

String relativeDays(int days) {
  final d = DateTime.now().subtract(Duration(days: days));
  return days < 7 ? 'vor $days Tagen' : '${'${d.day}'.padLeft(2, '0')}.${'${d.month}'.padLeft(2, '0')}.${d.year}';
}
