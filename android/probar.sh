#!/usr/bin/env bash
# Instala la app en el emulador, ejecuta las pruebas, crea un sticker tocando la pantalla
# y guarda capturas y un sticker de muestra.
set -euo pipefail
cd "$(dirname "$0")/.."
APP=io.github.metlxero.stickers
SALIDA=android/app/build/outputs/apk
mkdir -p resultados
trap 'adb logcat -d > resultados/registro-completo.txt || true; adb exec-out screencap -p > resultados/final.png || true' EXIT

foto() { adb exec-out screencap -p > "resultados/$1.png"; }
pantalla() { adb shell uiautomator dump /sdcard/v.xml >/dev/null 2>&1 && adb shell cat /sdcard/v.xml; }
# Espera a que un texto aparezca; deja en XY su centro
esperar() {
  local n nodo
  for n in $(seq 40); do
    nodo=$(pantalla | tr '>' '\n' | grep -m1 -F "text=\"$1" || true)
    if [ -n "$nodo" ]; then
      XY=$(echo "$nodo" | sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p' | awk '{print int(($1+$3)/2), int(($2+$4)/2)}')
      return 0
    fi
    sleep 1
  done
  echo "No apareció: $1"; return 1
}
tocar() { esperar "$1"; adb shell input tap $XY; }
animados() { adb shell run-as $APP ls files/paquetes/animados | tr -d '\r' | grep -c '\.webp$'; }

adb install -r -t $SALIDA/debug/app-debug.apk
adb install -r -t $SALIDA/androidTest/debug/app-debug-androidTest.apk
adb shell am start -W -n $APP/.MainActivity; esperar "Nuevo sticker"; foto 1-vacia
adb logcat -c
adb shell am instrument -w $APP.test/androidx.test.runner.AndroidJUnitRunner | tee resultados/pruebas.txt
adb logcat -d -s System.out:I | grep STICKER | tee resultados/tamano.txt || true
grep -q '^OK (4 tests)' resultados/pruebas.txt

adb shell am start -W -n $APP/.MainActivity; esperar 'Con movimiento"'; sleep 1; foto 2-inicio
tocar "Añadir a WhatsApp"; esperar "WhatsApp no está instalado"; foto 3-sin-whatsapp
tocar "Entendido" || tocar "ENTENDIDO"

V=/sdcard/Movies/prueba.mp4
adb push android/app/src/androidTest/assets/prueba.mp4 $V
if [ "$(adb shell getprop ro.build.version.sdk | tr -d '\r')" -ge 30 ]; then
  adb shell content call --method scan_volume --uri content://media --arg external_primary >/dev/null
else
  adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file://$V >/dev/null
fi
sleep 4
ID=$(adb shell content query --uri content://media/external/video/media --projection _id | sed -n 's/.*_id=\([0-9]*\).*/\1/p' | head -1)
adb shell am start -W -a android.intent.action.SEND -t video/mp4 --eu android.intent.extra.STREAM content://media/external/video/media/$ID --grant-read-uri-permission -n $APP/.EditorActivity
esperar "Del segundo"; sleep 2; foto 4-editor
ANTES=$(animados)
adb shell input swipe 540 1900 540 700 400; sleep 1; foto 5-editor-abajo
tocar "Crear sticker"; sleep 2; foto 6-creando
for _ in $(seq 60); do [ "$(animados)" -gt "$ANTES" ] && break; sleep 1; done
[ "$(animados)" -gt "$ANTES" ]
esperar 'Con movimiento"'; sleep 1; foto 7-creado

for x in $(adb shell run-as $APP ls files/paquetes/animados | tr -d '\r' | grep -E '\.(webp|m4a)$' | tail -2); do
  adb exec-out run-as $APP cat files/paquetes/animados/$x > resultados/$x
done
webpinfo -summary resultados/*.webp | head -30
ffprobe -v error -show_entries stream=codec_name,channels:format=duration,size -of compact resultados/*.m4a
if adb logcat -d -s AndroidRuntime:E | grep -A15 "Process: $APP,"; then echo "La app se cerró sola"; exit 1; fi
