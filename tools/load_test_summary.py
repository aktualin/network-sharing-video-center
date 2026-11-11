#!/usr/bin/env python3
"""Ringkasan hasil uji beban NSVC (dipakai `tools/load_test.sh`).

Membaca artefak JSON terbaru per fase dari folder artefak lalu mencetak
angka utama beserta status LULUS / TERUJI sebagian / TIDAK COMPARABLE.

Argumen: <folder artefak> [jumlah klien] [jumlah node]
"""

import glob
import json
import os
import sys


def load_named(artifact_dir, name):
    """Muat artefak berdasarkan nama stabil (mis. run-failover.json)."""
    path = os.path.join(artifact_dir, name)
    if not os.path.exists(path):
        return None
    with open(path) as handle:
        return json.load(handle)


def load_phase(artifact_dir, mode, name):
    """Artefak dengan nama stabil; cadangan: berkas bertimestamp terbaru."""
    data = load_named(artifact_dir, name)
    if data is not None:
        return data
    files = glob.glob(os.path.join(artifact_dir, "load-test-%s-*.json" % mode))
    if not files:
        return None
    files.sort(key=os.path.basename)
    with open(files[-1]) as handle:
        return json.load(handle)


def row(label, value, target, status):
    print("  %-42s %-16s target %-9s %s" % (label, value, target, status))


def main():
    artifact_dir = sys.argv[1] if len(sys.argv) > 1 else "docs/scale-load-test"
    clients = sys.argv[2] if len(sys.argv) > 2 else "100"
    nodes = sys.argv[3] if len(sys.argv) > 3 else "8"

    signaling = load_phase(artifact_dir, "signaling", "run-signaling-%sclients.json" % clients)
    if signaling and "signaling" in signaling:
        data = signaling["signaling"]
        latency = data["latencyMs"]
        cpu = data["cpuRss"].get("beban::cpu", {}).get("hub", "?")
        row(
            "ramp koneksi (signaling saja)",
            "%s ms" % data["connectRampMs"],
            "< 10 s",
            "TERUJI sebagian (tanpa media)",
        )
        row(
            "latensi signaling p95",
            "%s ms" % latency["p95"],
            "< 500 ms",
            "TIDAK COMPARABLE (bukan glass-to-glass)",
        )
        row("CPU hub puncak", "%s %%" % cpu, "laporkan", "TERUJI (signaling saja)")
        row(
            "fan-out file_uploaded ke semua klien",
            "%s ms (%s/%s)"
            % (data["fileUploadFanOutMs"], data["fileUploadReceived"], clients),
            "semua",
            "LULUS" if data["fileUploadAllReceived"] else "GAGAL",
        )
        row(
            "reconnect setelah socket diputus",
            "%s ms" % data["outageRecoveryMs"],
            "-",
            "TERUJI (simulasi socket)",
        )
    else:
        print("  (fase signaling tidak menghasilkan artefak)")

    tree = load_phase(artifact_dir, "tree", "run-tree-%snodes.json" % nodes)
    if tree and "tree" in tree:
        data = tree["tree"]
        row("pembentukan tree", "%s ms" % data["treeFormedMs"], "-", "TERUJI")
        row(
            "tree diperbarui setelah kill node",
            "%s ms" % data["recoveryAfterKillMs"],
            "-",
            "TERUJI",
        )
    else:
        print("  (fase tree tidak menghasilkan artefak)")

    failover = load_phase(artifact_dir, "failover", "run-failover.json")
    if failover and "failover" in failover:
        data = failover["failover"]
        row(
            "failover hub (kill -> backup dipromosikan)",
            "%s ms" % data["backupPromotedMs"],
            "< 3 s",
            "LULUS" if data.get("promoted") else "GAGAL",
        )
    else:
        print("  (fase failover tidak menghasilkan artefak)")

    print()
    print("  TIDAK TERUJI: 100 PC fisik, media/encode nyata, p95 glass-to-glass,")
    print("  CPU HP Android, Wi-Fi nyata, mDNS 100 PC, upload 500 MB ke 100 PC.")


if __name__ == "__main__":
    main()
