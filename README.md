# dartverse

Dartverse ist ein kostenloser, lokaler X01-Zähler für Android und iOS. Nach dem ersten Profil führt **Neues Match** zur Spielerauswahl. Weitere Personen lassen sich dort direkt anlegen. Die Auswahlreihenfolge bestimmt die Wurfreihenfolge. Offene Spiele stehen auf der Startseite, abgeschlossene unter **Statistiken**. Das Uhrsymbol zeigt alle beendeten Aufnahmen. Undo ist bis zum Verlassen der Ergebnisansicht verfügbar.

## Entwicklung unter Windows

Flutter Stable mit Dart 3.14.4 oder kompatibler neuerer 3.x-Version, Android SDK, Platform Tools und ein passendes JDK installieren. Flutter und Dart müssen im PATH liegen. Im Projektordner ausführen.

```powershell
flutter doctor -v
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build apk --debug
flutter devices
flutter run -d <device-id>
```

Die APK liegt unter `build/app/outputs/flutter-apk/app-debug.apk`. Für den letzten Schritt ein Android-Gerät mit aktiviertem USB-Debugging oder einen Emulator auswählen. Für iOS sind macOS, Xcode und für ein physisches Gerät eine Signierkonfiguration erforderlich. Dort nach `flutter pub get` etwa `flutter build ios --simulator` prüfen. iOS wurde unter Windows nicht gebaut.

## Aufbau und Spielregeln

- `lib/x01.dart` enthält die reine Dart-Engine. Ein Dart besteht aus Segment und Multiplikator. Miss, Bull und Bullseye haben eigene Tasten. Double und Triple gelten für den nächsten Zahlenwurf.
- `lib/store.dart` verwaltet SQLite-Schema v2. Beim Upgrade von v1 erhält jedes Match eine Revisionsnummer. Bei einem Schreibkonflikt bleibt die neuere Fassung erhalten. Öffne das Match erneut, um sie zu laden. Profile und Spiele haben zufällige 128-Bit-IDs und UTC-Zeitstempel. Fotos liegen als BLOB im Profil. Für spätere Migrationen die Versionsnummer erhöhen und schrittweise onUpgrade ergänzen. Jeder Wurf und jedes Undo speichert die Wurfliste und aktualisiert die Ergebniszeilen in einer Transaktion. Der Spielstand entsteht durch erneutes Abspielen. Nur abgeschlossene Matches zählen zur Profilstatistik.
- `lib/main.dart`, `palette.dart`, `profile.dart`, `setup.dart` und `score.dart` bilden die Material-3-Oberfläche. Die als geplant markierten Bereiche sind Platzhalter.
- First to zählt direkte Siege, Best of N setzt ein ungerades N voraus und verwendet N ~/ 2 + 1 Siege als Ziel, auch bei mehr als zwei Spielern. Der Anwurf rotiert optional nach jedem Leg über Setgrenzen hinweg.
- Single erlaubt alle Treffer. Master Out verlangt Double oder Triple. Bullseye zählt als Double. Ein erfolgreicher Einstieg bleibt bei Bust erhalten. Bust annulliert alle Punkte der Aufnahme. Die tatsächlich geworfenen Darts zählen weiter.
- Der Average ist dreimal die Punktesumme geteilt durch die Dartzahl. First 9 berücksichtigt die ersten bis zu neun Darts pro Person und Leg. Die Klassen 100+, 140+ und 180 überlappen. Jeder Dart mit regelkonformer Ein-Dart-Chance vor dem Wurf zählt als Checkout-Versuch, auch ein Miss. Die App erfasst keine Zielabsicht. Die Quote ist der Anteil gewonnener Legs an diesen Chancen.
- Gewicht in Gramm ist ein optionales Metadatum. Es gibt keine Konten, Server oder Synchronisation. Bei Deinstallation können lokale Daten verloren gehen.

## App-Icon und Lizenz

Es fehlt das vereinfachte Original-Logo als quadratische PNG-Datei, idealerweise 1024 × 1024 Pixel oder größer. Benötigt wird das metallisch-blaue D mit Goldkontur, diagonalem Dart und großem dunkelblauem Flight auf dunkelblauem Grund. Die Spitze muss innerhalb des sicheren Bereichs der Icon-Maske liegen. Die Flutter-Standardicons bleiben bis zur Lieferung erhalten. Das freigegebene Original später unter `assets/branding/dartverse.png` ablegen und daraus die Größen für `android/app/src/main/res/mipmap-*` und `ios/Runner/Assets.xcassets/AppIcon.appiconset` exportieren. Beide Plattformen referenzieren bereits diese Ressourcen.

Die bestehende [GNU AGPL v3](LICENSE) gilt weiterhin.
