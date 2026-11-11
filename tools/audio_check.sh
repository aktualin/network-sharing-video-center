#!/usr/bin/env bash
# Uji jalur audio HP → server **tanpa perangkat nyata** — hanya skrip terminal.
#
# Yang diverifikasi:
#   1. Sisi remote: mic harus dicapture terpisah lalu digabung ke stream
#      layar (Android `getDisplayMedia` tidak pernah mengembalikan track
#      audio) — `media_remote/test/mic_capture_test.dart`.
#   2. Sisi server: pengumuman `stream_started.hasAudio` dicatat di registry
#      perangkat, dan track audio yang benar-benar tiba menandai stream punya
#      audio — `media_server/test/audio_pipeline_test.dart`.
#   3. `MediaSource.hasAudio` jujur (dihitung dari track nyata).
#
# Yang **TIDAK** terverifikasi (butuh HP + server sungguhan):
#   - audio benar-benar terdengar di output server,
#   - latensi (glass-to-glass) dan mutu encoding,
#   - perilaku saat HP mencabut izin mic di tengah share.
#
# Pakai:
#   tools/audio_check.sh
#
# Exit code: 0 bila semua langkah lulus; 1 bila ada yang gagal.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STATUS=0

step() { printf '\n== %s ==\n' "$*"; }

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

run_in "rencana capture mic (remote)" "$ROOT/media_remote" \
  flutter test test/mic_capture_test.dart
run_in "jalur audio di server" "$ROOT/media_server" \
  flutter test test/audio_pipeline_test.dart
run_in "protokol (remote)" "$ROOT/media_remote" \
  flutter test test/protocol_test.dart
run_in "protokol (server)" "$ROOT/media_server" \
  flutter test test/protocol_test.dart

printf '\n== Hasil uji audio ==\n'
if [ "$STATUS" -eq 0 ]; then
  echo "  Semua langkah LULUS."
  echo "  Yang TIDAK teruji: audio benar-benar terdengar di server,"
  echo "  latensi, dan mutu encoding — butuh HP + server sungguhan."
else
  echo "  Ada langkah GAGAL — lihat keluaran di atas." >&2
fi
exit "$STATUS"
