# Notch Companion

A small macOS app that lives in the MacBook notch. Hover the notch and it opens into a
paper-and-riso-ink panel with your music, files, notes and clipboard. A little pixel
mascot hangs under the notch and reacts to what you are doing.

It is a free, open-source side project. Native Swift and SwiftUI, no dependencies,
no accounts, no tracking.

![Notch Companion opened on the Home tab](docs/media/home.png)

![Demo: lyrics, now playing, shelf, notes, clipboard and quick capture](docs/media/demo.gif)

## What it does

- **Now playing.** Reads the current track from Spotify or Apple Music, with play/pause
  and skip from the notch. A ticket-style song card drops down when the track changes,
  with the album art reprinted in two riso inks.
- **Live lyrics.** Synced lyrics from [LRCLIB](https://lrclib.net) show as a paper ribbon
  under the notch and in a Lyrics tab, highlighted word by word when available.
- **Audio visualizer.** Bars driven by the real system audio (Core Audio process tap).
- **Shelf.** Drag files onto the notch to park them, drag them back out later.
- **Notes and quick capture.** A notes tab, plus Control-Option-Space for a one-line
  note from anywhere.
- **Clipboard history.** The last few things you copied, with pinning. Password-manager
  copies and text that looks like an API key or token are never saved.
- **Search.** Control-Option-S searches your notes, copied text and the text inside your
  screenshots (read on-device with Apple's Vision framework).
- **Catchers.** New downloads and new screenshots get "caught" by the mascot and land on
  the shelf.
- **Mirror and photo booth.** A camera mirror with a retro digicam overlay and filters,
  plus a four-shot photo strip saved to `~/Pictures/Notch Booth`.
- **Weather moods.** The mascot dresses for rain, snow, heat or cold (Open-Meteo, location
  rounded to about 10 km).
- **Stays out of the way.** Hides itself when the notch screen is in a fullscreen app or
  video.

## Screenshots

| | |
|---|---|
| ![Song card when the track changes](docs/media/song-card.png) | ![Another song card](docs/media/song-card-2.png) |
| ![Notes tab](docs/media/notes.png) | <!-- docs/media/search.png: search panel, still to capture --> |

## Requirements

- A Mac with a notch (it also runs on other Macs, centered at the top of the main screen)
- macOS 14.2 or later (the audio visualizer needs 14.2; everything else works on 14.0)
- Xcode Command Line Tools with Swift 5.9 or later (`xcode-select --install`).
  Full Xcode is not required.

## Build and run

```bash
git clone https://github.com/smuntasi/notch-companion.git
cd notch-companion
./build.sh
open "build/Notch Companion.app"
```

`build.sh` runs `swift build -c release`, wraps the binary in an `.app` bundle and
ad-hoc signs it.

To install it to `/Applications` and have it start at login:

```bash
./install.sh
```

To stop it starting at login, remove it in System Settings > General > Login Items.

## Permissions

macOS asks the first time each feature is used. Everything is optional; a feature whose
permission is off just stays quiet.

| Permission | Used for |
|---|---|
| Automation (Spotify, Music) | Reading the current track and play/pause/skip |
| Screen & System Audio Recording | The audio visualizer (audio levels only, nothing recorded) |
| Camera | The Mirror tab and photo booth, only while that tab is open |
| Location | Weather mood, rounded to about 10 km |

## Release build

```bash
./release.sh
```

This builds the app and writes `dist/NotchCompanion-<version>.zip` plus its SHA-256,
ready to attach to a GitHub release. The version comes from `Resources/Info.plist`.

The app is ad-hoc signed, not notarized, so the first time someone opens a downloaded
copy macOS will block it. Right-click the app and choose Open, or run:

```bash
xattr -dr com.apple.quarantine "/Applications/Notch Companion.app"
```

## Privacy and security

Notes, clipboard history, the search index and photos stay on your Mac. The only
network calls are to LRCLIB (song title and artist, for lyrics), Open-Meteo (rounded
location, for weather) and the album-art URL your music app reports. See
[SECURITY.md](SECURITY.md) for details and how to report a problem.

## Project layout

```
Sources/NotchCompanion/   Swift sources (AppKit window + SwiftUI views)
Resources/Info.plist      App bundle info and permission prompts
design/sprites.json       Pixel art for the mascot and UI icons
build.sh / install.sh / release.sh
```

### Debug hooks

Some `NOTCH_DEBUG_*` environment variables exist for testing and taking screenshots
without real music, weather or files, for example:

```bash
NOTCH_DEBUG_EXPANDED=1 NOTCH_DEBUG_TAB=lyrics "build/Notch Companion.app/Contents/MacOS/NotchCompanion"
NOTCH_DEBUG_WEATHER=rain   # rain | storm | snow | hot | cold
NOTCH_DEBUG_ACT=swing      # swing | cross | munch | hello | yawn | low
```

Search the sources for `NOTCH_DEBUG` for the full list.

## Notes

- Fullscreen detection uses a private CoreGraphics call (`CGSCopyManagedDisplaySpaces`),
  so this app would not pass Mac App Store review. It is meant to be built from source.
- Lyrics come from LRCLIB's free community database. Please be gentle with their API.

## License

MIT. See [LICENSE](LICENSE). Free to use, change and share.
