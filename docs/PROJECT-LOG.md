# Vinyl Player — Project Log

A running record of decisions, research, and work on this project. Newest entries
at the bottom. Written so a future engineer (human or AI) can pick this up cold.

Conventions for future agents: keep entries dated, keep decisions with their
*why*, never record secrets here (client ID is public by design; refresh tokens,
secrets, and passwords never belong in this file).

---

## 2026-12-09 — Feasibility research (no code yet)

**Goal (owner's words):** an iPhone app, side-loaded, no paid Apple Developer
account and no Mac. Connects to Spotify: shows what's playing, search and
playlists, and a vinyl-record UI — record spins, needle drops on play, needle
drifts toward center as the song progresses, and **dragging the needle between
center and rim is the seek control**. Custom vinyl label generated from the
playing track's cover art. Owner's device: foldable "iPhone Duo" (iOS 26-era),
plus a Linux desktop (this repo's dev box) and a Windows dual-boot.

### Spotify platform constraints (verified against live docs, Dec 2026)
- Spotify dev access is tiered: **Development Mode** (individuals) vs
  **Extended Quota Mode** (orgs only, 250k+ MAU — unreachable for us).
- Feb 2026 dev-mode rules: Premium account required, 1 client ID per developer,
  ≤5 allowlisted users, reduced endpoint set.
- Checked the Feb 2026 endpoint list: **everything this app needs survived** —
  `GET /me/player`, `GET /me/player/currently-playing`, play/pause/skip,
  **`PUT /me/player/seek`**, queue, `GET /search`, playlists.
- The iOS SDK (App Remote) auth is subject to the same user caps; deferred to
  roadmap in favor of plain Web API (simpler CI, no binary SDK in repo).
- Dev terms: personal-use SDAs explicitly licensed (III.1.a); **90-day
  inactivity** can revoke access (IX.8.5) — use the app occasionally; PKCE
  required, **no client secret in a public repo** (Appendix A.3).

### Sideloading constraints (verified, late 2026)
- Free Apple ID: 7-day signing, 3 concurrent sideloaded apps, 10 App IDs/week.
  SideStore auto-refreshes on-device over Wi-Fi; Sideloadly (Windows/Mac) does
  the initial install. Developer Mode must be ON on the iPhone.
- TrollStore-class permanent unlocks don't exist on current iOS.

### Build pipeline (the no-Mac answer)
- GitHub **public repo** → GitHub Actions `macos-15` runner (free & unlimited on
  public repos) → `xcodegen generate` → `xcodebuild` with `CODE_SIGNING_ALLOWED=NO`
  → unsigned `.ipa` artifact → Sideloadly on the Windows partition signs with the
  free Apple ID → SideStore keeps it alive.
- Rejected: macOS VM on Linux (EULA violation, slow), Linux cross-compilers
  (don't exist for UIKit/SwiftUI), cloud Mac rental (pointless vs free CI).
- **Total cash cost: $0.** (Owner is on Spotify Basic Family — see test below.)

## 2026-12-09 — The decisive live test: Basic Family passes dev mode

- Registered Spotify dev app **"Vinyl Player"** (owner: ErikTruong).
  Client ID `0b23644d04d141f291711d566704d067` (public value). Redirect URI
  `vinylplayer://callback` (+ a temporary webhook.site capture URI used for the
  OAuth test; expires on its own).
- Ran a full PKCE authorization-code flow (verifier never left the dev box;
  code captured via webhook.site and exchanged locally).
- Results: token issued ✅ · `GET /me` → 200 (user "Mochi", `product: null`) ✅ ·
  `GET /me/player` → 204 (endpoint live, no active session) ✅.
- **Conclusion: the Basic Family account works in Development Mode. Project
  cost stays $0.**
- Refresh token stored at `/home/mochi1/.vinyl-player-secrets.json` (chmod 600,
  deliberately outside both the repo and the Cloud Files share).

## 2026-12-09 — v0.1 codebase (commit f2a2049)

**Stack decisions:**
- **Native SwiftUI** (iOS 16+), no third-party packages — everything is
  hand-rolled so CI has zero dependency setup.
- **XcodeGen**: `project.yml` is the source of truth; `.xcodeproj` generated on
  CI, never committed.
- **Web API only** (poll 1s) instead of the iOS SDK — App Remote deferred to
  roadmap. Bundle ID: `com.eriktruong.vinylplayer` (must be added in the Spotify
  dashboard before auth works from the app).
- Auth: PKCE public-client via `ASWebAuthenticationSession`; tokens in Keychain;
  auto-refresh 90s before expiry.

**Layout:**
```
project.yml                      XcodeGen spec
.github/workflows/build.yml      CI: xcodegen → xcodebuild (unsigned) → IPA artifact
Sources/VinylPlayer/
  App/            entry point, Config (client ID, scopes, redirect)
  Services/       AuthManager (PKCE+Keychain), SpotifyService (Web API), errors
  Models/         Codable subset of Spotify payloads
  ViewModels/     PlayerViewModel: polling, smoothed progress, spin accumulator,
                  scrub debounce (preview while dragging, seek on release)
  Views/          VinylStage (record+grooves+album-art label, tonearm, drag-seek),
                  Controls, Search, Playlists, Root/tabs/login/settings
```

**Design details worth remembering:**
- Vinyl spins at 33⅓ RPM (200°/s) via a monotonic angle accumulator anchored on
  play/pause transitions — pausing freezes the angle, resuming continues it.
- Tonearm geometry: pivot at record's upper-right; stylus radius interpolates
  0.92R→0.18R with track fraction; parked position outside the rim; needle-drop
  is an eased animation triggered by `hasSession` flipping.
- Scrub: drag maps touch radius → fraction → ms preview; `PUT /me/player/seek`
  fires once on release (rate-limit friendly).
- Progress is interpolated between 1s polls (`progress_ms + elapsed`) so the
  needle and timestamps move smoothly.
- No active Spotify device → friendly message + "Open Spotify" button
  (Web API cannot cold-start playback; a session must exist).

**Known unverified:** no Swift toolchain on the Linux dev box — first CI run is
the real compile test. Expect possible small fixes (Swift version drift on the
runner, XcodeGen INFOPLIST quirks). Fix-forward from Actions logs.

**Secrets hygiene:** `.gitignore` covers `*secrets*.json`; refresh token lives at
`/home/mochi1/.vinyl-player-secrets.json`, outside repo and cloud share.

## 2026-12-09 — Design iteration: interactive mockups

- Established a mockup workflow: interactive HTML mockups in `docs/mockups/`
  (versioned; v1 mirrors commit f2a2049), iterated in chat before porting to
  SwiftUI. Rendered inline in chat via the `::preview` widget directive (the
  desktop preview pane bridge is stale on this app build — use inline widgets).
- **v2 (owner direction, foldable-first):** unfolded layout = turntable stage
  on the left ~¾ of the screen; right ¼ column shows the album cover, track
  name/artist, and time; the tab dock moves from bottom to a **vertical rail
  on the right edge**. Folded (outer screen) keeps the v1 vertical layout.
- **v3 (owner direction):** right rail made **transparent** (no visible
  division); the ¼ panel becomes a **scrolling "Up Next" queue** (current
  track highlighted, tap to jump) instead of a single cover; playback controls
  tucked directly under the record (record bottom-anchored in its stage).
- Port-to-Swift checklist from v2+v3: size-class-aware layout in `VinylScreen`
  (regular width → HStack 3:1 split + side panel); side panel = queue list
  from `GET /me/player/queue` (current item highlighted, tap → play uri);
  tab bar → custom vertical rail (transparent) when horizontal size class is
  regular; controls sit immediately below the record in both layouts.

## 2026-12-10 — iPhone Duo real display specs adopted (owner-provided)

- Owner supplied `iphone-duo-display-and-ui-specs.md` + Apple's
  "Preparing your app for iPhone Duo" overview. Canonical copy:
  `~/storage/Reference/iphone-duo-specs.md` and `docs/iphone-duo-specs.md`.
- Key geometry: outer 466×678 pt @3x portrait (compact); inner **landscape
  951×669 pt W×H** (regular) — the spec table's "669 × 951" is H×W; crease is
  vertical, panes side-by-side (owner correction, v6).
  iOS 27 puts the dock + island + status in an **84 pt vertical trailing rail
  on BOTH displays**; outer top inset 0 / bottom 34; inner top 82 / bottom 34;
  split view puts 84 pt control edges on the OUTER edges of each pane.
  Occlusion zone 84×120 pt upper-right (outer). Hinge = ReservedRegion
  .division (ArrangementView for flex-mode). Pre-iOS-27 SDK apps pillarbox.
- **v5 mockup:** frames rebuilt at true logical points (466×678 / 669×951),
  vertical 84 pt rail in both states, status circle + hole-punch camera,
  inner top band 82 pt. Record stays upper-center (v4).
- SwiftUI port implications: `NavigationSplitView` + `.tabViewStyle(.sidebarAdaptable)`
  instead of custom rails for badge eligibility; our custom transparent rail is
  a mockup liberty — native build should use system TabView so it docks into
  the 84 pt rail automatically; all layout math via GeometryReader, never
  fixed frames; keep scene-scoped @Observable so fold/unfold preserves state.

- **v10–v11 (owner: "needle animation broken"):** replaced fake radial-slide arm
  with rigid-arm kinematics (fixed length 1.30R, pivot (1.15R, −0.55R), arc
  sweep β0→β1 linear in progress → angular speed scales with song length).
  v11 fixed two bugs: law-of-cosines sign flip (stylus off-record) and the arm
  never redrawing during the playback tick (frozen at song start). Added demo
  speed control (1×/30×/120×) — real app polls progress and animates in real
  time; same math ports to SwiftUI as an `animate` on the arm angle driven by
  `progress` from the 1s poll.

## 2026-12-10 — Review pass + fix pass 1–2 (reviewer agent + live tests)

- Reviewer-agent audit + live endpoint tests. Live findings: `/me/devices`
  is 410 Gone (unused by us ✓), `/me/player/queue` works (49 items),
  playlists 403 on the minimal test token (needs full-scope re-auth at first
  app login).
- Fix pass 1 (compile blockers): `&form` → value (AuthManager ×2);
  `Hashable` on Track/Artist/Album/Artwork/Playlist; explicit `schemes:` in
  project.yml; iPhone orientations now include landscape (was portrait-only —
  would have killed the unfolded design).
- Fix pass 2 (runtime): spin angle captured before `isPlaying` mutates (pause
  no longer jumps backward); 401 → `auth.signOut()` in both sample() and
  run(); 429 → `rateLimited(retryAfter:)` error + poll backoff gate;
  `Track.id` now `spotifyId: String?` with uri fallback (null-id queue items
  no longer break decode); refresh coalescing via single in-flight Task;
  `isSignedIn` requires refresh token or live expiry; search spinner can't
  stick; ImageLoader clears inFlight on failure; ASWebAuth start() failure
  resumes the continuation; dead store() line removed.
- CI: `macos-latest` runner + `xcodebuild -version` log step (Xcode 27 SDK
  check for Duo), `set -euo pipefail` + `test -n $APP` in IPA packaging.
- Deferred to coder pass: queue endpoint + panels, v17 rigid-arm port,
  settings store, `spotify-open://` deep link.

## 2026-12-10 — v0.2 feature build (coder agent, verified)

Coder subagent implemented the three deferred phases; orchestrator
verified arm math, queue plumbing, and iOS 16 compatibility line-by-line
before committing (`07650e0`).

- **Queue:** `GET /me/player/queue` → `playerQueue()`; `queueItems` on
  the VM (refresh on track change or >10 s, keeps last list on errors);
  `QueueView` tab (tap-to-play, current highlighted); `UpNextPanel`
  (unfolded side panel, Queue/Playlist segmented, default Queue);
  `MiniQueueStrip` (folded trailing strip, 56 px art + 2-line titles).
- **Rigid arm port:** `ArmGeometry` in VinylStage — pivot
  center+(1.15R,−0.55R), fixed L=1.30R, β=acos((D²+L²−ρ²)/2DL),
  ψ=φ−β, parked β0+0.22; scrub drag inverts the kinematics; label
  Ø0.95R; `ArmPath` has animatableData so the arm sweeps smoothly.
- **Size classes:** regular (unfolded) = 74/26 stage+UpNext HStack;
  compact (folded) = vertical stack + mini-queue overlay.
- **Customization:** `SettingsStore` (@AppStorage ×4) + needle styles
  (5, values from mockup NEEDLES), record styles (black/clear/picture
  disc), spin direction, `TintStore` (CIAreaAverage ×0.16, cached,
  stale-guard); Settings "Customization" section, 3-per-row tiles.
- **Open Spotify** now tries `spotify-open://` with web fallback.
- Deviations: Playlist-mode panel approximates with queue order (API
  limitation, spec-sanctioned); Queue added as a tab for reachability.

**Still unverified by a compiler** — first CI run is the real test.

## 2026-12-10 — First CI builds: GREEN ✅

GitHub connected (device-code auth, `gh` 2.107 installed to ~/.local/bin,
git identity set repo-local). Public repo **ErikTruong/Vinyl-player**
created and pushed; Actions ran on `macos-latest` (Xcode 26.6).

- Run 1: 4 errors — `Int?` switch pattern (SpotifyService), throwing
  `.task` closure (SearchView), `CIImage(uiImage:)` no-match (TintStore),
  plus MainActor isolation warning on WebAuthSession.present.
- Run 2: 2 errors — leftover `.some(let code)` pattern after the switch
  fix; CIImage still. Fixed with `?? -1` + plain `default`, and
  `CIImage(data:)` decode (skips UIImage entirely).
- Run 3: **SUCCESS in 31 s.** Artifact `VinylPlayer-unsigned.ipa`
  (342 KB) downloaded to `builds/` (gitignored? — verify before next push).

**Caveat:** runner carries Xcode 26.6, not 27 — app will pillarbox on the
Duo inner display until the runner image ships Xcode 27 (or we pin a
newer image label). Functionality unaffected.

**Next:** install on the iPhone Duo via SideStore/Sideloadly (free Apple
ID signs the unsigned IPA locally; 7-day re-sign cadence).

## 2026-12-10 — Xcode 27 runner: Duo full-screen build ✅

GitHub's `xcode-27` runner label went GA (Oct 15). Switched build.yml
from `macos-latest` (Xcode 26.6) → `runs-on: xcode-27`; run 48705966074
green, log confirms **Xcode 27.1** → iOS 27 SDK → no pillarbox on the
Duo inner display. Fresh artifact downloaded to `builds/`.

Housekeeping: an `git add -A` had accidentally committed the 84 MB
iLoader AppImage — untracked + gitignored `sideload/` and `builds/`
(the blob remains in early history; repo is young and small, not worth
a history rewrite).

## 2026-12-10 — First sideload onto the Duo ✅

Installed on "Hot Mochi Duo" (iOS 27.3) from the desktop (CachyOS,
RX 9070): iLoader v2.4.3 AppImage + SideStore + Vinyl Player, signed
with a burner Apple ID (app-specific password).

Sideload war stories (all hit today, all real):
- ALL AltServer-Linux variants dead since Oct-2026 Apple auth changes;
  iLoader (isideload) is the working Linux signer.
- iLoader AppImage on Arch+Wayland+Mesa: EGL_BAD_PARAMETER abort →
  fix = LD_PRELOAD=/usr/lib/libwayland-client.so + webkit env vars
  (nab138/iloader#576); also needs system webkit2gtk-4.1.
- New burner IDs: SMS 2FA throttled for hours; made Duo trusted via
  App Store sign-in (not iCloud) → Allow-prompt works instead.
- iLoader wants the REAL password; SideStore wants the APP-SPECIFIC one.
- SideStore 0.7.0-alpha sign-in: fixed via remote anisette
  mac-ani.jkcoxson.com + client-info header override + adi.pb reset
  (keep-headers ON) — SideStore/SideStore#1765/#1745.
- SideStore Wi-Fi refresh BLOCKED: LocalDevVPN profile never installs
  (Connection Config shows Use Local VPN on, all N/A; Refresh All
  loops back to Connection Config). Parked; weekly re-sign = iLoader
  over USB (~2 min). Revisit with a SideStore nightly when Roxas VPN
  provisioning is fixed.

## Next steps (owner)
1. Spotify dashboard → add Bundle ID `com.eriktruong.vinylplayer`.
2. GitHub device-flow auth (`gh`), create **public** repo, push.
3. First CI build → download artifact → Sideloadly (Windows boot) → install.
4. On-device feedback loop: needle feel, spin speed, foldable layout pass.

## 2026-12-11 — v0.3.1: Spotify's Feb-2026 dev-mode migration bites us

Second field report: playlist detail empty + "sign out/in" red herring, queue
still empty, search flaked, pause sometimes 403 "Restriction violated".
Live-tested every endpoint with the user's real token — root cause found:

- **`GET /playlists/{id}/tracks` is DEAD for dev-mode apps** (403 Forbidden,
  even on playlists you own). Spotify's Feb-11-2026 change (existing apps
  migrated Mar-9): replacement is **`GET /playlists/{id}/items`**, entries wrap
  the track under `item` (was `track`), and items are only served for
  playlists the user OWNS or collaborates on — no workaround, full access is
  now commercial-partner-only.
- **`POST /playlists/{id}/tracks` likewise dead** → `POST /items` with body
  `{"items":[{"uri":...}]}`; needs BOTH `playlist-modify-private` AND
  `playlist-modify-public` scopes (community-confirmed; private alone gives
  "Insufficient client scope").
- Batch endpoints gone (`GET /tracks?ids=` etc.), `GET /users/{id}` gone.
- Migration guide: developer.spotify.com/documentation/web-api/tutorials/february-2026-migration-guide

**Fixes shipped:** /items for read+write, modify-public scope added (one more
sign-out/in required), `Restriction violated` 403 → friendly "device asleep /
ad playing" message + auto-refresh (was raw JSON dump), artwork prefetch for
next 3 tracks (ImageLoader was cold every track), search silent retry,
playlist-detail 403 message now tells the truth.

**Compile gotcha:** adding a coding key to a struct with a custom `init(from:)`
breaks the *synthesized* `encode(to:)` (no stored property for the new key) →
declare such helpers `Decodable`, never `Codable`.

## 2026-12-11 — v0.3.2: search was never going to work

Third field report: search still broken. Live bisect found TWO stacked bugs,
both invisible in my earlier smoke tests (which used limit=3, no market):
- dev-mode search caps `limit` at **10**; the app sent 20 → 400 every time.
- `market=from_token` needs `user-read-private`; we never requested it → 403.
Fix: limit=10, scope added, plus 403→retry-without-market fallback. Also per
owner: removed the Tracks/Playlists picker from Search (songs shown directly)
and StartMusicPanel is now just the "Open Spotify" button — Spotify cannot be
woken by API, so the playlist launcher was dead weight on a cold device.

## 2026-12-11 — v0.3.3: pause-dies and invisible queue

Fourth field report. Two Spotify-behavior fixes:
- **Pause > ~5 s killed the app's session**: free mobile Spotify returns 204
  from /me/player seconds after PAUSE even with the app open — the device
  lease lapses. Now: sticky session keeps the last track visible (paused) for
  90 s of 204s, and the play button escalates resume → context-restart
  (playlist context play is allowed on free) → friendly message.
- **Queued songs invisible**: free accounts rarely reflect POST /me/player/queue
  in GET /me/player/queue, and "Play Now" wipes the context. Added
  `locallyQueued` tracking in the VM — long-press adds show immediately at the
  front of Up Next (Spotify plays queued items before the context's next
  track), deduped against the real queue, dropped when the song becomes
  current.

## 2026-12-11 — v0.3.4: the resume ladder

Pause > ~10 s fully DEREGISTERS the device (not just pauses the session) —
resume and context-play both 404, no API can wake it. The play button now
runs a ladder: plain resume → context restart → deep-link
`spotify:track:ID` (Spotify launches AND plays the paused song; polling
re-attaches in ~2 s) → web-player fallback. Under 10 s resumes in place;
over 10 s it bounces through Spotify automatically instead of dead-ending.

## 2026-12-11 — v0.3.5: queue adds while Spotify sleeps

Add-to-Queue POSTs need a live session; with the pause/lease dance the POST
404'd and the add silently vanished (user: "queue shows playlist songs or
nothing"). Now queueAdd is optimistic (song appears in Up Next instantly),
rolls back on hard errors, and PARKS adds that hit noActiveDevice — the poll
loop flushes parked adds the moment playback is back, with a "will be queued
when it wakes" status note.

## 2026-12-11 — v0.3.6: trust the real queue

Queue showed playlist order while skip followed the REAL queue (shuffle!) —
because /me/player/queue often omits the current track and the old gate
treated "queue lacks current track" as "queue useless", discarding it. Now:
real queue wins whenever non-empty; current track always heads the list;
context playlist is pure fallback (fetched only when queue is empty).
Also acknowledged: deep-link out to Spotify can't auto-return — iOS forbids
apps pulling themselves back to foreground; swipe-back is the user's step.

## 2026-12-11 — v0.3.7: THE queue fix (caught live)

User caught the session live: /me/player/queue response was reshaped by the
Feb-2026 migration to `{currently_playing:{...}, queue:[plain tracks]}` —
no `items` key at all. Our decoder read `items`, got nothing, and the UI
silently fell back to playlist order (which is why skip never matched).
Read `queue` first, `items` fallback. Lesson: when a list endpoint "works"
but returns empty during known-good state, DUMP THE RAW RESPONSE.

## 2026-12-11 — v0.4: lava-lamp vinyl, brighter tint, folded queue rework

Mockup v18 accepted (folded portrait: horizontal queue strip above the vinyl;
folded landscape: vertical queue column right of the disc; unfolded frozen).
Ported by coder agent + three fixes from the mandatory reviewer pass:
- alphaThreshold(min:) silently flattens Canvas content to BLACK (default
  color param) — invisible under .screen blend. Goo fusion now uses
  ColorMatrix alpha row A'=22A−11 (iOS 15+, preserves the gradient RGB).
  Note: the SIMD4 colorMatrix(translate:scale:) form is macOS-only lore.
- QueueStrip/QueueColumn collapse when the queue is empty (no floating
  caption / no dead 118pt column).
- Grayscale cover → lava falls back to signature orange instead of cyan.
Tint multiplier 0.16→0.32 (owner: background too dark).

## 2026-12-11 — v0.5: playlist sleeve shelf (mockup v21) + gyro tilt

Playlists tab = horizontal shelf of angled record sleeves (16pt spine with
vertical name + cover receding at 52°), CoreMotion roll ±14° low-passed and
shared across sleeves, tap → fly-to-center → record slides out → Play/Back.
Reviewer pass caught: (1) .topBarTrailing is iOS 26+ (use .navigationBarTrailing);
(2) SwiftUI FLATTENS nested rotation3DEffect — the 90° cover inside a rotated
parent collapses to zero width; fix = one rotation per face with additive
angles (spine -38+tilt, cover 52+tilt); (3) hit area was spine-only — added
SleeveHitShape covering the projected cover. Old detail nav + Play Now live
in the long-press context menu.

## 2026-12-11 — v0.5.1: smooth-animation pass + first 2-consecutive-ship review chain

Jitter fixes: fly-out/detail rewritten from layout animation (animating a
CGRect via .frame/.position — re-laid out artwork every frame) to transform
animation (scaleEffect/offset/rotation3DEffect, static .position); gyro tilt
now τ≈0.4 s smoothed, 0.25° deadband, published value interpolated over 0.12 s;
vinyl spin TimelineView 30→60 fps. Review chain (new standing rule: chain
reviews until TWO consecutive ship verdicts): pass 1 caught the seat scale
keyed off the 16pt spine WIDTH (constant 150×150 seat → pop; fix = height-based
seatScale); pass 2 caught the seat centered on the spine instead of the visible
cover (fix = seatCenter = spine.maxX + 0.31·h, cover hinges at spine right
edge, projects 0.616h); passes 3 & 4 (identical HEAD, independent audits) both
returned SHIP. Deferred minors queued for a polish batch: seat face angle -38
vs shelf 52 (mockup seam), 0.31·h exact only at tilt 0, TimelineView could
pause when not playing (battery), smoothed stale after gyro stop(), play()
spin cut at 0.8 s, About still says 0.3.

## 2026-12-11 — v0.5.2: deferred-minors polish batch (first batch under review-gated push)

Six minors from the v0.5.1 chain: seat flyAngle now the shelf COVER angle
(52+tilt, was spine's -38 — flying face now leans like the shelf it lifts
from); seatCenter tilt-aware (0.5·h·cos(52+tilt), exact at any tilt); spin
TimelineView paused: !isPlaying (idle CPU; every paused-state `now` consumer
proved constant or gesture-driven); gyro stop() resets smoothed (no re-lean
ramp); play() spin 200°/0.45 s completes before dismissal + buttons hide;
About 0.5.2. Review chain #5 ship → nit (stale comment, fixed) → #6 ship
(comment-only delta verified). Workflow note: owner adopted the review-gated
push pipeline (local chain to 2 consecutive ships BEFORE push) this session.

## 2026-12-11 — v0.5.3: queue-tap killed next/previous (context fix)

Owner report: tapping a song in the queue played it but next/back died.
Root cause: every queue/Up-Next tap played a bare uris:[track], which
REPLACES the player context with a single track — /me/player/next|previous
then 200-no-op. Real-queue entries survived (queue-pop keeps a
continuation); playlist-fallback taps destroyed the context. Fix:
playFromQueue plays context+offset when the track belongs to the live
context (gated: not in real queue, not locally queued, contextItemsURI
matches the context — new staleness guard — and track ∈ contextItems);
every other case degrades to the old bare-URI path. First batch under the
full review-gated-push pipeline: reviews #7→#10 (two mid-chain refinements
from reviewer findings: queue-pop-first gate incl. locallyQueued;
contextItemsURI guard), final 2 consecutive ships BEFORE any push.
Follow-ups queued: playlist pagination >100 tracks (coverage),
pendingQueueAdds replay-after-park cleanup.

## 2026-12-11 — v0.5.4: full context-track pagination

Closes the v0.5.3 follow-up: contextItems was a single limit=100 page, so
taps on track #101+ of a long playlist still took the bare-URI path and
could still kill next/previous. New SpotifyService.pagedTracks walks the
paging envelope to the end (playlists 100/page, albums 50/page, has_more
wins over next, loop guard counts RAW items — a decode-filtered page must
not stop the walk — hard cap 100 pages = Spotify's 10k ceiling). About
bumped 0.5.2→0.5.4 (v0.5.3 shipped without a bump). Review chain #11 →
#12→#13: #11 caught the filtered-vs-raw loop-guard flaw (fixed), final two
ships on the identical state. Follow-ups queued: Task.isCancelled check in
pagedTracks (SearchView pop wastes pages), deep-walk poll-loop stall,
429 backoff for context fetches, myPlaylists >50 pagination,
pendingQueueAdds replay-after-park cleanup.

## 2026-12-11 — v0.5.5: eight-issue batch (owner test report)

Owner tested the v0.5.4 build on-device and filed eight issues; all eight
addressed (six in code, one explained, one mitigated):
1+2. Queue cover art all-same / missing art or songs → refreshQueue now
backfills missing album art from contextItems by track id (Track.album
let→var for copy mutation). Root cause hypothesis: queue entries arrive as
trimmed track objects without album images → identical placeholders.
3. Skip/back "pauses the command like an ad" after rapid queue taps → run()
now serializes commands (commandInFlight guard, set before first await,
cleared before the sample delay) and a 429 on a command also gates polling
(pollPauseUntil) with the retry window shown in the status line.
4. Spin "stops then skips" fps → VinylRecord restructured: static
shadow-caster base + static grooves Canvas (concentric circles are
rotation-invariant) moved OUT of the rotating layer; only discFill and
label+dot spin. Time-based angle + heavy per-frame Canvas/shadow was the
drop source.
5. Lava-lamp record style removed (owner request): LavaLampOverlay deleted,
lavaKey gone from settings, SettingsStore.init migrates stored "lava"→
"black". (Also the heaviest per-frame render — goo filters every frame.)
6. Spotify-app lag after handoff: no code change — dev-mode device-handoff
latency; our polling already pauses on background via scenePhase.
7. Needle head lagged the arm after seek → Tonearm now has ONE animated
driver (@State shown ∈ [-1,1], continuous psi incl. the park↔play sweep),
synced via onAppear/onChange; instant (disablesAnimations) while scrubbing.
8. Shelf records too far apart → visible gap 0.62h+26 → 0.62h+10;
SleeveHitShape tightened to 0.62h+5 so neighbors can't steal taps.
Review chain #14 fix-first (park↔play teleport M1, clear-vinyl double
opacity m2, flag race m3) → #15 fix-first (F1: clear-style shadow inside
rotationEffect would orbit the disc — moved outside the rotation) → #16
ship → #17 fix-first (code clean; docs gap only — this entry) → final two
ships on the completed state. About 0.5.4→0.5.5.

## 2026-12-12 — v0.5.6: owner round-2 report (needle still split, skip dead
after queue/search plays, underglow, shelf more upright + closer)

