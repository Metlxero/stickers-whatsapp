# Stickers para WhatsApp

Convierte stickers de TikTok, fotos, GIF y videos en stickers de 512x512 para WhatsApp. Funciona en la terminal de macOS.

## Requisitos

- Python 3
- ffmpeg: `brew install ffmpeg`
- Opcionales: `yt-dlp`, como ayuda con los enlaces de video, y `pillow`, para leer algunos WebP animados.

## Uso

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

Úsalo con contenido que tengas derecho a descargar.
