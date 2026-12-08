# AGENTS.md — Network Sharing Video Center (NSVC)

Canonical agent instructions for this repository. `CLAUDE.md` points here.

Two Flutter apps share screens, cameras, mics, files, and web pages from many
Android phones to one PC over a local network; the PC composites them into a
"Stage" (Preview / Program buses) and outputs it to a TV or monitor.

| Package | Path | Role |
|---|---|---|
| `media_server` | `media_server/` | Desktop app (Windows release target, macOS for dev). Signaling, dashboard, Stage compositor. |
| `media_remote` | `media_remote/` | Android app. Captures content, sends it, controls the Stage. |
| `nsvc_shared` | `shared/` | Path dependency of both apps. Protocol + WebRTC utilities. **Single source of truth.** |

## Commands

There is **no root `pubspec.yaml`**. `flutter pub get` / `flutter test` at the
repo root fail. Always `cd` into a package first.

```bash
# shared (no test/ dir — `flutter test` there fails with "Test directory not found")
cd shared && flutter pub get && flutter analyze

# media_server
cd media_server && flutter pub get && flutter analyze && flutter test

# media_remote
cd media_remote && flutter pub get && flutter analyze && flutter test
```

Order matters: **analyze → test**. `flutter analyze` is clean at HEAD in all
three packages; `flutter test` is not.

### Single test / focused verification

```bash
flutter test test/stage_controller_test.dart          # one file
flutter test test/stage_controller_test.dart --plain-name "TAKE"
flutter test test/protocol_test.dart -j 1              # -j 1 avoids port-test flakiness
```

`flutter test` in `media_server` takes ~90s; use a generous timeout.

### Current test state at HEAD — read this before assuming green

- `media_remote`: **309 pass, 0 fail.**
- `media_server`: **483 pass, 0 fail** (verified 2026-12-07, after the server
  alias / `server_rename` change; previously 285 / 442 on 2026-11-12).
  Earlier baselines of 160/212 were from v2; the v3 stages (Stage 1 protocol
  bump — `protocolVersion` 1 → 2, `RelayRole`, hub/relay messages — then
  Stages 2–5: hub, tree, failover, chain upload) added the rest. The four
  failures previously documented here — the
  `_OutputToggle` Row overflow in `stage_page.dart:244` and the
  `ref.read`-after-dispose in `output_manager.dart:69` reached via
  `YoutubeService._autoShow` — were fixed in the "Sesi 11 Nov 2026" pass (see
  `TODO.md`): the Row is now wrapped in a horizontally-scrolling
  `SingleChildScrollView`, and `OutputManager` caches its logger in a
  `late final` field set during `build()` instead of calling `ref.read` again
  later.

If your change touches `output_manager.dart`, `youtube_service.dart`, or
`stage_page.dart`, re-run the suite and don't assume it's still green.

### Other useful commands

```bash
flutter run -d macos                                   # media_server dev
flutter run -d macos -t tool/headless_server.dart      # headless server (no UI), for multi-PC testing
flutter run -d <device-id>                             # media_remote on a real Android phone
flutter build windows --release                        # server build (Windows / CI)
flutter build apk --release                            # remote build
tools/perf_snapshot.sh <label> <seconds>               # CPU/RAM CSV while dev
tools/create_android_keystore.sh                       # release keystore (writes outside the repo)
tools/verify.sh [--no-load] [--skip-build] [--no-copy] # analyze + test + simulasi fan-out + uji audio + uji beban
tools/audio_check.sh                                    # uji jalur audio HP → server (tanpa perangkat)
tools/load_test.sh [--skip-build]                      # uji beban & chaos (bangun headless_server macOS)
```

`media_server/tool/headless_server.dart` runs signaling + HTTP + mDNS with no
window. Config via env: `NSVC_PORT`, `NSVC_NAME`, and PIN read from
`$TMPDIR/nsvc_headless/pin.txt`.

### CI (`.github/workflows/build.yml`)

