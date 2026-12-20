# AIOBooks Server

Self-hosted Flask application for discovering books, comics and audiobooks, matching releases and importing into a shared library. Includes Open Library, Audible ratings, Newznab/Prowlarr, SABnzbd and TorBox integrations.

## Development

Build with `docker compose build`. Copy `.env.example` to `.env` and supply your own credentials. Never commit `.env` or the settings directory.

The Compose file assumes an existing `aio_network`, Traefik, Prowlarr, Audiobookshelf and BookOrbit. Review service addresses, the Audiobookshelf library ID and allowed origin in `app.py`, and the BookOrbit endpoint in `orbit.py` for your deployment. The settings volume must contain the BookOrbit API key in `orbit.key` and the Whisper model `tiny.bin` for audio language verification.

This repository contains the AIOBooks application and a deployment template. Server credentials and library data are intentionally excluded.
