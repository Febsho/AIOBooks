# AIOBooks für iOS und Android

Native Apps zum AIOBooks-Server. Downloads: [Releases](https://github.com/Febsho/AIOBooks-Server/releases) mit dem Tag `apps-v…`.
Die Web-Version liegt im Stamm dieses Repos; dieser Ordner gehört nicht zum Docker-Image.

Beim ersten Start die Adresse des eigenen Servers eingeben.

## Android (13 oder neuer, arm64)

`AIOBooks-Android.apk` installieren. Danach meldet die App neue Versionen selbst und installiert sie
(Settings → App). Beim ersten Update muss AIOBooks das Installieren von Apps erlaubt werden.

## iOS (26 oder neuer)

Die IPA ist unsigniert für [SideStore](https://sidestore.io) oder AltStore gedacht. Quelle hinzufügen:

    https://raw.githubusercontent.com/Febsho/AIOBooks-Server/main/apps/altstore.json

Die App zeigt neue Versionen an und öffnet SideStore. Selbst installieren darf sie unter iOS nichts.
Mit kostenloser Apple-ID muss SideStore alle 7 Tage neu signieren.

## Neue Version veröffentlichen

    apps/release.sh 1.0.1 "Was neu ist"
