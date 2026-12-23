# AIOBooks

Your own library for books, audiobooks, comics and manga: a server you host, a web app, and native apps for **iOS** and **Android**. Discover titles, find releases, add them to your library, and read or listen on any device.

**[Download the apps](https://github.com/Febsho/AIOBooks-Server/releases)** · [Install](#install-the-apps) · [Host your own server](#host-your-own-server)

## Apps for iOS and Android

| My Library (iOS) | Discovery | Player | Statistics |
| --- | --- | --- | --- |
| <img src="apps/screenshots/ios-library.jpg" alt="ios library" width="220"> | <img src="apps/screenshots/ios-discovery.jpg" alt="ios discovery" width="220"> | <img src="apps/screenshots/ios-player.jpg" alt="ios player" width="220"> | <img src="apps/screenshots/ios-statistics.jpg" alt="ios statistics" width="220"> |

| Overview (Android) | My Library | Player | Reader |
| --- | --- | --- | --- |
| <img src="apps/screenshots/android-overview.jpg" alt="android overview" width="220"> | <img src="apps/screenshots/android-library.jpg" alt="android library" width="220"> | <img src="apps/screenshots/android-player.jpg" alt="android player" width="220"> | <img src="apps/screenshots/android-reader.jpg" alt="android reader" width="220"> |

<sub>Screenshots with test data.</sub>

### In both apps

- **Offline:** download titles and read or listen without a connection.
- **Player:** chapters across files, playback speed, sleep timer with "I fell asleep" rewind, controls on the lock screen.
- **Reader:** page curl, single or double pages, right-to-left for manga, zoom, chapter list.
- **Manga and comics:** panel-by-panel mode, on-device translation, empty speech bubbles, save or share a panel.
- **Switch between audiobook and ebook** of the same title and continue at the same passage.
- **"Previously on":** a recap of what you read so far, generated on the device.
- **Book club:** notes on passages, exchanged as a file with friends.
- **Discover and download:** charts and curated lists, source search, review before downloading, activity view.
- **Explore** more from an author, a series, or similar titles.
- **Statistics and history**, daily goal and streaks.
- **Trackers:** AniList and Hardcover. **Sync:** Audiobookshelf and BookOrbit.
- **Several accounts** on one device, a "Continue" widget, themes and accent colours.
- **Updates:** the app tells you when a new version is out.

Recaps need Apple Intelligence on iOS or Gemini Nano on Android. Format switching uses on-device speech recognition and, without a clear match, offers an estimated position.

## Web app

![Discovering new books](docs/screenshots/discover.png)

- **Discover** charts, curated lists and genres.
- **Search** your Usenet indexers and connected sources for a title.
- **Download or stream** a release with the built-in Usenet downloader. Streaming starts without downloading the whole file.
- **Read and listen** in the browser, on a phone or a computer.
- **Sync** your position with Audiobookshelf and BookOrbit.

| My Library | Reader |
| --- | --- |
| ![The library](docs/screenshots/library.png) | ![The built-in reader](docs/screenshots/reader.png) |

## What would still be nice

Ideas and open points, not promises:

- Test the apps on more real devices. So far they were mainly tested in the iOS Simulator and Android Emulator.
- Layouts made for iPad and Android tablets.
- Apps for Apple TV, Mac, Windows and Linux.
- Updates on iOS without SideStore (needs TestFlight and a paid Apple developer account).

## Install the apps

Get the files from [Releases](https://github.com/Febsho/AIOBooks-Server/releases). On first start, enter the address of your own server.

**Android** (13 or newer, arm64): install `AIOBooks-Android.apk`. Later versions install from inside the app (Settings → App).

**iOS** (26 or newer): `AIOBooks-iOS.ipa` is unsigned and meant for [SideStore](https://sidestore.io) or AltStore. Add this source to get updates:

```
https://raw.githubusercontent.com/Febsho/AIOBooks-Server/main/apps/altstore.json
```

With a free Apple ID the app has to be re-signed every 7 days. Build instructions are in [apps/](apps/README.md).

## Host your own server

AIOBooks runs on its own: it has its own accounts, library, players, readers and Usenet downloader. Audiobookshelf and SABnzbd are optional.

### Quick start

You need Docker with Docker Compose.

**1. Get the code.**

```bash
git clone https://github.com/Febsho/AIOBooks-Server.git
```

```bash
cd AIOBooks-Server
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

**5. Add your sources.** Under **Connections**, add your indexer and your Usenet server.

Plain HTTP is meant for your home network only. Use HTTPS if the app is reachable from the internet.

### Settings in the app

Under **Settings → Server**:

- **Downloader:** built in (default) or your own SABnzbd
- **Download folder:** where downloads are unpacked. It must be a folder mounted into the container.
- **Audiobookshelf:** optional. With an address and API key, AIOBooks also updates that library.
- **Profiles:** add or remove profiles, decide who uses your connections, change your password

### Behind Traefik

`compose.yaml` is for a server with [Traefik](https://traefik.io/) and an existing `aio_network`. Copy `.env.example` to `.env` and set `AIOBOOKS_HOSTNAME`.

### Updating from an older version

- Sign-in no longer goes through Audiobookshelf. Create your account with the setup code, and **use the same username as before** so your reading positions stay.
- To keep Audiobookshelf updated after downloads, enter its address and API key under **Settings → Server**.
- The built-in downloader is now the default: enter your Usenet password once under **Connections**. To keep SABnzbd, choose it under **Settings → Server**.

### Optional

- `data/settings/orbit.key`: BookOrbit API key. The BookOrbit address is set in `orbit.py`.
- `data/settings/tiny.bin`: Whisper model, checks the language of audiobooks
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
- [Formatting and filtering the release list](docs/guide.md#release-list-formatter-regex-and-expressions)
- [Streaming from Usenet](docs/guide.md#streaming-from-usenet)
- [Manga chapters and sources](docs/guide.md#manga-chapters-and-sources)
- [My Library](docs/guide.md#my-library)
- [Sync](docs/guide.md#sync-with-audiobookshelf-and-bookorbit)