1. Needle/arm STILL separated on device (screenshot: headshell ~60px ahead
of the arm tip, arm endpoint inside the stylus circle → mid-chord). v0.5.5's
single-driver withAnimation proved insufficient: SwiftUI animates a Shape's
animatableData and .position through different systems and they desync.
v0.5.6 replaces implicit animation with MANUAL interpolation: shown is a
pure function of the stage clock (animFrom/animTarget/animStart, 0.35 s
linear), every frame recomputes arm path + headshell position + rotation
from the same value — separation impossible. Sweeps only while playing
(clock frozen when paused → changes snap, gap-free by construction). The
outer .animation(value: hasSession) modifier was removed (it re-injected
implicit animation into the manually driven values).
2. Skip/rewind dead ("just pauses") after playing a song from the queue OR
after add-to-queue from search: the bare-URI queue-pop assumption is false
on the current queue shape. playFromQueue now puts CONTEXT MEMBERSHIP
FIRST (context+offset whenever the track is in the live context, even if
also in the queue). Plus a client-side fallback: if next/previous leaves
the track unchanged (checked after run's sample, re-checked +600 ms), the
app advances manually from upNextItems (forward) or playHistory (back,
new: last-50 ring recorded in sample()).
3. Underglow added: cover-tinted (TintStore, violet fallback) halo + bright
sweep rotating with the record, masked to a ring outside the disc edge;
gradients + mask only, no blur → cheap per frame.
4. Shelf: covers stand more upright — cover angle 52°→35° (spine -55° keeps
the 90° hinge), projection 0.62h→0.82h (ShelfGeometry.coverProj), visible
gap 10→6 pt, hit area coverProj·h+3. Fly-out seat math (flyAngle,
seatCenter) follows ShelfGeometry everywhere.
5. Spinning animation confirmed good by owner (v0.5.5 fps fix holds).
About 0.5.5→0.5.6. Review chain: see #20+.

## 2026-12-12 — v0.5.7: owner round-3 (queue rewind, needle continuation,
shuffle reset + toggle, bigger underglow)

