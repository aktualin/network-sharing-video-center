#!/usr/bin/env bash
# Uji beban & chaos NSVC v3 (Stage 7) — satu perintah, tanpa menjalankan UI.
#
# Script ini:
#   1. build `headless_server` release (signaling + HTTP + mDNS, tanpa UI);
#   2. menjalankan `tool/load_test_runner.dart` untuk fase signaling, tree,
#      dan failover;
#   3. menyalin artefak JSON/CSV ke `docs/scale-load-test/` dengan nama
#      ber-timestamp (nama asli dari runner);
#   4. mencetak ringkasan angka + status LULUS/GAGAL/TIDAK TERUJI.
#
# Tidak ada aplikasi desktop/HP yang dijalankan — semuanya lewat proses
# headless + klien WebSocket in-process. mDNS dinonaktifkan karena klien
# terhubung langsung ke localhost dan runner CI mungkin tidak punya multicast.
#
# Pakai:
#   tools/load_test.sh                     # semua fase, 100 klien, 8 node
#   tools/load_test.sh --clients 50        # skala lain
#   tools/load_test.sh --skip-build        # pakai binary yang sudah ada
#   tools/load_test.sh --no-copy           # jangan sentuh docs/scale-load-test
#
# Exit code: 0 bila semua fase berjalan; 1 bila ada fase gagal.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER_DIR="$ROOT/media_server"
ARTIFACT_DIR="$ROOT/docs/scale-load-test"
BINARY="$SERVER_DIR/build/macos/Build/Products/Release/media_server.app/Contents/MacOS/media_server"

CLIENTS=100
NODES=8
KILL_NODES=3
OUTAGE_S=10
MEASURE_S=10
TIMEOUT_S=120
SKIP_BUILD=0
COPY=1
PHASES="signaling tree failover"

while [ $# -gt 0 ]; do
  case "$1" in
    --clients)    CLIENTS="$2"; shift 2 ;;
    --nodes)      NODES="$2"; shift 2 ;;
    --kill-nodes) KILL_NODES="$2"; shift 2 ;;
    --outage-s)   OUTAGE_S="$2"; shift 2 ;;
    --measure-s)  MEASURE_S="$2"; shift 2 ;;
    --timeout-s)  TIMEOUT_S="$2"; shift 2 ;;
    --phases)     PHASES="$2"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    --no-copy)    COPY=0; shift ;;
    -h|--help)    sed -n '2,23p' "$0"; exit 0 ;;
    *) echo "opsi tidak dikenal: $1" >&2; exit 64 ;;
  esac
done

say() { printf '\n== %s ==\n' "$*"; }

# --- 1. build headless server ----------------------------------------------
if [ "$SKIP_BUILD" -eq 0 ]; then
  say "Build headless_server (release)"
  ( cd "$SERVER_DIR" && flutter build macos --release -t tool/headless_server.dart )
fi

if [ ! -x "$BINARY" ]; then
  echo "Binary headless tidak ada: $BINARY" >&2
  echo "Jalankan tanpa --skip-build, atau build manual:" >&2
  echo "  (cd media_server && flutter build macos --release -t tool/headless_server.dart)" >&2
  exit 1
fi

# --- 2. siapkan folder output ----------------------------------------------
RUN_DIR="$SERVER_DIR/build/load_test"
mkdir -p "$RUN_DIR"
# Bersihkan artefak run lama supaya langkah "salin" tidak pernah mengambil
# berkas dari run sebelumnya (mis. saat hanya sebagian fase yang dijalankan).
rm -f "$RUN_DIR"/load-test-*.json "$RUN_DIR"/load-test-*.csv

STATUS=0
for MODE in $PHASES; do
  say "Fase $MODE"
  if ! ( cd "$SERVER_DIR" && dart run tool/load_test_runner.dart \
        --mode "$MODE" --clients "$CLIENTS" --nodes "$NODES" \
        --kill-nodes "$KILL_NODES" --outage-s "$OUTAGE_S" \
        --measure-s "$MEASURE_S" --timeout-s "$TIMEOUT_S" \
        --binary "$BINARY" --out "$RUN_DIR" ); then
    STATUS=1
  fi
done

# --- 3. salin artefak ke docs/scale-load-test ------------------------------
if [ "$COPY" -eq 1 ]; then
  say "Menyalin artefak ke docs/scale-load-test/"
  mkdir -p "$ARTIFACT_DIR"
  # Dua bentuk nama:
  #   - nama stabil  : run-<mode>-<konteks>.json  (dipakai dokumen + ringkasan)
  #   - nama asli    : load-test-<mode>-<timestamp>.json (jejak mentah)
  for MODE in signaling tree failover; do
    src="$(ls -t "$RUN_DIR"/load-test-"$MODE"-*.json 2>/dev/null | head -n1 || true)"
    [ -z "$src" ] && continue
    case "$MODE" in
      signaling) name="run-signaling-${CLIENTS}clients" ;;
      tree)      name="run-tree-${NODES}nodes" ;;
      failover)  name="run-failover" ;;
    esac
    cp "$src" "$ARTIFACT_DIR/$name.json"
    csv="${src%.json}.csv"
    if [ -f "$csv" ]; then
      cp "$csv" "$ARTIFACT_DIR/$name.csv"
    fi
    echo "  $name.json  <- $(basename "$src")"
  done
fi

# --- 4. ringkasan ----------------------------------------------------------
say "Ringkasan"
if command -v python3 >/dev/null 2>&1; then
  SUMMARY_DIR="$ARTIFACT_DIR"
  if [ "$COPY" -eq 0 ]; then
    SUMMARY_DIR="$RUN_DIR"
  fi
  python3 "$ROOT/tools/load_test_summary.py" "$SUMMARY_DIR" "$CLIENTS" "$NODES"
else
  echo "  python3 tidak ada — ringkasan dilewati, lihat JSON di $ARTIFACT_DIR"
fi

if [ "$STATUS" -ne 0 ]; then
  echo
  echo "ADA fase yang gagal — lihat keluaran di atas." >&2
fi
exit "$STATUS"
