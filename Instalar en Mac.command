#!/bin/bash
# Instala Stickers WhatsApp para el usuario actual, en Mac con chip Apple o con Intel.
# No usa Homebrew ni pide contraseña. Para actualizar, ejecútalo otra vez.
# Este archivo basta: si no encuentra al lado el resto del programa, lo descarga.
set -euo pipefail
ORIGEN="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DESTINO="${STICKERS_DESTINO:-$HOME/Library/Application Support/Stickers WhatsApp}"
APPS="${STICKERS_APPS:-/Applications}"
[ -w "$APPS" ] || { APPS="$HOME/Applications"; mkdir -p "$APPS"; }   # cuentas sin permisos de administrador
HERRAMIENTAS="$DESTINO/herramientas"
trap 'echo; echo "No se pudo terminar la instalación. El motivo está justo arriba."' ERR

if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 12 ]; then
  echo "Hace falta macOS 12 o posterior."; exit 1
fi
if [ -z "${STICKERS_DESTINO:-}" ] && curl -fs --max-time 2 http://localhost:8020/api/status 2>/dev/null | grep -q stickers-whatsapp; then
  echo "Stickers WhatsApp está abierta. Ciérrala y repite."; exit 1
fi

# hw.optional.arm64 acierta aunque la Terminal esté abierta con Rosetta
if [ -n "${STICKERS_ARCH:-}" ]; then ARCH="$STICKERS_ARCH"
elif [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ]; then ARCH=arm64
else ARCH=x86_64; fi

PY_VERSION=3.14.11
PY_FECHA=20261215
if [ "$ARCH" = arm64 ]; then
  FF_ARCH=arm64; PY_ARCH=aarch64
  PY_SHA=31560ea435133f1f81691492e56a84471e618ce242a835eb87e24c79c57c993c
else
  FF_ARCH=amd64; PY_ARCH=x86_64
  PY_SHA=9e108fdb39f20ebcd1e618c3ece8d34e9b98731429e5f81729c867e94604b191
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
bajar() { curl -fL --retry 3 --connect-timeout 20 --progress-bar -o "$2" "$1"; }
comprobar() {   # archivo, huella SHA-256 oficial
  [ -n "$2" ] && [ "$(shasum -a 256 "$1" | cut -d' ' -f1)" = "$2" ] || { echo "Una descarga llegó dañada. Vuelve a intentarlo."; return 1; }
}

if [ ! -f "$ORIGEN/sticker.py" ]; then
  echo "Descargando el programa."
  bajar "https://github.com/Metlxero/stickers-whatsapp/archive/refs/heads/pagina-local.zip" "$TMP/programa.zip"
  ditto -x -k "$TMP/programa.zip" "$TMP/programa"
  ORIGEN="$TMP/programa/stickers-whatsapp-pagina-local"
fi

echo "1 de 4  Copiando el programa."
mkdir -p "$HERRAMIENTAS/bin"
for f in sticker.py web.py web launcher; do
  rm -rf "${DESTINO:?}/$f"
  cp -R "$ORIGEN/$f" "$DESTINO/$f"
  # Quien ejecuta el instalador ya lo autorizó: la copia no necesita otro aviso de «descargado de internet»
  xattr -dr com.apple.quarantine "$DESTINO/$f" 2>/dev/null || true
done

if [ "$(cat "$HERRAMIENTAS/python.txt" 2>/dev/null || true)" = "$PY_VERSION $ARCH" ]; then
  echo "2 de 4  Python ya estaba."
else
  echo "2 de 4  Descargando Python."
  bajar "https://github.com/astral-sh/python-build-standalone/releases/download/$PY_FECHA/cpython-$PY_VERSION%2B$PY_FECHA-$PY_ARCH-apple-darwin-install_only_stripped.tar.gz" "$TMP/python.tar.gz"
  comprobar "$TMP/python.tar.gz" "$PY_SHA"
  tar -xzf "$TMP/python.tar.gz" -C "$TMP"
  rm -rf "$HERRAMIENTAS/python"
  mv "$TMP/python" "$HERRAMIENTAS/python"
  echo "$PY_VERSION $ARCH" > "$HERRAMIENTAS/python.txt"
fi

if [ "$(cat "$HERRAMIENTAS/ffmpeg.txt" 2>/dev/null || true)" = "$ARCH" ]; then
  echo "3 de 4  ffmpeg ya estaba."
else
  echo "3 de 4  Descargando ffmpeg."
  for b in ffmpeg ffprobe; do
    bajar "https://ffmpeg.martin-riedl.de/redirect/latest/macos/$FF_ARCH/release/$b.zip" "$TMP/$b.zip"
    ditto -x -k "$TMP/$b.zip" "$TMP"
    # Firmado por su autor con un certificado de Apple: se comprueba que sea el suyo
    codesign --verify --strict -R='anchor apple generic and certificate leaf[subject.OU] = "KU3N25YGLU"' "$TMP/$b" ||
      { echo "La descarga de $b no lleva la firma de su autor. No se instala."; false; }
    chmod +x "$TMP/$b"
    mv -f "$TMP/$b" "$HERRAMIENTAS/bin/$b"
  done
  echo "$ARCH" > "$HERRAMIENTAS/ffmpeg.txt"
fi

echo "4 de 4  Descargando yt-dlp y creando la aplicación."
YTDLP="https://github.com/yt-dlp/yt-dlp/releases/latest/download"
bajar "$YTDLP/yt-dlp_macos" "$TMP/yt-dlp"
comprobar "$TMP/yt-dlp" "$(curl -fsSL --retry 3 "$YTDLP/SHA2-256SUMS" | awk '$2 == "yt-dlp_macos" {print $1}')"
chmod +x "$TMP/yt-dlp"
mv -f "$TMP/yt-dlp" "$HERRAMIENTAS/bin/yt-dlp"
bash "$DESTINO/launcher/crear-app.sh" "$APPS"

echo
echo "Listo. «Stickers WhatsApp» está en Aplicaciones."
if [ -z "${STICKERS_DESTINO:-}${STICKERS_SIN_ABRIR:-}" ]; then
  echo "Se abre ahora. Ya puedes cerrar esta ventana."
  open "$APPS/Stickers WhatsApp.app"
fi
