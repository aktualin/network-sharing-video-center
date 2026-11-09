#!/usr/bin/env bash
# Catat CPU dan RAM proses server tiap 2 detik ke CSV (macOS/Linux, saat dev).
# Pemakaian: tools/perf_snapshot.sh I1-single 120
# Atau langsung PID: PID=12345 tools/perf_snapshot.sh I1-single 120
set -euo pipefail
LABEL="${1:-uji}"
SECONDS_TOTAL="${2:-120}"
PROC="${PROC:-media_server}"
OUT="perf-${LABEL}-$(date +%Y%m%d-%H%M%S).csv"

echo "waktu,label,cpu_persen,ram_mb" > "$OUT"
end=$(( $(date +%s) + SECONDS_TOTAL ))
while [ "$(date +%s)" -lt "$end" ]; do
  pid="${PID:-$(pgrep -x "$PROC" | head -n1 || true)}"
  if [ -z "$pid" ]; then echo "Proses $PROC tidak ditemukan" >&2; sleep 2; continue; fi
  read -r cpu rss < <(ps -o %cpu=,rss= -p "$pid")
  echo "$(date +%H:%M:%S),$LABEL,$cpu,$(( rss / 1024 ))" >> "$OUT"
  sleep 2
done
echo "Selesai: $OUT"
