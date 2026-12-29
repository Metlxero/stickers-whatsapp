#!/usr/bin/env bash
# Instala la app en el emulador, ejecuta las pruebas y guarda capturas y un sticker de muestra.
set -euo pipefail
cd "$(dirname "$0")/.."
APP=io.github.metlxero.stickers
SALIDA=android/app/build/outputs/apk
mkdir -p resultados
adb install -r -t $SALIDA/debug/app-debug.apk
adb install -r -t $SALIDA/androidTest/debug/app-debug-androidTest.apk
adb logcat -c
adb shell am instrument -w $APP.test/androidx.test.runner.AndroidJUnitRunner | tee resultados/pruebas.txt
adb logcat -d -s System.out:I AndroidRuntime:E | tee resultados/registro.txt | grep STICKER || true
grep -q '^OK (3 tests)' resultados/pruebas.txt

adb shell am start -W -n $APP/.MainActivity; sleep 3
adb exec-out screencap -p > resultados/inicio.png
adb push android/app/src/androidTest/assets/prueba.mp4 /sdcard/Movies/prueba.mp4
adb shell content call --method scan_volume --uri content://media --arg external_primary >/dev/null; sleep 3
ID=$(adb shell content query --uri content://media/external/video/media --projection _id | sed -n 's/.*_id=\([0-9]*\).*/\1/p' | head -1)
adb shell pm grant $APP android.permission.READ_MEDIA_VIDEO 2>/dev/null || true
adb shell am start -W -a android.intent.action.SEND -t video/mp4 --eu android.intent.extra.STREAM content://media/external/video/media/$ID --grant-read-uri-permission -n $APP/.EditorActivity; sleep 5
adb exec-out screencap -p > resultados/editor.png

F=$(adb shell run-as $APP ls files/paquetes/animados | tr -d '\r')
for x in $(echo "$F" | grep -E '\.(webp|m4a)$' | head -2); do adb exec-out run-as $APP cat files/paquetes/animados/$x > resultados/$x; done
webpinfo -summary resultados/*.webp | head -30
ffprobe -v error -show_entries stream=codec_name,channels:format=duration,size -of compact resultados/*.m4a
adb logcat -d -s AndroidRuntime:E | grep -A15 "$APP" && exit 1 || true
