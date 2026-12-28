// ---------------------------------------------------------------------------
// Datei:        test/app_update_test.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.28.21.00.00
//
// Beschreibung: App-Update: Versionen lesen und vergleichen, Release von
//               GitHub auswerten (APK, Prüfsumme, Versionscode), tägliche
//               Prüfung (nur alle 24 h, jede Version nur einmal melden, nicht
//               bei Play-Store-Installation), passende APK je Prozessortyp,
//               Stand des Updates aus Android und die Seite „App-Update“.
// ---------------------------------------------------------------------------
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rimperio_app/core/app_update.dart';
import 'package:rimperio_app/screens/app_update_page.dart';
import 'package:rimperio_app/ui/theme.dart';

Map<String, dynamic> _release(String tag, int code) => {
      'tag_name': 'v$tag',
      'html_url': 'https://github.com/$appRepo/releases/tag/v$tag',
      'published_at': '2026-11-24T10:00:00Z',
      'body': 'Version **$tag** · Versionscode **$code**\n\n'
          '- `RIMPERIO-MGMT-$tag.apk` — direkt aufs Handy installieren\n'
          '- `RIMPERIO-MGMT-$tag-$code.aab` — für die Google Play Console\n\n\n'
          "## What's Changed\n"
          '* App-Update per Knopfdruck by @someone in https://example.invalid/pull/3\n',
      'assets': [
        {
          'name': 'RIMPERIO-MGMT-$tag-$code.aab',
          'size': 1,
          'browser_download_url': 'https://example.invalid/x.aab',
          'digest': 'sha256:aa',
        },
        {
          'name': 'RIMPERIO-MGMT-$tag.apk',
          'size': 72768480,
          'browser_download_url': 'https://github.com/$appRepo/releases/download/v$tag/RIMPERIO-MGMT-$tag.apk',
          'digest': 'sha256:645a4f4cf90196929f661c84823c1507527825b41a5f49d7858d8e87309e1a14',
        },
      ],
    };

int _calls = 0;

