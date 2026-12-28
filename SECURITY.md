# Security and privacy

Notch Companion is a local, single-user Mac app. It has no server, no accounts, no
analytics and no third-party dependencies.

## What stays on your Mac

| Data | Where | Notes |
|---|---|---|
| Notes, quick captures, shelf file paths, settings | `~/Library/Preferences` (app defaults) | Plain text, readable by your user account |
| Search index (notes, copied text, text read from screenshots) | `~/Library/Application Support/NotchCompanion/search.sqlite` | Folder `0700`, file `0600`; keeps the last 2000 copied texts |
| Log | `~/Library/Logs/NotchCompanion.log` | File `0600`, capped at about 200 KB; contains status lines, not copied text or notes |
| Photo booth strips | `~/Pictures/Notch Booth` | Only when you take one |

Settings > System turns clipboard history off or erases it, on screen and on disk.

## Clipboard

Copies are skipped entirely when the copying app marks them as concealed or transient
(the [nspasteboard.org](http://nspasteboard.org) convention used by 1Password,
Bitwarden, Keychain Access and others). Text that looks like a credential is also never
stored: private key blocks, common API key and token formats (OpenAI, Anthropic, Stripe,
GitHub, Slack, AWS, Google, JWTs), and long random-looking single tokens. This is a
safety net, not a guarantee. If you copy secrets often, turn clipboard history off in
Settings > System; the app then doesn't look at the clipboard at all.

## Network

All requests use HTTPS through `URLSession`:

- `lrclib.net`: track title, artist, album and duration, to fetch lyrics
- `api.open-meteo.com`: latitude and longitude rounded to about 10 km, for weather
- Album art: the HTTPS URL Spotify reports for the current track (other schemes such as
  `file://` are refused, and responses over 10 MB are dropped)

Links found in clipboard history are only opened if they are `http` or `https`.

## Other hardening

- SQLite queries use bound parameters, and search input is reduced to letters and digits
  before it reaches the full-text query.
- AppleScript is only run against Spotify and Music with fixed commands; no track data
  or user input is ever placed into a script.
- The app only talks to Spotify or Music if they are already running.
- The camera runs only while the Mirror tab is open.
- Nothing is added to your login items unless you turn on "Open at login".
- Accessibility is only requested if you turn on the volume ticket. The app then asks macOS only for
  media-key events, never for typed keys, and reacts to volume up, volume down and mute.
- The app runs with the hardened runtime, so other programs can't inject code into it and use its
  permissions.
- In release builds, the permissions you grant belong to that exact build. Another app can't claim
  them by copying the bundle ID.
- Testing switches (`NOTCH_*` environment variables) are compiled out of normal builds.
- `release.sh` refuses to package a build with the testing switches on or the builder's home folder path in it.

## Known limits

- Builds are ad-hoc signed and not notarized, so Apple has not scanned them. Check the SHA-256 on the
  release page, or build from source.
- The app is not sandboxed.
- Fullscreen detection uses a private CoreGraphics function.
- Notes are stored unencrypted in the app's defaults, like most notes apps' local data.

## Reporting a problem

Please open a GitHub issue for anything non-sensitive. For a security problem, use
GitHub's private vulnerability reporting on this repository (Security tab > Report a
vulnerability) instead of a public issue.
