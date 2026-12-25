// ---------------------------------------------------------------------------
// Datei:        lib/ui/polling.dart
// Projekt:      RIMPERIO-App
// Autor:        Phydran6
// Version:      2026.12.25.12.22.22
//
// Beschreibung: Regelmäßig nachladen – nur, solange die App zu sehen ist.
//               Im Hintergrund kostet jede Abfrage Akku und Datenvolumen.
// ---------------------------------------------------------------------------
import 'dart:async';

import 'package:flutter/widgets.dart';

/// Wie [Timer.periodic], ruht aber, solange die App im Hintergrund ist.
Timer pollWhileVisible(Duration every, void Function() load) => Timer.periodic(every, (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      // null: noch nichts gemeldet (Start, Tests). inactive: z. B. ein
      // Systemdialog liegt davor – die App ist weiter zu sehen.
      if (state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive) load();
    });
