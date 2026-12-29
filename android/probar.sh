#!/usr/bin/env bash
# Instala la app en el emulador, ejecuta las pruebas, crea un sticker tocando la pantalla
# y guarda capturas y un sticker de muestra.
set -euo pipefail
cd "$(dirname "$0")/.."
APP=io.github.metlxero.stickers
SALIDA=android/app/build/outputs/apk
mkdir -p resultados
trap 'kill $(jobs -p) 2>/dev/null || true; adb logcat -d > resultados/registro-completo.txt || true; adb exec-out screencap -p > resultados/final.png || true' EXIT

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
abrir_video() {
  adb shell am start -W -d content://media/external/video/media/$ID --grant-read-uri-permission -n $APP/.EditorActivity
  esperar "Del segundo"; sleep 2
}
crear_con_video() {
  abrir_video
  adb shell input swipe 540 1900 540 700 400; sleep 1
  tocar "Crear sticker"; sleep 2
}
animados() { adb shell run-as $APP find files/paquetes -name "*.webp" | tr -d '\r' | grep -c .; }

# En los emuladores de GitHub a veces el lanzador no responde y su aviso tapa la app.
# Los cierres de la app se siguen detectando en el registro.
adb shell settings put global hide_error_dialogs 1
adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null || true
adb shell am force-stop com.google.android.apps.nexuslauncher || true

adb install -r -t $SALIDA/debug/app-debug.apk
adb install -r -t $SALIDA/androidTest/debug/app-debug-androidTest.apk
adb shell am start -W -n $APP/.MainActivity; esperar "Nuevo sticker"; foto 1-vacia
tocar "Pegar enlace"; esperar "En TikTok toca Compartir"; foto 1b-pegar-enlace
adb shell input keyevent KEYCODE_BACK; adb shell input keyevent KEYCODE_BACK
python3 -m http.server 8123 --directory android/app/src/androidTest/assets >/dev/null 2>&1 &
adb logcat -c
adb shell am instrument -w $APP.test/androidx.test.runner.AndroidJUnitRunner | tee resultados/pruebas.txt
adb logcat -d -s System.out:I | grep STICKER | tee resultados/tamano.txt || true
grep -q '^OK (10 tests)' resultados/pruebas.txt

adb shell am start -W -n $APP/.MainActivity; esperar 'Con movimiento ·'; sleep 1; foto 2-inicio
tocar "Añadir a WhatsApp"; esperar "WhatsApp no está instalado"; foto 3-sin-whatsapp
adb shell input keyevent KEYCODE_BACK

V=/sdcard/Movies/prueba.mp4
adb push android/app/src/androidTest/assets/prueba.mp4 $V
if [ "$(adb shell getprop ro.build.version.sdk | tr -d '\r')" -ge 30 ]; then
  adb shell content call --method scan_volume --uri content://media --arg external_primary >/dev/null
else
  adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file://$V >/dev/null
fi
sleep 4
ID=$(adb shell content query --uri content://media/external/video/media --projection _id | sed -n 's/.*_id=\([0-9]*\).*/\1/p' | head -1)
echo "Video $ID"; [ -n "$ID" ]
abrir_video; foto 4-editor
# La vista previa se mueve sola: el centro de la imagen cambia entre capturas
centro() { ffmpeg -loglevel error -i "resultados/$1.png" -vf crop=iw/4:ih/8:iw*3/8:ih/4 -f md5 -; }
sleep 1; foto 4b-editor; sleep 1; foto 4c-editor
[ "$(centro 4-editor)" != "$(centro 4b-editor)" ]; [ "$(centro 4b-editor)" != "$(centro 4c-editor)" ]
# Al arrastrar la barra cambia el fragmento y el video sigue en marcha
read -r X1 Y1 X2 Y2 <<< "$(pantalla | tr '>' '\n' | grep -m1 'content-desc="Fragmento' | sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p')"
adb shell input swipe $((X1 + (X2 - X1) * 3 / 10)) $(((Y1 + Y2) / 2)) $((X1 + (X2 - X1) * 7 / 10)) $(((Y1 + Y2) / 2)) 600
esperar "Del segundo 2"; sleep 1; foto 4d-arrastrada; sleep 1; foto 4e-arrastrada
[ "$(centro 4d-arrastrada)" != "$(centro 4e-arrastrada)" ]
ANTES=$(animados)
adb shell input swipe 540 1900 540 700 400; sleep 1
tocar "Escuchar"; esperar "Silenciar"; foto 5-editor-abajo
tocar "Con movimiento"; esperar "Cambiar sonido"; foto 5b-fija
tocar "Imagen fija"; esperar "Con movimiento"; esperar "Escuchar"; sleep 1; foto 5c-otra-vez
# Un paquete nuevo, con el nombre que se escriba
tocar "Paquete: "; esperar "¿En qué paquete va?"; foto 5d-paquetes
tocar "Paquete nuevo"; esperar "Es el nombre que se ver"; adb shell input text Memes; sleep 1; foto 5e-nombre
tocar "GUARDAR"; esperar "Paquete: Memes"
tocar "Crear sticker"; sleep 2; foto 6-creando
for _ in $(seq 60); do [ "$(animados)" -gt "$ANTES" ] && break; sleep 1; done
[ "$(animados)" -gt "$ANTES" ]
esperar 'Con movimiento ·'; sleep 1; foto 7-creado
for _ in 1 2 3; do adb shell input swipe 540 1900 540 300 300; done; sleep 1; esperar "Memes"; foto 7a-paquete-nuevo