1. Cannot rewind to a queued song once passed: Spotify's previous walks the
CONTEXT and steps over queue detours. skip(forward:false) is now
HISTORY-FIRST — playHistory.last is "what was playing just before", popped
and played via playFromQueue (context stays alive); Spotify's previous only
runs when history is empty.
2. Needle/ended songs never advance ("only song that plays", play replays
it): context-less players sit at the end forever. Two fixes: (a) resume
ladder's context restart now plays AT THE CURRENT TRACK (offset) instead of
track 1, restoring context so continuation works after that song; (b) a
continuation watchdog in sample(): paused within 1.5 s of the track end for
>3 s → skip(forward:true) once per track (flag resets when playing again).
3. Shuffle silently turned off: PUT /me/player/play with context_uri and no
state_info RESETS shuffle — every queue tap was doing that. play(contextURI:)
gained a shuffle: parameter; VM tracks shuffleState from /me/player and
echoes it on every context play (queue taps, playlist starts, resume
ladder). NEW shuffle toggle in ControlsView (green when on, optimistic,
re-synced by sample()).
4. Underglow: owner wanted larger + gradually fusing into the background —
halo now 1.7·diameter with a smooth 4-stop decay (no hard ring peak) and a
wider, softer rotating sweep.
About 0.5.7. Review chain: see #25+.

