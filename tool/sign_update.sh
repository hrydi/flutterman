#!/usr/bin/env bash
# Membuat update.json dan tanda tangannya untuk auto-update.
# Pemakaian: UPDATE_SIGNING_KEY="<PEM>" tool/sign_update.sh <folder dist> <versi>
set -euo pipefail
dist=$1
version=$2
here=$(cd "$(dirname "$0")" && pwd)
public_key=${UPDATE_PUBLIC_KEY_FILE:-$here/update-public-key.pem}

if [ -z "${UPDATE_SIGNING_KEY:-}" ]; then
  echo "::error::Secret UPDATE_SIGNING_KEY belum diisi. Lihat README, bagian Rilis."
  exit 1
fi

for file in flutterman-windows-x64.zip flutterman-macos.zip flutterman-linux-x64.tar.gz; do
  [ -s "$dist/$file" ] || { echo "::error::$file tidak ada di $dist"; exit 1; }
done

entry() { # <platform> <berkas>
  printf '"%s":{"name":"%s","size":%s,"sha256":"%s"}' "$1" "$2" \
    "$(wc -c < "$dist/$2" | tr -d ' ')" "$(sha256sum "$dist/$2" | cut -c1-64)"
}
printf '{"app":"flutterman","version":"%s","files":{%s,%s,%s}}' "$version" \
  "$(entry windows flutterman-windows-x64.zip)" \
  "$(entry macos flutterman-macos.zip)" \
  "$(entry linux flutterman-linux-x64.tar.gz)" > "$dist/update.json"

key=$(mktemp)
trap 'rm -f "$key"' EXIT
printf '%s\n' "$UPDATE_SIGNING_KEY" | tr -d '\r' > "$key"
openssl dgst -sha256 -sign "$key" -out "$dist/update.json.sig" "$dist/update.json"

# Aplikasi hanya menerima kunci ini; gagal di sini lebih baik daripada setelah
# rilis terbit.
openssl dgst -sha256 -verify "$public_key" -signature "$dist/update.json.sig" "$dist/update.json"
