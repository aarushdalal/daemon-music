# Changelog

## 0.3.0 — 2026-12-14

- **Sonora Integration (`SonoraBridge.qml`, `backend/sonora_bridge.py`)**: Added full native Sonora support via `sonora --json` IPC and `org.mpris.MediaPlayer2.sonora` MPRIS binding — live Queue view, Catalog & `--local` Search with one-click Play / Play Next / Queue, Synced & Plain Lyrics viewer, Provider switcher, and quick Favorite/Mute toggles.
- **Removed Apple Music & YouTube Music**: Removed ambiguous browser-based Apple Music and YouTube Music providers in favor of exact native Spotify and Sonora integrations.
- **Upgraded Panel & Bar UI**: Redesigned Hero Now-Playing card with 76x76 artwork, origin badge, live connection pill, one-click Launch buttons, auto-binding for exact Spotify/Sonora MPRIS sessions, and BarWidget quick controls (Left: Panel, Right: Play/Pause, Middle: Next).
- **Spicetify One-Step Pairing (`tools/pair_spotify.py --apply`)**: Added `--apply` support to register and apply `daemon-music-session.js` and `daemon-music.js` without restarting Spotify.

## 0.2.0 — 2026-11-11

Initial separate-repository publication of the documented capability set. Compatibility and known limitations are recorded in README.md.
