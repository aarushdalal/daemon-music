# DAEMON Music

![DAEMON Music showcase](assets/showcase.svg)

[Spotify panel](assets/panel.png) · [Sonora panel](assets/panel-sonora.png) · [Capture provenance](assets/PROVENANCE.md)

A keyboard-first native Omarchy music deck for **Spotify** (via Spicetify local relay) and **Sonora** (via native Sonora CLI/IPC), with auto-bound exact MPRIS playback controls and quick bar actions.

**Release:** `v0.3.0` · Spotify (Spicetify) + Sonora integration. Apple Music and YouTube Music browser guessing have been removed.

## Supported capabilities

| Provider | Playback & MPRIS | Library, Search, Lyrics & Queue |
|---|---|---|
| **Spotify desktop** | Auto-bound `org.mpris.MediaPlayer2.spotify`; play/pause/next/prev/seek/volume/shuffle/repeat + Launch button | Playlists, playlist tracks (up to 200 items), upcoming queue, play URI and add-to-queue via `spicetify/daemon-music.js` |
| **Sonora** | Auto-bound `org.mpris.MediaPlayer2.sonora`; play/pause/next/prev/seek/volume/shuffle/repeat + Launch button | Queue (`previous`/`current`/`upcoming`), catalog & `--local` search (`Play`, `Next`, `Queue`), synced/plain lyrics, provider switching, favorite & mute toggles |

Transport controls follow actual MPRIS capabilities. Exact players (`org.mpris.MediaPlayer2.spotify` and `org.mpris.MediaPlayer2.sonora`) auto-bind automatically when detected, and can also be inspected or unbound in the **Sessions** drawer. Switching providers cleanly pauses the active player before handing over.

## Bar Widget Quick Actions

- **Left-click**: Toggle DAEMON Music panel (`Super+M`)
- **Right-click**: Play / Pause the active Spotify or Sonora session
- **Middle-click**: Skip to Next track
- **Live indicator**: Highlights when playing and shows current track & artist in the tooltip

## Install and open

Requires Python 3, native Quickshell MPRIS support, and Spotify (with Spicetify for library/queue) and/or Sonora (`sonora` on `PATH` or `~/.local/bin/sonora`). No Spotify OAuth access token is exported to the shell.

```sh
omarchy plugin add https://github.com/aarushdalal/daemon-music --enable
omarchy-restart-shell
omarchy-shell shell toggle daemon0.music "{}"
```

Suggested optional Hyprland binding (`~/.config/hypr/bindings.lua`):

```lua
o.bind("SUPER + M", "DAEMON Music", "omarchy-shell shell toggle daemon0.music '{}'")
```

## Connect Spotify / Spicetify

1. Install and configure Spicetify for your Spotify client.
2. From the plugin directory, prepare the public extension and private local pairing bootstrap (or pass `--apply` to register and apply via Spicetify automatically without restarting Spotify):

   ```sh
   python3 tools/pair_spotify.py --apply
   ```

   Or manually:

   ```sh
   python3 tools/pair_spotify.py
   spicetify config extensions daemon-music-session.js daemon-music.js
   spicetify apply --no-restart
   ```

3. Ensure `daemon-music-session.js` inside Spotify's generated `xpui/extensions/` directory remains `0600` (user-only readable), then restart Spotify when ready.
4. Open DAEMON Music and switch to **Spotify** — Playlists and Queue load automatically once Spotify connects to `127.0.0.1:8975`.

The local random pairing key lives in `~/.local/state/daemon-music/pairing.key` (`0600` inside a `0700` directory). **Exclude `pairing.key`, `daemon-music-session.js`, and pairing backups from Git and public backups.**

## Connect Sonora

1. Install **Sonora** (`sonora` CLI in `PATH` or `~/.local/bin/sonora`).
2. Switch to the **Sonora** tab in DAEMON Music (`Ctrl+2`).
3. If Sonora is not running, click **Launch Sonora** directly in the panel.
4. Browse **Queue** (`Ctrl+Q`), **Search** (`Ctrl+S`, supports catalog & `--local`), **Lyrics** (`Ctrl+L`), and **Providers** (`Ctrl+P`).

## Keyboard Shortcuts

- **Global**: `Ctrl+1` Spotify · `Ctrl+2` Sonora · `Ctrl+R` Refresh · `Ctrl+F` Filter / Search · `Esc` Close (or back from playlist tracks)
- **Spotify**: `Ctrl+L` Playlists · `Ctrl+Q` Queue · `Enter` Open / Play · `Q` Add to queue · `Backspace` Back to playlists
- **Sonora**: `Ctrl+Q` Queue · `Ctrl+S` Search · `Ctrl+L` Lyrics · `Ctrl+P` Providers · `Enter` Play · `N` Play Next · `Q` Add to queue

## Tests

```sh
python3 -m unittest discover -s tests -p 'test_*.py'
node tests/test_extension.cjs
node tests/test_provider_model.cjs
```

Settings: `~/.config/omarchy/daemon-music.json`. [Security](SECURITY.md) · [Attribution](THIRD_PARTY.md) · [Changelog](CHANGELOG.md)