Flutter `3.47.6`. Jobs build Android (APK + AAB), Windows (build + zip +
Inno Setup installer), and macOS (Apple Silicon `.app` + portable ZIP) before
publishing. Pushes to `main` update rolling `latest`; `v*` tags publish
versioned releases. Manual dispatch builds artifacts only. The Android job
signs with keystore secrets if present, otherwise it falls back to debug
signing. The Windows installer is built with
`ISCC.exe /DAppVersion=<ver> installer/media_server.iss` from the repo root.
The Windows job also copies the VC++ CRT DLLs (`msvcp140.dll`,
`vcruntime140*.dll`) app-local into `Release\` and downloads
`vc_redist.x64.exe` into `installer/redist/` — `flutter build windows` does
neither, and without them the app fails on a clean PC with "MSVCP140.dll was
not found".

### CI (`.github/workflows/ci.yml`)

Runs on every push/PR. `verify` job = matrix `ubuntu-latest` /
`macos-26-arm64` / `windows-latest` × `shared` / `media_server` /
`media_remote`, running `flutter analyze` + `flutter test` (test skipped for
`shared` — it has no `test/` dir). The `load` job runs `tools/verify.sh` on
**macOS Apple Silicon** because `tools/load_test.sh` builds `headless_server`
for macOS. Ubuntu `media_server` installs `pkg-config` and the GTK 3, X11, and
Xi development packages required by Flutter native assets, plus Xvfb for
headless widget tests.

There is **no iOS job**: `media_remote` has no `ios/` platform folder. Adding
one means a new platform target plus iOS screen capture / foreground service —
out of scope for v3, and `AGENTS.md` forbids re-creating the scaffold with
`flutter create`. `media_server` also has no `linux/` target.

## Architecture rules

### Protocol lives in exactly one place

All WebSocket message types are defined in `shared/lib/src/protocol.dart`.
Both apps import it. `media_server/lib/core/protocol/protocol.dart` and
`media_remote/lib/core/protocol/protocol.dart` are **compat shims** that only
`export 'package:nsvc_shared/src/protocol.dart'`. The same is true for
`ice_filter.dart`, `rtc_stats.dart`, `sdp_utils.dart`, `log_redactor.dart`,
and `pairing_qr.dart`.

- New code must import `package:nsvc_shared/nsvc_shared.dart` directly.
- Never redefine a message type on one side only. Changing the protocol means
  updating `shared/lib/src/protocol.dart`, `docs/03-protocol.md`, **and**
  `media_server/test/protocol_test.dart` + `media_remote/test/protocol_test.dart`
  in the same change. The two `protocol_test.dart` files are near-identical
  copies that differ only in one import line — keep them in sync.
- `offer`, `answer`, and `ice` always carry `streamId` (one device can send
  multiple streams).

### WebRTC topology

- Server: one `RTCPeerConnection` **per device**, owned by `PeerManager`
  (map `deviceId` → PC). Close and clean up on disconnect.
- Remote (v2): one `RTCPeerConnection` **per target PC**, owned by
  `PeerSessionManager` (map `serverId` → `PeerSession`). One local `MediaStream`
  is `addTrack`-ed to *all* PCs — libwebrtc encodes per-PC in the native layer.
  **Never** create a separate `MediaStream` per PC.
- `SignalingClient` and `RtcSender` are **backward-compat wrappers** over
  `ConnectionManager` / `PeerSessionManager`. New code uses the managers directly.
- `serverId` is `host:port`. Every state map keys on it.
- Transport modes: Auto (UDP first), UDP only, TCP only, Relay only. The
  *active* transport is read from the candidate-pair in `getStats()`, never
  from the config.
- TURN/STUN are **optional**. Everything must work on a bare LAN with no
  internet. Never add a feature that depends on an external server.
- Quality is driven server-side via `quality_request` within a bitrate budget
  (`setParameters`). Capture resolution is driven remote-side via
  `resolution_request` / `applyConstraints`; the `auto` preset scales with the
  number of target PCs (`adaptiveWidth` / `adaptiveHeight`).
- Talkback is a **separate session** from the stream: `talkback_receiver.dart`
  (remote) / `talkback_sender.dart` (server), messages `talkback_offer/answer/ice`.
- **Hub failover (v3 Stage 4):** hub sends `hub_heartbeat` every 500 ms; the
  phone promotes the manually pinned backup (`relayBackupHubId`, announced as
  `topology_update.backupId`) after 3 missed heartbeats (1.5 s) via
  `hub_failover`, and falls back to mesh when no backup is connected. Timing
  and conflict rules live in `shared/lib/src/hub_failover.dart` (single source
  for both sides); `media_server/.../hub_election.dart` only re-exports them.
  Two hubs → smallest `host:port` wins, loser gets
  `error{TOPOLOGY_CONFLICT}` and stands down. Physical failover is **not**
  verified; don't claim the < 3 s target as met.
- **Chain upload (v3 Stage 5):** the phone uploads **once** to the hub
  (`POST /api/upload` with `checksum` + `chain=1`); the hub verifies the
  SHA-256 it computes while writing, then sends addressed
  `file_uploaded{to, from, pullToken, checksum}` through the phone that owns
  each child. Nodes `GET /api/files/:id` from their parent with
  `x-nsvc-pull-token` and `Range` (resume `.part`), verify the checksum, then
  announce and forward to their own children. `from` is **not** rewritten when
  the phone forwards (unlike relay signals) because the child matches it to
  `parentId`. Chain only happens when every PC advertises
  `server_info.chainUpload`, the hub advertises `topology_update.chainUpload`,
  and the tree has children (`planUploadTargets`); otherwise the phone falls
  back to mesh. Physical 500 MB / 100 PC / network-drop resume runs are
  **not** verified — report them as TIDAK TERUJI.

### Stage

- `StageController` is the **sole owner** of stage state. UI reads and sends commands; it does not hold state.
- Two logical screens: **Preview** and **Program**. TAKE moves Preview → Program (cut or fade).
- Layouts: single, side-by-side, grid2x2, grid3x3, pip-1, pip-3,
  spotlight-filmstrip. Slots use relative rects (0..1), not pixels.
- **Auto-show (v2):** when a phone starts sharing, the source goes straight to
  Program and the PC output auto-fullscreens — no operator action. Layout is
  chosen by source count (`StageController.autoShowSources` / `autoLayoutFor`:
  1→single, 2→side_by_side, 3–4→grid2x2, 5+→grid3x3). Triggered from
  `StageSync.onSourceAdded` / `onSourceLost`. Fullscreen exits via Esc or
  `OutputManager.disable`; output leaves fullscreen when the last video source
  disappears.
- Renderers come from a **pool**: a stream shown in two places must not be
  rendered twice.
- The hard limit on simultaneously decoded streams must come from the B11.3
  performance run. `maxStreams = 9` is a target, **not a verified number**.

### State and UI

- Riverpod for all state. No global singletons, no static mutable variables.
- Riverpod 3.x: `StateProvider` no longer exists. Use `NotifierProvider` /
  `AsyncNotifierProvider`.
- Server UI uses `fluent_ui` with a dark theme (`#202020` / `#2B2B2B` / `#3A3A3A`,
  accent `#0078D4`), acrylic sidebar on Windows 10 / mica on Windows 11, and a
  custom title bar. Reuse the shared widgets in
  `media_server/lib/ui/widgets/` (StatCard, PingBadge, TransportChip,
  DeviceAvatar, OnAirBadge, LiveBadge, VuMeter, Sparkline) before adding new ones.
