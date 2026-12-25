# Dartverse 1.0 – Stand nach Teil 1–4

Stand: 25.12.2026, Version 1.0.0+2, unveröffentlicht. Code und Tests entsprechen Commit `018f0ed`. Darauf folgt nur noch diese Dokumentation.

**Vorab:** Die Kameraerkennung ist nur an gezeichneten Testbildern geprüft. Ihre Genauigkeit an einem echten Board ist **nicht verifiziert**. Auf einem echten Gerät wurde nichts ausgeführt.

## 1. Kamera-Verbesserungen

- Mehrpunkt-Kalibrierung: bis zu 20 Ecken an Doppel- und Triplering. Ausreißer werden verworfen, fehlende Ecken nicht ergänzt, einzelne Ecken lassen sich verschieben.
- Zwei unabhängige Erkennungsverfahren, die sich gegenseitig bestätigen.
- Erkennung von Kamera- oder Boardbewegung, danach ist eine neue Kalibrierung nötig.
- Gespeichertes Raster wird beim nächsten Öffnen nachgemessen.
- Bildauswertung in einem eigenen Isolate, höchstens zehn Bilder je Sekunde.
- Bei App-Pause werden Kamera und Referenz freigegeben.

## 2. Erkennungsverfahren

- **Perspektive:** Homographie zwischen Board-Millimetern und Bildpixeln, nach kleinsten Quadraten aus den gemessenen Ecken.
- **Scan A:** nur das aktuelle Bild. Abweichungen von der üblichen Farbe jedes Feldes gelten als Dart.
- **Scan B:** Vergleich mit dem Bild vor dem Wurf, mit örtlichem Helligkeitsausgleich. Ein neues Objekt muss ruhen.
- **Automatisches Buchen** (anfangs aus): nur wenn beide Scans einig sind, die Konfidenz mindestens 0,5 beträgt und die Spitze Abstand zu Drähten hat. Doppel, Triple, Bull und Miss bestätigt immer der Spieler.
- Die Konfidenz ist eine Heuristik, keine gemessene Wahrscheinlichkeit.

## 3. Schattenunterdrückung – was sie tatsächlich tut

- Ändern sich die Farbkanäle eines Pixels im gleichen Verhältnis, zählt das als Licht oder Schatten.
- Weiche Flecken gelten als Reflex, außer ein schmales Objekt hebt sich darin ab.
- Die Schwellen folgen dem Bildrauschen. Ruhende Schatten werden Teil der Referenz.

Grenzen: Auf dunklen Flächen lässt sich Schatten schlecht von einem Objekt unterscheiden. Graue Darts auf hellen Feldern ähneln Schatten. Manche künstlichen Reflexe erscheinen als unsicherer Vorschlag.

## 4. 3D-Dartboard und Animationen

- 2,5D: perspektivische Projektion einer flachen Scheibe mit Rand und räumlich gezeichneten Darts, ohne 3D-Engine.
- Drehen, Zoomen, Zurücksetzen, Antippen von Darts und Feldern, Eingabe am Board.
- Animationen für Einschlag, Aufleuchten, 180, Checkout und Bust. Sie sperren die Eingabe nicht. Bei reduzierter Bewegung erscheint nur ein stehender Hinweis.
- Am Board stecken nur Darts mit gemessener oder angetippter Position.

## 5. Live-Statistik

Symbol oben rechts im Match, als Blatt über dem laufenden Spiel: 3-Dart-Average, First 9, höchste Aufnahme, letzte Aufnahmen, 100+, 140+, 180, Checkout-Versuche und -Quote, geworfene Darts, gewonnene Legs und Sets, Umschalten zwischen Spielern. Andere Spielmodi zeigen eine einfachere Ansicht. Keine Heatmap während des Matches.

## 6. Heatmap und Datenspeicherung

- Erst nach Matchende, in gespeicherten Partien und unter **Entwicklung**.
- Dichte, Felder, Einzeltreffer, Hotspots, Spielervergleich, Filter nach Spieler, Match und Leg, Zoom.
- Darts ohne Position zählen nur in der Feldstatistik. Positionen werden nie erfunden.
- SQLite v4, Tabelle `throws`: Match, Spieler, Leg, Aufnahme, Dart-Index, Feld, Wert, Quelle, Zeitpunkt, falls bekannt Position und Konfidenz. Bots haben keine Einträge. Undo entfernt sie mit. Ältere Datenbanken werden ohne Zurücksetzen migriert.

## 7. Tests und Ergebnisse