## 2026-12-12 — v0.5.8: owner round-4 (shuffle display, stuck-on-end with
artless queue rows, shelf tap target)

1. "Shuffle toggle does not shuffle the queue": Up Next fell back to
playlist ORDER whenever Spotify's queue endpoint is empty, so toggling
shuffle changed nothing visible. With shuffle ON and no queue data, Up
Next now shows a STABLE seeded shuffle (splitmix64 SeededRNG, seeded by
context URI + current track — no per-sample jitter) and the forward-skip
fallback consumes that same list, so buttons and UI agree.
2. Same-two-songs / stuck-on-end with artless queue rows (context-less
bare-URI plays): the v0.5.7 watchdog only caught "paused near the end" —
Spotify RESETS progress_ms to ~0 when a context-less track finishes.
Watchdog now also treats "stopped at <1 s within 10 s of playing" as
ended and advances.
3. Shelf: only the spine/name responded to taps — contentShape cannot
extend a Button's hit area beyond its frame, so the 16pt-frame +
SleeveHitShape trick never made the projected cover tappable. The sleeve
frame IS the visual footprint now (ShelfGeometry.hitWidth = spine +
0.82h + 3), spacing shrank to 3pt (same pitch), SleeveHitShape deleted,
seatCenter hinge switched to minX + spineW (fallback 16pt frame yields
the identical seat).
About 0.5.8. Review chain: see #27+.

## Roadmap
- App Remote (push state instead of polling), label theming, queue view,
  foldable-aware layout, maybe SideStore auto-refresh docs polish.

## 2026-12-12 — v0.5.9: three-state shuffle (off → shuffle → SMART), honest shuffled display

Owner: "the shuffle button does not work. it should work identical to the
shuffle button in spotify. There should also be the smart shuffle." Plus:
after queue churn the Up Next showed the playlist in exact order again.

Live API probe with the stored refresh token (first time testing the API
directly instead of inferring): PUT /me/player/shuffle exists for the
dev-mode app (404 NO_ACTIVE_DEVICE, not 403/404-route), and
shuffle_mode=smart is accepted (no 400). So the endpoint was never the
problem — three client-side bugs were:

1. Stale-green toggle: v0.5.7's optimistic toggle never reverted when the
   command failed (device asleep → sample() can't re-sync). Now
   toggleShuffle() reverts to the previous state and shows a message on
   any failure.
2. The queue endpoint lies about order under shuffle: /me/player/queue
   returns the context continuation in playlist order even with shuffle
   on (Spotify decides the next track at next() time). v0.5.8's display
   shuffle only fired when the queue was empty, so after any queue add
   the list snapped back to exact playlist order. Now: shuffle on +
   context tracks loaded → Up Next shows the seeded shuffle regardless
   of the queue endpoint. Local pending adds still lead.
3. Smart Shuffle simply didn't exist. The button is now a three-state
   cycle (tap): grey shuffle → green shuffle → green shuffle + sparkle
   (smart) → off. Smart sends shuffle_mode=smart; /me/player does NOT
   report shuffle_mode back, so smart is app-local state, re-applied
   after every context play via contextPlay() (state_info has no
   shuffle_mode). sample() clears smart when the device reports shuffle
   off.

Files: SpotifyService.setShuffle(on:smart:), PlayerViewModel
(shuffleSmart, contextPlay helper routing all three context-play call
sites, upNextItems shuffle-over-queue rule), ControlsView (sparkle
overlay), About 0.5.9.

Review #30 (fix-first) applied: toggleShuffle got a newest-request-wins
generation guard (fast cycle taps can no longer strand the UI on smart
while the device settled on plain — shuffleSmart is never re-reported by
the API), 429 now sets pollPauseUntil, error switch uses proper pattern
matching (an `error is Enum.case` typo caught pre-CI), contextPlay's
smart re-apply reports failure instead of swallowing it, the shuffle
display branch requires !contextItems.isEmpty, and dead
play(contextUri:) was deleted so every context play routes through
contextPlay().

Review #31 (fix-first) applied: contextPlay's smart re-apply failure now
also clears shuffleSmart (icon must match the "playing plain shuffle"
message — sample() can never correct smart while shuffle stays on), and
the re-apply is gated on shuffle && shuffleSmart as insurance.

## 2026-12-12 — v0.5.9 declared BASELINE

Owner confirmed on device (iPhone Duo, iOS 27.3): "all of the
functionality are working as intended. Lets set this as the new baseline
for the app for now." Tagged v0.5.9 (annotated, commit 8b274c4, CI run
48958798678 green). This is the reference point for all future changes:
spinning vinyl + tonearm, drag-to-seek, shelf fly-out (tap anywhere on
cover), queue add/back-navigation via history, continuation watchdog
(ends + resets auto-advance), three-state shuffle (off / shuffle /
smart), seeded shuffled Up Next display, underglow. Any regression
against this behavior is a bug, not a preference.

## 2026-12-12 — v0.6.1: widget REMOVED (revert of v0.6.0)

Owner tried the Home Screen widget (v0.6.0: static record + AppIntent
transport, iOS 17 bump, App Group token mirroring) and decided the
frozen-record limitation ("the widget cannot have animations?") made it
not worth the extra moving parts: "lets remove that widget
functionality. it will make the whole project cleaner and better."

Reverted d1a467b + a18f574 — back to the v0.5.9 code state (iOS 16
deployment target restored, VinylWidget target + Sources/Shared gone,
AuthManager/PlayerViewModel hooks removed). App icon (seed 44) kept.
Version 0.6.1 marks the post-removal build. The full widget design +
review history lives in git history (d1a467b) if ever wanted again.

## 2026-12-12 — shelf rework REVERTED; v0.6.2: tighter shelf gap + app-wide tint

Owner saw the shelf rework (v0.6.2 thinner/closer -> v0.6.3 steeper ->
v0.7.0 crate fan) on the device and rejected it: "Seeing it in person,
I do not like it... What we had was good." main was reset to 19a1330
(v0.6.1 = v0.5.9 baseline + icon) and force-pushed; the whole rework is
archived on tag archive/shelf-rework-2026-12-12 (ce36355) if ever wanted.

v0.6.2 (new, on top of the restored baseline), owner requests from the
in-person shelf screenshot:
1. Shelf gap halved: LazyHStack spacing 3 -> 0 (the 3pt dead margin
   inside ShelfGeometry.hitWidth stays, so visible cover-to-spine gap
   6pt -> 3pt; hit areas untouched).
