# Notch Companion

A small macOS app that lives in the MacBook notch. Hover the notch and it opens into a
paper-and-riso-ink panel with your music, files, notes and clipboard. A little pixel
mascot hangs under the notch and reacts to what you are doing.

It is a free, open-source side project. Native Swift and SwiftUI, no dependencies,
no accounts, no tracking.

![Notch Companion opened on the Home tab](docs/media/home.png)

![Demo: lyrics, now playing, shelf, notes, clipboard and quick capture](docs/media/demo.gif)

## Install

1. Download `NotchCompanion-1.0.1.dmg` from the
   [latest release](https://github.com/smuntasi/notch-companion/releases/latest).
2. Open it and drag **Notch Companion** onto **Applications**.
3. Open Notch Companion from Applications. macOS will say it can't check the app, because it isn't
   signed with a paid Apple developer account. Click **Done**.
4. Go to **System Settings > Privacy & Security**, scroll down to the message about
   Notch Companion and click **Open Anyway**. You only do this once per version.

Then move your cursor up to the notch. The sliders button opens the settings, where you can also have it
open at login. The power button next to it quits the app.

Needs macOS 14.2 or later, on Apple Silicon or Intel. Made for MacBooks with a notch; on other
Macs it sits at the top center of the main screen.

To check the download first, compare this with the `.sha256` file on the release page:

```bash
shasum -a 256 ~/Downloads/NotchCompanion-1.0.1.dmg
```

Rather not trust a download? [Build it yourself](#build-it-yourself), it takes a few minutes.

**To uninstall,** quit it, drag the app to the Trash and delete
`~/Library/Application Support/NotchCompanion`. Then clear its notes and settings with
`defaults delete com.safwan.notchcompanion`.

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
- **Charging light.** Plug in and a light runs along the screen edge, from the side your charger is
  on to the notch. 23 styles, from a plain dot to comic and anime effects.
- **Make it yours.** The sliders button in the open panel opens the customization dashboard:
  fourteen themes (Riso, Ticket, Ticket Noir, Comic, Handheld, Blueprint, Seventies and Notebook
  each bring their own shapes, lettering and cover printing; six more recolor the original), six
  characters (spider, cat, bat, ghost, frog, octopus) in nine colors, and the
  charging light's color, style, speed and sound. "Hide until I hover" leaves a plain notch until
  your cursor goes up to it.
- **Your own charging sounds.** None ship with the app. Drop audio files into
  `~/Library/Application Support/NotchCompanion/sounds` and pick one in the dashboard.
- **Volume ticket.** Optional: a paper ticket under the notch instead of Apple's volume popup.
- **Weather moods.** The mascot dresses for rain, snow, heat or cold (Open-Meteo, location
  rounded to about 10 km).
- **Stays out of the way.** Hides itself when the notch screen is in a fullscreen app or
  video.

## Screenshots

| | |
|---|---|
| ![Song card when the track changes](docs/media/song-card.png) | ![Another song card](docs/media/song-card-2.png) |
| ![Notes tab](docs/media/notes.png) | ![The settings in the Ticket theme](docs/media/settings.png) |

Some of the charging lights:

![Charging light styles: Pow, Krackle, Speed lines, Halftone, Flame, Splash, Slash, Power up, Petals](docs/media/lights.png)

## Build it yourself

You need the Xcode Command Line Tools with Swift 5.9 or later (`xcode-select --install`), not full Xcode.

```bash
git clone https://github.com/smuntasi/notch-companion.git
cd notch-companion
./install.sh
```

`install.sh` builds the app, puts it in `/Applications` and opens it. `./build.sh` only builds, into
`build/`. An app you build yourself opens without the warning.

Each rebuild counts as a new app to macOS, so it asks for permissions again. `build.sh` explains how
to avoid that while developing.

## Permissions

macOS asks the first time each feature is used. Everything is optional; a feature whose
permission is off just stays quiet.

| Permission | Used for |
|---|---|
| Automation (Spotify, Music) | Reading the current track and play/pause/skip |
| Screen & System Audio Recording | The audio visualizer (audio levels only, nothing recorded) |
| Camera | The Mirror tab and photo booth, only while that tab is open |
| Location | Weather mood, rounded to about 10 km |
| Downloads and Desktop folders | Catching new downloads and screenshots |
| Accessibility | The volume ticket. Only asked for if you turn it on in Settings > System |

## Release build

```bash
./release.sh
```

This builds for Apple Silicon and Intel and writes `dist/NotchCompanion-<version>.dmg` plus its SHA-256,
ready to attach to a GitHub release. The version comes from `Resources/Info.plist`.

## Privacy and security

Notes, clipboard history, the search index and photos stay on your Mac. The only
network calls are to LRCLIB (song title and artist, for lyrics), Open-Meteo (rounded
location, for weather) and the album-art URL your music app reports. Clipboard history can be
turned off or erased in Settings > System. See
[SECURITY.md](SECURITY.md) for details and how to report a problem.

## Project layout

```
Sources/NotchCompanion/   Swift sources (AppKit window + SwiftUI views)
Resources/Info.plist      App bundle info and permission prompts
design/sprites.json       Pixel art for the mascot and UI icons
design/avatars.json       The other characters, drawn by design/make_avatars.py
build.sh / install.sh / release.sh
```

### Debug hooks

Some `NOTCH_DEBUG_*` environment variables exist for testing and taking screenshots
without real music, weather or files. Normal builds ignore them; build with `DEBUG_HOOKS=1` first:

```bash
DEBUG_HOOKS=1 ./build.sh
NOTCH_DEBUG_EXPANDED=1 NOTCH_DEBUG_TAB=lyrics "build/Notch Companion.app/Contents/MacOS/NotchCompanion"
NOTCH_DEBUG_WEATHER=rain   # rain | storm | snow | hot | cold
NOTCH_DEBUG_CHARGE=1       # play the charger effect
NOTCH_DEBUG_ACT=swing      # swing | cross | munch | hello | yawn | low
```

Search the sources for `NOTCH_DEBUG` for the full list.

## Notes

- Fullscreen detection uses a private CoreGraphics call (`CGSCopyManagedDisplaySpaces`),
  so this app would not pass Mac App Store review.
- Lyrics come from LRCLIB's free community database. Please be gentle with their API.

## License

MIT. See [LICENSE](LICENSE). Free to use, change and share.
