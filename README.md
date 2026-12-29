# Stickers para WhatsApp

Convierte videos, fotos, GIF y enlaces de TikTok en stickers para WhatsApp, con una página que se abre en tu propia computadora. Funciona en Windows y en macOS, y hay apps para Android y para iPhone.

## Instalar

Descarga el de tu computadora: [Mac](https://github.com/Metlxero/stickers-whatsapp/releases/latest/download/Stickers-para-Mac.zip) o [Windows](https://github.com/Metlxero/stickers-whatsapp/releases/latest/download/Stickers-para-Windows.zip). El instalador detecta tu procesador.

| Computadora | Versión mínima |
| --- | --- |
| Mac con chip Apple o con Intel | macOS 12 |
| Windows con Intel o AMD, de 64 bits | Windows 10 |
| Windows con ARM | Windows 11 |

### Windows

1. Abre el ZIP y haz doble clic en **Instalar en Windows**.
2. Si aparece «Windows protegió su PC», pulsa **Más información** y **Ejecutar de todas formas**.
3. Al terminar se abre sola. Después la encuentras en el escritorio. Para apagarlo, cierra su ventana negra.

No pide permisos de administrador. Descarga unos 150 MB y lo guarda todo en `%LOCALAPPDATA%\Stickers WhatsApp`. Para desinstalarlo, borra esa carpeta y los accesos directos del escritorio y del menú Inicio.

### Mac

1. Abre el ZIP y haz doble clic en **Instalar en Mac**.
2. Si macOS lo bloquea, ve a Ajustes del Sistema, **Privacidad y seguridad**, y pulsa **Abrir igualmente**.
3. Al terminar se abre sola. Después la encuentras en Aplicaciones, como **Stickers WhatsApp**.

No pide contraseña. Descarga unos 120 MB y lo guarda todo en `~/Library/Application Support/Stickers WhatsApp`. Para desinstalarlo, borra esa carpeta y la aplicación.

### Android

1. Descarga [la app](https://github.com/Metlxero/stickers-whatsapp/releases/latest/download/Stickers-para-Android.apk) en un celular con Android 9 o posterior, ábrela y pulsa **Instalar**. Si lo pide, permite instalar aplicaciones desde tu navegador.
2. Crea al menos 3 stickers del mismo tipo: con movimiento o de imagen fija. En **Paquete** eliges dónde se guarda cada uno, o creas un paquete nuevo con el nombre que quieras.
3. Pulsa **Añadir a WhatsApp** en el paquete que quieras pasar.

Para que suenen hace falta WhatsApp 2.26.48.10 o posterior. Para usar un video de TikTok, toca allí **Compartir** y elige **Stickers**, o copia el enlace y pégalo en la app. TikTok no deja descargar todos los videos.

La app de Android incluye [youtubedl-android](https://github.com/yausername/youtubedl-android) y se distribuye con licencia [GPL-3.0](https://github.com/Metlxero/stickers-whatsapp/blob/app-android/android/LICENSE).

### iPhone (de prueba)

Solo se ha probado en un simulador: todavía falta comprobarla en un iPhone y con WhatsApp. Necesita iOS 15 o posterior.

El iPhone no instala el archivo directamente desde el navegador. Hay que firmarlo con tu Apple ID, que puede ser gratuito:

1. Descarga [la app](https://github.com/Metlxero/stickers-whatsapp/releases/latest/download/Stickers-para-iPhone.ipa) en una computadora e instala [Sideloadly](https://sideloadly.io).
2. Conecta el iPhone, arrastra el archivo a Sideloadly, escribe tu Apple ID y pulsa **Start**.
3. En el iPhone, ve a Ajustes, **General**, **VPN y gestión de dispositivos**, y confía en tu Apple ID. Si iOS lo pide, activa el **Modo de desarrollador** en **Privacidad y seguridad**.
4. Crea al menos 3 stickers del mismo tipo y pulsa **Añadir a WhatsApp**. En **Paquete** eliges dónde se guarda cada uno, o creas uno nuevo con su nombre.

Con un Apple ID gratuito la app deja de abrirse a los 7 días y hay que instalarla otra vez; Sideloadly puede renovarla solo. Para que los stickers suenen hace falta WhatsApp 2.26.48.23 o posterior. Para usar un video de TikTok, copia su enlace y pulsa **Pegar** en la app.

### Actualizar

Descarga el archivo otra vez y repite la instalación. Hazlo también si los enlaces de TikTok dejan de funcionar.

## Usar

1. Pega un enlace de TikTok o suelta un archivo.
2. Elige si quieres movimiento o una imagen fija.
3. Marca el fragmento, de hasta 10 segundos, y recorta la imagen arrastrando sus bordes.
4. Descarga el resultado:

| Tipo | Archivos |
| --- | --- |
| Con movimiento | Video con sonido y sticker animado sin sonido |
| Imagen fija | Video de imagen fija con sonido, foto y sonido por separado, y sticker estático sin sonido |

### Pasarlo a WhatsApp con sonido

El archivo de un sticker no puede llevar audio, así que el sonido se añade en el celular:

1. Pasa al celular el video con sonido.
2. Ábrelo en una aplicación de paquetes, como [Stiko](https://apps.apple.com/us/app/stiko-stickers-for-whatsapp/id6801104260) en iPhone. En Android puede servir [Sound Sticker Maker](https://play.google.com/store/apps/details?id=de.loicezt.stickers), que todavía no hemos probado.
3. Crea un paquete de al menos tres stickers y añádelo a WhatsApp.

Con Stiko, el sticker conservó 9 segundos de sonido. El editor de WhatsApp lo recortó a unos 5.

La página solo se abre en tu computadora y borra los archivos temporales al cerrarse.

## Desarrollo

Para usarlo sin instalar hacen falta Python 3, ffmpeg con WebP (en macOS, `brew install ffmpeg-full`) y yt-dlp para los enlaces. Ejecuta `python3 web.py`, o haz doble clic en `abrir.command` en macOS. `./launcher/crear-app.sh` crea la aplicación de Mac a partir de esta carpeta; repítelo si la mueves. Usa el programa ya compilado para los dos procesadores que hay en `launcher/compilado`; si cambias `main.swift`, regenéralo con `./launcher/compilar.sh`.

`tests/prueba_instalacion.py` comprueba una copia instalada, y GitHub Actions la ejecuta en Windows y macOS, con procesadores Intel y ARM.

La app de iPhone está en `ios/` y se abre con Xcode 27. `./ios/crear-ipa.sh` crea el `.ipa` sin firma, y las pruebas se ejecutan con `xcodebuild test` en un simulador.

Los instaladores descargan [Python](https://github.com/astral-sh/python-build-standalone), ffmpeg ([Mac](https://ffmpeg.martin-riedl.de), [Windows](https://www.gyan.dev/ffmpeg/builds/)) y [yt-dlp](https://github.com/yt-dlp/yt-dlp), y comprueban la huella o la firma de cada descarga.

## Terminal

```bash
python3 sticker.py "ENLACE_O_ARCHIVO" -o mi-sticker.webp
```

| Opción | Efecto |
| --- | --- |
| `--gif` | Crea un GIF en lugar de un WebP |
| `--both` | Crea los dos formatos |
| `-s 3` | Empieza en el segundo 3 del video |
| `-d 5` | Dura como máximo 5 segundos (límite: 10) |
| `--crop` | Recorta al centro para llenar el cuadro |
| `--static` | Crea un sticker sin movimiento |

El programa baja la calidad y los fotogramas hasta que el sticker animado pese menos de 500 KB, o menos de 100 KB si no se mueve.

Úsalo con contenido que tengas derecho a descargar. Las condiciones de TikTok limitan la descarga automática, así que este proyecto es para uso personal.