2. The player's artwork-tinted background now shows on EVERY page
   (Queue, Search, Playlists, Settings, playlist detail) via a shared
   TintedBackground modifier (tint ?? near-black, 0.5 s animation kept
   scoped to the background view per review #20 m3). Opaque List
   backgrounds hidden with scrollContentBackground(.hidden) (iOS 16).

## 2026-12-13 — v0.6.3: needle-scratch intermission (5 selectable sounds)

Owner feature: when transitioning between songs, a record-scratch sound
plays FROM THIS APP while Spotify is paused, then the next song starts —
a vinyl-player touch that fits the app's whole conceit. Owner follow-up:
FIVE scratch variants, selectable in Settings.

Implementation:
- Sources/VinylPlayer/Resources/scratch_1_wikiwiki.wav (2.2 s),
  scratch_2_needledrop.wav (1.2 s), scratch_3_backspin.wav (1.0 s),
  scratch_4_chirp.wav (0.7 s), scratch_5_solo.wav (3.0 s) — all
  SYNTHESIZED in-house (44.1 kHz mono 16-bit), so there is no
  licensing/copyright exposure. XcodeGen's `sources: - Sources` bundles
  them automatically as resources; no project.yml change needed.
- Services/ScratchPlayer.swift — AVAudioPlayer wrapper. Activates the
  audio session (.playback, deliberately NOT .mixWithOthers — Spotify is
  paused anyway), plays the SELECTED file, then deactivates with
  .notifyOthersOnDeactivation so Spotify's device resumes cleanly.
  async playScratch(resource:) -> Bool resolves when the file's REAL
  duration elapses (AVAudioPlayer.duration — never hardcoded), or FALSE
  immediately on any failure (missing file, session error, decode error,
  interruption, duration+2 s safety timeout) — a scratch failure NEVER
  blocks a transition. Re-entrancy guarded (one scratch at a time).
- SettingsStore.scratchEnabled (UserDefaults, default ON) +
  scratchSound (String key, default "wikiwiki"). Settings ▸
  Customization: "Needle scratch between songs" Toggle + a menu-style
  "Scratch sound" Picker (Wiki-Wiki / Needle Drop / Backspin / Chirp /
  DJ Solo), shown only while the toggle is on, with a footer explaining
  the foreground-only caveat.
- PlayerViewModel.intermission(then:) — pause Spotify → scratch → run the
  existing action → resume play. Wired into next(), previous(), and the
  v0.5.7/0.5.8 end-of-track watchdog (the single skip(forward: true) call
  both end-detection flavors funnel through — zero duplicated advance
  logic; the resume covers the seek-0-and-play step because skip() starts
  the new track itself). A busy flag (intermissionInFlight) drops extra
  taps mid-scratch — scratches never stack.

Rationale for the durations (0.7–3.0 s): Spotify deregisters an idle
device after ~10 s of pause, which would kill remote control; every
variant is safely under that window. On natural end the first ~0.5–1 s of
the new track gets swallowed by the scratch — accepted, it masks the seam.

CAVEAT (also in the Settings footer): the sound plays from THIS app, so
it is only heard while Vinyl Player is in the foreground. Backgrounded →
the intermission wrapper runs the transition silently (foreground check
via UIApplication.shared.applicationState on the main actor).

## 2026-12-13 — v0.6.4: scratch sounds trimmed to the owner's two warm picks

Owner listened: original five variants were "a little too harsh". Re-synthesized
a warm set (sweeps capped ~2.2 kHz, resonance Q 7->4.5, rounded crackle, global
3.6 kHz low-pass, gentler soft-clip). Owner picked exactly two:
- Needle Drop (1.2 s) at FULL volume
- Chirp (0.7 s) at 10% volume (its bright sweep is piercing any louder)
The other three (Wiki-Wiki, Backspin, DJ Solo) are removed from the bundle and
the picker. ScratchSoundOption gains a per-sound volume (applied via
AVAudioPlayer.volume); default selection is now Needle Drop; stale stored keys
from v0.6.3 fall back through ScratchSounds.lookup to all[0]. Durations
unchanged (1.2 s / 0.7 s) so the deregister-window analysis still holds.

## 2026-12-13 — v0.6.5: v23 song-change choreography ported to SwiftUI

Owner-approved mockup-v23 transition() ported to the folded player
(VinylStage is shared with the unfolded layout — same view, so the
choreography runs there too; no static layout changed).

Timeline (PlayerViewModel.intermission, restructured into a phase
state machine; all v0.6.3 guards kept — scratchEnabled gate, foreground
gate, intermissionInFlight busy flag with defer, never-block-on-scratch):
- t=0.00  pause Spotify + optimistic spin freeze (spinBase capture +
  isPlaying=false, same pattern as togglePlay) + snapshot the outgoing
  track into swapOutgoing + swapPhase = .armLift (arm parks, 0.35 s) +
  scratch sound starts FIRE-AND-FORGET.
- t=0.35  swapPhase = .rolling — BOTH records roll simultaneously for
  0.7 s — and the existing skip action fires CONCURRENTLY (Spotify
  advances while paused; zero bookkeeping duplicated).
- t=1.05  swapPhase = .armDrop (arm returns, 0.4 s).
- t=1.45  swapPhase = .idle → play() fires — but only after the skip
  Task completes, so play can never race ahead of the skip fallback
  path (its 600 ms re-check + sample can stretch the pause to ~2.2 s;
  still one fifth of the window).

Why the skip now fires at ARM LIFT instead of after the scratch: the
bundled sounds are 0.7/1.2 s and end inside the animation window, so
awaiting the sound before the skip only added dead time. Pause budget:
~1.45 s + API latency vs the ~10 s device-deregister window — the whole
choreography is ~15% of the budget, and the visuals never touch Spotify.

Wheel-roll coupling (iOS 16, no ConcurrentAnimator/keyframe animators):
ONE @State CGFloat rollProgress animated with withAnimation(.easeInOut
(duration: 0.7)) on the .rolling phase change, consumed by a single
Animatable ViewModifier (RecordRoll: animatableData = progress) that
derives BOTH offset(x) and rotationEffect(deg = x/R·180/π) from the
same interpolated value inside body — the wheel physics can never
desync from the translation (same class of bug as the v0.5.6 arm/
headshell desync). ORDER MATTERS: rotationEffect is applied BEFORE
offset — rotationEffect pivots on the layout-frame center and offset
does not move the frame, so offset-first made the displaced record
orbit the stage center on an arc (owner: "curving in from the bottom
left"); rotate-then-translate spins in place and slides straight.
Travel W = diameter + 40 (mockup): outgoing rolls
0 → ∓W (next = left, previous = right, swapForward), incoming rolls
±W → 0.

Outgoing snapshot: swapOutgoing holds the Track at swap start so the
rolling-off record keeps the OLD artwork while the incoming record
binds to the LIVE vm.track and updates when the poller notices the
skip (uncached art shows the existing ArtworkView placeholder — the
animation never waits on artwork). Natural-end path: the watchdog only
fires while the OLD track is still current (an auto-advance would set
isPlaying and disarm it), so the snapshot is the ended track; if the
poller advanced the track during the pause round-trip before the
snapshot, the outgoing record shows the NEW art (one-behind visual,
harmless).

Other: drag-to-seek disabled while swapPhase != .idle (arm is
choreographed, not scrubbable); TimelineView clock now also runs while
swapping (paused: !isPlaying && swapPhase == .idle) because the arm
lift/drop interpolation is clock-driven and the player is paused
throughout; Tonearm gains a sweepDuration parameter (0.4 s for the
arm drop, default 0.35 s); spin is frozen for both swapping records
(isPlaying false ⇒ spinAngle constant) and resumes when .idle + play.
About ▸ 0.6.5.

## 2026-12-13 — v0.6.7: incoming record rolls in with the NEXT song's cover

Owner on device (v0.6.6): "The coverart is the same cover art when it
should be the new cover art of the next song." Root cause: the incoming
record bound to the LIVE vm.track — but the skip API + 1 s poller
round-trip lands AFTER the 0.7 s roll ends, so the new record rolled in
wearing the old song's cover.

Fix: predict the incoming track at swap start. New @Published
swapIncoming: Track? snapshotted alongside swapOutgoing, using exactly
the sources skip() consumes: forward → the successor of the current
track in upNextItems (the same Up Next list the skip fallback plays, so
prediction and reality agree); backward → playHistory.last (history-
first, matching v0.5.7 previous semantics). Its artworkURL is
prefetched through ImageLoader at swap start so the cover is cached
when the record lands.

VinylStage incoming-record art precedence (incomingArtwork): once the
poller has advanced the live track past the swapOutgoing snapshot, the
live truth WINS (covers a wrong prediction — e.g. shuffle picking a
different successor than our seeded guess — updating mid-roll); until
then the prediction's art shows; with no prediction at all (empty queue
context, previous with empty history) it falls back to live art (the
pre-v0.6.7 behavior). swapIncoming clears with swapOutgoing at .idle
and in the intermission defer.

About ▸ 0.6.7.

## 2026-12-13 — v0.6.8: the roll waits for the TRUTH before it starts

Owner on device (v0.6.7): the incoming record now shows a DIFFERENT
cover, but not the one that actually plays — the correct art only
appears once the song starts. The Up Next prediction is a guess: under
shuffle Spotify decides the successor at next() time, and the 1 s
poller usually lands the real track only AFTER the 0.7 s roll ends.

Fix: the roll no longer starts on a fixed timer. Timeline now:
arm lift (0.35 s) → skip fires → TRUTH-WAIT: sample() polled every
150 ms (cap 1.2 s) until the player reports a different track → swapIncoming
= the REAL track (truth beats guess) + its art prefetched → roll (0.7 s)
→ arm drop (0.4 s) → play. The incoming record therefore carries the
actual next song's cover from its first visible frame. On timeout
(stubborn skip/fallback still in flight) the v0.6.7 prediction covers
the visuals exactly as before — the animation never stalls longer than
1.2 s. Worst-case pause ≈ 2.65 s + latency, a quarter of the ~10 s
deregister window. Extra sample() calls are the same read-only poll the
1 s poller does; the intermissionInFlight guard keeps the watchdog quiet
throughout.

About ▸ 0.6.8.

## 2026-12-13 — v0.6.9: the incoming record appears only WITH the real cover

Owner on device (v0.6.8): the sequence was — incoming record peeks in
wearing the v0.6.7 PREDICTED cover → the truth lands mid truth-wait and
the cover swaps → then it rolls. Owner wants the correct cover on the
FIRST visible frame, no mid-flash swap.

Fix: the incoming VinylRecord gets .opacity(swapPhase == .armLift ? 0 : 1).
It must stay in the view tree during armLift + truth-wait (that is what
lets withAnimation drive its roll when .rolling starts), but it is now
INVISIBLE until the phase flips to .rolling — which the v0.6.8 truth-wait
only reaches after the real track has landed (or the 1.2 s timeout).
Result: the record first becomes visible at the stage edge already
wearing the actual next song's cover, then rolls straight in. On the
rare timeout path the prediction shows as before (self-correcting via
the live-truth-wins branch).

About ▸ 0.6.9.

## 2026-12-13 — v0.6.10: whole-project efficiency pass (owner: "make it more efficient without breaking anything")

Three parallel read-only audits (core layer / hot render path / screens &
stores) converged on the same root causes. This batch = every finding rated
NONE/LOW risk with zero behavior change; bigger structural items deferred.

**Per-frame (60 fps TimelineView):**
- `spinAngle()` read UserDefaults 1–4× per frame → `cachedSpinSign`,
  refreshed once per poll tick (settings change lands ≤1 s).
- VinylRecord's "static" layers were INLINE in body, so every tick rebuilt
  them — the grooves Canvas (≈40 strokes) re-ran per frame despite the
  v0.5.5 comment (an inline Canvas is a fresh view value each evaluation).
  Extracted DiscBaseLayer / DiscFillLayer / DiscGrooves / RecordLabel /
  DiscSheen; SwiftUI now skips their bodies while spinning. Identical view
  tree by construction.
- Underglow halo (static 5-stop RadialGradient) → UnderglowHalo subview;
  rotating sweep + mask + blendMode untouched.
- Shelf gyro tilt re-rendered each spine (gradient+text+shadow) → SpineFace
  subview with tilt-free inputs.

**Per-second (poll):**
- `sample()` assigned ~6 @Published fields unconditionally; @Published
  fires objectWillChange even for equal values → every subscribing view
  re-rendered 1/s (6.7/s during truth-wait) while nothing changed. Every
  write now guarded by an inequality check; the idle no-session reset only
  runs when something is still set.
- `upNextItems` (O(n) filter + Set + seeded shuffle over up to 1000 tracks)
  recomputed on EVERY access, 2× per view body. Memoized behind an
  UpNextKey capturing every input (seeded shuffle is deterministic, so a
  hit returns the identical array). Review #65 F1: the key also counts
  queue items WITH artwork (queueArt) — the v0.5.5 backfill replaces queue
  entries with same-id art-enriched copies, and ids alone would have kept
  a stale artless list cached (free-account placeholder wall). Added
  `upNextIsEmpty` for RootView's folded-landscape gate.
- Queue artwork backfill O(queue×context) → id→album dictionary.
- Poller loop exits when the VM deallocates (was: 1 Hz no-op forever).

**Per-fetch / misc:**
- Lossy decode triple-parse: envelope `items` arrays were re-serialized to
  Data just to re-parse → `lossyArray(_:fromArray:)` decodes the already-
  parsed elements; dropped the redundant isValidJSONObject pre-check
  (data(withJSONObject:) throws anyway — same skip semantics).
- Shared JSONDecoder in SpotifyService; shared CIContext in TintStore and
  SleevePaletteStore (CIContext creation is a heavyweight GPU context).
- ImageLoader NSCache was unbounded → 64 MB totalCostLimit + per-image
  cost (evicted covers re-download via the existing placeholder path).

**Deliberately NOT done** (deferred / declined by audit): poller suppression
during the truth-wait (touches the freshly-approved choreography window),
URLCache on player endpoints (would break track-change detection),
subscription scoping via a shared VM singleton (candidate v0.6.11),
429-backoff on queue/context refresh (behavior change — owner OK first),
artwork downsampling (Spotify caps at 640px; cache bound captures the
memory win).

About ▸ 0.6.10.

## 2026-12-13 — v0.6.11: subscription scoping + rate-limit backoff + review nits

Owner approved the three deferred v0.6.11 items (iOS 16 deployment
target stays — the iOS 27 bump was explicitly held).

1. SUBSCRIPTION SCOPING. On iOS 16 an @EnvironmentObject/@ObservedObject
   view re-renders on EVERY objectWillChange regardless of what its body
   reads. While playing, progressMs changes every second — so the Search
   results List, the 50-sleeve shelf, the playlist detail rows, every
   per-row context-menu modifier, and RootView's whole tab subtree all
   re-rendered 1/s for state they never display. PlayerViewModel is now a
   single shared instance (VinylPlayerApp injects .shared); the five
   action-only views (RootView, SearchView, PlaylistDetailView,
   PlaylistsView, TrackActionsMenu) reference PlayerViewModel.shared
   through a plain computed property — same object, no subscription.
   Views that DISPLAY live state (VinylScreen, ControlsView, QueueView,
   UpNextPanel, SettingsView picture preview) keep their subscriptions.
2. 429 BACKOFF. refreshQueue() and refreshContextTracksIfNeeded()
   swallowed rateLimited errors, so a 429 from those endpoints left the
   poller hammering them on its normal cadence. Both now set
   pollPauseUntil from Retry-After, matching the existing sample()/run()
   policy. Only changes behavior while already rate-limited.
3. #68 NITS. (a) Poller loop: `guard let self else break` bound self
   STRONG for the whole body incl. the 1 s sleep, pinning the VM and
   making the exit path unreachable — now a bare `guard self != nil`
   check with `await self?.sample()`. (b) Dead-session reset guard now
   also checks contextItemsURI/lastContextFetch — a FAILED context fetch
   left them set with everything else clear, and the 30 s retry gate
   could starve Up Next for up to 30 s after session death + same-context
   restart.

About ▸ 0.6.11.

## 2026-12-13 — v0.6.11.1-diag / v0.6.11.2-diag: search-crash hunt + queue-tap choreography

SEARCH CRASH (owner): search crashed instantly when results should
appear. Worked v0.6.9, broken v0.6.10+v0.6.11. Full static audit of the
v0.6.10 diff found no trap; no .ips obtainable from device. DIAGNOSTIC
BUILD v0.6.11.1-diag: (1) reverted ArtworkView / LossyDecoding /
SpotifyService to exact v0.6.9 (the results-appear path); (2) added
CrashReporter (NSSetUncaughtExceptionHandler + signal handlers +
stderr->crash.txt, next-launch alert). OWNER CONFIRMED: search works on
the diag build => the crash lives in ONE of those three files (v0.6.10
versions). Culprit not yet isolated; efficiency changes stay reverted
until it is found. CrashReporter is TEMPORARY — remove after diagnosis.
CI note: NSSetUncaughtExceptionHandler imports as a C function pointer —
the handler must be a top-level non-capturing func (a407c3c).

QUEUE-TAP CHOREOGRAPHY (v0.6.11.2-diag, owner request): tapping a song
in any Up Next / queue panel now plays the same needle-scratch
intermission as skip/previous. intermission() gained an explicit
`incoming: Track? = nil` (queue taps know the exact target — no
prediction needed); playFromQueue split into an awaitable inner so the
intermission action gates the resume; new playFromQueueAnimated(_:)
computes visual direction from Up Next list position and routes all
four QueueView tap sites through it. Tapping the CURRENT row restarts
silently (no scratch). scratchEnabled off / backgrounded still skip
straight to the command, and intermissionInFlight still drops taps
arriving mid-scratch.

About ▸ 0.6.11.2-diag.

## 2026-12-13 — v0.6.12-diag: efficiency trio RESTORED over the live catcher

Queue-tap choreography confirmed working on device (owner). Search crash
still un-isolated (one of ArtworkView / LossyDecoding / SpotifyService,
v0.6.10 versions). This build restores all three to their exact v0.6.10
state (efficiency work back in) while CrashReporter stays installed:
- search WORKS  => crash was flaky/data-dependent or already fixed;
  keep the catcher one more release, then remove it.
- search CRASHES => the next-launch alert names the exact reason
  (NSException name/reason + symbols, or Swift fatal-error text via
  the stderr redirect) => fix the culprit properly next build.
No other code changes. About ▸ 0.6.12-diag.

## 2026-12-13 — v0.6.13-diag: SEARCH CRASH ROOT CAUSE FOUND AND FIXED

The CrashReporter caught it red-handed (owner alert): 
NSInvalidArgumentException — "*** +[NSJSONSerialization
dataWithJSONObject:options:error:]: Invalid top-level type in JSON
write", stack inside SpotifyService.search. ROOT CAUSE: v0.6.10
removed the isValidJSONObject pre-check claiming data(withJSONObject:)
"throws anyway" — WRONG for bare top-level fragments (null/string
entries Spotify emits in items arrays for unavailable content): those
RAISE an ObjC exception, which try? cannot catch. My static audit
repeatedly "proved" the decode path safe on the same wrong premise —
the payload quirk (fragment in items[]) was the unknown. FIX: both
element-serialization sites (LossyDecoding.lossyArray(fromArray:),
SpotifyService.playerQueue) now pass .fragmentsAllowed — fragments
encode, fail the model decode, and are skipped like any lossy element,
keeping the v0.6.10 no-double-walk efficiency. The other two
data(withJSONObject:) sites (AuthManager blob, request bodies)
serialize Swift-built dictionaries — top-level dict, safe.
Catcher stays armed one more release; removal = next build.
About ▸ 0.6.13-diag.

