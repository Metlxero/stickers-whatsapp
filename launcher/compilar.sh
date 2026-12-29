#!/usr/bin/env bash
# Regenera launcher/compilado: el programa para chip Apple e Intel, y su icono.
# Solo hace falta al cambiar main.swift o icono.swift. Necesita: xcode-select --install
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
mkdir -p compilado "$TMP/AppIcon.iconset"

for a in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$a-apple-macosx12.0" main.swift -o "$TMP/$a" &
done
swiftc -swift-version 5 icono.swift -o "$TMP/icono"
"$TMP/icono" "$TMP/icon.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$TMP/AppIcon.iconset" -o compilado/AppIcon.icns
wait
lipo -create "$TMP/arm64" "$TMP/x86_64" -output compilado/StickersWhatsApp
strip -x compilado/StickersWhatsApp
codesign --force --sign - compilado/StickersWhatsApp
lipo -archs compilado/StickersWhatsApp