- **Icons**: both apps use `lucide_icons_flutter` (`LucideIcons.<camelCase>`).
  Do not reintroduce `FluentIcons.*` or Material `Icons.*`.
- **Responsive layout is mandatory**: the UI must work from 800×600 to 4K
  (server) and 360 px (remote). Use the helpers in
  `media_server/lib/ui/theme/responsive.dart` and
  `media_remote/lib/ui/theme/responsive.dart` instead of hard-coded widths;
  add a widget test in `test/responsive_layout_test.dart` for every new page
  (no `RenderFlex` overflow allowed).
- Keep logic (protocol, registry, stage, quality) out of widgets so it is
  testable without UI.
- Remote (v2): main screen is `DashboardScreen` (replaced `HomeScreen`);
  `DiscoveryScreen` for finding/connecting to PCs; `ServerListSheet` for the
  connected-PC list. Back is blocked (`PopScope`) while sharing.
- Remote (v2): saved PCs live in SQLite (`saved_servers`), not
  SharedPreferences. `session_migration.dart` moves v1 data once at startup.

### Security and content limits

- Pairing is a 4-digit PIN, then a `sessionToken`. Every message after
  `hello_ack` requires a valid token; messages from untokened devices are rejected.
- Roles: `source` (shares content) and `operator` (may control the stage).
  Only the server grants operator rights.
- Limit wrong-PIN attempts per device. **Never write PINs or tokens to logs.**
- Uploads: validate type and size, strip path from filenames, save to a dedicated folder.
- **YouTube only through the official embed player** (IFrame API in
  `webview_windows`). Never write code that extracts or downloads YouTube streams.
- Wallpaper changes use `SystemParametersInfoW` via FFI on Windows. On macOS
  it is a simulation (log only) — do not change the user's wallpaper during dev.

### Platform notes

- **Android 14+**: screen capture needs a `mediaProjection` foreground service.
  Declare it in the manifest and start the service *before* calling capture.
- **Foreground service for ALL share modes (v2)**: `ScreenCaptureService.kt`
  (driven from Dart via `MediaForegroundService`) is started for screen,
  camera, **and** mic, with the matching `foregroundServiceType`
  (`mediaProjection` / `camera` / `microphone`). Without it Android suspends
  the process in the background and the WebSocket + WebRTC peer connection drop.
  Sharing therefore survives a locked screen for every mode. While `detached`,
  the connection is **not** torn down if a share is active.
- Android system audio is limited — do not assume you can capture audio from
  every app. Surface that limitation in the UI.
- **mDNS**: the server advertises `_mediaserver._tcp`; phones discover it.
  Fallbacks when mDNS fails: manual IP entry and QR scan (IP + port + PIN).
  Router AP/Client Isolation or a firewall blocking UDP 5353 breaks discovery.