## 2026-12-13 — v0.6.13: CLEAN SHIP — catcher removed, search crash closed

Owner confirmed 0.6.13-diag: search works, no crash — the
.fragmentsAllowed root-cause fix is verified on device. Temporary
CrashReporter removed (file deleted; App init call and RootView alert
stripped — surgical, nothing else touched). Version string drops the
-diag suffix: About ▸ 0.6.13. The diag series (0.6.11.1 → 0.6.13-diag)
is closed; main is production again.

## 2026-12-14 — v0.6.14: device-asleep nags silenced (owner request)

Owner screenshot: orange "Spotify paused command control (device
asleep or an ad is playing) — open Spotify once, then try again" +
"Open Spotify" button under the transport row. All "go open Spotify"
status nags removed: run() catches for noActiveDevice and
restrictionViolated, the shuffle-revert nag, and the queueAdd
"will be queued when it wakes" note. Every RECOVERY behavior kept:
restrictionViolated still re-samples after 1.5 s, queue adds still
park and flush on wake, shuffle still reverts (the reverted toggle
is the feedback). The Open Spotify button is gone with them
(unused UIKit import dropped). Kept: session-expired, premium,
rate-limit, "Waking Spotify…", and generic error messages — those
are actionable. About ▸ 0.6.14.

## 2026-12-14 — v0.6.15: screen stays awake while foregrounded

