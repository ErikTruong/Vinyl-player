# Vinyl Player 🎶

A record-player skin for Spotify for iOS. Playing a song drops a needle onto a
spinning vinyl whose label is the album art — and you **scrub by dragging the
tonearm**: toward the center to go forward, toward the rim to go back.

Built to run **without a Mac and without a paid Apple Developer account**:
GitHub Actions (free macOS runner, public repo) compiles the app; a free Apple
ID signs it via Sideloadly/SideStore.

## How it works

| Piece | What it does |
|---|---|
| `Sources/VinylPlayer/Services/AuthManager.swift` | Spotify OAuth (PKCE public-client), token refresh, Keychain storage |
| `Sources/VinylPlayer/Services/SpotifyService.swift` | Web API client: player state, play/pause/skip/seek, search, playlists |
| `Sources/VinylPlayer/ViewModels/PlayerViewModel.swift` | 1s polling, smoothed progress, spin accumulator, scrub debounce |
| `Sources/VinylPlayer/Views/VinylStage.swift` | Vinyl record (grooves + album-art label), tonearm, drag-to-seek gesture |
| `project.yml` | [XcodeGen](https://github.com/yonaskolb/XcodeGen) spec — the `.xcodeproj` is generated on CI, never committed |
| `.github/workflows/build.yml` | CI: XcodeGen → `xcodebuild` (unsigned) → `VinylPlayer-unsigned.ipa` artifact |

**Requirements at runtime:** Spotify app installed, a Spotify session active
(open Spotify and hit play once), and the account allowlisted on the
[Spotify dashboard](https://developer.spotify.com/dashboard) app
("Vinyl Player", dev mode, ≤5 users).

## One-time setup

1. **Spotify dashboard** → Vinyl Player → Settings → Edit:
   - Redirect URIs: `vinylplayer://callback` ✅ (already added)
   - iOS Bundle ID: `com.eriktruong.vinylplayer` ← **add this**
   - Users Management: your Spotify email is allowlisted ✅
2. **GitHub**: create a **public** repo (public = free macOS runners) and push:
   ```bash
   git remote add origin git@github.com:ErikTruong/Vinyl-player.git
   git push -u origin main
   ```

## Build (no Mac needed)

Push to `main` (or Actions → *Build unsigned IPA* → Run workflow). When the run
finishes, download the **VinylPlayer-unsigned** artifact (`VinylPlayer-unsigned.ipa`).

## Install on the iPhone (one-time, from the Windows partition)

1. Install [Sideloadly](https://sideloadly.io) (and iTunes if prompted).
2. iPhone: Settings → Privacy & Security → **Developer Mode → ON** (device reboots).
3. Plug in the iPhone, open the `.ipa` in Sideloadly, sign in with your **free
   Apple ID**, Install.

### Staying signed (the 7-day rule)

A free Apple ID signs apps for **7 days**. Two options:

- **SideStore** (recommended): install SideStore once via Sideloadly; it
  auto-refreshes your apps over Wi-Fi from the phone itself — no computer needed
  after that.
- **Manual**: re-run Sideloadly on the `.ipa` before the week is up.

Free-Apple-ID limits: 3 sideloaded apps at a time, 10 new App IDs per 7 days.

## Using the app

1. Open **Spotify** and start playing anything (this creates the playback
   session Vinyl Player rides on).
2. Open **Vinyl Player** → the record spins up, the needle drops.
3. Drag the **tonearm** to seek. Tap play/pause, skip with the arrows.
4. Search tab → tap a track to play it. Playlists tab → open a playlist → Play.

## Troubleshooting

| Symptom | Fix |
|---|---|
| "No active Spotify device" | Open Spotify, play anything, return to Vinyl Player |
| App won't open (blank/closes) | Signing expired → refresh via SideStore or re-sideload |
| 403 / auth errors | Re-check allowlist + bundle ID in the Spotify dashboard |
| CI fails on `xcodebuild` | Check the Actions log; the runner pins `macos-15` |
| Search/playlists empty | Token scopes missing? Sign out (Settings) and sign in again |

## Roadmap

- [ ] Spotify iOS SDK (App Remote) for push-based state instead of polling
- [ ] Vinyl label theming (color variants per genre/album hash)
- [ ] Foldable-aware layout (use the inner screen real estate)
- [ ] Queue view
