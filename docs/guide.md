# AIOBooks guide

The details behind each feature. For an introduction and setup, see the [README](../README.md).

## Indexers and daily catalogs

Under **Connections**, choose Prowlarr or NZBHydra2, enter the service base URL and API key, then select **Test & save**. Prowlarr uses the v1 API and enabled Usenet indexers. Hydra uses the Newznab API. The existing NEWZNAB_URL and NEWZNAB_API_KEY pair is optional for installations configured through the UI. SABnzbd is optional, see below.

For private services set INDEXER_ORIGINS in .env to a comma-separated list of exact trusted origins, for example `http://prowlarr:9696,http://nzbhydra2:5076`. Use reachable Docker hostnames on the shared network. HTTP carries keys in clear text, so use HTTPS outside an isolated network. Recreate the application container after environment changes. Configure each service to generate download links using its reachable address.

Catalog snapshots live in /settings/daily-*.json. Compose warms the catalog at startup and refreshes it at midnight UTC. Set DAILY_CATALOG_REFRESH=false for on-demand daily refresh instead. Failed refreshes retain previous results. Audio and book details come from iTunes and Open Library. Missing author and description fields can also be filled from Open Library author records, Google Books (matching ISBN and title), and the German National Library. External lookups send catalog identifiers to those services. Audible enrichment requires a unique title, author and year match. Imports write metadata.json and rename single media files. Multi-file releases retain their track names and order.

## Choosing a release

Search results are cleaned up and sorted for you: the best match is marked **Recommended**, junk posts and duplicates are left out, and every entry says in plain words what it is (format, size, language) and how sure the match is.

## Downloader

The built-in downloader uses the Usenet servers under **Connections**. It fetches up to 10 articles at a time, repairs damaged releases with PAR2 and unpacks RAR, ZIP and 7z archives, including the password named in the NZB. It works in the download folder and moves finished titles to the library. To use SABnzbd instead, choose it under **Settings → Server**; its completed folder has to be `complete` inside the download folder.

## Server sign-in and playback

Enter the AIOBooks server address and your AIOBooks credentials. Web, Android and iOS use the Jellyfin sign-in endpoint with the AIOBooks session extension. No add-on is required. Update the server before updating the apps. An existing Jellyfin server cannot replace the AIOBooks backend.

Native Jellyfin clients can use a subset of the API for library browsing, artwork, audio, book files and playback progress. Sign in with the username and app password from the start page. Use MediaBrowser authorization headers; only audio streams also accept the token as `ApiKey` in the address, which Finamp needs (it can show up in reverse proxy logs). Clients that require the Jellyfin web interface are unsupported. Streamed titles play without downloading them first. Catalog search can return unowned audiobooks. Playing one requests a matching Usenet release and may return HTTP 503 with Retry-After while it is prepared. Browsing alone does not start a download.

Server administrators can open **Settings → Admin** on the web and in the apps to inspect accounts, live streams, the Usenet engine, reading activity, source queries and pulls, errors and server settings. Telemetry is stored in `/settings/telemetry.sqlite3` for up to 180 days or 200,000 events. Live transfers count open Usenet and torrent responses and show progress against the file size. The recent activity list also includes library and page requests from the last 15 minutes. Chunk counts describe HTTP data delivered by the server, not verified listening time. Engine totals split streamed bytes from full Usenet downloads and list every configured download server, such as Eweka or Easynews, with host, connections and traffic. Under **Admin → Engine** and **Admin → Settings**, adjust the Usenet cache (16–512 MiB), read-ahead (0–8 articles) and the indexer User-Agent. Persist /settings to retain these values. The container path checks show write access, not whether a volume is backed up. Edit volume mappings in Docker Compose. Connections remain in **Settings → Downloads**.

## Streaming from torrents

The torrent engine uses the host qBittorrent. Supported audiobooks and books are added as streams: qBittorrent fetches the pieces being read first, and playback or reading can begin while later pieces arrive. Seeking ahead can stall until those pieces are verified. The library keeps the stream, not a second full copy. qBittorrent continues the torrent in `/seed` so private trackers can finish and seed. Allow space for that folder. Profiles need permission to use the host connections.

## Streaming from Usenet

On iOS, Android and the web, tap **Listen** or **Read** in My Library, then choose a source. The last used source is listed first when it appears again. The default is to choose a source every time. Turn that off under **Settings → Downloads and sources** to start the first matching source automatically. Search uses the preferred source language first, then the fallback language if nothing is found. The language can still be changed in Sources. The server prepares the chosen release, adds it to the library when ready and serves audio ranges or reader pages. Only the parts needed to start are fetched. Skipping ahead can pause while those parts load. The apps do not show a download. Offline copies stay in the app. Direct file downloads are available on the web.

