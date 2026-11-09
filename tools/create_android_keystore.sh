#!/usr/bin/env bash
# Membuat keystore release untuk media_remote (B12.1).
#
# Pemakaian:
#   tools/create_android_keystore.sh [path-keystore] [alias]
#   NSVC_KEYSTORE=/path/x.jks NSVC_KEY_ALIAS=nsvc-release tools/create_android_keystore.sh
#
# Default keystore: ~/.nsvc/nsvc-release.jks (di luar repo).
# Password ditanyakan secara interaktif oleh keytool dan tidak pernah
# diterima sebagai argumen atau ditampilkan.
set -euo pipefail

KEYSTORE="${1:-${NSVC_KEYSTORE:-$HOME/.nsvc/nsvc-release.jks}}"
ALIAS="${2:-${NSVC_KEY_ALIAS:-nsvc-release}}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if ! command -v keytool >/dev/null 2>&1; then
  echo "Error: keytool tidak ditemukan. Pasang JDK (mis. dari Android Studio) dan tambahkan ke PATH." >&2
  exit 1
fi

if [[ -e "$KEYSTORE" ]]; then
  echo "Error: $KEYSTORE sudah ada. Tidak ditimpa; pilih path lain." >&2
  exit 1
fi

KEYSTORE_DIR="$(dirname "$KEYSTORE")"
mkdir -p "$KEYSTORE_DIR"
KEYSTORE_ABS="$(cd "$KEYSTORE_DIR" && pwd)/$(basename "$KEYSTORE")"

case "$KEYSTORE_ABS" in
  "$REPO_ROOT"/*)
    echo "Peringatan: keystore berada di dalam repo ($KEYSTORE_ABS)." >&2
    echo "Pastikan tidak pernah di-commit (*.jks sudah di-.gitignore di media_remote/android)." >&2
    ;;
esac

echo "Membuat keystore: $KEYSTORE_ABS (alias: $ALIAS, RSA 2048, 10000 hari)"
echo "keytool akan menanyakan password dan identitas (nama, organisasi, dll)."

# Tanpa -storepass/-keypass: keytool meminta password lewat prompt tanpa echo.
keytool -genkeypair \
  -keystore "$KEYSTORE_ABS" \
  -storetype JKS \
  -alias "$ALIAS" \
  -keyalg RSA \
  -keysize 2048 \
  -validity 10000

chmod 600 "$KEYSTORE_ABS"

cat <<INFO

Keystore dibuat: $KEYSTORE_ABS

Langkah berikutnya:
  1. cp "$REPO_ROOT/media_remote/android/key.properties.example" \\
        "$REPO_ROOT/media_remote/android/key.properties"
  2. Isi media_remote/android/key.properties:
       storePassword=<password keystore yang tadi dimasukkan>
       keyPassword=<password key; sama dengan storePassword untuk JKS>
       keyAlias=$ALIAS
       storeFile=$KEYSTORE_ABS
  3. cd media_remote && flutter build apk --release

Backup keystore dan password di tempat aman. Kalau hilang, update aplikasi
tidak bisa ditandatangani dengan key yang sama.
INFO
