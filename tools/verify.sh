#!/usr/bin/env bash
# Verifikasi NSVC v3 skala 100 (Stage 5–7) — satu perintah, tanpa UI.
#
# Menjalankan berurutan:
#   1. `flutter analyze` di shared, media_server, media_remote;
#   2. `flutter test` di media_server dan media_remote;
#   3. simulasi timeline fan-out chunked (Dart murni);
#   4. uji jalur audio HP → server (`tools/audio_check.sh`);
#   5. uji beban & chaos (`tools/load_test.sh`).
#
# Pakai:
#   tools/verify.sh                 # analyze + test + uji beban
#   tools/verify.sh --no-load       # hanya analyze + test
#   tools/verify.sh --skip-build    # uji beban memakai binary yang ada
#   tools/verify.sh --no-copy       # jangan salin hasil uji ke docs/
#
# Exit code: 0 bila semua langkah lulus; 1 bila ada yang gagal.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN_LOAD=1
SKIP_BUILD=0
COPY_LOAD_OUTPUT=1

while [ $# -gt 0 ]; do
  case "$1" in
    --no-load)    RUN_LOAD=0; shift ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    --no-copy)    COPY_LOAD_OUTPUT=0; shift ;;
    -h|--help)    sed -n '2,16p' "$0"; exit 0 ;;
    *) echo "opsi tidak dikenal: $1" >&2; exit 64 ;;
  esac
done

STATUS=0

step() {
  printf '\n== %s ==\n' "$*"
}

run_in() {
  # run_in <label> <dir> <perintah...>
  local label="$1" dir="$2"; shift 2
  step "$label"
  if ( cd "$dir" && "$@" ); then
    printf '  [LULUS] %s\n' "$label"
  else
    printf '  [GAGAL] %s\n' "$label" >&2
    STATUS=1
  fi
}

run_in "analyze shared"      "$ROOT/shared"       flutter analyze
run_in "analyze media_server" "$ROOT/media_server" flutter analyze
run_in "analyze media_remote" "$ROOT/media_remote" flutter analyze

# `flutter test` di shared tidak ada (tidak punya folder test/) — lewati.
run_in "test media_server" "$ROOT/media_server" flutter test
run_in "test media_remote" "$ROOT/media_remote" flutter test

# Simulasi timeline fan-out chunked — Dart murni, tanpa aplikasi.
run_in "simulasi fan-out chunked" "$ROOT/media_server" \
  dart run tool/fanout_sim.dart

# Jalur audio HP → server (tanpa perangkat nyata).
step "uji jalur audio (tanpa perangkat)"
if "$ROOT/tools/audio_check.sh"; then
  printf '  [LULUS] uji jalur audio\n'
else
  printf '  [GAGAL] uji jalur audio\n' >&2
  STATUS=1
fi

if [ "$RUN_LOAD" -eq 1 ]; then
  step "uji beban & chaos (Stage 7)"
  set --
  if [ "$SKIP_BUILD" -eq 1 ]; then
    set -- "$@" --skip-build
  fi
  if [ "$COPY_LOAD_OUTPUT" -eq 0 ]; then
    set -- "$@" --no-copy
  fi
  "$ROOT/tools/load_test.sh" "$@" || STATUS=1
fi

printf '\n== Hasil verifikasi ==\n'
if [ "$STATUS" -eq 0 ]; then
  echo "  Semua langkah yang dijalankan LULUS."
  echo "  Syarat yang butuh perangkat fisik tetap TIDAK TERUJI —"
  echo "  lihat docs/14-scale-load-test-results.md bagian 'Yang TIDAK teruji'."
else
  echo "  Ada langkah GAGAL — lihat keluaran di atas." >&2
fi
exit "$STATUS"
