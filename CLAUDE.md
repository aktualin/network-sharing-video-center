# CLAUDE.md

**Read [`AGENTS.md`](AGENTS.md) first — it is the canonical instruction file
for this repository.** Everything below is only a summary; `AGENTS.md` is
authoritative and is kept up to date. Do not duplicate rules here.

## Quick reference

Three Dart packages, no root `pubspec.yaml`:

| Package | Path | What it is |
|---|---|---|
| `media_server` | `media_server/` | Desktop app (Windows target, macOS for dev). Signaling + Stage compositor. |
| `media_remote` | `media_remote/` | Android app. Captures and shares content. |
| `nsvc_shared` | `shared/` | Path dep of both. **The protocol lives here, once.** |

```bash
cd media_server && flutter pub get && flutter analyze && flutter test
cd media_remote && flutter pub get && flutter analyze && flutter test
cd shared      && flutter pub get && flutter analyze   # no test/ dir here
```

Commands do **not** work at the repo root.

**Test state at HEAD:** `media_remote` 160 pass / 0 fail. `media_server`
198 pass / **4 fail** (pre-existing): two Stage/TAKE tests overflow a `Row` at
`media_server/lib/ui/pages/stage_page.dart:244`, and two YouTube tests hit
`OutputManager.enable()` reading a disposed `ref`
(`media_server/lib/features/output/output_manager.dart:69`). See `AGENTS.md`
for details — do not report the suite as green.

**Specs live in `docs/`** (source of truth; read before coding, update in the
same change). Progress and decisions live in `TODO.md`. Build prompts are in
`.claude/plans/` (gitignored). Work one prompt per session.
