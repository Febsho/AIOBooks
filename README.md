# AIOBooks Server

Self-hosted Flask application for discovering books, comics and audiobooks, matching releases and importing into a shared library. Includes Open Library, Audible ratings, Newznab/Prowlarr, SABnzbd and TorBox integrations.

## Development

Build with `docker compose build`. Copy `.env.example` to `.env` and supply your own credentials. Never commit `.env` or the settings directory.

The Compose file assumes an existing `aio_network`, Traefik, Audiobookshelf and BookOrbit. Review service addresses, the Audiobookshelf library ID and allowed origin in `app.py`, and the BookOrbit endpoint in `orbit.py` for your deployment. The settings volume must contain the BookOrbit API key in `orbit.key` and the Whisper model `tiny.bin` for audio language verification.

This repository contains the AIOBooks application and a deployment template. Server credentials and library data are intentionally excluded.

## GitHub Container Registry

GitHub Actions builds and publishes the ARM64 image to `ghcr.io/febsho/aiobooks-server` on pushes to `main`. Version tags beginning with `v` also produce matching image tags. The workflow can be started manually from Actions.

For a private package, authenticate Docker with a GitHub token that has `read:packages` permission, then pull:

```bash
docker login ghcr.io -u YOUR_GITHUB_USERNAME
docker pull ghcr.io/febsho/aiobooks-server:latest
```

The published image targets the ARM64 server.

## Indexers and daily catalogs

Under **Verbindungen**, choose Prowlarr or NZBHydra2, enter the service base URL and API key, then select **Prüfen & speichern**. Prowlarr uses the v1 API and enabled Usenet indexers. Hydra uses the Newznab API. The existing NEWZNAB_URL and NEWZNAB_API_KEY pair is optional for installations configured through the UI. SABnzbd still requires SAB_KEY.

For private services set INDEXER_ORIGINS in .env to a comma-separated list of exact trusted origins, for example `http://prowlarr:9696,http://nzbhydra2:5076`. Use reachable Docker hostnames on the shared network. HTTP carries keys in clear text, so use HTTPS outside an isolated network. Recreate the application container after environment changes. Configure each service to generate download links using its reachable address.

Catalog snapshots live in /settings/daily-*.json. Compose warms the catalog at startup and refreshes it at midnight UTC. Set DAILY_CATALOG_REFRESH=false for on-demand daily refresh instead. Failed refreshes retain previous results. Audio and book details come from iTunes and Open Library. Missing author and description fields can also be filled from Open Library author records, Google Books (matching ISBN and title), and the German National Library. External lookups send catalog identifiers to those services. Audible enrichment requires a unique title, author and year match. Imports write metadata.json and rename single media files. Multi-file releases retain their track names and order.

## Manga chapters and Aidoku

Open **Verbindungen → AIDoku → Liste laden**. The default list is the Aidoku Community index. Custom HTTPS index JSON files with a sources array are supported. Select MangaDex and click **Verbinden**, or choose Cubari and enter an HTTPS series JSON URL. Multiple Cubari series may be connected. The series title must match a catalog title or alias. Cubari groups must contain ordered arrays of public HTTPS image URLs. Language selection applies to MangaDex.

The server recognizes multi.mangadex and multi.cubari through native adapters. It does not execute .aix bundles, synchronize app accounts or read the phone's library. MangaDex lookup uses catalog identifiers when available and excludes external-reader chapters. Availability varies by language. Choose individual numbers, decimal chapters or comma-separated ranges (for example 2, 4-6, 8.5) and select **Search chapters**. **All** restores the full series search. The shared Sources list combines indexer results with up to 100 chapters per Aidoku adapter per page. The language filter defaults to English for MangaDex when All is selected. Cubari groups use their original language. MangaDex and Cubari filter before pagination. General indexers use a series query and up to three targeted chapter numbers. Only releases with explicit chapter labels matching the selection are shown. Results depend on indexer limits. Downloads create one CBZ per chapter, limited to 600 images, 24 MiB per image and 1 GiB total. Ensure the container can reach the source and image hosts via HTTPS.

The four catalogs warm concurrently. Daily snapshots use /settings/daily-v6-*.json. Existing v5 shelves remain available during the first refresh. Use Alle ansehen to filter and sort an entire category or a single shelf. The browser reuses category results and their rendered shelves for up to 30 minutes or until the UTC date changes.

Open Library previews are cached in /settings/covers with a periodic 512 MiB cleanup. Only IDs returned in the signed-in catalog can be requested. If the medium preview fails, the server also checks Google Books by ISBN when available. If no server preview is found, the browser can fall back to the original cover host and finally a typographic card. Comic discovery prefers English metadata while retaining international releases.

## Discover

Curated lists and genre cards use the daily catalog for each media type. Community Prompts are local to this server. Each signed-in account can recommend one catalog title per prompt and media type. Choose another title to replace a pick or select the same pick again to remove it. Only totals and your own picks appear in the app. Usernames and title IDs are stored in `/settings/discover.sqlite3`. Keep that volume writable and persistent.

## Comic discovery

The image includes a starter catalog of bibliographic records from [Open Library](https://openlibrary.org/developers/dumps), with work IDs and cover references in `comic-shelves.json`. Cover images are fetched separately. Publisher and genre shelves refresh daily into `/settings/daily-v7-comic.json` and merge with the starter selection. Counts refer to catalog works, not available download releases or individual issues.

## International charts

Books, audiobooks and comics include daily Apple Books chart feeds from the US, UK, Germany and France. Comics use the Graphic Novels feed. The combined selection alternates markets and limits repeated authors or publishers per market. Each market keeps its last successful results in `/settings/apple-charts-*.json`. No Apple account is required. The source link in title details opens the Apple Books listing. Chart presence does not indicate download availability.