Owner: phone screen slept mid-playback. RootView now drives
UIApplication.isIdleTimerDisabled off scenePhase: ON at .active
(onAppear covers launch — onChange only fires on CHANGES), OFF the
moment we background so normal sleep rules resume everywhere else.
Standard Apple-sanctioned API (iOS 2+), no background modes needed —
playback runs in Spotify's own app/device (its background audio keeps
it alive when the screen sleeps); this only stops the screen dimming
while you watch the turntable. About ▸ 0.6.15.

## 2026-12-14 — v0.6.16: TRUE queue order + natural-end animation

Owner two-fer: (1) Up Next showed 1,2,3 but song N played — Spotify's
server-side shuffle order is unknowable via the API, so the displayed
list (a per-track re-seeded guess) could never match reality. (2) The
scratch animation played on skip/previous but NOT on natural end —
Spotify auto-advanced and sample() just swapped the cover silently.

FIX 1 — the APP now owns the shuffle order:
- playOrder: stable seeded shuffle per (context, session salt, count).
  Same order all session; fresh order next session. Drives the display.
- Queue priming: after every track change (and on shuffle-toggle ON),
  the app POSTs the next 2 playOrder successors to /me/player/queue
  (Premium FIFO "play next" queue; plays before context continuation;
  /next consumes its head). So BOTH skip and natural end land on the
  displayed successor. No queue-remove API exists → window stays at 2;
  priming failures (asleep/429) self-retry on next change. (Docs say
  the queue endpoint is Premium-only; the app's v0.3.2 notes observed
  it working on free — either way priming degrades silently.)
- Display head = real queue (primed + user adds interleaved in true
  FIFO per the queue endpoint) + fresh local adds + playOrder tail.
- primedAhead bookkeeping: head retired when it plays; queue taps
  retire their primed copy; session-death reset clears everything.
- Non-shuffle mode untouched (playlist order was already truthful).

FIX 2 — natural end animates: sample() captures (old,new) when the
player advances on its own (wasPlaying, not our intermission, not a
command in flight) and routes it through the SAME intermission with
an explicit outgoing track and a no-op action — lift → roll old→new
→ drop → resume, identical choreography to skip. External skips
(Spotify app/headphones) animate too. intermission gained the
outgoing: parameter (live track already advanced by the time sample
notices).

Verified against Spotify docs: queue endpoint = Premium-only FIFO,
no removal API, "order of execution not guaranteed" vs other player
endpoints → priming is sequenced after state reads, never raced.
About ▸ 0.6.16.

## 2026-12-15 — v0.6.17: natural-end flash fix + queue-pool correctness

Owner device test of v0.6.16: order + natural-end animation work, but
two defects.

**1) Natural-end flash: new cover appeared on the record, snapped back
to the old one, then the roll played.** Cause: sample() published
`track = item` immediately, but the intermission Task (which arms the
swap overlay with the OLD cover) only started after several awaits —
SwiftUI rendered one frame of the new cover on the bare stage first.
Fix: sample() now arms the overlay (swapOutgoing/Incoming/Phase =
.armLift + artwork warm) synchronously in the SAME publish turn as the
track change, before any await; the intermission Task just drives the
choreography from there. Mirrored guard-1 conditions (scratch enabled +
app active) on the pre-arm (review #93 F1) so scratch-disabled users
keep their instant clean swap, and intermission's early-return guard
releases a pre-armed overlay — but only when no other intermission
owns the swap state. The truth-wait loop exits immediately for natural
ends (track already ≠ outgoing), so no added latency.

**2) Queue collapsed to a single row (the current song).** Up Next's
tail comes from `contextItems`. Review #93 F2 corrected my first
diagnosis: the pool fetch already runs EVERY sample tick (30 s
per-context retry gate), not only on track change. The real hole: a
SUCCESSFUL-BUT-EMPTY playlist fetch set `contextItemsURI`, the
"loaded-for-context" flag, so ensurePlayOrder treated the pool as
ready while it was empty → shuffle branch stayed off → Up Next fell
back to the raw queue endpoint (often empty on free) → one row. Fix:
an empty fetch no longer claims the flag, so the per-tick retry keeps
trying every 30 s until the pool is real. Residual (by design): radio/
mix/artist contexts have no fetchable pool — Up Next shows the real
queue there, which may be short. If the owner still sees a 1-row list
on a *playlist* context after this, the fetch itself is failing and
the next step is surfacing that error instead of silence.

About ▸ 0.6.17.

## 2026-12-15 — v0.6.18: queue no longer collapses when the endpoint echoes

Owner on 0.6.17: animation fixed ✓. Queue: long at launch, gone ~4 s
after the first song starts; record/player keep working; the panel's
Playlist tab (reads contextItems directly) stays full.

Root cause chain: launch → contextItems loads → Up Next long. First
refreshQueue lands (~1-4 s): Spotify's queue endpoint echoes the
CURRENT track as the queue's only entry right after playback starts
→ queueItems = [current]. upNextSource's v0.3.6 rule preferred ANY
non-empty queue over the playlist pool → the one-item echo masked the
full list → shuffle-off Up Next = rotateToCurrent([current]) minus
current = nothing. (Shuffle ON was immune: its branch reads playOrder,
not upNextSource — which is why earlier shuffle tests looked fine.)

Fix: upNextSource only treats the queue as real when it contains
something BEYOND the current track; the echo falls through to the
playlist pool. upNextIsEmpty equivalence holds (track==nil makes the
filter pass every item, so the queue still wins exactly as before).

About ▸ 0.6.18.

## 2026-12-15 — v0.6.19: queue trust = "has a FUTURE track", not "has a track"

Owner on 0.6.18 (screenshots, folded + unfolded): queue now survives
the first song, but collapses to the current row again after the
first track change.

Same masking hole, second shape: after a track change the queue
endpoint array can hold PAST tracks plus the current one with
nothing after it — [prev, current]. v0.6.18 demoted only the
[current]-only echo; a stale prev still satisfied "anything beyond
current", the queue won, rotateToCurrent cut it to [current], and
the filter emptied the tail. Zero future information either way.

Rule made precise: the queue is real ONLY when it contains a track
AFTER the current one (firstIndex(current)+1 < count). Current
absent + non-empty queue = the v0.3.6 successors-only shape → still
wins. Everything else falls through to the playlist pool.
upNextIsEmpty equivalence holds: track==nil → firstIndex(nil-id) is
nil → non-empty queue wins exactly as before.

About ▸ 0.6.19.

## 2026-12-15 — v0.6.20: a 204 is a desync, not a death — stop wiping the queue

Owner on 0.6.19: "issue has not been resolved." v0.6.18/19 fixed the
queue-masking SYMPTOMS but not the real trigger. A live API probe
(polling /me/player + /me/player/queue every 4 s) caught the collapse:
the queue endpoint held 20 valid successors right up until /me/player
flipped 200 → 204 (no active device). Owner confirmed music kept
playing and the collapse came mid-song with no skip.

Root cause: the v0.3.2 session-death path. A single 204 started a 90 s
grace, then a full reset cleared track, queueItems, contextItems,
contextItemsURI and playOrder. With everything nil, upNextSource is
empty → upNextIsEmpty true → the queue UI vanished. Spotify
intermittently returns 204 (device briefly deregisters during shuffle
transitions / network blips) while audio keeps playing — the Connect
device record desyncs, the session is NOT dead.

Fix: a persistent 204 is now treated as PAUSED, not dead. The reset
block is gone from sample(); hasSession stays true so refreshQueue and
refreshContextTracksIfNeeded keep the context pool loaded, and the
queue falls through to the playlist pool exactly as it did before the
blip. Only the device-queue bookkeeping (locallyQueued, primedAhead) is
dropped once the desync is confirmed (>10 s without a live read), since
a device re-registration wipes Spotify's queue anyway. queueItems is
left to refreshQueue so a sub-10 s blip that keeps the queue intact
doesn't flicker. pendingQueueAdds survive to retry on the next live
sample (v0.3.5).

The full state wipe moves to sign-out (PlayerViewModel.init observes
AuthManager.$isSignedIn): with the 90 s reset gone, sign-out is the only
event that must clear the display, otherwise the previous user's
track/queue would linger after signing out and back in (the VM is a
singleton).

About ▸ 0.6.20.

