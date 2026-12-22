# AIOBooks Server

Your own web app for books, audiobooks, comics and manga. Discover titles, find releases, add them to a shared library, and read or listen right in the browser.

![Discovering new books](docs/screenshots/discover.png)

## What you can do

- **Discover** charts, curated lists and genres.
- **Search** your Usenet indexers and connected sources for a title.
- **Download or stream** a release. Streaming starts without downloading the whole file.
- **Read and listen** in the browser, on a phone or a computer.
- **Sync** your position with Audiobookshelf and BookOrbit.

| My Library | Reader |
| --- | --- |
| ![The shared library](docs/screenshots/library.png) | ![The built-in reader](docs/screenshots/reader.png) |

## What you need

- Docker with Docker Compose
- [Audiobookshelf](https://www.audiobookshelf.org/). You sign in with its administrator account.
- [Traefik](https://traefik.io/) for HTTPS, on a Docker network called `aio_network`
- Optional: BookOrbit, Prowlarr or NZBHydra2, a Usenet server, TorBox

## Setup

**1. Get the code and create your settings file.**

```bash
git clone https://github.com/Febsho/AIOBooks-Server.git
```

```bash
cd AIOBooks-Server
```

```bash
cp .env.example .env
```

**2. Fill in `.env`.**

| Setting | What it is |
| --- | --- |
| `AIOBOOKS_HOSTNAME` | The address you will open, for example `books.example.org` |
| `SAB_KEY` | API key of SABnzbd (needed for downloads) |
| `NEWZNAB_URL`, `NEWZNAB_API_KEY` | Your indexer. Optional, you can also add it in the app |
| `TORBOX_API_KEY` | Optional, for TorBox |
| `INDEXER_ORIGINS` | Addresses of local indexers, for example `http://prowlarr:9696` |

**3. Adjust the code to your server.** Some values are not settings yet:

- `app.py`: the Audiobookshelf address (`absurl`) and library ID (`lib`)
- `orbit.py`: the BookOrbit address

**4. Optional files** in `data/settings`:

- `orbit.key`: your BookOrbit API key
- `tiny.bin`: the Whisper model, used to check the language of audiobooks

The app runs as user `1001`, so the folders under `data` must be writable for that user.

**5. Start it.**

```bash
docker compose up -d --build
```

Then open your address, sign in, and add your indexer and Usenet server under **Connections**.

Never commit `.env` or the settings folder. They contain your keys.

## Ready-made image

Every push to `main` publishes an ARM64 image. Tags starting with `v` are published under the same name.

```bash
docker pull ghcr.io/febsho/aiobooks-server:latest
```

If the package is private, first run `docker login ghcr.io` with a GitHub token that has `read:packages`.

## More information

The [guide](docs/guide.md) explains each feature in detail:

- [Indexers and daily catalogs](docs/guide.md#indexers-and-daily-catalogs)
- [Formatting and filtering the release list](docs/guide.md#release-list-formatter-regex-and-expressions)
- [Streaming from Usenet](docs/guide.md#streaming-from-usenet)
- [Manga chapters and Aidoku](docs/guide.md#manga-chapters-and-aidoku)
- [My Library](docs/guide.md#my-library)
- [Sync](docs/guide.md#sync-with-audiobookshelf-and-bookorbit)
