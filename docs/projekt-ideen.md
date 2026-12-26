# Projekt-Ideen für AIOBooks

Stand: 26. Dezember 2026. Nur Ideen. Kein Code aus anderen Projekten übernehmen.

AIOBooks kann schon viel: eigener Server, Web-App, iOS und Android, Bücher, Hörbücher, Comics und Manga, Übersetzung auf der Seite, Sync mit Audiobookshelf und BookOrbit, Tracker für AniList und Hardcover, Statistiken, Offline-Downloads, Widgets.

Diese Datei sammelt, welche anderen Projekte sich lohnen, was AIOBooks davon noch nicht hat, und welche Cover-Quellen besser sind.

---

## Welche Projekte sich lohnen

| Projekt | Link | Lizenz | Warum ansehen |
| --- | --- | --- | --- |
| Audiobookshelf | https://github.com/audiobookshelf/audiobookshelf | GPL-3.0 | Bester Hörbuch-Server. Kapitel, Cover, Podcasts, Send-to-Kindle. |
| BookOrbit | https://github.com/bookorbit/bookorbit | AGPL-3.0 | Offizieller Nachfolger von BookLore. Alles in einer Bibliothek, inkl. Read-Along und KOReader. |
| Kavita | https://github.com/Kareadita/Kavita | GPL-3.0 | Starker Comic-/Manga-Server mit Webtoon-Modus, Highlights und Kobo-Sync. |
| Komga | https://github.com/gotson/komga | MIT | Comics und Manga, OPDS, Kobo, KOReader, Duplikate. |
| Stump | https://github.com/stumpapp/stump | MIT (Expo-App: GPL-3.0) | Leichter Comic-Server mit OPDS, Kobo, KOReader und Highlights. |
| Grimmory | https://github.com/grimmory-tools/grimmory | AGPL-3.0 | BookLore-Fork: BookDrop, Magic Shelves, Send-to-Kindle. |
| Calibre-Web-Automated | https://github.com/crocodilestick/Calibre-Web-Automated | GPL-3.0 | Automatischer Import, Formatwandlung, Duplikate, KOSync, Kindle. |
| Storyteller | https://storyteller-platform.dev | MIT | Hörbuch und E-Book Wort für Wort synchron. |
| Chapter | https://github.com/jordanful/chapter | GPL-2.0 | Selbst gehosteter EPUB-Reader mit lokaler KI-Stimme (Kokoro) und Wort-Sync. |
| Readest | https://github.com/readest/readest | AGPL-3.0 | Moderner E-Book-Reader: Highlights, Wörterbuch, TTS, Read-Along, KOReader. |
| Foliate | https://github.com/johnfactotum/foliate | GPL-3.0 | Desktop-Reader mit Wörterbuch, TTS und AZW3. |
| KOReader | https://github.com/koreader/koreader | AGPL-3.0 | Der E-Ink-Reader. Wer KOReader nutzt, will Fortschritt und Notizen synchron. |
| Mihon | https://github.com/mihonapp/mihon | Apache-2.0 | Android-Manga-Reader. Viele Tracker, Kapitel-Updates, Webtoon. |
| Suwayomi | https://github.com/Suwayomi/Suwayomi-Server | MPL-2.0 | Mihon-Quellen auf dem Server, Auto-Download neuer Kapitel, OPDS. |
| Aidoku | https://github.com/Aidoku/Aidoku | GPL-3.0 | iOS-Manga-Reader. OCR-Wörterbuch auf der Seite. AIOBooks nutzt schon Aidoku-Quellen. |
| Yomikiru | https://github.com/mienaiyami/yomikiru | MIT | Desktop-Reader für Manga und Manhwa, echter Webtoon-Scroll. |
| Chaptarr | https://github.com/chaptarr/chaptarr | GPL-3.0 | Readarr-Nachfolger für Hörbuch und E-Book in einer Instanz, MP3 zu M4B. |
| Bookshelf | https://github.com/pennydreadful/bookshelf | GPL-3.0 | Readarr-Wiederbelebung. RSS, Qualität, automatische Upgrades. |
| Shelfarr | https://github.com/Pedro-Revez-Silva/shelfarr | GPL-3.0 | Jellyseerr für Bücher: Wunsch, Suche, Download, Ablage. |
| Ryot | https://github.com/ignisda/ryot | GPL-3.0 | Tracker für Bücher, Hörbücher, Manga. Import aus Goodreads und Audiobookshelf. |
| Hardcover | https://hardcover.app | proprietär, GraphQL-API | Buch-Netzwerk. AIOBooks synct schon den Lesestand. |
| BookLore | https://github.com/booklore-app/booklore | siehe Repo | Nur noch Wartung. Aktive Arbeit liegt bei BookOrbit. |
| Paperback | https://github.com/Paperback-iOS/app | App geschlossen | iOS-Manga-Reader. Die App selbst ist nicht Open Source. |
| Chapter (Android) | https://github.com/ssethhyy/Chapter | MIT | Kleiner Hörbuch-Player. Wenig Neues gegenüber AIOBooks. |

