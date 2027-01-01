<div align="center">

<img src="assets/icon/rimperio_logo.png" alt="RIMPERIO" width="160">

# MGMT RIMPERIO

**Die eigene RIMPERIO-Instanz am Handy**

Eine native **Flutter**-App für deinen
[RIMPERIO-Server](https://github.com/Phydran6/RIMPERIO-Server).
Eine Codebasis für **Android und iOS**.

<table><tr>
<td align="center"><img src="assets/icon/rimperio_logo.png" alt="" width="72"><br><b>MGMT RIMPERIO</b><br>fürs eigene Handy: alles sehen und steuern</td>
<td align="center"><img src="assets/icon/mdm_logo.png" alt="" width="72"><br><b><a href="android-agent/README.md">MDM RIMPERIO</a></b><br>für Android-Geräte, die der Server verwaltet</td>
</tr></table>

[![CI](https://github.com/Phydran6/RIMPERIO-App/actions/workflows/ci.yml/badge.svg)](https://github.com/Phydran6/RIMPERIO-App/actions/workflows/ci.yml)
[![Android](https://img.shields.io/badge/Android-APK-3DDC84?logo=android&logoColor=white)](https://github.com/Phydran6/RIMPERIO-App/releases/latest)
[![Flutter](https://img.shields.io/badge/Flutter-stable-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

← [Übersicht](https://github.com/Phydran6/RIMPERIO) · [Server](https://github.com/Phydran6/RIMPERIO-Server)

</div>

---

## Prinzip

Eine **native** App auf die schlanke App-Schnittstelle des Servers (`/api/app/*`) —
keine WebView. Untere Navigationsleiste mit **Übersicht, Geräte, Meldungen, Mehr**.
Unter **Mehr** liegen die Bereiche:

| Bereich | Was |
|---|---|
| **Live** | Zusehen, was gerade läuft (*Mehr → Live*, nur Administratoren, ab Server 0.98.0): Handy-Sicherungen, Backups, NAS, Updates, Proxmox, Container und mehr – mit Fortschritt, Tempo und einem Protokoll, das mitläuft. Auf den Seiten der Geräte und Aufträge steht dasselbe als „Läuft gerade“, sobald sich dort etwas tut |
| **Analyse-Chat** | „Was ist los?“ fragen – auf der *Übersicht*, unter *Mehr* oder je Gerät. Der Server prüft dazu selbst Logs, Alarme, Prüfungen, offline Geräte, NAS und Meldungen und antwortet mit „Das hier könnte es sein: …“; die belegten Logzeilen lassen sich antippen. Zeitraum automatisch oder 1 h bis 7 Tage. Die KI ist die am Server eingestellte (*KI-Auswertung*). Braucht Server 0.11.0 (auch per Telegram und n8n nutzbar); ab Server 0.43.0 rechnet die KI im Hintergrund und die App holt die Antwort ab – kein „HTTP 504“ mehr, wenn die KI (etwa ein kostenloses OpenRouter-Modell) lange braucht. Mit dem Claude-Abo (ab Server 0.49.0) wie in der Claude-App: ist das Nutzungslimit erreicht, steht oben bis wann, und Fragen geht erst danach wieder – es sei denn, eine weitere KI springt ein (ab Server 0.51.0, z. B. Ollama): dann wird weiter gefragt, und die Antwort sagt, wer geantwortet hat. Oben *KI wählen*: automatisch (mit Ausweichen) oder genau eine bestimmte KI |
| **KI verbinden** | *Mehr → KI verbinden* (Administratoren): die eigene KI direkt aus der App anbinden. Weg wählen – **Open WebUI**, **Ollama**, OpenAI-kompatibel (LM Studio, vLLM …), **Claude-Abo** (Pro/Max ohne API-Guthaben, wie in der Claude-App, ab Server 0.41.0; ab Server 0.49.0 ohne Kommandozeile: „Mit Claude-Konto anmelden“, Code von Claude einfügen, fertig – mit Anzeige „Token gültig bis …“, Erinnerung vor dem Ablauf und Abo-Auslastung), **Claude** (Schlüssel aus der Anthropic Console, braucht Guthaben), ChatGPT, **Gemini** (Schlüssel aus Google AI Studio, ab Server 0.42.0), **OpenRouter** (ein Schlüssel für Claude, GPT, Gemini, Llama …; kostenlos ohne Guthaben mit `openrouter/free` bzw. „Nur kostenlose“ ab Server 0.21.1; Modellliste mit Preisen und Suche, ab Server 0.19.0) oder n8n – und der passende Assistent führt durch Adresse, Schlüssel (Knopf öffnet die Schlüssel-Seite im Browser, Einfügen aus der Zwischenablage), Modelle laden und wählen, Verbinden mit sofortigem Test. Dazu Testen, Ändern, Trennen und „Auch für Benutzer freigeben“. Ab Server 0.51.0 **mehrere KIs zugleich**: *Weitere KIs (Ausweichen)* – mit demselben Assistenten z. B. Ollama hinzufügen, die einspringt, wenn das Claude-Limit erreicht oder die Haupt-KI nicht erreichbar ist; je KI testen, ändern, als Ausweich an/aus, entfernen (welche KI je Bereich fragt, legt die Weboberfläche fest). Braucht Server 0.17.0 |
| **Logs** | eigener Bereich: *Ansehen* (nur Warnung, Fehler, Kritisch – ohne Info/Hinweis), *Suchen* (alle Stufen inkl. Info/Hinweis, Text, Gerät, Zeitraum), *Themenbereiche*, *Rauschen & Sperren*, *Sperrregeln*, *Aufbewahrung*. Jede Zeile im Klartext mit Hinweis, „Diese Meldung sperren“, „KI erklärt“. Die Kacheln der Übersicht führen weiter direkt in die Logs |
| **Updates & Freigaben** | Freigeben/ablehnen (KI-Einschätzung), je Update **Stufe** (Grundpatch / Wichtig / Kritisch – Grundpatches laufen immer von selbst) und **Dringlichkeit** (sofort / zeitnah / irgendwann) – Sofortiges und Kritisches steht oben, der Startbildschirm färbt sich rot, wenn etwas sofort freigegeben werden muss. **Installieren**: alle offenen Updates je Rechner und Container, freigegebene sofort einspielen (ein Lauf mit Snapshot, Prüfung, Rückweg), Läufe mit Verlauf, Zurückrollen. **Sicherungen** (ab Server 0.32.0, Symbol oben bzw. erste Zeile unter *Läufe*): offene Snapshots/vzdump-Sicherungen der Läufe mit Löschtermin und Stand, **mehrere auswählen und auf einmal löschen** – mit Prüfung aller Systeme oder ausdrücklich ohne |
| **Systemliste** | Ab Server 0.9.0: was der Agent je Rechner erkannt hat (Dienste, Container, Proxmox-Gäste) – Häkchen setzen und **einmal bestätigen**; erst dann bekommt der Rechner Updates. Ab Server 0.73.0 ist nur Wichtiges vorausgewählt (Regel oder KI, mit Begründung); die eigene Einstellung geht vor. Vor dem Löschen der Sicherung eines Patch-Laufs prüft der Server jedes wichtige System. Auch direkt aus der Meldung „… System(e) erkannt – bitte bestätigen“ und über das Symbol oben in *Updates & Freigaben* |
| **DB-Updates** | Datenbank-Container mit Sicherung und Probelauf prüfen, Bericht lesen, freigeben |
| **Proxmox** | Ab Server 0.26.0 **komplett verwalten**: *Übersicht* aller Hosts mit Knoten (CPU, RAM, Platte), Gästen (Suche nach VM-ID, Name, Knoten, Tag; laufend/aus) und Speicher. **Je Gast**: Starten, Herunterfahren, Neustart, Pausieren/Fortsetzen, **Stopp** (Wort `STOP`) und Reset (VM, Wort `RESET`), Konsole; **Snapshots** anlegen (VM auch mit RAM), **zurückrollen** (Wort `ROLLBACK`), löschen – ab Server 0.32.0 auch **mehrere auf einmal** (*Auswählen* oder lange drücken, der Server löscht sie nacheinander, der Fortschritt steht im Fenster); **Sicherung jetzt** (vzdump: Speicher, Modus, Kompression, Notiz, geschützt), **Wiederherstellen** als neuer Gast oder über den vorhandenen (Wort `RESTORE`), Sicherung löschen (Wort `DELETE`); ab Server 0.34.0 **In die Cloud sichern** (*Cloud* bei den Sicherungen): Backup-Aufträge des Gasts an einen Ort wie **STRATO HiDrive**, S3 oder NAS anlegen (ein oder mehrere Orte, Zeitplan, Verschlüsselung, Aufbewahrung, Kopie in Proxmox behalten, gleich sichern) – Proxmox sichert mit vzdump, RIMPERIO bringt die Datei verschlüsselt an den Ort; **Hardware & Optionen** (Name, Kerne, Sockel, RAM, Ballooning/Swap, Autostart, Start-Reihenfolge, Schutz, Gastagent, Tags, Notiz), **Platte vergrößern**, **Migrieren** (live bzw. mit Neustart), **Klonen**, **Löschen** (VM-ID als Bestätigung); Sprung zum zugeordneten Rechner. Jede Aktion zeigt den Proxmox-Task mit Protokoll. **Je Knoten**: Zustand, Speicher, Dienste, Shell, alle Gäste starten/stoppen, Neustart, Herunterfahren. *Tasks*: die letzten Vorgänge aller Hosts samt Protokoll, Abbrechen. *Hosts* (Administratoren): **Proxmox verbinden** mit Adresse, root@pam und Passwort (der Server legt sich den API-Token selbst an), ändern, Verbindung prüfen, Gäste einlesen, neu anmelden, entfernen. Ab Server 0.37.0 liegt der Proxmox-Login im **Tresor** (Vaultwarden, live gelesen); *Zugang (Tresor)* am Host ändert Token bzw. Passwort oder ordnet einen vorhandenen Vaultwarden-Eintrag zu – vorher prüft der Server die Anmeldung an Proxmox. Dazu wie bisher: Updates der Knoten installieren, Neustart, **„Alle Knoten patchen“** (rollierend, Knoten für Knoten mit Neustart nie/bei Kernel/immer) und **Zeitplan im Wartungsfenster** samt Verlauf, Agent per `pct exec` in Container. Leser sehen alles, ändern nichts |
| **Hypervisoren** | Ab Server 0.36.0: **Proxmox VE und Hyper-V überwachen** – alle Hypervisoren mit Knoten, Gästen und offenen Problemen; je Hypervisor Knoten (CPU, RAM, Laufzeit, IO-Wartezeit, Zertifikat), alle Gäste (Zustand, Auslastung, Takt-Signal, Replikation, Snapshots/Prüfpunkte, „ohne Sicherung“), Speicher, ZFS-Pools, Replikation und Sicherungen; Proxmox *Jetzt abfragen* (Administratoren). Ab Server 0.40.0 auch **VMware vCenter und ESXi**: Hosts mit Wartungsmodus und Hardware-Sensoren, VMs mit VMware Tools, IP und Konsolidierung, Datastores, Cluster (HA/DRS), **vCenter-Alarme, Lizenzen und Zustand der vCenter-Appliance**; *Jetzt abfragen* und **Zugang** (Lesekonto ändern oder Vaultwarden-Eintrag zuordnen) für Administratoren. Ältere Server: Hinweis auf ein Server-Update |
| **NAS** | Synology (DSM) & Co. über HTTPS: Zustand, Volumes, Platten (S.M.A.R.T., Temperatur), Probleme, Hyper Backup; **DSM-Update** (mit Wort `UPDATE`, das NAS startet neu) und **Paket-Updates** anstoßen, Vorgänge mit Protokoll. NAS an einem anderen Standort zeigen den Weg über den Agent dort (ab Server 0.5.0). **Shell auf dem NAS**, wenn der RIMPERIO-Agent dort als Paket läuft und das NAS darüber angebunden ist (Paketbenutzer, ohne root; live wie bei Rechnern, ab Server 0.8.2). **Container** (Synology Container Manager) bzw. **Apps** (TrueNAS): Zustand, **Neu starten / Anhalten / Starten**, neue Images einspielen (einzeln, Auswahl oder alle), Compose-Projekte starten/anhalten (ab Server 0.11.0). **Updates nach Stufe** (ab Server 0.18.0): Grundpatch und Wichtig laufen von selbst, Kritisches (Major-DSM, Datenbank-/Web-Container) wartet auf **Freigeben** bzw. *Alle freigeben*; nach jedem Update prüft der Server die Dienste, erst dann gilt es als erledigt. Einrichten (Netzwerksuche → Login mit TOTP) und Compose bearbeiten in der Weboberfläche |
| **Kindersicherung** | Ab Server 0.67.0, für Eltern (ohne Admin-Rechte): je Kind sehen, was gerade gilt und wie viel Zeit heute verbraucht ist; **Pause** (auch für alle Kinder), **mehr Zeit**, Lernzeit, alles freigeben, Ferien; **Wünsche** erlauben oder ablehnen (die Meldung führt direkt dorthin); Zeiten je Wochentag, Höchstzeit, Regeln je App, Webfilter. Kinder anlegen und Geräte verbinden: in der Weboberfläche |
| **Mobilgeräte** | Ab Server 0.65.0: verwaltete iPhones, iPads und Android-Geräte (Android ab 0.66.0) mit Zustand, Verstößen, Richtlinien, Apps und Verlauf; Fernbefehle für Administratoren (sperren, Verloren-Modus, Code zurücksetzen, zurücksetzen nach Eingabe des Namens), **Freigaben** und **Gerät hinzufügen**. Ab Server 0.84.0 **per E-Mail einladen** (sonst QR-Code oder Link teilen), offene Einladungen mit Stand verfolgen, erneut schicken oder zurückziehen; bei Family entsteht nie ein Arbeitsprofil, ein altes lässt sich mit *Jetzt umstellen* loswerden. Ab Server 0.85.0 **Einstellungen eines Android-Handys steuern**: Anzeige, Töne, Internet-Filter, Standort, Akku, Bedienungshilfen, Verbote und jeden weiteren Wert – einmal umstellen oder *festhalten*, auf andere Handys übertragen, mit Anleitung zum Freischalten am Handy. Ab Server 0.70.0 im Family-Betrieb: Familiengeräte und Kindersicherung getrennt, Geräte gleich einem Kind zuordnen, Apps sichern und zurückspielen (Android). Ab Server 0.86.0 **das ganze Handy sichern**, soweit Android es hergibt: Apps, Bilder und alle übrigen Dateien, Kontakte, Kalender, Anrufliste, Hintergrundbild, Einstellungen – mit *Alles sichern* auf einmal oder einzeln, nur was die Person am Handy erlaubt; ältere Stände und Gelöschtes zurückholen, Bilder ansehen, **alles auf ein neues Handy übertragen**. Ab Server 0.87.0 auch **SMS**. Richtlinien: in der Weboberfläche |
| **FRITZ!Box** | Ab Server 0.13.0: FRITZ!Boxen, die der Server **über einen RIMPERIO-Agent im selben Netz als Sonde** anspricht (Windows- oder Linux-Rechner dort genügt, kein offener Port, kein MyFRITZ!): Zustand, Internetverbindung (externe IP, Leitung, Datenmenge), WLAN-Funknetze, Geräte im Heimnetz mit **Wake-on-LAN**, FRITZ!OS-Update. **Neustart** (Wort `NEUSTART`) und **Update einspielen** (Wort `UPDATE`) für Administratoren. Einrichten in der Weboberfläche. Ab Server 0.16.0 zusätzlich **„Alles an der Box“**: **Oberfläche der Box öffnen** (die komplette Weboberfläche der FRITZ!Box im Browser des Handys, über RIMPERIO und die Sonde – jede Einstellung), **Protokolle** (Ereignisprotokoll mit Filtern und Suche, *Jetzt von der Box holen*, Anrufliste), **Einstellungen** (WLAN: an/aus, Name, Schlüssel, Kanal, sichtbar; Portfreigaben anlegen, an/aus, entfernen), **Sicherung** (Backup-Aufträge der Box und Läufe, *Jetzt*, Kennwort der Sicherung, *Weiteres Ziel hinzufügen*) und **Alle Funktionen** (jede TR-064-Aktion der Box mit Formular; ändernde nur nach Rückfrage; ab Server 0.63.0 nach Themen sortiert, mit verständlichen Titeln und Feldern und dem jetzigen Stand im Formular). Ab Server 0.21.0 **Zugang** (auch beim NAS): Kennwort und TOTP-Schlüssel jederzeit ändern oder einen **vorhandenen Vaultwarden-Eintrag zuordnen** – der Server liest ihn bei jedem Lauf samt TOTP und bestätigt damit z. B. die zusätzliche Bestätigung (Fehler 866), die die Box für die Sicherung verlangt. Ab Server 0.22.0 schlägt die App den **passenden Vaultwarden-Eintrag** vor (Adresse, Name, mit TOTP) – *Übernehmen* oder einen anderen wählen; die Suche ohne Suchwort zeigt alle Einträge. Der Server hält dabei nur eine verschlüsselte Referenz und liest den Zugang bei jedem Gebrauch live. Leser sehen Protokolle und Sicherung |
| **Module** | Läuft auf dem Server nur ein Teil (RMM, MDM, LogM; ab Server 0.88.0), blendet die App den Rest aus |
| **Backup** | Aufträge mit Ort, Zeitplan, letztem Lauf und „überfällig“; **Jetzt sichern**; **Aufträge anlegen** (RIMPERIO-Server, Ordner auf einem Rechner, FRITZ!Box, NAS-Konfiguration; ab Server 0.48.0 auch Hyper Backup und Proxmox, ab 0.80.0 Handys und Tablets) und **löschen** (auf Wunsch samt Dateien an den Orten); **Aufträge bearbeiten** (Administratoren, nicht im Mandanten-Konto): Name, aktiv/pausiert, RIMPERIO-Bereiche bzw. Ordner und Ausnahmen, Ort (ab Server 0.34.0 auch für Proxmox-Aufträge: *nur Proxmox-Speicher* oder z. B. HiDrive), Verschlüsselung und eigener Schlüssel, Zeitplan (täglich, wöchentlich mit Wochentagen, alle n Stunden, von Hand), Aufbewahrung, „überfällig ab“, Notiz; ab Server 0.48.0 **ein Auftrag je System mit mehreren Orten**: Orte im Auftrag ankreuzen (beim Anlegen und Bearbeiten), je Ort Stand des letzten Laufs (✓, Fehler, Teile), im Verlauf der Ort je Lauf, mehrere Aufträge desselben Systems **zusammenführen**; mit älteren Servern: **Weiteres Ziel**: dieselbe Quelle (z. B. eine FRITZ!Box) auf **beliebig viele Orte** sichern – Orte ankreuzen, je Ort ein Auftrag mit eigenem Verlauf, schon belegte Orte sind markiert (auch unter *FRITZ!Box → Sicherung*, dort auch *Backup-Auftrag anlegen*; ab Server 0.33.0 holt der Server die Box dabei nur einmal ab); Verlauf mit Ort, Größe, Protokoll und **Prüfen** (Probe-Wiederherstellung: holen, Prüfsumme, entschlüsseln), bei Handys **Auf den Server zurückholen**. Verlangt eine FRITZ!Box für die Sicherung eine Bestätigung am Gerät, steht der Hinweis (Taste an der Box drücken bzw. Code am Telefon wählen) direkt am laufenden Auftrag, dazu kommt eine Meldung (ab Server 0.19.1) |
| **RIMPERIO-Server** | Version, **Auf GitHub ansehen** (Release des verfügbaren Stands), Update starten, Protokoll mitlesen, **Autopilot**: Stand und kritische Updates mit einem Tipp freigeben – auch direkt aus der Meldung (nur Betreiber-Admins) |
| **Zusatzdienste** | Eigener Abschnitt unter *Mehr*, ab Server 0.24.0: **Open WebUI**, n8n, Portainer, Caddy, PostgreSQL & Co. des Servers selbst aktualisieren – je Dienst die **laufende und die neueste Version** (`0.6.32 → 0.6.34 erschienen`), **Was ist neu?** mit den Release-Notizen, **Jetzt aktualisieren** (vorher Sicherung, abschaltbar): der Server holt das Image und erzeugt den Container im Hintergrund neu, die App zeigt den Fortschritt und darf geschlossen werden. **Einstellungen** (ab Server 0.39.0): die laufende Compose-Einstellung ansehen, Abschnitte per *Ändern* übernehmen und im YAML-Editor bearbeiten, prüfen und anwenden. Dazu Protokoll je Dienst und *Auf Updates prüfen* (nur Betreiber-Admins) |
| **Dienste-Status** | Sind alle Teile des RIMPERIO-Servers online? Ampel je Dienst (API, Datenbank, Log-Eingang, Hintergrundaufgaben, Caddy, Weboberfläche, Syslog, guacd, Agents) mit Antwortzeit und Befund, alle 30 s neu. Je Dienst die Endpunkte mit **Prüfen** (zeigt Statuscode, Dauer und Antwort – auch 503), die Adressen für externe Monitore zum Kopieren und der Sprung zu allen Prüfschritten in der Weboberfläche (ab Server 0.11.0, nur Betreiber) |
| **Mandant** | Nur bei mandantenfähigem Server: Betreiber (und ab Server 0.80.0 Gäste mit mehreren Mandanten) schalten die Ansicht auf einen Kunden um (oder *alle* / *nur Betreiber*) – alle Bereiche zeigen dann nur dessen Geräte, Logs, Updates und Meldungen. Kunden-Konten sehen ihren Mandanten im Kopf unter *Mehr* und ohnehin nur ihre eigenen Daten |
| **SNMP** | Geräte und Probleme |
| **Agent-Update** | Ab Server 0.18.0: Zielversion (die des Servers) und Zustand je Rechner; **automatisch aktualisieren** an/aus (Vorgabe an), *nur bei Änderungen am Agent*, wie viele gleichzeitig; **alle veralteten jetzt aktualisieren**, einzelne Rechner über ihre Seite; angehaltene Automatik **fortsetzen**. Fertig ist ein Update erst, wenn sich der Agent mit der neuen Version meldet |
| **App-Update** | wie beim Server: **einmal täglich automatisch** und jederzeit per „Jetzt prüfen“ nach der neuesten Version auf GitHub sehen. Gibt es eine, zeigt die App einen Punkt an *Mehr* und meldet sie per Benachrichtigung – **solange das Update nicht installiert ist, einmal am Tag** (im Hintergrund nur 8–21 Uhr; eine neuere Version sofort). Tippen auf die Benachrichtigung öffnet *App-Update* – und **„Herunterladen und installieren“** spielt sie ein: Android lädt die **APK für den Prozessor des Handys** (etwa ein Drittel der Universal-APK), prüft die Prüfsumme und spielt sie ein. **Das läuft im System weiter, auch wenn die App geschlossen wird** – Fortschritt in der Benachrichtigung, nach einem Netzabbruch setzt Android selbst fort. Ab Android 12 ohne Rückfrage, sobald RIMPERIO die App einmal selbst aktualisiert hat; sonst fragt Android einmal nach (bei geschlossener App per Benachrichtigung „Tippen zum Installieren“). Geht die Rückfrage verloren (App geschlossen, Benachrichtigung weggewischt), bleibt **„Erneut versuchen“** frei – die alte Installer-Sitzung wird dabei verworfen. Danach meldet eine Benachrichtigung die neue Version. Tägliche Prüfung abschaltbar |

**Geräte** → Rechner mit Agent: **Live-Shell** – in Echtzeit mit dem Rechner verbunden, über den
verschlüsselten Tunnel des Agents wie in der Weboberfläche (Linux als Dienstkonto `rimperio`,
Windows PowerShell als SYSTEM; echtes Terminal mit Farben, `top`, `vim`, Passwortabfragen, Tastenleiste
für Tab, Strg+C/D/L, Esc und Pfeile; ab Server 0.8.2, ältere Server und Agents ohne Tunnel bekommen die
Einzelbefehle), **RDP** mit der RDP-App des Handys und „RDP einschalten“. Unter **Rechner** die
Seite des Rechners mit Zustand, Last, Agent-Version und allem davon an einer Stelle – samt
**Agent aktualisieren** (ab Server 0.18.0).

**Meldungen antippen** – in der Liste oder als Benachrichtigung – öffnet die ganze Meldung und
führt **direkt zum System**, um das es geht: Rechner, NAS, FRITZ!Box, Patch-Lauf, DB-Update,
Sicherung, Server (ab Server 0.18.0 nennt jede Meldung ihr Ziel; ältere Server: Rechner aus den
Daten der Meldung). Aus einer Benachrichtigung liegt das System gleich obenauf, „Zurück“ führt zur
Meldung.

**RDP mit der Microsoft „Windows App“ – ohne VPN** (Android, ab Server 0.10.0): Die App öffnet
auf dem Handy einen zufälligen Port auf `127.0.0.1` und reicht jede Verbindung verschlüsselt durch
den Agent-Tunnel an `127.0.0.1:3389` des Rechners weiter – kein VPN, kein offener Port am Rechner.
„Remotedesktop (RDP)“ antippen → **RDP-App öffnen**; die Windows App verbindet sich mit dieser
Adresse, Benutzer und Kennwort fragt sie selbst (RIMPERIO sieht sie nie). Neue Verbindungen nimmt
der Tunnel nur 60 Sekunden nach dem Öffnen der RDP-App an (höchstens drei), damit keine andere App
auf dem Handy hindurch kann; laufende Verbindungen bleiben bestehen. Die Zertifikatswarnung „passt nicht zu
127.0.0.1“ ist dabei erwartet. Solange der Tunnel offen ist, hält ein Vordergrunddienst die App
wach (Benachrichtigung „RDP-Tunnel“); er endet mit „Tunnel beenden“, beim Abmelden oder nach
15 min ohne Verbindung. Unter iOS (die App wird im Hintergrund angehalten) und mit älteren
Servern gibt es weiter den **direkten** Weg (gleiches Netz oder VPN).

| | |
|---|---|
| **Anmeldung** | **Microsoft 365 (Single Sign-on)**, wenn am Server eingerichtet (Server ab 0.8.0) – im Browser des Handys (Custom Tab), die MFA macht Microsoft, kein zusätzlicher RIMPERIO-Zweitfaktor. Danach geht es von selbst in die App zurück (Server ab 0.15.1 ohne Zwischenseite, sonst Knopf *Zur App*) – auch wenn zwischendurch die Authenticator-App dran war oder Android RIMPERIO im Hintergrund beendet hat. Solange die Anmeldung im Browser läuft, lässt sie sich in der App abbrechen. QR-Code aus der Weboberfläche (*Benutzer → App verbinden*) oder Benutzer/Passwort, mit Zweitfaktor |
| **Biometrie** | Fingerabdruck / Face ID entsperrt die App; nach Passwort-Anmeldung meldet sie nach Ablauf der 24-h-Sitzung still neu an, nach Microsoft-Anmeldung wieder über Microsoft (meist ohne Eingabe) |
| **Verbindung** | immer zuerst HTTPS; `http://` nur nach Warnung, danach dauerhaft rot markiert |
| **Benachrichtigungen** | Berechtigung wird nach der Anmeldung erfragt; Abfrage im Vordergrund jede Minute, im Hintergrund (Android) etwa alle 15 min – mit eigenem Geräteschlüssel, der nicht nach 24 h abläuft. Gemeldet wird alles, was der Server unter *Meldungen → 📱* auswählt (Freigaben, Fehlschläge, Rechner offline, Checks, volle Platte, kritische Logzeilen …). *Mehr → Benachrichtigung testen* prüft Anzeige und Abfrage beim Server |
| **Gespeichert (verschlüsselt)** | Server-Adresse, Sitzungs-Token; das Passwort nur bei eingeschalteter Biometrie |
| **Technik** | Flutter / Dart, `http`, `flutter_secure_storage`, `local_auth`, `mobile_scanner`, `flutter_local_notifications`, `workmanager`, `url_launcher` (RDP), `dart:io`-Sockets (RDP-Tunnel), `package_info_plus` und Android-DownloadManager/PackageInstaller (App-Update), `flutter_web_auth_2` (Microsoft-Anmeldung), `xterm` (Live-Shell) |

> **QR-Code zeigt `http://`?** Dann ist am Server keine `SITE_URL` gesetzt. Die App
> probiert trotzdem zuerst HTTPS. Dauerhaft beheben: `SITE_URL=https://…` am Server setzen.

> **App-Update per Knopfdruck** gibt es nur für die **APK aus dem GitHub-Release**
> (Android). Im Release liegen die Universal-APK `RIMPERIO-MGMT-<Version>.apk` (passt
> überall, für die erste Installation) und kleinere APKs je Prozessortyp
> (`.arm64-v8a.apk` für fast alle aktuellen Handys); das App-Update nimmt selbst
> die passende. Beim ersten Mal fragt Android, ob RIMPERIO Apps installieren darf
> („Aus dieser Quelle zulassen“). Aus dem **Play Store** installiert, kommen Updates
> über Google Play – die App prüft dann nicht selbst. Unter iOS zeigt sie nur die
> Version und verweist aufs Release.
>
> **Einmalig nötig:** Bis 2026.11.23 waren die APKs mit wechselnden Debug-Schlüsseln
> signiert. Wer so eine Version hat, deinstalliert die App einmal und installiert die
> neue APK – ab dann sind alle APKs mit demselben Schlüssel signiert und das Update
> per Knopfdruck klappt.

> **Benachrichtigungen:** Der Server hat (noch) keinen Push-Dienst. Die App fragt deshalb
> selbst nach – mit einem Geräteschlüssel, der nur Meldungen abholen darf und nicht nach
> 24 h abläuft (vorher verstummte die Hintergrundabfrage mit der Sitzung). Unter iOS geht
> das nur, solange die App offen ist. Braucht Server-API-Level 4.

---

## Herunterladen

- **Release:** APK und AAB hängen am [neuesten Release](https://github.com/Phydran6/RIMPERIO-App/releases/latest).
  Releases entstehen **vollautomatisch**: Bei jedem Push auf `main`, der etwas an der
  App ändert (`lib/`, `assets/`, `pubspec.yaml`, `scripts/setup_platforms.sh`, `scripts/android/`, `scripts/self_update_permission.sh`),
  vergibt die CI Version und Versionscode selbst und legt das Release an. Reine
  Doku-/CI-Änderungen lösen keins aus, Änderungen an MDM RIMPERIO auch nicht; *Actions → CI → Run workflow* erzwingt eins.

  | | Herkunft | Beispiel |
  |---|---|---|
  | Versionsname | [Semantic Versioning](https://semver.org/lang/de/) `MAJOR.MINOR.PATCH` aus `pubspec.yaml`; gibt es das Release schon, zählt die CI `PATCH` hoch | `0.1.3` |
  | Versionscode | 100 + fortlaufende CI-Laufnummer — steigt immer | `142` |

  Fehlerbehebungen brauchen nichts in `pubspec.yaml`. Für eine neue Funktion `MINOR` anheben
  (`version: 0.2.0+1`), `MAJOR` gibt nur der Besitzer frei (`.github/hauptversionen`). Der `+Code` gilt nur für lokale Builds.
- **MDM RIMPERIO** hat eigene Releases (`mdm-v<Version>`). Herunterladen muss man
  sie nicht: Der Server holt und verteilt sie. Bis Version 2.0.0 ist die App eine **Beta**. Dieselbe Datei hängt auch an jedem Release der App.
- **Jeder Stand:** jeder [CI-Lauf](https://github.com/Phydran6/RIMPERIO-App/actions/workflows/ci.yml)
  hat 30 Tage lang die Artefakte `android-apk` und `android-aab` (Anmeldung bei GitHub nötig).
- **Flutter:** ab 3.47 (Dart 3.13) – das verlangt `flutter_web_auth_2` 6.x.

| Datei | Signiert mit | Wofür |
|---|---|---|
| `RIMPERIO-MGMT-<Version>.apk` | Upload-Schlüssel (immer derselbe) | direkt aufs Handy installieren (Universal, passt überall); danach Updates per Knopfdruck (*Mehr → App-Update*) |
| `RIMPERIO-MGMT-<Version>.<ABI>.apk` | Upload-Schlüssel | dasselbe je Prozessortyp (`arm64-v8a`, `armeabi-v7a`, `x86_64`), etwa ein Drittel so groß – lädt das App-Update |
| `RIMPERIO-MGMT-<Version>-<Code>.aab` | Upload-Schlüssel | [Google Play Store](#google-play-store) |

---

## Bauen

Dieses Repo enthält die Quelle (`lib/`, `pubspec.yaml`, `assets/`). Die
plattform-spezifischen Ordner (`android/`, `ios/`) erzeugt ein Skript, das sie
auch gleich fertig einrichtet — App-Name **RIMPERIO**, Berechtigungen (Internet,
Kamera, Benachrichtigungen, Biometrie, Selbst-Update), MainActivity, Desugaring,
iOS-Texte im Release, App-Symbol:

```bash
git clone https://github.com/Phydran6/RIMPERIO-App && cd RIMPERIO-App

bash scripts/setup_platforms.sh   # unter Windows in der Git Bash

flutter run            # auf angeschlossenem Gerät/Emulator
flutter build apk      # Release-APK
```

> **Für den Play Store** (eigenes AAB) das Selbst-Update weglassen:
> `RIMPERIO_SELF_UPDATE=0 bash scripts/setup_platforms.sh` – Google Play erlaubt
> keine Apps, die sich an Play vorbei aktualisieren. Die CI macht das von selbst.

> **HTTP-Server im LAN:** Android blockiert unverschlüsseltes HTTP ab Werk. Spricht
> dein Server nur `http://`, das Skript mit `RIMPERIO_CLEARTEXT=1 bash scripts/setup_platforms.sh`
> aufrufen — oder besser am Server HTTPS einschalten (der Server kann das
> automatisch, siehe `RIMPERIO_SITE_ADDRESS`).

---

## Google Play Store

Die App ist als **`de.phytech.rimperio_app`** in der Play Console angelegt.
Ein Update ist ein Handgriff: `.aab` aus dem
[neuesten Release](https://github.com/Phydran6/RIMPERIO-App/releases/latest)
nehmen und in der Play Console hochladen. Version, Versionscode und Signatur
erledigt die CI.

| | |
|---|---|
| **Anleitung** | [docs/PLAY-STORE.md](docs/PLAY-STORE.md) — Signatur, Secrets, Release-Ablauf, Store-Texte, Antworten der Fragebögen, Probleme |
| **Grafiken** | [store/](store/) — Symbol, Vorstellungsgrafik, Screenshots (Telefon, 7"/10"-Tablet); [store/README.md](store/README.md) |
| **Datenschutz** | [docs/DATENSCHUTZ.md](docs/DATENSCHUTZ.md) — die URL in der Play Console |
| **Upload-Schlüssel** | `upload-keystore.jks` + `key.properties` — **nicht im Repo**, extern gesichert, in der CI als Secrets |

> **Wichtig:** Ohne den Upload-Schlüssel lassen sich keine Updates mehr
> hochladen. Fingerabdrücke und das Vorgehen bei Verlust stehen in
> [docs/PLAY-STORE.md](docs/PLAY-STORE.md#1-signatur).

---

## App-Symbol

Das Symbol kommt aus [`assets/icon/`](assets/icon/) und wird von
[`flutter_launcher_icons`](https://pub.dev/packages/flutter_launcher_icons) in
alle Größen für Android und iOS gerechnet (Einstellungen in
[`pubspec.yaml`](pubspec.yaml)):

| Datei | Wofür |
|---|---|
| [`icon.png`](assets/icon/icon.png) | 1024², vollflächig, ohne Rahmen — iOS und ältere Android-Versionen runden selbst ab |
| [`icon_foreground.png`](assets/icon/icon_foreground.png) | Android 8+ (adaptiv): Logo in der Sicherheitszone, Hintergrund `#030B1A` — die Wortmarke bleibt in jeder Launcher-Form ganz |
| [`rimperio_logo.png`](assets/icon/rimperio_logo.png) | Logo mit Goldrahmen, transparente Ecken — für dieses README und die Store-Grafiken; in der App als `rimperio_logo.webp` (gleiches Bild, ein Zehntel der Größe) |

Das Logo von MDM RIMPERIO (grün, mit Handy statt Monitor) entsteht daraus mit
[`scripts/logo/make_mdm_logo.py`](scripts/logo/make_mdm_logo.py): `mdm_logo.png`, `mdm_icon_foreground.png` und die
Bilder in `android-agent/`.

Neues Logo? Die drei Dateien ersetzen, `dart run flutter_launcher_icons` und das Skript ausführen.

---

## Dateien

| Datei | Wofür |
|---|---|
| [`lib/main.dart`](lib/main.dart) | Einstieg: Einrichtung → Anmeldung → Sperre → App |
| [`lib/core/session.dart`](lib/core/session.dart) | Sitzungszustand, Token-Ablauf, Biometrie-Neuanmeldung |
| [`lib/core/api.dart`](lib/core/api.dart) | Client für `/api/auth/*` und `/api/app/*` |
| [`lib/core/server_address.dart`](lib/core/server_address.dart) | Adresse aufbereiten, HTTPS als Vorgabe |
| [`lib/core/qr_login.dart`](lib/core/qr_login.dart) | Inhalt des Anmelde-QR-Codes |
| [`lib/core/sso_login.dart`](lib/core/sso_login.dart) | Microsoft-365-Anmeldung: Prüfwert (wie PKCE), Rückweg `de.phytech.rimperio://sso` |
| [`lib/core/biometrics.dart`](lib/core/biometrics.dart) | Fingerabdruck / Face ID |
| [`lib/core/notifications.dart`](lib/core/notifications.dart) | Berechtigung, Abfrage, System-Benachrichtigungen |
| [`lib/core/storage.dart`](lib/core/storage.dart) | verschlüsselte Ablage |
| [`lib/core/rdp_tunnel.dart`](lib/core/rdp_tunnel.dart) | RDP-Tunnel: lokaler Port für die RDP-App ⇄ WebSocket durch den Agent-Tunnel |
| [`lib/core/app_update.dart`](lib/core/app_update.dart) | App-Update: GitHub fragen, Versionen vergleichen, tägliche Prüfung, passende APK wählen, Update an Android übergeben und Stand abholen |
| [`lib/screens/`](lib/screens/) | Einrichtung, QR-Scan, Anmeldung, Sperre, Übersicht, Logs (Bereich, Ansehen/Suchen), Geräte, Meldungen, Updates, DB-Updates, Proxmox, Server, Live-Shell (`agent_shell_page.dart`), Konsole/RDP, SNMP, Familie (`family_page.dart`), Mobilgeräte (`mdm_page.dart`, Sicherungen der Handys in `mdm_backup_page.dart`, `mdm_restore_page.dart` und `mdm_files_page.dart`), FRITZ!Box (`fritzbox_page.dart`, alles an der Box in `fritzbox_tools.dart`), Zugang eines Systems (`system_access.dart`), Backup (`backups_page.dart`, Auftrag bearbeiten in `backup_job_edit_page.dart`, neue Quelle wählen in `backup_job_new_page.dart`), Mehr |
| [`lib/screens/notification_open.dart`](lib/screens/notification_open.dart) | Meldung öffnen: ganze Meldung, Ziel (`target`) und Weg zum System |
| [`lib/screens/device_page.dart`](lib/screens/device_page.dart) | Ein Rechner: Zustand, Live-Shell/PowerShell, RDP, Updates, Agent-Update |
| [`lib/screens/pve_manage.dart`](lib/screens/pve_manage.dart) | Proxmox verwalten: Übersicht, Gast (Ein/Aus, Snapshots, Sicherungen, Hardware, Migrieren, Klonen, Löschen), Knoten, Tasks, Hosts |
| [`lib/screens/pve_offsite_page.dart`](lib/screens/pve_offsite_page.dart) | Proxmox-Gast in die Cloud sichern: Aufträge des Gasts, neuer Auftrag an einen oder mehrere Orte (HiDrive, S3, NAS) |
| [`lib/screens/agent_update_page.dart`](lib/screens/agent_update_page.dart) | Agent-Update: Automatik, alle veralteten, Zustand je Rechner |
| [`lib/ui/`](lib/ui/) | Farben, gemeinsame Bausteine |
| [`scripts/setup_platforms.sh`](scripts/setup_platforms.sh) | erzeugt und konfiguriert `android/` und `ios/` |
| [`scripts/android/MainActivity.kt`](scripts/android/MainActivity.kt) | Vorlage der Android-Activity: Biometrie, Kanäle für App-Update und Anmelde-Rückweg, RDP-App starten |
| [`scripts/android/AppUpdater.kt`](scripts/android/AppUpdater.kt) | App-Update im System: DownloadManager, Prüfsumme, PackageInstaller, Benachrichtigungen – läuft auch bei geschlossener App zu Ende |
| [`scripts/android/SsoCallbackActivity.kt`](scripts/android/SsoCallbackActivity.kt) | Rückweg der Microsoft-Anmeldung (`de.phytech.rimperio://sso`), auch wenn die App zwischendurch beendet war |
| [`scripts/android/TunnelService.kt`](scripts/android/TunnelService.kt) | Vordergrunddienst, der die App wach hält, solange der RDP-Tunnel offen ist |
| [`android-agent/`](android-agent/README.md) | MDM RIMPERIO, die App auf verwalteten Android-Geräten – eigenes Gradle-Projekt mit eigenen Releases (`rimperio-mdm-<Version>.apk`); der Server verteilt sie. |
| [`scripts/self_update_permission.sh`](scripts/self_update_permission.sh) | Selbst-Update-Berechtigung an (APK) / aus (Play-Store-AAB) |
| [`scripts/create_upload_key.sh`](scripts/create_upload_key.sh) | Upload-Schlüssel + `key.properties` für den Play Store |
| [`scripts/store/`](scripts/store/) | erzeugt die Store-Grafiken, macht persönliche Daten in Screenshots unkenntlich |
| [`store/`](store/) | Store-Grafiken: Symbol, Vorstellungsgrafik, Screenshots |
| [`docs/PLAY-STORE.md`](docs/PLAY-STORE.md) | Play Store: Signatur, Release-Ablauf, Store-Texte, Fragebögen |
| [`docs/DATENSCHUTZ.md`](docs/DATENSCHUTZ.md) | Datenschutzerklärung (URL für die Play Console) |
| [`test/widget_test.dart`](test/widget_test.dart) | Tests: Adressen, QR-Code, Token-Ablauf, Einrichtung |
| [`test/sso_test.dart`](test/sso_test.dart) | Tests: Microsoft-Anmeldung (Prüfwert, Rückweg, Einlösen, Knopf, Rückweg nach Neustart) |
| [`test/pages_test.dart`](test/pages_test.dart) | Tests gegen einen simulierten Server: Logs ansehen/suchen, Log-Bereich, Installieren, DB-Updates |
| [`test/system_access_test.dart`](test/system_access_test.dart) | Tests Zugang: Vorschlag übernehmen, Vaultwarden-Eintrag suchen und zuordnen, Passwort/TOTP ändern, Knopf nach Fehler 866, Proxmox-Zugang (Token, ohne TOTP) |
| [`test/modules_test.dart`](test/modules_test.dart) | Tests Module: „Mehr“ und Übersicht zeigen nur, was auf dem Server läuft (RMM, MDM, LogM) |
| [`test/backup_job_edit_test.dart`](test/backup_job_edit_test.dart) | Tests Backup-Auftrag bearbeiten: Ort, Ordner, Zeitplan, PUT mit vollständigem Auftrag, Pflichtangaben, kein Bearbeiten für Mandanten und Leser; ab Server 0.48.0 mehrere Orte (ankreuzen, `target_ids`, ein POST, Zusammenführen) |
| [`test/server_page_test.dart`](test/server_page_test.dart) | Tests RIMPERIO-Server: Absprung zum GitHub-Release, Zusatzdienste als eigener Abschnitt unter „Mehr“ |
| [`test/family_mdm_test.dart`](test/family_mdm_test.dart) | Tests Familie und Mobilgeräte gegen einen simulierten Server: Pause, mehr Zeit, Wunsch, Regeln, Befehle, Freigabe, Einladung, Bereiche und App-Sicherungen |
| [`test/fritzbox_test.dart`](test/fritzbox_test.dart) | Tests FRITZ!Box gegen einen simulierten Server: Abschnitt nur mit `fritzbox-full`, Rechte, Protokolle, Anrufliste, WLAN, Portfreigaben, Sicherung, alle Funktionen |
| [`test/rdp_tunnel_test.dart`](test/rdp_tunnel_test.dart) | Tests RDP-Tunnel mit echten Sockets: beide Richtungen, eine Sitzung je Verbindung, Fehler, Leerlauf, nur 127.0.0.1 |
| [`test/agent_shell_test.dart`](test/agent_shell_test.dart) | Tests Live-Shell: Sitzung anlegen, Fehler mit Ausweg, Einzelbefehle bei älteren Servern |
| [`test/notification_open_test.dart`](test/notification_open_test.dart) | Tests: Payload der Benachrichtigung, Ziel aus `target` oder den Daten |
| [`test/pve_offsite_test.dart`](test/pve_offsite_test.dart) | Tests In die Cloud sichern: Knopf nur mit Fähigkeit, Aufträge des Gasts, neuer Auftrag zu HiDrive, Proxmox-Auftrag mit Ort bearbeiten |
| [`test/pve_manage_test.dart`](test/pve_manage_test.dart) | Tests Proxmox verwalten: Reiter je Fähigkeit, Übersicht und Filter, Gast (Neustart, Stopp nur mit Wort, Snapshot), Leser ohne Knöpfe, Knoten, Hosts verbinden, schmales Handy |
| [`test/app_update_test.dart`](test/app_update_test.dart) | Tests App-Update: Versionen, Release lesen, APK je Prozessortyp, Stand aus Android, tägliche Prüfung, Seite |
| [`.github/workflows/ci.yml`](.github/workflows/ci.yml) | CI: Analyse, Tests, AAB (ohne Selbst-Update), APKs (mit; Universal und je Prozessortyp), iOS-Build; Version automatisch, Release bei App-Änderung auf `main` |

---

## Mögliche Erweiterungen

- **Echter Push** (FCM/APNs) — braucht einen Push-Versand am Server und ein Firebase-Projekt
  (`google-services.json`, APNs-Schlüssel) als CI-Secrets; erst damit gibt es Meldungen auch
  unter iOS im Hintergrund und ohne 15-min-Takt.
- **Echte SSH-Shell auf dem NAS** (als DSM-Admin, interaktiv, mit sudo) — braucht eine SSH-Brücke
  am Server und für NAS an anderen Standorten einen TCP-Tunnel im Agent (die Weiterleitung kann bisher nur HTTP).
- **Volles Terminal** (xterm) auch für die Proxmox-Konsole — die Live-Shell der Rechner hat es
  schon, die Proxmox-Konsole ist noch ein schlanker Bildschirm ohne Vollbildprogramme (vim, top).
- **Refresh-Token** am Server, damit auch QR- und MFA-Anmeldungen nach 24 h ohne neue Anmeldung weiterlaufen.

---

## Datenschutz

Siehe [docs/DATENSCHUTZ.md](docs/DATENSCHUTZ.md) — die App spricht nur mit deinem eigenen Server; kein Tracking, keine Werbung.

---

## Lizenz

[MIT](LICENSE) — wie alle Teile des Projekts.
