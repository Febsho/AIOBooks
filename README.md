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

Catalog snapshots live in /settings/daily-*.json. Compose warms the catalog at startup and refreshes it at midnight UTC. Set DAILY_CATALOG_REFRESH=false for on-demand daily refresh instead. Failed refreshes retain previous results. Audio and book details come from iTunes and Open Library. Audible enrichment requires a unique title, author and year match. Imports write metadata.json and rename single media files. Multi-file releases retain their track names and order.