Review #100 (SHIP) hardening folded in: sign-out wipe guard now also
fires for session-less queue adds (F1); wipe also clears playHistory,
progress and the status line so nothing leaks across accounts (F2/F6);
sample() drops a playerState response that lands after sign-out (F3);
queue adds still pending POST survive the desync bookkeeping drop (F4);
ended-watchdog-during-desync documented as accepted (F5).

## 2026-12-15 — v0.6.21: Diagnostics panel — the API is healthy, the app must show its own truth

Owner on 0.6.20: queue still invisible. Probe v2 (player + queue + the
app's EXACT /items pool call every 3 s) recorded 11 minutes of fully
healthy API state across several song changes — player 200 throughout
(no 204 at all), queue steady 20 successors, pool 200/100 every poll —
while the owner saw no queue. The collapse is inside the app's own
state; static analysis of sample()/upNextItems cannot see which input
is wrong on the device, and CI is the only compiler.

Add Settings ▸ Diagnostics: a 1 s TimelineView rendering
vm.diagnosticsSnapshot — session/playing, track, shuffle, queueItems
count + head ids, pool count + loaded-for-context state (nil/match/
MISMATCH), playOrder/primed/local/pending counts, upNextItems count +
upNextIsEmpty, poll freshness (lastSample/lastLive/pauseLeft), pool
fetch gate state, and the LAST ERROR caught by sample/refreshQueue/
refreshContextTracks (previously all silently swallowed). Read-only:
the only logic touch is storing a short error string in three catch
blocks that already swallowed everything.

Owner flow: install, reproduce, screenshot Settings ▸ Diagnostics while
the queue is missing → the exact starved input is visible.

About ▸ 0.6.21.

## 2026-12-15 — v0.6.22: the Diagnostics panel caught it — shuffle tail dead-end + stale memo

Owner's screenshot while the queue was missing: session playing, pool
81 loaded=match, order=81, primed=2, queue non-empty, poll fresh, zero
errors — and upNext=1. Every input healthy, the DISPLAY COMPUTATION
itself produced one row. Two defects in upNextItems' shuffle branch,
both fixed:

F1 (dead-end tail): tail = playOrder[(anchor+1)...] is EMPTY when the
anchor (current track, or last primed track visible in the queue) sits
at the last index of the shuffle order — the list collapses to the
current row. primeQueue cannot prime past the end either, so Spotify
plays its own order and the collapse persists across changes. A
shuffled playlist is a rotation: the tail now WRAPS CYCLICALLY
(everything except the anchor), so with a pool of N the list always
shows N-1+ rows. The #88 M2 defensive curID-filter is kept on both
indexed branches (the wrap can re-introduce curID).

F2 (stale memo): UpNextKey omitted primedAhead, but realHead reads it
(knownIDs) — priming alone changed no keyed input, so a value computed
before the first prime could be served forever. primedIDs joined into
the key.

Diagnostics panel stays until the owner confirms the fix.

About ▸ 0.6.22.

## 2026-12-15 — v0.6.23: THE root cause — self-emptying dedup (present since v0.6.16)

Owner on 0.6.22: still upNext=1 with order=244 and every input
healthy. That state is impossible unless rest is thrown away AFTER
being built — and it was:

    rest = realHead + freshAdds + tail
    var seen = Set(rest.map(\.id))                    // pre-populated!
    rest = rest.filter { seen.insert($0.id).inserted } // drops EVERYTHING

The first-wins dedup idiom requires an EMPTY seed set: insert() returns
inserted=true only for the first occurrence. Pre-populating seen with
every id already in rest made every insert fail, so the filter kept
nothing — rest was ALWAYS empty, the queue ALWAYS [current], for every
track, whenever shuffle was on. Introduced by the v0.6.16 rewrite —
exactly when the owner first reported "only showing 1 song". Every
later report (4-second timing, post-change collapse, healthy-API
diagnostics) was this one line wearing different costumes.

Fix: seen starts empty. Mechanically verified by faithful port: owner
state (pool 244, order 244, queue 20, primed 2) → OLD 1 row, NEW 244
rows, duplicates collapse, current appears once.

The v0.6.20 (204 desync), v0.6.22 (cyclic tail, memo key) fixes were
each real bugs on real paths — but the queue collapse was this line.
Lesson for reviewers: fuzz ports must copy the code VERBATIM — a port
that "tidies" the line under test proves nothing.

About ▸ 0.6.23.

## 2026-12-15 — v0.6.24: owner confirmed the fix; Diagnostics panel removed + reviewer follow-ups

Owner: "I do not see the issue anymore. I believe it is fixed." The
v0.6.23 empty-seed dedup fix works on-device. As promised, the
temporary Diagnostics panel (v0.6.21) is removed: Settings section,
diagnosticsSnapshot, and the three lastXError recorders (catch blocks
keep their real recovery behavior; only the diagnostic assignments
go).

Also folded in the two v0.6.23 reviewer follow-ups:
1. primeQueue now wraps cyclically (pos modulo playOrder.count,
   bounded by one full lap) — matching the v0.6.22 display wrap, so
   the real queue keeps getting successors after the anchor wraps
   past the end.
2. Sign-out now clears the Up Next memo (upNextKey/upNextValue) along
   with the rest of the account state.

About ▸ 0.6.24.

## 2026-12-16 — v0.6.25: full-codebase audit batch (security + efficiency + tidy)

Three parallel read-only audits (security / core logic / render paths)
over the whole tree; every finding verified against source before
fixing. Batch contents:

SECURITY
- S1 AuthManager: Keychain accessibility AfterFirstUnlock →
  WhenPasscodeSetThisDeviceOnly (stolen powered-on device no longer
  exposes the refresh token; passcode change → clean re-login).
  Review #110 F1: passcode-less devices reject that class on SecItemAdd —
  falls back to AfterFirstUnlockThisDeviceOnly (still device-bound) so
  they never strand in a login loop.
- S3 SpotifyService: playlist/album IDs validated \A[A-Za-z0-9]+\z
  before URL-path interpolation (path-shift hardening).
- Audits confirmed CLEAN: PKCE entropy/state, header-only tokens, TLS,
  zero secrets in all 104 git revisions, public IPA contains no secret.
- CI compile fixes (2 rounds, both review-gated): Xcode 27.1 rejects
  CIImage(uiImage:) — UIKit's initWithImage: now imports as
  CIImage(image:) (failable). First fix moved construction to MainActor
  (wrong diagnosis, same error); second used the compiler-prescribed
  label; nil-CIImage falls through to the download path. Lesson: on
  "no exact matches in call to initializer", read the candidate notes —
  they name the expected labels. Green at 2abf13a; tag v0.6.25;
  artifact 3,835,206 B.

CORE LOGIC
- C1 sample() coalescing (sampleInFlight): a skip fired 3–4 concurrent
  GET /me/player (poller + truth-wait loop + run follow-up); out-of-order
  responses could mis-file playHistory. Concurrent callers now await the
  in-flight fetch.
- C2 refreshQueue honors the shared 429 backoff gate.
- C3 parked-adds flush stops at first failure, re-parks the remainder.
- C4 ScratchPlayer delegate callbacks guard player identity (a delayed
  callback can no longer kill a newer play).
- C5 TintStore averages the ImageLoader-cached cover instead of
  re-downloading the same JPEG per track change.
- C6 pagedTracks advances offset by RAW page size.
- C8 pendingQueueAdds capped at 30 (was unbounded).

RENDER PATHS
- R1 progressMs no longer @Published (zero raw readers): kills the 1 Hz
  invalidation storm over every view incl. the hidden queue; explicit
  objectWillChange at endScrub + sign-out wipe.
- R2 ArtworkView/ImageLoader: ImageIO decode-time downsampling, cache
  keyed url@px; thumbnails (36–56 pt) no longer decode/cache 1.6 MB
  full covers — queue-scroll cache thrash gone.
- R3/R5 QueueView/UpNextPanel/QueueColumn bind the memoized list once
  per body (was double-accessed).
- R4 SettingsView de-subscribed from the VM (v0.6.11 pattern).
- R6 ImageLoader completion notifies coalesced (~120 ms window).
- R7 Tonearm psi builds ArmGeometry once per call (was ~3).
- R8 Underglow masks before rotating (rotation-invariant mask —
  pixel-identical, one less per-frame mask pass).
- R9 dead code: SearchView.PlaylistRow, PlayerViewModel.fraction.
- R10 version string → Config.appVersion single source.

Deferred by design (documented): ImageLoader per-view download
cancellation (debounce covers the storm; cancel risks cross-view
starvation), URL-scheme callback squatting (PKCE makes it inert),
primeQueue curID skip from v0.6.24 review.

About ▸ 0.6.25.

## 2026-12-16 — v0.6.26: 120 Hz record spin (owner: "set the framerate to 120fps, it should fix the jitters")

- Stage clock raised from `minimumInterval 1/60` to `1/120` in the
  RootView stage TimelineView. spinAngle(at:) is a pure function of
  Date (200 deg/s), so extra frames are pure smoothness, no state change.
- `CADisableMinimumFrameDurationOnPhone: true` added to the generated
  Info.plist (project.yml info.properties) — Apple's documented iPhone
  unlock: without it Core Animation caps app animation at 60 Hz even on
  ProMotion hardware (iPad ignores the key). Works since iOS 13.1, so
  the iOS 16 deployment target is untouched.
- REJECTED during review prep: a SwiftUI `View.preferredFrameRate`
  modifier — it does not exist (verified against developer.apple.com;
  SwiftUI has no native frame-rate-request API). The Info.plist key is
  the supported path. Lesson: verify API existence against Apple docs
  BEFORE writing the call — third time CI nearly paid for it.
- Cost: stage subtree redraws up to 2x more often WHILE PLAYING ONLY —
  the paused condition (idle + no swap) is untouched, so idle battery is
  unaffected.
- About ▸ 0.6.26.
