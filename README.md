# Stickers para WhatsApp

Convierte videos, fotos, GIF y enlaces de TikTok en stickers de 512x512 para WhatsApp. Funciona en macOS, con una página local o desde la terminal.

## Requisitos

- Python 3
- ffmpeg con WebP: `brew install ffmpeg-full` (la versión `ffmpeg` de Homebrew puede no incluirlo)
- Para los enlaces de TikTok: `brew install yt-dlp`
- Opcional: `pillow`, para leer algunos WebP animados

## Página local

Haz doble clic en `abrir.command` o ejecuta:

```bash
python3 web.py
```

Para tenerla como aplicación en el Dock, ejecuta `./launcher/crear-app.sh`. Necesita las herramientas de Apple (`xcode-select --install`) y se instala en Aplicaciones. Repítelo si mueves la carpeta del proyecto.

1. Pega un enlace de TikTok o suelta un archivo.
2. Elige si quieres movimiento o una imagen fija.
3. Marca el fragmento, de hasta 10 segundos, y recorta la imagen arrastrando sus bordes.
4. Descarga el resultado:

| Tipo | Archivos |
| --- | --- |
| Con movimiento | Video con sonido y sticker animado sin sonido |
| Imagen fija | Video de imagen fija con sonido, foto y sonido por separado, y sticker estático sin sonido |

El archivo de un sticker no puede llevar audio. Para tener un sticker con sonido, pasa el video, o la foto y el sonido, al celular y créalo desde WhatsApp, si tu versión ya incluye esa función. Al crearlo con un video, WhatsApp puede limitarlo a 5 segundos.

La página solo se abre en tu computadora y borra los archivos temporales al cerrarse.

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
