<h1 align="center">AIOBooks</h1>

<p align="center">Your own library for books, audiobooks, comics and manga.<br>
A server you host, a web app, and native apps for iOS, Android and Apple TV.</p>

<p align="center">
<a href="https://github.com/Febsho/AIOBooks/releases">Download the apps</a> ·
<a href="#install-the-apps">Install</a> ·
<a href="#host-your-own-server">Host your own server</a> ·
<a href="docs/guide.md">Guide</a>
</p>

| Overview | Discovery | Reader | Player |
| --- | --- | --- | --- |
| <img src="apps/screenshots/ios-overview.jpg" alt="Overview on iPhone" width="210"> | <img src="apps/screenshots/ios-discovery.jpg" alt="Discovery on iPhone" width="210"> | <img src="apps/screenshots/ios-reader.jpg" alt="Comic reader on iPhone" width="210"> | <img src="apps/screenshots/ios-player.jpg" alt="Audiobook player on iPhone" width="210"> |

<p align="center"><img src="docs/screenshots/overview.png" alt="The web app on a computer" width="860"></p>
<p align="center"><sub>Screenshots with test data.</sub></p>

## Features

The web app, the iOS app and the Android app share the same features and the same account. The Apple TV app covers browsing, listening and page reading.

**Read**
- Page curl, single or double pages, right-to-left for manga, zoom, panel by panel
- Timeline with chapters and bookmarks that opens into chapters, bookmarks and page thumbnails
- Bookmarks with notes, search inside a book, paper and layout settings for each kind of title
- Translation right on the page, at the original letter size
- Share a page or a single panel as a picture, with empty speech bubbles if you like

**Listen**
- Chapters across files, bookmarks with notes, speed for each title, skip silence
- Sleep timer with fade-out, end of chapter, and rewind after falling asleep
- Switch between audiobook and ebook of the same title and carry on at the same passage

**Keep track**
- Statistics, history, daily and yearly goal, streaks and a year in review
- Everything syncs per profile: positions, bookmarks, statistics, settings and collections
- Sync with Audiobookshelf and BookOrbit, trackers for AniList and Hardcover

**Discover**
- A streaming-style page: large billboard, Continue, For you and a numbered Top 10
- Charts, curated lists, genres, daily picks and a random pick
- Search corrects typos; in the web app also by voice, with `/` as a shortcut
- Author pages with their main books and release dates, wishlist, new books from authors you follow
- Release search, review before downloading, and streaming that starts right away

**Make it yours**
- Player designs: classic, Spotify, spinning vinyl or CD, cassette and minimal
- Moving backgrounds: a starry sky, aurora or bubbles that follow the tilt of your phone

**In the apps**
- Offline titles with a downloads manager, home-screen widgets for reading and listening
- Lock screen controls, several profiles, themes, and an accent colour taken from the cover

The start page of your server sets up sources and metadata preferences and shows each profile's server address, username and app password for Jellyfin clients and OPDS readers. To add a source, paste one address or key and AIOBooks recognises what it is. Other reading apps can use your library through OPDS at `https://your-server/opds`.

## Install the apps