void _github(Map<String, dynamic> release, {int status = 200}) {
  _calls = 0;
  AppUpdate.clientFactory = () => MockClient((req) async {
        _calls++;
        expect(req.url.toString(), 'https://api.github.com/repos/$appRepo/releases/latest');
        return http.Response(jsonEncode(release), status, headers: {'content-type': 'application/json'});
      });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    AppUpdate.installedForTest = const InstalledApp(version: '2026.11.23', code: 119, installer: null);
    AppUpdate.available.value = null;
  });

  group('Versionen', () {
    test('lesen und vergleichen', () {
      expect(parseVersion('v2026.11.23.2'), [2026, 11, 23, 2]);
      expect(parseVersion('2026.11.23+5'), [2026, 11, 23, 5]);
      expect(compareVersions('2026.11.23.2', '2026.11.23'), greaterThan(0));
      expect(compareVersions('2026.11.3', '2026.11.23'), lessThan(0));
      expect(compareVersions('v2026.11.23', '2026.11.23'), 0);
      expect(compareVersions('2026.12.1', '2026.11.30'), greaterThan(0));
    });

    test('Semantic Versioning und Wechsel vom Datum', () {
      expect(compareVersions('0.0.10', '0.0.9'), greaterThan(0));
      expect(compareVersions('0.10.0', '0.9.9'), greaterThan(0));
      expect(compareVersions('v1.0.0', '1.0.0'), 0);
      // Jede SemVer-Version ist neuer als jeder alte Datumsname.
      expect(compareVersions('0.0.1', '2026.11.25'), greaterThan(0));
      expect(compareVersions('2026.11.25.3', '0.0.1'), lessThan(0));
      expect(isLegacyVersion('2026.11.25'), isTrue);
      expect(isLegacyVersion('0.0.1'), isFalse);
      const app = InstalledApp(version: '2026.11.25', code: 150);
      expect(isNewer(const AppRelease(tag: 'v0.0.1', version: '0.0.1', code: 151, pageUrl: ''), app), isTrue);
      expect(isNewer(const AppRelease(tag: 'v0.0.1', version: '0.0.1', code: null, pageUrl: ''), app), isTrue);
    });

    test('Versionscode aus dem Release-Text', () {
      expect(parseVersionCode('Version **2026.11.23** · Versionscode **119**'), 119);
      expect(parseVersionCode('ohne Code'), isNull);
    });

    test('neuer: Code zuerst, sonst Name', () {
      const app = InstalledApp(version: '2026.11.23', code: 119);
      AppRelease r(String v, int? c) => AppRelease(tag: 'v$v', version: v, code: c, pageUrl: '');
      expect(isNewer(r('2026.11.24', 120), app), isTrue);
      expect(isNewer(r('2026.11.23', 119), app), isFalse);
      // Code entscheidet, auch wenn der Name gleich ist (lokaler Build o. Ä.)
      expect(isNewer(r('2026.11.23', 125), app), isTrue);
      expect(isNewer(r('2026.11.24', null), app), isTrue);
      expect(isNewer(r('2026.11.22', null), app), isFalse);
      // Lokaler Build ohne CI-Code: Code des Release gewinnt
      expect(isNewer(r('2026.11.23', 119), const InstalledApp(version: '2026.11.23', code: 5)), isTrue);
    });
  });

  test('Release von GitHub: APK, Prüfsumme, Notizen', () {
    final r = AppRelease.fromGitHub(_release('2026.11.24', 120));
    expect(r.version, '2026.11.24');
    expect(r.code, 120);
    expect(r.apkName, 'RIMPERIO-MGMT-2026.11.24.apk');
    expect(r.apkSize, 72768480);
    expect(r.apkSha256, startsWith('645a4f'));
    expect(r.notes, isNot(contains('.aab')));
    expect(r.notes, isNot(contains('Versionscode')));
    expect(r.notes, contains("What's Changed"));
    expect(r.notes, contains('• App-Update per Knopfdruck'));
    final back = AppRelease.fromJson(jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>);
    expect(back.apkUrl, r.apkUrl);
    expect(back.code, 120);
  });

  group('APK je Prozessortyp', () {
    Map<String, dynamic> split(String tag, int code) {
      final j = _release(tag, code);
      j['assets'] = [
        ...(j['assets'] as List),
        for (final abi in ['arm64-v8a', 'armeabi-v7a'])
          {
            'name': 'RIMPERIO-MGMT-$tag.$abi.apk',
            'size': abi == 'arm64-v8a' ? 21000000 : 19000000,
            'browser_download_url': 'https://github.com/$appRepo/releases/download/v$tag/RIMPERIO-MGMT-$tag.$abi.apk',
            'digest': 'sha256:${abi == 'arm64-v8a' ? 'a64' : 'a32'}',
          },
        // Verwaltungs-App (MDM) im selben Release, in v0.49.0 noch mit Zusatz-App - gehören nicht zu dieser App.
        for (final name in ['rimperio-mdm-1.0.0.apk', 'rimperio-sms-1.0.0.apk'])
          {
            'name': name,
            'size': 1000000,
            'browser_download_url': 'https://github.com/$appRepo/releases/download/v$tag/$name',
          },
      ];
      return j;
    }

    test('angezeigt wird die Universal-APK, geladen die passende', () {
      final r = AppRelease.fromGitHub(split('0.8.0', 300));
      expect(r.apks, hasLength(3));
      expect(r.apkName, 'RIMPERIO-MGMT-0.8.0.apk');
      final arm64 = r.forAbis(['arm64-v8a', 'armeabi-v7a', 'armeabi']);
      expect(arm64.apkName, 'RIMPERIO-MGMT-0.8.0.arm64-v8a.apk');
      expect(arm64.apkSize, 21000000);
      expect(arm64.apkSha256, 'a64');
      expect(arm64.code, 300);
      expect(r.forAbis(['armeabi-v7a', 'armeabi']).apkName, 'RIMPERIO-MGMT-0.8.0.armeabi-v7a.apk');
      // Kein passender Typ (Emulator x86_64) → Universal
      expect(r.forAbis(['x86_64']).apkName, 'RIMPERIO-MGMT-0.8.0.apk');
      // Gemerkter Stand behält alle APKs
      final back = AppRelease.fromJson(jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>);
      expect(back.forAbis(['arm64-v8a']).apkName, 'RIMPERIO-MGMT-0.8.0.arm64-v8a.apk');
    });

    test('was die Dateien sind, gehört nicht in die Notizen', () {
      expect(
          cleanNotes('Version **0.8.0**\n\n- `RIMPERIO-0.8.0.apk` — direkt aufs Handy\n- `rimperio-mdm-1.0.0.apk` — Verwaltungs-App\n'
              '- `rimperio-sms-1.0.0.apk` — Zusatz-App\n\n* Neu: `SMS` sichern'),
          '• Neu: SMS sichern');
    });

    test('ältere Releases nur mit Universal-APK', () {
      final r = AppRelease.fromGitHub(_release('0.7.0', 200));
      expect(r.forAbis(['arm64-v8a']).apkName, 'RIMPERIO-MGMT-0.7.0.apk');
      expect(const ApkAsset(name: 'RIMPERIO-MGMT-1.0.0.apk', url: 'https://x').abi, isNull);
      expect(const ApkAsset(name: 'RIMPERIO-MGMT-1.0.0.x86_64.apk', url: 'https://x').abi, 'x86_64');
      expect(const ApkAsset(name: 'RIMPERIO-MGMT-1.0.0-arm64-v8a.apk', url: 'https://x').abi, 'arm64-v8a');
      // Universal-APK steht nach Namen vor denen je Prozessortyp
      final names = ['RIMPERIO-MGMT-1.0.0.x86_64.apk', 'RIMPERIO-MGMT-1.0.0.arm64-v8a.apk', 'RIMPERIO-MGMT-1.0.0.apk']..sort();
      expect(names.first, 'RIMPERIO-MGMT-1.0.0.apk');
    });
  });

  test('Stand aus Android lesen', () {
    final dl = InstallStatus.fromNative({'state': 'downloading', 'received': 5, 'total': 10, 'waiting': true});
    expect(dl.state, InstallState.downloading);
    expect(dl.progress, 0.5);
    expect(dl.waiting, isTrue);
    expect(dl.busy, isTrue);
    // Rückfrage von Android: weiter abfragen, aber neuer Versuch möglich
    // (sonst hängt der Knopf, wenn die Rückfrage verloren geht).
    final c = InstallStatus.fromNative({'state': 'confirm'});
    expect(c.busy, isFalse);
    expect(c.active, isTrue);
    expect(InstallStatus.fromNative({'state': 'installing'}).busy, isTrue);
    expect(InstallStatus.fromNative({'state': 'idle'}).busy, isFalse);
    expect(InstallStatus.fromNative({}).state, InstallState.idle);
    final f = InstallStatus.fromNative({'state': 'failed', 'status': 6, 'message': 'x'});
    expect(f.state, InstallState.failed);
    expect(f.message, contains('Speicherplatz'));
    expect(InstallStatus.fromNative({'state': 'failed', 'message': 'Prüfsumme stimmt nicht'}).message,
        contains('Prüfsumme stimmt nicht'));
  });

  group('Tägliche Prüfung', () {
    test('fragt höchstens alle 24 h und erinnert einmal am Tag', () async {
      _github(_release('2026.11.24', 120));
      final t0 = DateTime(2026, 11, 30, 9);
      final first = await AppUpdate.autoCheck(now: t0);
      expect(first?.version, '2026.11.24');
      expect(AppUpdate.available.value?.code, 120);
      expect(_calls, 1);
      await AppUpdate.markNotified(first!, now: t0);

      // Eine Stunde später: kein neuer Abruf, heute schon erinnert …
      final again = await AppUpdate.autoCheck(now: t0.add(const Duration(hours: 1)));
      expect(again, isNull);
      expect(_calls, 1);
      // … aber das Abzeichen bleibt.
      expect(AppUpdate.available.value?.code, 120);

      // Am nächsten Tag: neuer Abruf, Update noch offen → wieder erinnern.
      final nextDay = await AppUpdate.autoCheck(now: t0.add(const Duration(hours: 25)));
      expect(nextDay?.version, '2026.11.24');
      expect(_calls, 2);
    });

    test('neue Version wird sofort gemeldet, auch wenn heute schon erinnert', () async {
      final t0 = DateTime(2026, 11, 30, 9);
      _github(_release('2026.11.24', 120));
      await AppUpdate.markNotified((await AppUpdate.autoCheck(now: t0))!, now: t0);

      _github(_release('2026.11.25', 121));
      await AppUpdate.check(now: t0.add(const Duration(hours: 1)));
      final newer = await AppUpdate.autoCheck(now: t0.add(const Duration(hours: 2)));
      expect(newer?.version, '2026.11.25');
    });

    test('im Hintergrund nachts keine Erinnerung, morgens schon', () async {
      _github(_release('2026.11.24', 120));
      final night = DateTime(2026, 11, 30, 3);
      expect(await AppUpdate.autoCheck(now: night, quietHours: true), isNull);
      // Das Abzeichen zeigt das Update trotzdem.
      expect(AppUpdate.available.value?.code, 120);
      // Im Vordergrund (App offen) zählt die Uhrzeit nicht.
      expect(await AppUpdate.autoCheck(now: night), isNotNull);
      final morning = DateTime(2026, 11, 30, 8, 5);
      expect((await AppUpdate.autoCheck(now: morning, quietHours: true))?.version, '2026.11.24');
    });

    test('Erinnerung fällig: neue Version oder neuer Kalendertag', () {
      const r = AppRelease(tag: 'v0.3.1', version: '0.3.1', code: 200, pageUrl: '');
      final evening = DateTime(2026, 11, 30, 20, 50);
      expect(reminderDue(latest: r, now: evening), isTrue);
      expect(reminderDue(latest: r, now: evening, notifiedTag: 'v0.3.1'), isTrue); // alter Speicherstand
      expect(reminderDue(latest: r, now: evening, notifiedTag: 'v0.3.0', notifiedAt: evening), isTrue);
      expect(
          reminderDue(
              latest: r, now: evening, notifiedTag: 'v0.3.1', notifiedAt: DateTime(2026, 11, 30, 8, 10)),
          isFalse);
      expect(
          reminderDue(
              latest: r,
              now: DateTime(2026, 12, 1, 8, 0),
              notifiedTag: 'v0.3.1',
              notifiedAt: DateTime(2026, 11, 30, 20, 50)),
          isTrue);
      expect(isQuietTime(DateTime(2026, 11, 30, 7, 59)), isTrue);
      expect(isQuietTime(DateTime(2026, 11, 30, 8)), isFalse);
      expect(isQuietTime(DateTime(2026, 11, 30, 21)), isTrue);
    });

    test('aktuell: nichts verfügbar', () async {
      _github(_release('2026.11.23', 119));
      expect(await AppUpdate.autoCheck(), isNull);
      expect(AppUpdate.available.value, isNull);
    });

    test('abgeschaltet oder aus dem Play Store: kein Abruf', () async {
      _github(_release('2026.11.24', 120));
      await AppUpdate.setAutoEnabled(false);
      expect(await AppUpdate.autoCheck(), isNull);
      expect(_calls, 0);

      await AppUpdate.setAutoEnabled(true);
      AppUpdate.installedForTest =
          const InstalledApp(version: '2026.11.23', code: 119, installer: playStoreInstaller);
      expect(await AppUpdate.autoCheck(), isNull);
      expect(_calls, 0);
    });

    test('GitHub-Limit: verständliche Meldung', () async {
      _github({'message': 'API rate limit exceeded'}, status: 403);
      expect(AppUpdate.check(), throwsA(isA<AppUpdateException>()));
    });
  });

  testWidgets('Seite „App-Update“ zeigt Versionen und Neuigkeiten', (t) async {
    _github(_release('2026.11.24', 120));
    await t.pumpWidget(MaterialApp(theme: RimTheme.dark(), home: const AppUpdatePage()));
    await t.pumpAndSettle();
    expect(find.text('2026.11.23 (119)'), findsOneWidget);
    expect(find.text('2026.11.24 (120)'), findsOneWidget);
    expect(find.text('Neue Version verfügbar.'), findsOneWidget);
    expect(find.text('Täglich automatisch prüfen'), findsOneWidget);
    // Im Test (kein Android): Verweis aufs Release statt Installieren.
    expect(find.text('Release auf GitHub öffnen'), findsOneWidget);
    expect(find.textContaining('App-Update per Knopfdruck'), findsOneWidget);
  });
}
