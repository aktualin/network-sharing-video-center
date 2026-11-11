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
212 pass / 0 fail (verified 2026-11-11; the Row-overflow and
disposed-`ref` bugs this used to note here were fixed in "Sesi 11 Nov
2026" — see `AGENTS.md` / `TODO.md`).

**Specs live in `docs/`** (source of truth; read before coding, update in the
same change). Progress and decisions live in `TODO.md`. Build prompts are in
`.claude/plans/` (gitignored). Work one prompt per session.
