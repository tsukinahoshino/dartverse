# Änderungen

## 1.0.4+6

- Updater: Die Sechs-Stunden-Grenze gilt auch nach Neustart und nach Fehlversuchen; ein bereits geladenes Update bleibt sichtbar.
- Updater: Ein Server, der nicht antwortet, blockiert keine späteren Suchen mehr.

## 1.0.3+5

- X01 lässt sich allein spielen. Ein Solo-Match zählt für Average und Checkouts, nicht als Matchsieg. Ältere App-Versionen können Backups mit Solo-Matches nicht importieren.

## 1.0.2+4

- Auswahlfelder unter „Gegen Computer“, Turniere, Weitere Spiele, Einstellungen und Neues Match haben wieder Abstand.
- Leere Trennfläche auf Spielseiten mit nur einem Modus entfernt.
- System-Navigationsleiste bleibt dunkel, auch wenn das Handy im hellen Modus ist.

## 1.0.1+3

- In-App-Updater für Android: sucht in den GitHub-Releases, lädt neue Versionen automatisch, prüft die SHA-256-Summe und startet nach Bestätigung die Installation. Abschaltbar unter Einstellungen.
- Die App hat dafür erstmals Internetzugriff. Profile und Spieldaten werden nicht gesendet.

## 1.0.0+2

Basis ist der stabilisierte X01-Stand af706e5 aus PR #1.

- Neue Navigation: Leiste unten (Online, Start, Statistik), farbige Spielkarten auf der Startseite und ein Seitenmenü mit allen Bereichen. Online-Spiele sind noch nicht enthalten.
- Neuer Modus Higher or Lower unter „Weitere Spiele“, allein oder mit mehreren lokalen Profilen, mit Undo, Wiederaufnahme, Statistik und Backup. Keine Schemaänderung.
- Manuell startbarer iOS-Workflow für unsignierte Geräte- und Simulator-Builds.
- Lange Bot-Turniere brechen nach 100.000 Würfen über mehrere Legs hinweg nicht mehr ab. Undo wird erst nach dem ersten menschlichen Wurf aktiv.
- Der Import prüft ganzzahlige Standardregeln vor dem Speichern. Ältere lokale Werte wie `501.0` werden beim Lesen und Export als Ganzzahlen übernommen.
- X01 erhält regelabhängige Checkout-Vorschläge, eine Formanzeige und lokale Ergebnissignaturen für Partien mit dem Hauptprofil.
- Highscore, Cricket, Around the Clock, Shanghai und sechs Trainingsarten mit Verlauf, Undo und Wiederaufnahme.
- Sechs simulierte Bot-Stärken, K.-o.-Felder mit 8 bis 64 Teilnehmern sowie WM mit steigenden Leg- und Setzielen.
- Lokale QR-Freundesprofile, gemeinsame X01-Ergebnisse, Rangliste, Zeitraum- und Modusfilter sowie persönliche Bestwerte.
- SQLite v3 ergänzt die vorhandenen Tabellen um Partien, Einstellungen, Freunde und Signaturen. Ergänzender JSON-Import validiert Würfe und berechnet Ergebnisse aus dem Verlauf.
- SQLite v4 speichert Trefferdaten je Dart mit boardbezogenen Koordinaten, Quelle, Konfidenz und Zeitpunkt. Undo entfernt sie mit. Exporte enthalten sie, ältere Exporte bleiben lesbar.
- Ein bereits gebuchter Dart wird abgewiesen, ohne die Eingabe zu blockieren.
- Experimentelles Kamera-Scoring mit lokaler Bilderkennung, Korrektur und optionaler automatischer Buchung. Die Prüfung am echten Board steht aus.
- Die Kalibrierung misst bis zu 20 Ecken an Doppel- und Triplering, verwirft Ausreißer und lässt sich punktweise nachjustieren. Bewegungen von Kamera oder Board beenden die Erkennung. Ältere Kalibrierungen einmal neu erstellen.
- Zwei Verfahren erkennen Darts unabhängig voneinander, im Einzelbild und im Vergleich mit dem Bild vor dem Wurf. Automatisch gebucht wird nur bei Übereinstimmung. Schatten, Reflexe und Belichtungswechsel werden gefiltert, bisher nur an künstlichen Bildern geprüft.
- Die Bildauswertung läuft in einem eigenen Isolate.
- Gleichzeitige Zugriffe auf denselben Identitätsschlüssel werden gebündelt. Die Ergebnissignatur wird vor dem Speichern mit dem Spielstand abgeglichen.
- Release-Build ohne Debug-Schlüssel, mit Ressourcenoptimierung und optionaler Produktionssignierung. Keine Internet-, Mikrofon- oder allgemeinen Speicherrechte im geprüften Android-Release-Manifest.
- Tests unter Windows umfassen Spiellogik, Bot-Simulationen, Turnierbaum, Replay, SQLite-Migration und Import, QR-Signaturen, Geometrie und Widget-Layouts.
- Original-Logo für Android, iOS und den Startseitenkopf integriert. Plattform-Icons lassen sich aus der Originaldatei neu erzeugen.

### Noch offen

Die Android-Produktionssignierung ist ein Freigabeblocker. Reale Geräte, Launcher-Masken, Kamera-Genauigkeit, native QR- und Schlüsselbundfunktionen und iOS müssen noch geprüft werden. Der Gerätetest liegt unter `integration_test/device_test.dart`. Sprachaufnahmen fehlen, die Ausgabe ist deaktiviert. Kein Server oder Online-Abgleich.

## 0.1.0+1 – Entwicklung

Flutter-Grundprojekt, lokale Profile, SQLite v1 und v2, X01 mit Aufnahmeverlauf, Statistiken und Revisionsschutz.
- Die Matchansicht zeigt ein drehbares und zoombares 2,5D-Board mit den gemessenen Trefferpositionen, Eingabe am Board, Korrektur von Kamera-Treffern und eine Live-Statistik. Nach Matchende kommt die Trefferanalyse mit Heatmap hinzu. Noch nicht auf einem echten Gerät geprüft.
