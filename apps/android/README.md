# AIOBooks für Android

Kotlin + Jetpack Compose, Android 13 oder neuer (arm64). Liquid Glass über `io.github.kyant0:backdrop`.
`kit/` ist die portierte Logik aus `Packages/AIOBooksKit`, `app/` die Oberfläche.

## Bauen

    export JAVA_HOME=/opt/homebrew/opt/openjdk@21
    ./gradlew :kit:test :app:assembleRelease

APK: `app/build/outputs/apk/release/app-release.apk` (Kopie in `dist/`). Signiert mit dem Schlüssel aus
`~/.aiobooks/keystore.properties`. Updates lassen sich nur mit demselben Schlüssel installieren, also sichern.

## Anders als auf iOS

- "Previously on" nutzt Gemini Nano. Nur Geräte, die es mitbringen, können Rückblicke erstellen.
- Der Wechsel Hören/Lesen nutzt Androids Spracherkennung auf dem Gerät. Sie verlangt die
  Mikrofon-Berechtigung, obwohl nur aus der Audiodatei gelesen wird. Ohne Treffer gibt es die Schätzung.
- Symbole, Schriften, Glas und Animationen sind angenähert, nicht Pixel für Pixel.
- Die Suche in der Bibliothek ist immer sichtbar (iOS zeigt sie erst beim Herunterziehen).

## Noch nicht auf einem echten Gerät geprüft

Nur im Emulator mit dem lokalen Testserver getestet. Offen: Ton, Widget auf dem Startbildschirm,
Spracherkennung mit echter Sprache, Rückblick mit Gemini Nano, Kapitelsuche online, Tracker und Manga-Quellen
mit echten Konten, Teilen im Book Club, Quellen-Download und Prüfdialog mit echten Ergebnissen.
