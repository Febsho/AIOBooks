# AIOBooks Server

Your own web app for books, audiobooks, comics and manga. Discover titles, find releases, add them to a shared library, and read or listen right in the browser.

![Discovering new books](docs/screenshots/discover.png)

## What you can do

- **Discover** charts, curated lists and genres.
- **Search** your Usenet indexers and connected sources for a title.
- **Download or stream** a release with the built-in Usenet downloader. Streaming starts without downloading the whole file.
- **Read and listen** in the browser, on a phone or a computer.
- **Sync** your position with Audiobookshelf and BookOrbit.
- **Share** one account with several profiles, like on a streaming service.

| My Library | Reader |
| --- | --- |
| ![The shared library](docs/screenshots/library.png) | ![The built-in reader](docs/screenshots/reader.png) |

AIOBooks runs on its own: it has its own accounts, library, players, readers and Usenet downloader. Audiobookshelf and SABnzbd are optional.

## Quick start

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

## Settings in the app

Under **Settings → Server**:

- **Downloader:** built in (default) or your own SABnzbd
- **Download folder:** where downloads are unpacked. It must be a folder mounted into the container.
- **Audiobookshelf:** optional. With an address and API key, AIOBooks also updates that library.
- **Users:** add or remove accounts and change your password

## Accounts and profiles

Every **account** has its own username and password. Sign out with the button at the top right; on a phone, tap your profile and choose **Sign out**.

One account can hold up to 6 **profiles**. After signing in you choose who is reading; later, click the name at the top to switch, add, rename or delete profiles.

Each profile has its own reading positions, history, statistics, release rules, and connections for sync and tracking. The library, downloads and server settings are shared. Profiles have no password or PIN: anyone signed in to the account can open each of them.

## Behind Traefik

`compose.yaml` is for a server with [Traefik](https://traefik.io/) and an existing `aio_network`. Copy `.env.example` to `.env` and set `AIOBOOKS_HOSTNAME`.

## Updating from an older version

- Sign-in no longer goes through Audiobookshelf. Create your account with the setup code, and **use the same username as before** so your reading positions stay.
- To keep Audiobookshelf updated after downloads, enter its address and API key under **Settings → Server**.
- The built-in downloader is now the default: enter your Usenet password once under **Connections**. To keep SABnzbd, choose it under **Settings → Server**.

## Optional

- `data/settings/orbit.key`: BookOrbit API key. The BookOrbit address is set in `orbit.py`.
- `data/settings/tiny.bin`: Whisper model, checks the language of audiobooks
- `.env` values such as `NEWZNAB_URL`, `TORBOX_API_KEY` and `INDEXER_ORIGINS` (local indexer addresses), see `.env.example`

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