On the web, **Play** or **Read** on a new title follows the same source setting. With automatic selection, AIOBooks searches, takes the best clearly matching release and opens it without requiring an offline copy on your device. When no release is a clear match, pick one from the list and choose **Stream**. The title is added to My Library and opens by itself. Durations and chapters are read right after adding and kept with the title. Audiobook parts are held in memory and not written to the library. Streamed e-books and comics are opened by range from the Usenet or torrent engine. A temporary local copy is used only when a format cannot be read that way.

AIOBooks connects to your Usenet server itself, so no extra service is needed. SABnzbd hides stored passwords, so after updating, open **Connections**, edit each download server, enter its password again and save. The password is stored in `/settings/connections.json` (readable by the app user only). Streaming uses up to 10 connections per server, which count against your account limit together with SABnzbd.

Limits: plain files and RAR sets packed without compression can be streamed. Compressed, password protected, 7z and ZIP releases are downloaded and unpacked by the server instead; the job says **Downloading on the server**. Comic pages in CBZ files are read one at a time, without copying the whole comic. Availability is checked by reading sample articles, not only by asking whether they exist. A missing or damaged article is retried, then the other Usenet servers are tried. If articles disappear later, AIOBooks switches to another saved release with identical content (tick *try up to two other matching Usenet releases* when streaming). Otherwise the downloader fetches the PAR2 recovery files and repairs the posted volumes, including later RAR parts, before unpacking. The repaired copy becomes a normal library title. The audio language check is skipped for streams. Streamed titles are not visible in Audiobookshelf or BookOrbit.

## How release search works

A search first asks every source for the plain main title, the localized title and author plus title. Only if nothing convincing comes back does it try other spellings and the parent categories. Each indexer is asked separately and the page does not wait longer than about 40 seconds; an answer that arrives later is kept for ten minutes, so searching again shows it. A search uses at most about six requests per indexer, which counts against indexer limits.

With a language selected, releases that name no language stay in the list, because most posts name none. For languages other than English they are marked **Language not stated**. Audio samples and EPUB metadata are still checked before import.

## Manga chapters and sources

Comic titles search the connected sources too. A source is matched by the series name, so a volume in the catalog lists all chapters of that series. Audiobooks and books are not searched: manga sources deliver pages to read, not audio, and web-novel text is not supported.

In **Connections → Manga and comic sources**, paste a link and press **Add link**:

| Link | What happens |
| --- | --- |
| A source list in the Aidoku format (`.json`, its folder, or an `aidoku://` link) | Load it, search by name or source ID, then connect individual sources |
| A MangaDex title (`mangadex.org/title/…`) | That series is connected, also when the automatic matching misses it |
| `mangadex.org` | MangaDex is searched for every title |
| A single `.aix` package | Installed after you confirm it |
| An OPDS catalog: Komga (`/opds/v1.2/catalog`), Kavita (the OPDS link in your profile), Calibre-Web (`/opds`) | Its books are searched and downloaded; you are asked for a username and password if needed |
| A Cubari series (`cubari.moe/read/gist/…` or its series JSON) with direct image links | That series is connected |

Mihon (Tachiyomi) lists and ordinary manga websites are not supported.

