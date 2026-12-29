#!/bin/bash
# Crea build/Stickers-para-iPhone.ipa sin firma: la pone quien la instala, con su Apple ID.
set -euo pipefail
cd "$(dirname "$0")"
rm -rf build/ipa build/Stickers-para-iPhone.ipa
xcodebuild build -quiet -project Stickers.xcodeproj -scheme Stickers -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/datos CODE_SIGNING_ALLOWED=NO
mkdir -p build/ipa/Payload
cp -R build/datos/Build/Products/Release-iphoneos/Stickers.app build/ipa/Payload/
# Quita los datos de depuración, que llevan las rutas de la Mac donde se compila
strip -rSTx build/ipa/Payload/Stickers.app/Stickers
if grep -qa "$HOME" -r build/ipa/Payload; then echo "Quedan rutas personales" >&2; exit 1; fi
(cd build/ipa && zip -qry ../Stickers-para-iPhone.ipa Payload)
rm -rf build/ipa
echo "Listo: $PWD/build/Stickers-para-iPhone.ipa"