- The Android emulator **cannot see mDNS** on the LAN — use manual
  `10.0.2.2:45678`.
- Android on Wi-Fi without internet may fall back to mobile data. Document
  that the user should disable mobile data or pick "stay connected".
- The Windows installer (Inno Setup) adds firewall rules for port 45678 and UDP 5353.
- macOS dev builds need Local Network permission and the network entitlements in
  `media_server/macos/Runner/*.entitlements`.

### Networking and ports

- HTTP + WebSocket `/ws` on port **45678** (`kDefaultPort` in
  `media_server/lib/core/config/app_config.dart`). Do not use common ports
  (8080/8000/3000/5000) — they collide with other apps on the same PC.
  45678 sits in 32768–49151: below the Windows/macOS ephemeral range
  (49152–65535) so the OS will not steal it, and outside the TURN relay range
  (49160–49200). Users can change it in Settings.
- If the port is taken, `ServerService` automatically takes the next free port
  (up to 20). The **actually bound** port is what gets announced over mDNS,
  encoded in the QR, and shown in the sidebar — **never use `cfg.port`** for
  displaying or announcing an address. Use `server.port` / `boundPort`.

### Code style

- Dart per `flutter_lints`. `flutter analyze` must be clean.
- File names `snake_case.dart`; one primary public class per file.
- Comments and commit messages: Indonesian or English, but consistent within a
  file. Identifiers are always English.
- Do not add dependencies without a reason. If you do, state the reason and
  update the stack list in the docs.
- Handle network errors explicitly (disconnect, timeout, ICE failure). Never
  swallow exceptions silently — write to the Log page with a user-readable message.

### Testing expectations

- Unit tests cover protocol serialization, `DeviceRegistry`, `StageController`
  (layout, TAKE, slot restore after reconnect), `QualityManager`, PIN and token validation.
- `docs/10-testing.md` has the full test matrix; `docs/12-manual-test-checklist.md`
  has the manual and performance checklist.
- A feature is done when `flutter analyze` is clean, the relevant tests pass,
  and it has actually been run — not just compiled.

## Repo layout and gotchas

```
media_server/lib/{core,features,ui}   media_remote/lib/{core,features,ui}
shared/lib/src/                        docs/            specs — source of truth
infra/coturn/                          optional TURN
installer/media_server.iss             Inno Setup
tools/                                 perf_snapshot.sh/.ps1, create_android_keystore.sh
.claude/plans/{PLAN,BUILD}.md          staged build prompts (P1–P11, B0–B12)
TODO.md                                progress log, decisions, deviations
```

- **`docs/` is the spec.** Read the relevant doc before writing code. If code
  and docs disagree, ask which is right — do not silently change either. When a
  decision changes, update the doc in `docs/` in the same change.
- **`docs/` is in `.gitignore`, but the 12 existing `docs/*.md` files are
  already tracked.** New files under `docs/` are silently ignored by git — use
  `git add -f` if you add one.
- **`PLAN.md` and `BUILD.md` live in `.claude/plans/`**, which is gitignored —
  they are not in the repo. Work the prompts in order, one per session.
- **`TODO.md` is the progress log** and the record of decisions and deviations
  from the plan. Update it when a stage completes.
- `.remember/` holds session memory and is gitignored (`.remember/.gitignore`
  ignores everything).
- `media_server` depends on `media_remote` as a **dev_dependency** (path
  `../media_remote`) so `media_server/test/multi_pc_e2e_test.dart` can drive a
  real remote against two real servers over real WebSockets. That test is slow
  but it is the only true end-to-end check.
- `shared/` has **no `test/` directory**. Protocol tests live in both apps'
  `test/protocol_test.dart`.
- `media_server/test/helpers.dart` provides `testContainer()` for async tests
  and `widgetTestContainer()` for widget tests. Do **not** `await` real I/O
  inside `testWidgets` — it hangs on the fake-async zone.
- `media_server/pubspec.yaml` lists `media_remote` under `dev_dependencies`;
  the remote app itself does not depend on the server.
- `media_remote` is Android-only (no iOS/macOS/web platform folders).
- Bundle IDs are `org.mediaremote.media_remote` and `org.mediaserver.mediaServer`
  — they were deliberately kept from the original scaffold. Do not re-create
  the projects with `flutter create`.
- `media_remote/android/key.properties` is gitignored; copy from
  `media_remote/android/key.properties.example`. Never commit a keystore.

## Don't

- Don't change `protocol.dart` on one side only.
- Don't add a dependency on the internet or a cloud service.
- Don't store or log PINs, tokens, or stream contents.
- Don't render the same stream twice.
- Don't work on multiple BUILD prompts at once.
- Don't declare something "done" without running it.