A catalog in your home network must be allowed first: set `SOURCE_ORIGINS` to its exact origin, for example `SOURCE_ORIGINS=http://192.168.1.10:25600` in `.env`, and recreate the container. The catalog address and sign-in are stored in `/settings` on the server and are not sent back to the browser. AIOBooks does not bundle, prefill, or automatically browse a source list. Only sources you explicitly connect run. The Docker image includes [Sumidoku 1.24.0](https://github.com/Sumidoku/Sumidoku/releases/tag/v1.24.0) under the MIT license. It runs on demand on authenticated loopback with persistent data under /settings/aidoku. No additional public port or container is required. Native MangaDex and Cubari remain available for custom lists. Cubari needs a public HTTPS series JSON URL.

Community WASM packages are third-party extensions with network access, including the container's local network. Connect only sources you trust. Disconnecting stops future searches but leaves the package cached. Website changes, account requirements, locked chapters, source settings, unavailable translations and non-image formats can limit results. AIOBooks does not import cookies or credentials from another app. Source package paths are restricted to relative paths on the host of the source list you entered.

In **Connections → Manga and comic sources**, use **Update** to reload a package from your manually configured list. For Madokami, use **Sign in** with your existing account. Only enter credentials if you trust the installed extension. Sumidoku stores the account in its server settings, shared by this installation. Use **Sign out** to remove the login.

Comix v29 can fail with a JavaScript error on Sumidoku 1.24's embedded WebView. **Reset cache** clears the provider session. It cannot fix incompatible JavaScript. If you already operate a compatible browser backend, the runtime accepts its URL through `SUMIDOKU_NET_BROWSER_TRAWL`. This is optional and has not been verified with Comix. Interactive provider checks may still require the native app.

Open a manga and choose **Browse available chapters**. Filter the list by source or translation group and sort by chapter number. **Select visible** adds the filtered numbers to your selection. These filters only narrow the chapter picker. The resulting number selection is shared across download sources. Search by number, title or source, then select chapters and press **Search chapters**. You can also enter up to 100 numbers or ranges, such as 2, 4–6, 8.5. **All** restores the series search. The menu fetches chapter lists in pages of 100 per connected source. Unnumbered specials can be reviewed directly. Indexer and source results share the Sources list. MangaDex defaults to English when All is selected. Downloads use CBZ for image chapters, limited to 600 pages, 24 MiB per image and 1 GiB total.

The four catalogs warm concurrently. Daily snapshots use /settings/daily-v6-*.json. Existing v5 shelves remain available during the first refresh. Use the **All titles** button to filter and sort an entire category or a single shelf. The browser reuses category results and their rendered shelves for up to 30 minutes or until the UTC date changes.

Open Library previews are cached in /settings/covers with a periodic 512 MiB cleanup. Only IDs returned in the signed-in catalog can be requested. The cover inside a local EPUB, audio file or comic is used first; a match from the internet only replaces one below 400 pixels. If the large preview fails, the server also checks Google Books by ISBN when available. If no server preview is found, the browser can fall back to the original cover host and finally a typographic card. Comic discovery prefers English metadata while retaining international releases.

## Discover

Curated lists and genre cards use the daily catalog for each media type. Community Prompts are local to this server. Each signed-in account can recommend one catalog title per prompt and media type. Choose another title to replace a pick or select the same pick again to remove it. Only totals and your own picks appear in the app. Usernames and title IDs are stored in `/settings/discover.sqlite3`. Keep that volume writable and persistent.

## Comic discovery

The image includes a starter catalog of bibliographic records from [Open Library](https://openlibrary.org/developers/dumps), with work IDs and cover references in `comic-shelves.json`. Cover images are fetched separately. Publisher and genre shelves refresh daily into `/settings/daily-v7-comic.json` and merge with the starter selection. Counts refer to catalog works, not available download releases or individual issues.

## International charts

Books, audiobooks and comics include daily Apple Books chart feeds from the US, UK, Germany and France. Comics use the Graphic Novels feed. The combined selection alternates markets and limits repeated authors or publishers per market. Each market keeps its last successful results in `/settings/apple-charts-*.json`. No Apple account is required. The source link in title details opens the Apple Books listing. Chart presence does not indicate download availability.

### My Library

Open **My Library** to browse your titles. Manga chapters of the same series appear together in chapter order. Open the series to resume reading, see missing chapters, review releases for those gaps or delete chapters marked read. Each chapter starts with its first page as the cover. Choose another page from the chapter's cover picker or the reader settings. Choose a series cover from the series folder. AniList updates after a chapter is finished. **AniList match** in the series folder lets you correct the entry.

Books, comics and audiobooks of the same series appear together the same way when at least two titles share a series name. The folder uses the cover of the first title. Choose another cover from a title in the folder, from a matching picture, or from a logo on your device. Open the folder to change the order, add titles or take a title out. **Move to folder** makes a folder of your own, including titles that do not share a series name. Removing a folder leaves the titles in My Library.

- Play browser-compatible audio with speed controls, a sleep timer and a mini-player. Multiple tracks are sorted by filename.
- Read DRM-free EPUB, PDF, CBZ, TXT and compatible MOBI/FB2 files. Manga starts right-to-left. CBR and AZW files require an external reader.

### Sync with Audiobookshelf and BookOrbit

Positions are exchanged in both directions and the newest one wins. Open **Settings → Sync**. Audiobookshelf works through your sign-in; to keep syncing after a server restart, connect it with an API key or your username and password. BookOrbit needs an API key with read and write access. The host can leave it empty to use `/settings/orbit.key`. Titles are matched by folder name, otherwise by exact title and author. A background pass runs about every 90 seconds while the server is up, and opening a title fetches its latest position first. Keys are stored in `/settings/progress.json`.

Comics, manga and PDFs sync by page, audiobooks by second. EPUB page numbers differ between readers, so those sync as a percentage. The Audiobookshelf EPUB reader keeps its own location and may not jump to that percentage.

### Reading

Book pages are rendered for the pixels of your screen, and EPUB, MOBI and FB2 text is laid out for its shape; choose the size under **Text size**. Zoom with two fingers or a double tap on a phone, and with Ctrl + wheel, the trackpad, a double click, the buttons or +/- on a computer.

### Translation

The reader can show a page in another language. The text is replaced on the page itself, at its original size. The server translates with small language models that it downloads the first time a language is used (about 100 MB each, stored in `/settings/translation`). Pages without text, such as comics, are read with Tesseract first. The text of your books never leaves the server. The apps can also translate without a connection, on the device.

### Settings on every device

Reader settings (for books, comics and manga separately), speed and text size per title, the daily goal, the layout of the Overview and your collections belong to the profile and follow it to every device. A sign-in lasts 400 days and is extended with every visit. It ends when you sign out or change the password.

### Overview, reader and activity

**Overview** opens on sign-in. Use **Discovery** for the four catalogs. **History** groups activity by local day and title. **Statistics** includes a 52-week calendar, reading and listening time, streaks and page views. These estimates are stored per account on the server and add up across your devices. Listening time is also sent to a connected Audiobookshelf; BookOrbit has no documented interface for it, so only positions are exchanged there. Revisited pages count again. Reading time pauses after five idle minutes or when the tab is hidden, except during read-aloud.

In the reader, open settings to choose single pages, spreads, or a separate front cover followed by spreads. Instant turns are the default. Page curl, fade, tint, preloading, direction, edge taps and zoom are saved per format. Tap the middle to hide controls. Minimize to return from the bottom bar.

The audio player probes file durations and embedded chapters with FFprobe. It starts playing while preparing the combined timeline. If duration information is missing, it falls back to individual tracks.

### Editing shared metadata

Right-click a library card or use **•••**. Compare individual editions from Audible, Open Library, Apple Books or AniList. **Match** sends the search text to the selected provider. Use individual fields, merge lists, keep your data or choose a cover from your device. Changes apply to your library, including for titles several profiles previously owned together. Audio files and embedded tags are unchanged. Page count is descriptive and does not change reader pagination. Series grouping uses metadata and infers numbered chapters or volumes when possible.

## Player designs and backgrounds

**Settings → Appearance** offers six player designs and three moving backgrounds. The web app and the phone apps keep the choice with your profile's settings; the Apple TV keeps its own.

## Adding a source with one field

Under **Connections**, paste one thing: a Usenet server name or `nntp://` address, a TorBox key, an indexer address with its key in it, or the name of a well-known indexer. AIOBooks tries the matching kinds and saves the first that answers. The detailed form stays under **Advanced**.

## OPDS

Reading apps that understand OPDS can open `https://your-server/opds` with your AIOBooks username and the app password or account password.

## Start page, app passwords and metadata

Opening the server address shows the start page; the web app itself is at `/app`. A sidebar leads to **Overview, Services, Sources, Filters, Sorting, Metadata, Playback & reading, Server** (host only) and **Profiles & apps**, where you copy the server address, username and app password of each profile and open the web app as that profile.

An app password signs in only Jellyfin clients and OPDS readers, never the web app or the AIOBooks apps. It is stored readable in `/settings/portal.json`, so the start page can show it again. The host sees all of them; everyone else only their own. **New** replaces it and signs those clients out. Changing the account password also signs them out, but keeps the app password.

**Filters** and **Sorting** decide which releases are offered and in which order, per kind: formats, size, keywords, language, protocol, age, seeders, duplicates and result limit. The search says how many releases your filters hid, and automatic play follows them too.

**Metadata** is per profile: a main and a second language, descriptions, discovery shelves, content filters, title style, search providers, cover and lookup order, and ratings.

Under **Profiles & apps** you can export, import and reset these preferences. The export holds no keys or passwords.

## Profiles

Choose **Register** on the sign-in screen and enter a username and password. The first account is the **host**. The host reviews pending requests and controls connection sharing under **Settings → Account and server**. As soon as a request is approved the new account can sign in. Use the same settings page to change your own username or password. A rename keeps your library and progress. Changing the password signs out your other devices.

| Per profile | |
| --- | --- |
| Library | Only the titles the profile downloaded or streamed. Different accounts keep independent copies of new downloads. Existing shared files are deleted when the last owner removes them. |
| Activity, progress, statistics, history | Own |
| AniList, Hardcover, Audiobookshelf, BookOrbit | Own |
| Usenet servers, indexers, TorBox, manga and comic sources | Own. With **Uses my connections** the profile can also use the host’s configured Usenet, indexers and sources. TorBox uses the profile’s own token. Credentials stay on the server. |

A profile with a Usenet server of its own downloads with the built-in downloader, because SABnzbd belongs to the host. Torrents run in the host’s qBittorrent, so they also need **Uses my connections**. Only the host installs, updates or signs in to source extensions, which run as code on the server.

Titles that were on the server before, or copied into `/local` by hand, belong to the host. Audiobookshelf itself shows its whole library to whoever can open it there.