# La muestra sale del paquete recién creado, el de id más alto
NUEVO=files/paquetes/$(adb shell run-as $APP ls files/paquetes | tr -d '\r' | grep '^p' | sort | tail -1)
for x in $(adb shell run-as $APP ls $NUEVO | tr -d '\r' | grep -E '\.(webp|opus)$'); do
  adb exec-out run-as $APP cat $NUEVO/$x > resultados/$x
done
webpinfo -summary resultados/*.webp | head -30
ffprobe -v error -show_entries stream=codec_name,channels:format=duration,size -of compact resultados/*.opus
opusinfo resultados/*.opus | tee resultados/opusinfo.txt; ! grep -i warning resultados/opusinfo.txt
if adb logcat -d -s AndroidRuntime:E | grep -A15 "Process: $APP,"; then echo "La app se cerró sola"; exit 1; fi

# La versión que se reparte, con una firma de usar y tirar: se instala limpia y crea un sticker
adb uninstall $APP.test; adb uninstall $APP
BT=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
keytool -genkeypair -keystore /tmp/prueba.p12 -storetype PKCS12 -storepass prueba1 -alias p -keyalg RSA -dname CN=Prueba
"$BT/zipalign" -f -P 16 4 $SALIDA/release/app-release-unsigned.apk /tmp/stickers.apk
"$BT/apksigner" sign --ks /tmp/prueba.p12 --ks-pass pass:prueba1 /tmp/stickers.apk
# Primero la 1.0 publicada, con la misma firma: al actualizar no se debe perder el sticker
curl -fsSL -o /tmp/anterior.apk https://github.com/Metlxero/stickers-whatsapp/releases/download/v1.0/Stickers-para-Android.apk
"$BT/apksigner" sign --ks /tmp/prueba.p12 --ks-pass pass:prueba1 /tmp/anterior.apk
adb install /tmp/anterior.apk
crear_con_video
esperar "Faltan 2 stickers"
adb install -r /tmp/stickers.apk
adb shell am start -W -n $APP/.MainActivity; esperar "Falta"; foto 7b-actualizada
crear_con_video
esperar 'Con movimiento ·'; esperar "Falta 1 sticker"; sleep 1; foto 8-version-final
if adb logcat -d -s AndroidRuntime:E | grep -A15 "Process: $APP,"; then echo "La versión final se cerró sola"; exit 1; fi

# Un enlace real, como al compartir desde TikTok. TikTok puede rechazar los servidores de GitHub: solo se avisa
for u in https://www.tiktok.com/@tiktok/video/7106594312292453675 https://www.tiktok.com/@patroxofficial/video/6742501081818877190; do
  adb shell "am start -W -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT 'Mira este video $u en TikTok' -n $APP/.EditorActivity"
  sleep 2; foto 9-descargando
  if esperar "Del segundo"; then
    sleep 1; foto 9-tiktok; echo "TIKTOK bien: $u"
    adb shell input swipe 540 1900 540 700 400; sleep 1
    tocar "Crear sticker"; esperar "Añadir a WhatsApp"; sleep 1; foto 9-tiktok-creado
    break
  fi
  foto 9-tiktok-rechazado; echo "::warning::TikTok no dejó descargar $u"
done
adb logcat -d -s Stickers:W | tee resultados/enlaces.txt | tail -20
if adb logcat -d -s AndroidRuntime:E | grep -A15 "Process: $APP,"; then echo "La versión final se cerró sola"; exit 1; fi