„Chapter“ meint vor allem [jordanful/chapter](https://github.com/jordanful/chapter): EPUB lesen oder mit lokaler Stimme hören, Position auf Wortebene. Daneben gibt es den Android-Player [ssethhyy/Chapter](https://github.com/ssethhyy/Chapter) und den ähnlich klingenden Readarr-Nachfolger [Chaptarr](https://github.com/chaptarr/chaptarr).

---

## Was AIOBooks von jedem nehmen könnte

Schon vorhanden, deshalb hier nicht als Lücke: Suche im Buch, Lesezeichen mit Notizen, Zitate, Übersetzung, Seiten-Curl, Panel-Modus, Wechsel Hörbuch/E-Book, smarte Sammlungen, Erfolge, Jahresrückblick, Recap in den Apps, OPDS als Quelle (Komga/Kavita/Calibre-Web lesen), CBR und AZW3 nur zum Herunterladen.

### Audiobookshelf
- OPDS-Server, damit fremde Reader die AIOBooks-Bibliothek öffnen.
- Kapitel-Editor und Kapitel-Suche über Audnexus.
- Mehrere MP3 zu einer M4B zusammenführen.
- Metadaten und Cover in die Audiodatei schreiben.
- Buch an Kindle schicken.
- Podcasts. Für AIOBooks eher später.

Beliebtester offener Wunsch dort: Kobo-Sync für E-Books.

### BookOrbit
- Read-Along: Hörbuch und E-Book wortgenau, Text wird mitgesprochen.
- Highlights und Notizen als eigenes Notizbuch, Export.
- KOReader-Plugin mit Katalog, Download und Notiz-Sync.
- Wörterbuch im Reader.
- CarPlay und Android Auto.
- Apple Watch mit Offline-Hörbuch.
- Readwise und StoryGraph.
- ComicVine, Audnexus, AudiobookCovers als Cover-Quellen.
- Formatwandlung (Wunsch der Nutzer).

### Kavita
- Webtoon-Modus: langer vertikaler Streifen ohne Seitenwechsel.
- Weiterlesen ohne den Reader zu verlassen.
- EPUB-Highlights.
- Leselisten, CBL-Import.
- Kobo-Sync inkl. Annotationen.
- OIDC-Anmeldung.

### Komga
- OPDS v1 und v2 als Server.
- KOReader-Sync und Kobo-Sync.
- Doppelte Dateien und doppelte Seiten finden.
- ComicRack-Leselisten (CBL).
- Altersfreigabe und Rechte pro Bibliothek.

### Stump
- Dieselbe Richtung wie Komga, plus Highlights für EPUB und OIDC.
- OPDS-PSE (Seitenweise für Comics).

### Grimmory / BookLore
- BookDrop: Dateien in einen Ordner legen, Server erkennt und schlägt Import vor.
- Magic Shelves mit Regeln (hat AIOBooks schon als smarte Sammlungen).
- Send-to-Kindle und Teilen mit einem anderen Nutzer.
- AZW3 und CBR im Reader.

### Calibre-Web-Automated
- Import-Ordner mit automatischer Metadaten-Suche.
- Formate wandeln: CBR nach CBZ, AZW3 nach EPUB, EPUB nach KEPUB.
- Duplikate finden und zusammenführen.
- KOReader-Sync (KOSync).
- Automatisch an den E-Reader mailen.

### Storyteller und Chapter
- Hörbuch und E-Book auf Wortebene koppeln.
- Chapter: lokale Stimme (Kokoro), ohne Cloud, Position bleibt beim Wechsel Lesen/Hören.
- AIOBooks wechselt schon zwischen Hörbuch und E-Book, aber nur grob über die Textstelle, nicht Wort für Wort. Vorlesen fehlt im Code; die Anleitung erwähnt „read-aloud“ nur bei der Lesezeit.

### Readest, Foliate, KOReader
- Markierungen mit Farbe und Notiz, nicht nur Zitat.
- Wörterbuch und Wikipedia beim Antippen eines Wortes.
- Vorlesen (TTS).
- Scroll-Modus neben Seitenmodus.
- Eigene Schriften, Zeilenabstand, Ränder.
- KOReader-Sync.
- AZW3 und CBR direkt lesen.

Readest-Wünsche mit vielen Stimmen: globale Sammlung aller Markierungen, Notizen verschlagworten.

### Mihon, Suwayomi, Aidoku, Yomikiru
- Webtoon-Scroll.
- Bibliothek regelmäßig auf neue Kapitel prüfen und optional laden.
- Mehr Tracker: MyAnimeList, Kitsu, MangaUpdates. AIOBooks kennt MAL nur als Katalog-ID, nicht als Tracker.
- Aidoku: Wörterbuch per OCR auf Manga-Seiten. AIOBooks hat OCR schon für die Übersetzung.
- Suwayomi: Mihon-Erweiterungen. AIOBooks unterstützt bewusst nur Aidoku-Quellen. Das wäre eine große, eigene Entscheidung.

Mihon-Wunsch Nr. 1: Sync über Geräte. Das hat AIOBooks schon.

### Chaptarr, Bookshelf, Shelfarr
- Hörbuch und E-Book derselben Ausgabe sauber koppeln (Sprecher, Verlag).
- MP3 zu M4B.
- Qualitätsprofile und automatisches Upgrade einer schlechteren Datei.
- Wunschzettel anderer Profile mit Freigabe durch den Host. AIOBooks hat schon Profile und Downloads, aber keinen Freigabe-Ablauf wie Shelfarr.

### Ryot und Hardcover
- Hardcover-Listen und Want-to-Read in die Entdeckung holen.
- StoryGraph als zweiter Buch-Tracker.
- Import aus Goodreads.

### Paperback
- Komga als Quelle in einer iOS-App. AIOBooks kann OPDS schon als Quelle. Die App selbst ist geschlossen, also nur als Produktidee.

---

## Cover und Artwork

AIOBooks holt Cover heute von Open Library, Google Books, Apple Books/iTunes, AniList und MangaDex. Fehlt ein Bild, greift Google Books über die ISBN. Die Auswahl nimmt das größte Bild. Das reicht oft, ist aber bei Hörbüchern, US-Comics und manchen Manga-Bänden schwach.

| Quelle | Wofür | Was sie liefert | Hinweis |
| --- | --- | --- | --- |
| [Audnexus](https://audnex.us/) | Hörbücher | Cover, Kapitel, Sprecher, Serie, über die Audible-ASIN | Dieselbe Quelle nutzt Audiobookshelf. Kapitel-Lookup gibt es in AIOBooks schon teilweise. |
| [AudiobookCovers.com](https://api.audiobookcovers.com) | Hörbücher | Cover zur ASIN, Vorschaubilder in 200/500/1000 px | Gut, wenn Audible-Artwork fehlt oder klein ist. |
| Apple / iTunes | Hörbücher und Bücher | Oft 1200 px, schon eingebaut | Weiter nutzen, aber nicht als einzige Hörbuch-Quelle. |
| [Hardcover](https://hardcover.app) | Bücher | Cover, Ausgaben, Serien | API-Schlüssel nötig. AIOBooks hat Hardcover schon für den Lesestand. |
| Open Library | Bücher | Schon eingebaut | Oft kleine oder fehlende Scans. |
| Google Books | Bücher | Schon als Fallback | Qualität schwankt. |
| [Comic Vine](https://comicvine.gamespot.com/api/) | Comics | Cover pro Heft und Band, Varianten | Kostenloser API-Schlüssel. BookOrbit nutzt das. |
| [Metron](https://metron.cloud) | Comics | Cover, Varianten, Suche über Cover-Hash | Konto nötig. Die Cover selbst sind urheberrechtlich nicht frei; nur zur Identifikation nutzen. |
| [MangaBaka](https://mangabaka.org/developers) | Manga | Cover in mehreren Größen, auch Band-Cover | Öffentliche API, kein Schlüssel. Mihon trackt MangaBaka schon. |
| AniList | Manga | Schon eingebaut | Serien-Cover, selten einzelne Bände. |
| MangaDex | Manga | Schon eingebaut | Band-Cover, wenn die Serie dort liegt. |
| Kobo / Kindle-Shops | Bücher | Oft scharfe Verlagcover | Keine stabile öffentliche API. Nur wenn ein Shop sie ohnehin liefert. |

Sinnvolle Reihenfolge: zuerst die Kennung (ASIN, ISBN, AniList-ID), dann die Spezialquelle, dann die heutigen Fallbacks. Das größte Bild gewinnt, wie jetzt schon.

---

## Top 10

Aufwand: **S** klein, **M** mittel, **L** groß.

1. **Bessere Cover-Quellen** — **S**<br>
   Audnexus und AudiobookCovers für Hörbücher, Comic Vine für Comics, MangaBaka für Manga, Hardcover für Bücher.<br>
   Dateien: `covers.py`, `library_tools.py`, Cover-Auswahl in Web, iOS und Android.

2. **CBR und AZW3 im Reader** — **M**<br>
   Heute nur Download. Beim Import CBR nach CBZ und AZW3 nach EPUB wandeln, oder direkt lesen.<br>
   Dateien: `library.py`, Import in `app.py` / Downloader, Reader in Web, iOS, Android.

3. **Webtoon-Modus** — **M**<br>
   Langer vertikaler Streifen für Manhwa und Webtoons. Kavita, Mihon, Yomikiru.<br>
   Dateien: `static/media.js`, `static/preferences.js`, iOS- und Android-Reader.

4. **Highlights statt nur Zitate** — **M**<br>
   Text markieren, Farbe, Notiz, Liste aller Markierungen, Export. Readest, Kavita, BookOrbit, Stump.<br>
   Dateien: `bookmarks.py`, `static/extras.js`, `static/bookmarks.js`, Reader der Apps.

5. **Wörterbuch im Reader** — **M**<br>
   Wort antippen, Bedeutung sehen. Bei Manga über das vorhandene OCR. Aidoku, Readest, KOReader, Foliate.<br>
   Dateien: Reader Web/iOS/Android, optional `translation.py` für OCR-Text.

6. **KOReader-Sync** — **M**<br>
   Fortschritt (später auch Markierungen) mit KOReader. Komga, Kavita, BookOrbit, Calibre-Web-Automated, Stump, Readest.<br>
   Dateien: neues Sync-Modul neben `sync.py`, Einstellungen.

7. **OPDS-Server** — **M**<br>
   AIOBooks liest fremde OPDS-Kataloge, bietet die eigene Bibliothek aber nicht per OPDS an. Dann können KOReader, Thorium und andere Apps die Bibliothek öffnen. Audiobookshelf-Nutzer wünschen das stark.<br>
   Dateien: neuer OPDS-Endpunkt in `app.py` / `library.py`, Anmeldung über `profiles.py`.

8. **Neue Manga-Kapitel automatisch finden** — **M**<br>
   Verbundene Quellen regelmäßig prüfen, Hinweis oder optionaler Download. Mihon, Suwayomi.<br>
   Dateien: `chapters.py`, `manga.py`, Katalog/Bibliothek in Web und Apps.

9. **Import-Ordner und Duplikate** — **M**<br>
   Dateien in einen Ordner legen, prüfen, übernehmen. Doppelte Titel finden. Grimmory BookDrop, Calibre-Web-Automated, Komga.<br>
   Dateien: `library.py`, `folders.py`, Host-Einstellungen.

10. **Read-Along und Vorlesen** — **L**<br>
    Zuerst Vorlesen mit der Gerätestimme. Danach Hörbuch und E-Book wortgenau koppeln, wie Storyteller, Chapter, BookOrbit, Readest.<br>
    Dateien: `FormatHandoff`, Reader und Player in Web, iOS, Android; später ein Alignment-Dienst auf dem Server.

### Knapp dahinter

- Kapitel-Editor und MP3 zu M4B (Audiobookshelf, Chaptarr) — **M**
- MyAnimeList als Tracker (Mihon, Aidoku) — **S**
- Send-to-Kindle (Audiobookshelf, Grimmory, Calibre-Web-Automated) — **M**
- Kobo-Sync (Komga, Kavita, BookOrbit) — **L**
- CarPlay / Android Auto (BookOrbit) — **M**
- Hardcover-Listen in der Entdeckung — **S**
- OIDC-Anmeldung (Kavita, BookOrbit, Stump) — **M**

Ideen nur. Vor dem Nachbauen Lizenz und API-Bedingungen der jeweiligen Quelle prüfen.
