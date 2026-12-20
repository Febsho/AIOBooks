# AIOBooks Server

Self-hosted Flask application for discovering books, comics and audiobooks, matching releases and importing into a shared library. Includes Open Library, Audible ratings, Newznab/Prowlarr, SABnzbd and TorBox integrations.

## Development

Build with `docker compose build`. Copy `.env.example` to `.env` and supply your own credentials. Never commit `.env` or the settings directory.

The Compose file assumes an existing `aio_network`, Traefik, Prowlarr, Audiobookshelf and BookOrbit. Review service addresses, the Audiobookshelf library ID and allowed origin in `app.py`, and the BookOrbit endpoint in `orbit.py` for your deployment. The settings volume must contain the BookOrbit API key in `orbit.key` and the Whisper model `tiny.bin` for audio language verification.

This repository contains the AIOBooks application and a deployment template. Server credentials and library data are intentionally excluded.

## GitHub Container Registry

GitHub Actions builds and publishes the ARM64 image to `ghcr.io/febsho/aiobooks-server` on pushes to `main`. Version tags beginning with `v` also produce matching image tags. The workflow can be started manually from Actions.

For a private package, authenticate Docker with a GitHub token that has `read:packages` permission, then pull:

```bash
docker login ghcr.io -u YOUR_GITHUB_USERNAME
docker pull ghcr.io/febsho/aiobooks-server:latest
```

The published image targets the ARM64 server.