| Prüfung | Ergebnis |
| --- | --- |
| `flutter pub get` | ohne Fehler, fünf Pakete haben neuere, nicht kompatible Versionen |
| `dart format --output=none --set-exit-if-changed lib test integration_test` | keine Änderungen |
| `flutter analyze` | keine Meldungen |
| `flutter test` | 189 von 189 bestanden |
| `flutter build apk --release` | gebaut, 72,9 MB, **unsigniert** (`lib/` wie in `d9b7f4a`, seither unverändert) |
| `integration_test/device_test.dart` | **nicht auf einem Gerät ausgeführt**, nur sein Ablauf einmal am Rechner mit Desktop-SQLite |

In diesem Schritt kamen 45 Tests hinzu: jeder Spielmodus bis zum Ende mit Speichern, Neuladen und Undo; vier Displaygrößen (320×568, 390×844, 844×390, 800×1280) mit normaler und großer Schrift; Filter der Heatmap; höchste Aufnahme; Dichteberechnung; zwei gleichzeitig steckende Darts; Messreihen zur Erkennung. Kalibrierung, Dual-Scan, Schattenfilter, Kamera-Lifecycle und Migrationen waren bereits abgedeckt. Die neuen Tests haben keinen Fehler in der App gefunden.

Der APK-Build brauchte in der Buildumgebung einen Spiegel für Maven Central, weil dieses dort sporadisch mit 404 antwortete. Das Repository wurde dafür nicht geändert.

## 8. Messungen

`flutter test test/measure_test.dart` erzeugt sie neu. Alle Bilder sind gezeichnet.

**Erkennung**, 208 Würfe, zwei Kamerapositionen:

| Bedingung | angeboten | Feld richtig | als sicher eingestuft |
| --- | --- | --- | --- |
| gleichmäßig | 25/26 | 25/26 | 12/26 |
| Seitenlicht | 26/26 | 26/26 | 11/26 |
| dunkel (50 %) | 26/26 | 26/26 | 3/26 |
| hell (125 %) | 26/26 | 26/26 | 11/26 |
| warmes Licht | 26/26 | 25/26 | 3/26 |
| starkes Rauschen | 26/26 | 26/26 | 11/26 |
| Schlagschatten | 26/26 | 25/26 | 12/26 |
| Reflex | 26/26 | 25/26 | 10/26 |

- Erkennungsquote (Feld richtig): 98,1 %. Als sicher eingestuft: 35,1 %, davon keiner falsch.
- Positionsabweichung: Median 0,49 mm, 95 % unter 1,82 mm, **größter Ausreißer 55,2 mm**.
- Bilder bis zum Vorschlag: Median 4, höchstens 7.
- Fehlalarme ohne Dart: 1 von 36 Folgen als Vorschlag (ein Reflex), keine als sicher.

**Leistung** auf einem Linux-Rechner mit zwei Kernen im JIT-Modus, **nicht auf einem Telefon**:

- Kalibrierung suchen und messen: 28 ms.
- Beide Scans je Bild (360×640): Median 22 bis 28 ms, rechnerisch etwa 36 bis 45 Bilder je Sekunde.
- Bildumwandlung 1280×720: unter 1 ms (einfarbiges Testbild).
- Speicherzuwachs über 300 Bilder: höchstens 1,4 MB. Testprozess insgesamt bis etwa 290 MB.

Nicht gemessen: Bildrate der Oberfläche, Akku, Wärme, Speicher der installierten App.

## 9. Offene Einschränkungen

- Erkennung an echten Board- und Kameraaufnahmen nicht geprüft. Das Testprotokoll steht in der README unter **Kameratest**.
- Nicht auf Android- oder iOS-Geräten ausgeführt. iOS wurde nicht gebaut.
- Release-Signierung und Keystore sind zurückgestellt. Die APK lässt sich so nicht installieren.
- Die 20 wird aus der Ausrichtung angenommen, Ziffern liest die App nicht. Boards ohne rote und grüne Ringe werden nicht gefunden. Linsenverzeichnung wird nicht ausgeglichen.
- Ein einzelnes Kamerabild liefert keine Tiefe, verdeckte Spitzen bleiben ein Problem.
- Korrigieren lässt sich nur die angezeigte Aufnahme, und nur wenn spätere Darts dadurch nicht verrutschen.
- Bot-Stärken sind nicht empirisch kalibriert. Ansagen sind deaktiviert.

## 10. Finaler Commit auf `main`

Ein Commit kann seinen eigenen Hash nicht enthalten. Geprüfter Stand von Code und Tests ist `018f0ed`. Der neueste Stand steht in `git log -1 origin/main`.
