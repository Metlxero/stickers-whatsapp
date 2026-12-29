#!/bin/bash
# Instala Stickers WhatsApp y lo que necesita. Para actualizar, ejecútalo otra vez.
set -euo pipefail
ORIGEN="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DESTINO="${STICKERS_DESTINO:-$HOME/Library/Application Support/Stickers WhatsApp}"
APPS="${STICKERS_APPS:-/Applications}"
trap 'echo; echo "No se pudo terminar la instalación. El motivo está justo arriba."' ERR

if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]; then
  echo "Hace falta macOS 14 o posterior."; exit 1
fi
if curl -fs --max-time 2 http://localhost:8020/api/status 2>/dev/null | grep -q stickers-whatsapp && [ -z "${STICKERS_DESTINO:-}" ]; then
  echo "Stickers WhatsApp está abierta. Ciérrala y repite."; exit 1
fi

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
if ! command -v brew >/dev/null; then
  echo "1 de 3  Instalando Homebrew. Te pedirá la contraseña de tu Mac; al escribirla no se ve."
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
else
  echo "1 de 3  Homebrew ya estaba."
fi

echo "2 de 3  Instalando Python, ffmpeg y yt-dlp. Puede tardar varios minutos."
for paquete in python3 ffmpeg-full yt-dlp; do
  [ -d "$(brew --prefix)/opt/$paquete" ] || brew install --quiet "$paquete"
done
brew upgrade --quiet yt-dlp || true   # TikTok cambia a menudo y una versión vieja deja de funcionar

xcode-select -p >/dev/null 2>&1 || {
  echo "Faltan las herramientas de Apple. Acepta la ventana que se abre y, al terminar, repite."
  xcode-select --install; exit 1
}

echo "3 de 3  Creando la aplicación."
mkdir -p "$DESTINO/launcher"
cp "$ORIGEN/sticker.py" "$ORIGEN/web.py" "$DESTINO/"
cp -R "$ORIGEN/web" "$DESTINO/"
cp "$ORIGEN/launcher/"* "$DESTINO/launcher/"
bash "$DESTINO/launcher/crear-app.sh" "$APPS"

echo
echo "Listo. Abre «Stickers WhatsApp» desde Aplicaciones."
