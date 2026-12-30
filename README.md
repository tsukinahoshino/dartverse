# Dartverse 1.0.4

Lokale Darts-App mit Flutter für Android und iOS. Kostenlos, ohne Konto, Werbung oder Synchronisierungsdienst. Lizenz [AGPL-3.0](LICENSE).

**Entwicklungsstand vor Freigabe.** Das Original-Logo ist integriert. Die Geräteabnahme fehlt. Der Android-Release-Schlüssel liegt außerhalb des Repositorys; ohne ihn (Umgebungsvariablen `DV_*`) entsteht eine unsignierte APK, die sich nicht installieren lässt. Keine bestehende Installation zur Fehlerbehebung löschen. Beim Wechsel vom Debug-Schlüssel auf einen anderen Schlüssel akzeptiert Android kein direktes Update. Vor einem Installationswechsel lokal exportieren und die Wiederherstellung getrennt testen.

## Updates (Android)

Die App fragt beim Start und bei der Rückkehr (automatisch höchstens alle sechs Stunden, auch über Neustarts und nach Fehlern; „Nach Updates suchen“ fragt immer) das neueste GitHub-Release ab, lädt eine neuere APK selbst herunter und weist darauf hin. Installiert wird erst nach deiner Bestätigung; beim ersten Mal verlangt Android zusätzlich die Erlaubnis „Unbekannte Apps installieren“ für Dartverse. Abschalten: **Einstellungen → Updates automatisch laden**. Der Download ist rund 73 MB groß, auch über mobile Daten.

Ein Release braucht einen Tag wie `v1.0.1+3` (Version und Build-Nummer aus `pubspec.yaml`, Build-Nummer immer höher als zuvor) und eine APK als Anhang, **signiert mit demselben Schlüssel** wie die installierte App. iOS hat keinen In-App-Updater.

## Spielen

Unten wechselt man zwischen **Online**, **Start** und **Statistik**. Start zeigt „Game On“, offene Matches und die Spielarten. Das Menü oben links (☰) enthält alle Bereiche. Online-Spiele gibt es noch nicht; unter **Online** stehen die Freundescodes.

Das erste Profil ist das Hauptprofil. Unter **Profil** Namen und Bilder pflegen. **Einstellungen** enthält Standardwerte für X01, optionales Profilgewicht, Darstellung, Backup und Datenschutz. Das Gewicht verändert keine Scores.