Get the files from [Releases](https://github.com/Febsho/AIOBooks/releases). On first start, enter the address of your own server.

**Android** (11 or newer, arm64): install `AIOBooks-Android.apk`. Later versions install from inside the app.

**iOS** (26 or newer): `AIOBooks-iOS.ipa` is meant for [SideStore](https://sidestore.io) or AltStore. Add this source to get updates:

```
https://raw.githubusercontent.com/Febsho/AIOBooks/main/apps/altstore.json
```

**Apple TV** (tvOS 26 or newer): `AIOBooks-tvOS.ipa` is unsigned. SideStore and AltStore do not install on Apple TV, so sign it with [Sideloadly](https://sideloadly.io), or build the `AIOBooksTV` scheme in Xcode. The server address has to start with `https`.

With a free Apple ID the app has to be re-signed every 7 days. Build instructions are in [apps/](apps/README.md).

## Host your own server

AIOBooks runs on its own: it has its own accounts, library, players, readers and Usenet downloader. Audiobookshelf and SABnzbd are optional.

### Quick start

You need Docker with Docker Compose.

**1. Get the code.**

```bash
git clone https://github.com/Febsho/AIOBooks.git
```

```bash
cd AIOBooks
```

**2. Prepare the folders.** The app runs as user `1001`.

```bash
mkdir -p data/library data/settings data/downloads
```

```bash
sudo chown -R 1001:1001 data
```

**3. Start it.**

```bash
docker compose -f compose.standalone.yaml up -d --build
```

**4. Create your account.** Read the setup code from the log, then open `http://your-server:8000`.

```bash
docker compose -f compose.standalone.yaml logs aiobooks
```

**5. Add your sources.** The server address opens the start page (the web app is at `/app`). Under **Connections**, paste the address or key of your indexer, Usenet server or TorBox into the one field. AIOBooks works out which it is and tests it.

Plain HTTP is meant for your home network only. Use HTTPS if the app is reachable from the internet.

### Settings in the app

Under **Settings → Server**:

- **Downloader:** built in (default) or your own SABnzbd
- **Download folder:** where downloads are unpacked. It must be a folder mounted into the container.
- **Audiobookshelf:** optional. With an address and API key, AIOBooks also updates that library.
- **Profiles:** add or remove profiles, decide who uses your connections, change your password

### Behind Traefik

`compose.yaml` is for a server with [Traefik](https://traefik.io/) and an existing `aio_network`. Copy `.env.example` to `.env` and set `AIOBOOKS_HOSTNAME`.

### Torrents and seeding

`compose.yaml` includes qBittorrent for private trackers added to Prowlarr.

1. Create the shared folder for the user both containers run as: `mkdir -p data/torrents data/qbittorrent && sudo chown -R 1001:1001 data/torrents data/qbittorrent`
2. Start it and read the temporary password: `docker compose logs aiobooks-qbt`. qBittorrent makes a new one at every start until you set your own.
3. Open its web interface (port 8080, not published by default, so use an SSH tunnel or publish it on your home network only), set a password under **Options → WebUI** and put it into `.env` as `QBITTORRENT_PASSWORD`.
4. Put the Prowlarr address into `INDEXER_ORIGINS` if it starts with `http://`, then run `docker compose up -d`.
5. Forward port 52341 (TCP and UDP) to this server, so other peers can reach you.

A torrent keeps seeding after the download. It uploads only while someone else is downloading it. **Settings → Server → Seeding** lists the torrents with their seeding time and can pause or remove them at any time. Removing keeps the downloaded files in `data/torrents`. Check your tracker's rules on minimum seeding time before you remove one.

### Updating from an older version

- Sign-in no longer goes through Audiobookshelf. Create your account with the setup code, and **use the same username as before** so your reading positions stay.
- To keep Audiobookshelf updated after downloads, enter its address and API key under **Settings → Server**.
- The built-in downloader is now the default: enter your Usenet password once under **Connections**. To keep SABnzbd, choose it under **Settings → Server**.

### Optional

- `data/settings/orbit.key`: BookOrbit API key. The BookOrbit address is set in `orbit.py`.
- `data/settings/tiny.bin`: Whisper model, checks the language of audiobooks
- `data/settings/translation/`: translation models, fetched the first time a language is used (about 100 MB each)
- `.env` values such as `NEWZNAB_URL`, `TORBOX_API_KEY` and `INDEXER_ORIGINS` (local indexer addresses), see `.env.example`

Never commit `.env` or the settings folder. They contain your keys.

### Ready-made image

Every push to `main` publishes an ARM64 image. Tags starting with `v` are published under the same name.

```bash
docker pull ghcr.io/febsho/aiobooks-server:latest
```

If the package is private, first run `docker login ghcr.io` with a GitHub token that has `read:packages`.

### More information

The [guide](docs/guide.md) explains each feature in detail:

- [Indexers and daily catalogs](docs/guide.md#indexers-and-daily-catalogs)
- [Choosing a release](docs/guide.md#choosing-a-release)
- [Streaming from Usenet](docs/guide.md#streaming-from-usenet)
- [Manga chapters and sources](docs/guide.md#manga-chapters-and-sources)
- [My Library](docs/guide.md#my-library)
- [Sync](docs/guide.md#sync-with-audiobookshelf-and-bookorbit)

## Development

| Folder | Content |
| --- | --- |
| `*.py`, `index.html`, `static/` | Server and web app |
| `tests/` | Server tests |
| `apps/ios`, `apps/android` | Native apps |
| `docs/` | Guide and screenshots |

```bash
python -m unittest discover -s tests -t .
```

## Credits

Catalog data comes from Open Library, Audible, Apple Books, AniList and Google Books. Translations use models from [Argos Open Tech](https://github.com/argosopentech/argos-translate) (OPUS). Manga sources run in [Sumidoku](https://github.com/Sumidoku/Sumidoku), see [its licence](LICENSE.sumidoku).
