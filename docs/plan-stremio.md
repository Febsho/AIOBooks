# Plan: Streaming wie Stremio, Admin-Panel, Jellyfin-Login

## Ziel

- Ein Tipp auf „Abspielen“ oder „Lesen“: der Server holt das Buch aus Usenet oder Torrent. Das Handy lädt nichts herunter (außer bewusst für offline).
- Keine Add-ons in der App. Die App meldet sich an wie bei einem Jellyfin-Server.
- Web-Oberfläche mit Admin-Panel nur für den Host.

## Entscheidungen

| Thema | Entscheidung | Grund |
| --- | --- | --- |
| Usenet | vorhandene Engine `streaming.py`; nicht streambare Releases lädt der Server komplett (PAR2, Entpacken) | Bücher sind klein, die Engine ist erprobt |
| Torrent | vorhandenes qBittorrent, sequenziell, Byte-Bereiche aus fertigen Teilen | private Tracker lassen nur zugelassene Clients zu; Seeding läuft weiter |
| Torrent-Regeln | immer den ganzen Torrent laden, nie Dateien auf Priorität 0 | MyAnonamouse verbietet Teil-Downloads |
| Jellyfin | AIOBooks spricht selbst eine Teilmenge der Jellyfin-API | Entscheidung des Besitzers |
| Eigene Apps | melden sich über die Jellyfin-Anmeldung an; der Token gilt auch für die AIOBooks-API | Funktionen der Apps bleiben erhalten |
| Statistik | SQLite unter `/settings`, ohne Suchbegriffe, Passwörter, IP-Adressen | Datenschutz |

## Grenzen

- Bei Torrents dauert weites Vorspulen, bis die Stelle geladen ist.
- Gepackte oder verschlüsselte Releases starten erst nach vollständigem Laden auf dem Server.
- Offizielle Jellyfin-Apps laden die Jellyfin-Weboberfläche und werden nicht unterstützt. Ziel sind native Clients (Plappa, JellyBook; Finamp/Manet eingeschränkt).
- Kein Client wurde bisher mit echten Geräten geprüft.
- Apple kann Apps mit Torrent- oder Usenet-Suche ablehnen (Richtlinie 5.2.3).

## Schritte

1. Usenet-Streaming zurück, automatischer Ersatz durch Komplett-Download, „Abspielen“ wählt das beste Release selbst, CBZ seitenweise.
2. Torrent-Streaming-Engine.
3. Ereignisprotokoll und Admin-Panel.
4. Jellyfin-API: Anmeldung, Bibliothek, Cover, Audio, Buchdateien, Fortschritt.
5. Jellyfin-Suche zeigt auch Katalog-Titel, die beim Abspielen geholt werden.
6. Android- und iOS-Apps anpassen.
7. Abschluss-Review, danach iOS-Build.