- **Neues Match** startet X01 allein oder mit mehreren Profilen, mit 301, 501, 701 oder eigenem Startwert. Allein zählen Average, Darts, Checkouts und Legs, aber kein Matchsieg. Die Auswahlreihenfolge bestimmt den Anwurf. Der Wechsel pro Leg gilt auch über Setgrenzen. Best of N verwendet ein ungerades N mit Ziel N ~/ 2 + 1, auch bei mehr als zwei Spielern. First to setzt die Zielzahl direkt.
- Single erlaubt alle Treffer. Master Out verlangt Double oder Triple. Bullseye ist ein Double. Ein erfolgreicher Einstieg bleibt bei Bust erhalten. Bust annulliert alle Punkte der Aufnahme. Die tatsächlich geworfenen Darts zählen weiter. Finish-Hinweise zeigen eine legale Route für die verbleibenden Darts.
- **Weitere Spiele** enthält Highscore mit festen oder offenen Runden, Cricket (15–20 und Bull), Around the Clock (1–20 mit gewähltem Ring, optional Bull) und Shanghai (1–20 Runden). Offene Highscores und freies Training lassen sich nach einer vollständigen Runde beenden. Bei Punktgleichstand gibt es gemeinsame Sieger. In Cricket gewinnt, wer alle sieben Felder geschlossen hat und mindestens gleichauf liegt. In Shanghai gewinnt ein Single, Double und Triple auf die Rundenzahl sofort.
- **Higher or Lower** (unter **Weitere Spiele**) spielt man allein oder reihum mit lokalen Profilen. Die erste Aufnahme jeder Person setzt ihren Zielwert. Vor jeder weiteren Aufnahme **Höher** oder **Niedriger** wählen, bis zum ersten Dart lässt sich die Wahl ändern. Richtig gibt einen Punkt und verlängert die Serie. Falsch oder gleich gibt keinen Punkt und beendet die Serie. Jede Aufnahme wird der neue Zielwert. Bei 0 und 180 erscheint nur die mögliche Richtung. Standard sind 10 gewertete Aufnahmen je Person, der Startwurf zählt nicht mit. Gewinner nach Punkten, Gleichstände sind möglich. Punkterekorde je Rundenzahl, beste Serie und Trefferquote stehen unter **Entwicklung** und werden aus den gespeicherten Partien berechnet. Die experimentelle Kamera wird in diesem Modus nicht angeboten.
- **Training** zählt passende Singles, Doubles, Triples oder Bull-Treffer, spielt aufsteigende Double-Out-Aufgaben ab 40 oder erfasst freie Punkte.
- **Gegen Computer** und **Turniere** spielen Single In, Double Out. Sechs modellierte Stärken variieren Zielgenauigkeit, Nachbarfelder, Form und Druck. Sie sind nicht empirisch kalibriert. K.-o. und WM füllen freie Plätze mit Bots auf und losen die erste Runde aus. Im WM-Modus steigen die Leg- und Setziele. Die Paarungen erscheinen nach Runden gruppiert. Bots spielen automatisch bis zur nächsten menschlichen Eingabe.
- Offene X01-Matches erscheinen auf der Startseite. Andere Partien und Turniere stehen in ihrem jeweiligen Menü. Undo entfernt den letzten menschlichen Dart samt nachfolgenden Bot-Antworten. Nach Verlassen der Ergebnisansicht ist der Verlauf schreibgeschützt.
- **Statistiken** zeigt lokale X01-Ergebnisse. **Entwicklung** filtert nach Person, Modus und Zeitraum und zeichnet den Verlauf. Drei-Dart-Average ist dreimal die Punktesumme geteilt durch die tatsächliche Dartzahl. First 9 berücksichtigt die ersten bis zu neun Darts pro Person und Leg. 100+, 140+ und 180 überlappen. Jeder Dart mit einer legalen Ein-Dart-Chance gilt als Versuch, auch ein Miss. Die Quote ist der Anteil gewonnener Legs an diesen Chancen.
- **Freunde** erzeugt eine lokale, signierte QR-Identität für das Hauptprofil. Vor dem Verknüpfen die ID persönlich vergleichen. Die Rangliste nutzt gemeinsame lokale X01-Partien. Verknüpfungen lassen sich ohne Löschen des Profils lösen. Abgeschlossene X01-Partien mit Hauptprofil lassen sich lokal mit Ed25519 signieren. Die Signatur bestätigt nur einen Geräteschlüssel, keine Zustimmung des Gegners. Kein Relay ist angebunden.
- **Kamera** vermisst das Board und erkennt Darts lokal mit zwei Verfahren. Die Erkennung ist experimentell und bisher nur mit synthetischen Bildern geprüft. Siehe [Kameratest](#kameratest).
- **Board** zeigt die aktuelle Aufnahme in einer 2,5D-Ansicht zum Drehen, Zoomen und Zurücksetzen. Darts lassen sich am Board (Antippen oder Ziehen) oder über die Tasten eingeben. Am Board stecken nur Darts mit gemessener oder angetippter Position. Unsichere Kamera-Treffer sind markiert und lassen sich korrigieren. Eine Korrektur, die spätere Darts einem anderen Spieler oder Leg zuordnen würde, wird abgewiesen. 180, Checkout und Bust werden animiert, ohne die Eingabe zu sperren; bei reduzierter Bewegung erscheint nur ein stehender Hinweis.
- **Live-Statistik** (Symbol oben rechts im Match) zeigt Kennzahlen je Spieler ohne Heatmap.
- **Trefferanalyse** erscheint erst nach Matchende, in gespeicherten Partien und unter **Entwicklung**: Dichte, Feldhäufigkeit, Einzeltreffer, Hotspots, Spielervergleich und Leg-Filter. Darts ohne Position zählen nur in der Feldstatistik.
- Ansagen bleiben deaktiviert. Für die vorbereitete Schnittstelle in `lib/announcements.dart` fehlen die freigegebenen Originalaufnahmen und ein konkreter Wiedergabeadapter.

## Kameratest

1. Smartphone im Hochformat auf einer festen Halterung außerhalb des Wurfbereichs aufstellen, leicht seitlich oder von unten. Das gesamte Board mit der 20 oben muss sichtbar sein, dazu Platz für die Flights am Rand. Genau frontal verdeckt das Flight die Spitze. Blendung vermeiden.
2. Im Spiel die Kamera öffnen. Bei Bedarf die Kamera wechseln. **Board suchen** findet Ringe, Mittelpunkt und Feldgrenzen anhand der roten und grünen Doppel und misst bis zu 20 Ecken am Doppel- und Triplering. Die 20 wird anhand der ungefähren Ausrichtung angenommen. Die App liest keine Ziffern. Sitzt das Raster verdreht, hilft **Zwei Felder drehen**.
3. Raster prüfen. Linien und Drähte müssen übereinstimmen. Zum Nachjustieren eine Ecke und dann ihre richtige Stelle antippen. Abweichende Ecken erscheinen rot und zählen nicht mit. Findet die Suche nichts, die Außenkante von D20, D6, D3 und D11 jeweils in der Mitte des Feldes markieren. Die App misst dann von dort aus.
4. **Raster bestätigen** nimmt den aktuellen Zustand als Referenz. Erst dann werfen. Vor dem nächsten Dart die Buchung abwarten. Stecken gebliebene Darts während der Aufnahme im Board lassen.
5. Den Vorschlag prüfen und bei Bedarf auf die tatsächliche Spitze tippen. Fehlalarme verwerfen. Bei verdeckten Darts oder nicht sichtbaren Fehlwürfen zur normalen Eingabe zurückkehren. Bereits gebuchte Darts lassen sich im Spiel mit Undo zurücknehmen.
6. **Automatisch buchen** ist anfangs aus. Die Option verlangt, dass beide Verfahren über mehrere Bilder dieselbe Spitze im selben Feld sehen, dazu Abstand zu Drähten und anderen Darts und weitere 1,8 Sekunden ohne wesentliche Änderung. Doppel, Triple, Bull und Miss erfordern immer eine Bestätigung.
7. Bewegt sich die Kamera oder das Board, endet die Erkennung mit der Aufforderung, neu zu kalibrieren. Beim nächsten Öffnen misst die App das gespeicherte Raster nach.

### Verfahren und Grenzen

Eine Homographie bildet Board-Millimeter auf das Bild ab. Nur im Bild messbare Ecken gehen ein, fehlende werden nicht ergänzt. Ab zwölf stimmigen Ecken gilt die Kalibrierung als vermessen. Mit nur vier markierten Punkten bleibt die Automatik aus, weil sich Bewegungen dann nicht erkennen lassen.

- **Scan A** betrachtet nur das aktuelle Bild. Das Raster teilt das Board in Felder mit je einer üblichen Farbe. Zusammenhängende Abweichungen davon gelten als Dart. Neben dem Zahlenring ist dieser Scan blind.
- **Scan B** vergleicht das Bild vor dem Wurf mit dem aktuellen, gleicht die Helligkeit örtlich an und verfolgt neue Objekte, bis sie ruhen. Gebuchte Darts werden Teil der Referenz und bei Bewegung oder Entnahme wiedererkannt.
- Pixel, deren Farbkanäle sich im gleichen Verhältnis ändern, zählen als Licht oder Schatten. Weiche Flecken gelten als Reflex, außer ein schmales Objekt hebt sich darin ab. Die Schwellen folgen dem Bildrauschen. Ruhende Schatten werden nach wenigen Sekunden Teil der Referenz.

Die Konfidenz ist eine Heuristik aus Form, Übereinstimmung und Abstand zum Draht, keine gemessene Wahrscheinlichkeit. Die Tests verwenden ausschließlich künstliche Bilder. Wie gut Schatten, Reflexe und verdeckte Spitzen am echten Board unterschieden werden, ist nicht gemessen. Schon künstliche Reflexe erscheinen teils als unsicherer Vorschlag oder als unklare Form. Dann **Neue Referenz setzen**. Ein einzelnes Kamerabild liefert keine Tiefeninformation. Graue Darts auf hellen Feldern ähneln Schatten. Boards ohne rote und grüne Ringe erkennt die Suche nicht. Eine Verzeichnung der Linse wird nicht ausgeglichen und zeigt sich als größere Abweichung.

Die Auswertung läuft in einem eigenen Isolate mit höchstens zehn Bildern pro Sekunde und nie mehr als einem Bild gleichzeitig. Bei App-Pause werden Kamera und Referenz freigegeben. Nur die Kalibrierpunkte werden gerätebezogen in SQLite gespeichert und beim Export ausgelassen. Kalibrierungen aus älteren Versionen müssen einmal neu erstellt werden. Bilder bleiben im Arbeitsspeicher.

Vor Freigabe auf Hardware die Orientierung jeder Kamera, Berechtigungswechsel, Pause und Rückkehr, Wechsel zwischen manueller Eingabe und Kamera sowie drei aufeinanderfolgende Darts prüfen. Bei frontaler und schräger Sicht, verschiedenen Lichtverhältnissen, wandernden Schatten und eng gruppierten Darts Sollfeld, Vorschlag, Konfidenz, Fehlbuchungen, Mehrfachzählungen, ausgelassene Treffer und Verzögerung protokollieren. Auch Leerlauf ohne Wurf, Entnahme, Bust, Checkout und Neustart prüfen. CPU, Speicher und Akku über mehrere Legs messen.

## Lokale Daten

SQLite v4 migriert ältere Datenbanken ohne Zurücksetzen. Die App speichert Regeln und Einzelwürfe, überprüft Revisionen und schreibt X01-Ergebnisse transaktional. Profile und Matches verwenden zufällige 128-Bit-IDs. Spielstände werden durch Wiederholung der gespeicherten Darts rekonstruiert.

Die Tabelle `throws` hält zu jedem menschlichen Dart Match, Spieler, Leg, Aufnahme, Dart-Index, Feld, Trefferwert, Quelle, Zeitpunkt und, falls bekannt, Position und Erkennungskonfidenz. Koordinaten beziehen sich auf das Board: Bull 0/0, Außenkante des Doppelrings Radius 1, x Richtung D6, y Richtung D3. Die Quelle ist `camera` (Erkennung), `board` (Position von Hand gewählt) oder `score` (Tastenfeld, immer ohne Position). Die Konfidenz ist eine Heuristik aus der erkannten Form. Bots und Darts aus älteren Versionen haben keinen Eintrag. Spielstand und Treffer werden in derselben Transaktion geschrieben, Undo entfernt beides.

Higher or Lower liegt wie die anderen Spielmodi in `sessions`, die Vorhersagen im Feld `guesses` des Spielstands. Das Datenbankschema bleibt v4. Ältere Exporte bleiben lesbar. Ein Export mit Higher-or-Lower-Partien lässt sich in eine App-Version ohne diesen Modus nicht importieren, sie weist die Datei vollständig ab.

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

`flutter test test/measure_test.dart` misst Erkennung und Laufzeit an gezeichneten Bildern. Stand und Ergebnisse: [docs/DARTVERSE-1.0.md](docs/DARTVERSE-1.0.md).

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

Der Workflow [`.github/workflows/ios.yml`](.github/workflows/ios.yml) läuft nur von Hand: **Actions → iOS build (unsigned) → Run workflow** oder `gh workflow run ios.yml`. Er verwendet `macos-latest` und das fest gewählte Flutter 3.50.4, führt Format-Prüfung, `flutter analyze` und `flutter test` aus, baut ohne Signierung für Gerät und Simulator, startet die App im Simulator und führt dort den Gerätetest als eigene App aus (Ergebnis aus dem Simulator-Protokoll). Bildschirmfotos und Protokolle liegen im Artefakt `dartverse-ios-diagnostics`. Die Apps liegen im Artefakt `dartverse-ios-unsigned`. Die Geräte-App ist **unsigniert** und lässt sich so nicht installieren. Bundle-ID `io.dartverse.dartverse`, Deployment-Target iOS 15.0.

Für signierte Builds fehlen noch ein autorisiertes Apple-Developer-Team, Distributionszertifikat und Provisioning-Profil. Sie gehören in geschützte Actions-Secrets, nie ins Repository. Es gibt keinen Upload zu App Store oder TestFlight.

Lokal auf einem Mac mit Xcode nach `flutter pub get`: `flutter build ios --simulator`. Kamera, Fotoauswahl, Schlüsselbund, QR-Scanner und Dateiauswahl zusätzlich auf Hardware testen.

Die Originaldatei liegt unter `assets/branding/app-icon-original.png`. Daraus stammen das 1024-Pixel-Master, die Android-Launcher- und Adaptive-Icons sowie die iOS-Icon-Dateien. Die App verwendet das Master auch im Kopf der Startseite. Unter Windows lassen sich die Exporte mit `./tools/Generate-AppIcons.ps1` neu erzeugen. Das adaptive Icon hält die Grafik innerhalb des sicheren Bereichs und verwendet eine separate Hintergrundfarbe. Runde und abgerundete Launcher-Masken sowie die iOS-Icons müssen vor der Freigabe auf Geräten geprüft werden.

## Struktur

- `lib/x01.dart`, `arena.dart` – Regeln, Checkout-Suche, Bots und Turnierfortschritt
- `lib/store.dart`, `backup.dart` – SQLite, Revisionen, Migration und Datentransfer
- `lib/main.dart`, `setup.dart`, `score.dart`, `play.dart`, `profile.dart`, `trends.dart`, `options.dart` – Oberfläche und Statistiken
- `lib/dartboard.dart`, `match.dart`, `effects.dart` – 2,5D-Board, Aufnahme und Eingabe, Animationen
- `lib/tally.dart`, `live.dart`, `heatmap.dart` – Auswertung, Live-Statistik, Trefferanalyse
- `lib/board.dart`, `capture.dart`, `vision.dart`, `scan.dart` – Kamerabedienung, Bildformate und Hintergrund-Isolate, Kalibrierung, Treffererkennung
- `lib/social.dart`, `announcements.dart` – lokale Identitäten und optionale Ansagen
- `test/`, `integration_test/` – automatisierte Prüfungen und separater Gerätetest
