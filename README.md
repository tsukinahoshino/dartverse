# Dartverse 1.0.0

Lokale Darts-App mit Flutter für Android und iOS. Kostenlos, ohne Konto, Werbung oder Synchronisierungsdienst. Lizenz [AGPL-3.0](LICENSE).

**Entwicklungsstand vor Freigabe.** Das Original-Logo ist integriert. Die produktive Android-Signierung und die Geräteabnahme fehlen. Eine unsignierte APK lässt sich nicht installieren. Keine bestehende Installation zur Fehlerbehebung löschen. Beim Wechsel vom Debug-Schlüssel auf einen anderen Schlüssel akzeptiert Android kein direktes Update. Vor einem Installationswechsel lokal exportieren und die Wiederherstellung getrennt testen.

## Spielen

Das erste Profil ist das Hauptprofil. Unter **Profil** Namen und Bilder pflegen. **Einstellungen** enthält Standardwerte für X01, optionales Profilgewicht, Darstellung, Backup und Datenschutz. Das Gewicht verändert keine Scores.

- **Neues Match** startet X01 mit 301, 501, 701 oder eigenem Startwert. Die Auswahlreihenfolge bestimmt den Anwurf. Der Wechsel pro Leg gilt auch über Setgrenzen. Best of N verwendet ein ungerades N mit Ziel N ~/ 2 + 1, auch bei mehr als zwei Spielern. First to setzt die Zielzahl direkt.
- Single erlaubt alle Treffer. Master Out verlangt Double oder Triple. Bullseye ist ein Double. Ein erfolgreicher Einstieg bleibt bei Bust erhalten. Bust annulliert alle Punkte der Aufnahme. Die tatsächlich geworfenen Darts zählen weiter. Finish-Hinweise zeigen eine legale Route für die verbleibenden Darts.
- **Weitere Spiele** enthält Highscore mit festen oder offenen Runden, Cricket (15–20 und Bull), Around the Clock (1–20 mit gewähltem Ring, optional Bull) und Shanghai (1–20 Runden). Offene Highscores und freies Training lassen sich nach einer vollständigen Runde beenden. Bei Punktgleichstand gibt es gemeinsame Sieger. In Cricket gewinnt, wer alle sieben Felder geschlossen hat und mindestens gleichauf liegt. In Shanghai gewinnt ein Single, Double und Triple auf die Rundenzahl sofort.
- **Training** zählt passende Singles, Doubles, Triples oder Bull-Treffer, spielt aufsteigende Double-Out-Aufgaben ab 40 oder erfasst freie Punkte.
- **Gegen Computer** und **Turniere** spielen Single In, Double Out. Sechs modellierte Stärken variieren Zielgenauigkeit, Nachbarfelder, Form und Druck. Sie sind nicht empirisch kalibriert. K.-o. und WM füllen freie Plätze mit Bots auf und losen die erste Runde aus. Im WM-Modus steigen die Leg- und Setziele. Die Paarungen erscheinen nach Runden gruppiert. Bots spielen automatisch bis zur nächsten menschlichen Eingabe.
- Offene X01-Matches erscheinen auf der Startseite. Andere Partien und Turniere stehen in ihrem jeweiligen Menü. Undo entfernt den letzten menschlichen Dart samt nachfolgenden Bot-Antworten. Nach Verlassen der Ergebnisansicht ist der Verlauf schreibgeschützt.
- **Statistiken** zeigt lokale X01-Ergebnisse. **Entwicklung** filtert nach Person, Modus und Zeitraum und zeichnet den Verlauf. Drei-Dart-Average ist dreimal die Punktesumme geteilt durch die tatsächliche Dartzahl. First 9 berücksichtigt die ersten bis zu neun Darts pro Person und Leg. 100+, 140+ und 180 überlappen. Jeder Dart mit einer legalen Ein-Dart-Chance gilt als Versuch, auch ein Miss. Die Quote ist der Anteil gewonnener Legs an diesen Chancen.
- **Freunde** erzeugt eine lokale, signierte QR-Identität für das Hauptprofil. Vor dem Verknüpfen die ID persönlich vergleichen. Die Rangliste nutzt gemeinsame lokale X01-Partien. Verknüpfungen lassen sich ohne Löschen des Profils lösen. Abgeschlossene X01-Partien mit Hauptprofil lassen sich lokal mit Ed25519 signieren. Die Signatur bestätigt nur einen Geräteschlüssel, keine Zustimmung des Gegners. Kein Relay ist angebunden.
- **Kamera** erkennt Veränderungen am Board lokal. Die Erkennung ist experimentell und bisher nur mit synthetischen Bildern geprüft. Siehe [Kameratest](#kameratest).
- Ansagen bleiben deaktiviert. Für die vorbereitete Schnittstelle in `lib/announcements.dart` fehlen die freigegebenen Originalaufnahmen und ein konkreter Wiedergabeadapter.

## Kameratest

1. Smartphone im Hochformat auf einer festen Halterung außerhalb des Wurfbereichs aufstellen. Das gesamte Board mit der 20 oben muss sichtbar sein. Blendung und bewegte Schatten vermeiden.
2. Im Spiel die Kamera öffnen. Bei Bedarf die Kamera wechseln. **Ring suchen** schätzt die Lage anhand der roten und grünen Doppel. Die 20 wird anhand der ungefähren Ausrichtung angenommen. Die App liest keine Ziffern.
3. Raster prüfen. Die Außenkante von D20, D6, D3 und D11 jeweils in der Mitte des Feldes markieren. Einzelne Punkte über die D-Schaltflächen nachjustieren. Bull und Ringe müssen mit dem Raster übereinstimmen. Bei starker Verzerrung frontaler ausrichten.
4. **Raster bestätigen** nimmt den aktuellen Zustand als Referenz. Erst dann werfen. Vor dem nächsten Dart die Buchung abwarten. Stecken gebliebene Darts während der Aufnahme im Board lassen.
5. Den Vorschlag prüfen und bei Bedarf auf die tatsächliche Spitze tippen. Fehlalarme verwerfen. Bei verdeckten Darts oder nicht sichtbaren Fehlwürfen zur normalen Eingabe zurückkehren. Bereits gebuchte Darts lassen sich im Spiel mit Undo zurücknehmen.
6. **Automatisch buchen** ist anfangs aus. Die Option verlangt mehrere stabile Bilder, eine erkennbare schmale Spitze, Abstand zu bisherigen Treffern und Feldgrenzen sowie weitere 1,8 Sekunden ohne wesentliche Änderung. Enge Doppel und Triple sowie Miss erfordern Bestätigung. Nach Bewegung der Kamera neu kalibrieren.

Die App wertet höchstens zehn Bilder pro Sekunde aus. Ein Helligkeitsvergleich, zusammenhängende Pixelgruppen und deren Hauptachse liefern einen Vorschlag. Ein einzelnes Kamerabild liefert keine Tiefeninformation. Schatten, Hände, verdeckte Spitzen und herausgezogene Darts können Fehlmeldungen verursachen. Die Kriterien sind Heuristiken, keine gemessenen Wahrscheinlichkeiten. Nur die Kalibrierpunkte werden gerätebezogen in SQLite gespeichert und beim Export ausgelassen. Bilder bleiben im Arbeitsspeicher.

Vor Freigabe auf Hardware die Orientierung jeder Kamera, Berechtigungswechsel, Pause und Rückkehr, Wechsel zwischen manueller Eingabe und Kamera sowie drei aufeinanderfolgende Darts prüfen. Bei frontaler und schräger Sicht, verschiedenen Lichtverhältnissen und eng gruppierten Darts Sollfeld, Vorschlag, Fehlbuchungen, Mehrfachzählungen, ausgelassene Treffer und Verzögerung protokollieren. Auch Leerlauf ohne Wurf, Entnahme, Bust, Checkout und Neustart prüfen. CPU, Speicher und Akku über mehrere Legs messen.

## Lokale Daten

SQLite v4 migriert ältere Datenbanken ohne Zurücksetzen. Die App speichert Regeln und Einzelwürfe, überprüft Revisionen und schreibt X01-Ergebnisse transaktional. Profile und Matches verwenden zufällige 128-Bit-IDs. Spielstände werden durch Wiederholung der gespeicherten Darts rekonstruiert.

Die Tabelle `throws` hält zu jedem menschlichen Dart Match, Spieler, Leg, Aufnahme, Dart-Index, Feld, Trefferwert, Quelle, Zeitpunkt und, falls bekannt, Position und Erkennungskonfidenz. Koordinaten beziehen sich auf das Board: Bull 0/0, Außenkante des Doppelrings Radius 1, x Richtung D6, y Richtung D3. Die Quelle ist `camera` (Erkennung), `board` (Position von Hand gewählt) oder `score` (Tastenfeld, immer ohne Position). Die Konfidenz ist eine Heuristik aus der erkannten Form. Bots und Darts aus älteren Versionen haben keinen Eintrag. Spielstand und Treffer werden in derselben Transaktion geschrieben, Undo entfernt beides.

JSON-Exporte enthalten Trefferdaten, Namen, Fotos, Spielstände und Einstellungen im Klartext. Privat aufbewahren. Der ergänzende Import prüft IDs, Bilder, Regeln, Wurfverlauf und Ergebnisse, berechnet Statistiken neu und bricht bei kollidierenden Spiel- oder Profildaten die Transaktion ab. Bestehende Einstellungen haben Vorrang. Obergrenze 64 MB. Freundesverknüpfungen, Signaturen und private Schlüssel sind nicht Bestandteil des Backups. Eine Neuinstallation kann die Freundes-ID ändern. Die Schlüssel für Spielsignaturen liegen im sicheren Gerätespeicher und sind unabhängig vom Android-Release-Schlüssel.

## Windows und Android

Flutter Stable mit Dart 3.14.4 oder kompatibler neuerer 3.x-Version, Android SDK und passendes JDK einrichten. Flutter und Dart müssen im PATH liegen.

```powershell
flutter doctor -v
flutter pub get
dart format --output=none --set-exit-if-changed lib test integration_test
flutter analyze
flutter test
flutter devices
flutter test integration_test/device_test.dart -d <device-id>
flutter build apk --release
```

Die APK liegt unter `build/app/outputs/flutter-apk/app-release.apk`. Die App-ID bleibt `io.dartverse.dartverse`. Buildnummer 2. Der Gerätetest verwendet eine eigene Testdatenbank.

Nach Tests den Release-Build ohne den Zusatz `--no-pub` ausführen. Sonst kann die generierte Android-Registrierung noch auf das Test-Plugin `IntegrationTestPlugin` verweisen und die Java-Kompilierung abbrechen.

### Produktionssignierung

Ohne Zugangsdaten erzeugt Gradle eine **unsignierte** APK. Es gibt keinen Rückfall auf den Debug-Schlüssel. Vor der ersten Schlüsselgenerierung Verantwortliche, dauerhafte Aufbewahrung, verschlüsselte Sicherung und Wiederherstellung vereinbaren. Den Keystore außerhalb des Repositories ablegen. Aus einem Passwortmanager ausschließlich für den Buildprozess die Variablen `DV_STORE_FILE` (absoluter Pfad), `DV_STORE_PASSWORD`, `DV_KEY_ALIAS` und `DV_KEY_PASSWORD` setzen. Unvollständige Angaben brechen die Konfiguration ab. Keine Schlüssel oder Secrets einchecken.

```powershell
flutter build apk --release
& "$env:ANDROID_HOME\build-tools\36.0.0\apksigner.bat" verify --verbose --print-certs build/app/outputs/flutter-apk/app-release.apk
```

Vor Installation den Zertifikatsfingerabdruck mit dem freigegebenen Fingerabdruck abgleichen. Erst nach Freigabe optional `flutter build appbundle --release` ausführen. Es gibt keinen automatischen Upload.

## iOS und Branding

Auf einem Mac mit Xcode nach `flutter pub get` zuerst `flutter build ios --simulator` ausführen. Kamera, Fotoauswahl, Schlüsselbund, QR-Scanner und Dateiauswahl zusätzlich auf Hardware testen. Unter Windows nicht verifiziert.

Die Originaldatei liegt unter `assets/branding/app-icon-original.png`. Daraus stammen das 1024-Pixel-Master, die Android-Launcher- und Adaptive-Icons sowie die iOS-Icon-Dateien. Die App verwendet das Master auch im Kopf der Startseite. Unter Windows lassen sich die Exporte mit `./tools/Generate-AppIcons.ps1` neu erzeugen. Das adaptive Icon hält die Grafik innerhalb des sicheren Bereichs und verwendet eine separate Hintergrundfarbe. Runde und abgerundete Launcher-Masken sowie die iOS-Icons müssen vor der Freigabe auf Geräten geprüft werden.

## Struktur

- `lib/x01.dart`, `arena.dart` – Regeln, Checkout-Suche, Bots und Turnierfortschritt
- `lib/store.dart`, `backup.dart` – SQLite, Revisionen, Migration und Datentransfer
- `lib/main.dart`, `setup.dart`, `score.dart`, `play.dart`, `profile.dart`, `trends.dart`, `options.dart` – Oberfläche und Statistiken
- `lib/board.dart`, `capture.dart`, `vision.dart` – Kamerabedienung, Bildformate, Kalibrierung und Treffererkennung
- `lib/social.dart`, `announcements.dart` – lokale Identitäten und optionale Ansagen
- `test/`, `integration_test/` – automatisierte Prüfungen und separater Gerätetest
