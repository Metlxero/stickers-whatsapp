#!/usr/bin/env bash
# Crea «Stickers WhatsApp.app» y la instala en /Applications. No hace falta compilar nada:
# usa lo que hay en launcher/compilado, que se regenera con ./launcher/compilar.sh.
# Vuelve a ejecutarlo si mueves o renombras la carpeta del proyecto.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT="$(dirname "$HERE")"
DEST="${1:-/Applications}/Stickers WhatsApp.app"
ID="local.stickers-whatsapp"

if [ -e "$DEST" ] && [ "$(plutil -extract CFBundleIdentifier raw "$DEST/Contents/Info.plist" 2>/dev/null)" != "$ID" ]; then
  echo "Ya existe otra app distinta en «$DEST»; no la toco." >&2; exit 1
fi
if pgrep -f "$DEST/Contents/MacOS/" >/dev/null; then
  echo "Stickers WhatsApp está abierta. Ciérrala y repite." >&2; exit 1
fi

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
APP="$TMP/Stickers WhatsApp.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

ditto --noqtn "$HERE/compilado/StickersWhatsApp" "$APP/Contents/MacOS/StickersWhatsApp"
ditto --noqtn "$HERE/compilado/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
chmod +x "$APP/Contents/MacOS/StickersWhatsApp"

P="$APP/Contents/Info.plist"
plutil -create xml1 "$P"
set_key() { plutil -insert "$1" -string "$2" "$P"; }
set_key CFBundleName "Stickers WhatsApp"
set_key CFBundleDisplayName "Stickers WhatsApp"
set_key CFBundleIdentifier "$ID"
set_key CFBundleExecutable StickersWhatsApp
set_key CFBundleIconFile AppIcon
set_key CFBundlePackageType APPL
set_key CFBundleShortVersionString 1.0
set_key CFBundleVersion 1
set_key LSMinimumSystemVersion 12.0
set_key LSApplicationCategoryType public.app-category.utilities
set_key ProjectPath "$PROJECT"
plutil -insert NSHighResolutionCapable -bool YES "$P"
plutil -insert NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$P"

codesign --force --sign - "$APP"
rm -rf "$DEST"
ditto "$APP" "$DEST"
echo "Instalada en $DEST"
