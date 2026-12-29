#!/usr/bin/env python3
"""Página local para crear stickers de WhatsApp a partir de un archivo o un enlace de TikTok.

Uso: python3 web.py            (abre http://localhost:8020)
     PORT=8021 python3 web.py  (usa otro puerto)
     NO_OPEN=1 python3 web.py  (no abre el navegador)

Solo usa la biblioteca estándar. Escucha únicamente en esta computadora.
"""

import json
import os
import re
import secrets
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse
from urllib.request import urlopen

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))   # el Python portátil de Windows no lo añade
import sticker  # noqa: E402

PORT = int(os.environ.get("PORT", "8020"))
WEB_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "web")
STATIC = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/app.js": ("app.js", "text/javascript; charset=utf-8"),
    "/style.css": ("style.css", "text/css; charset=utf-8"),
    "/icono.ico": ("icono.ico", "image/x-icon"),
}
MAX_UPLOAD = 500 * 1024 * 1024
MAX_ITEMS = 6
MIN_SECONDS = 0.5
STRIP_FRAMES = 12
VIDEO_SIDE = 720
SOUND_SECONDS = 9.9   # el códec añade unas centésimas y WhatsApp rechaza más de 10 s
# Lo que Safari, Chrome y Firefox reproducen sin convertir
PLAYABLE = {("mp4", "h264"), ("mov", "h264"), ("m4v", "h264"), ("webm", "vp8"), ("webm", "vp9")}

ROOT = tempfile.mkdtemp(prefix="stickers-web-")
ITEMS = {}
ITEMS_LOCK = threading.Lock()
CONVERT_LOCK = threading.Lock()   # una conversión a la vez: ya usa todos los núcleos


class UserError(Exception):
    """Error que se muestra tal cual en la página."""


def run_ffmpeg(args, message):
    cmd = [sticker._find_bin("ffmpeg") or "ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *args]
    res = subprocess.run(cmd, capture_output=True, text=True, errors="replace")
    if res.returncode != 0:
        print(res.stderr.strip()[-1200:], file=sys.stderr)
        raise UserError(message)


def probe(path):
    """Devuelve (ancho, alto, códec, tiene_audio), con la rotación del video ya aplicada."""
    res = subprocess.run(
        [sticker._find_bin("ffprobe") or "ffprobe", "-v", "error", "-print_format", "json",
         "-show_streams", path],
        capture_output=True, text=True, errors="replace",
    )
    streams = json.loads(res.stdout or "{}").get("streams") or []
    videos = [s for s in streams if s.get("codec_type") == "video"]
    video = next((s for s in videos if not s.get("disposition", {}).get("attached_pic")),
                 videos[0] if videos else {})
    width, height = int(video.get("width") or 0), int(video.get("height") or 0)
    rotation = next((d["rotation"] for d in video.get("side_data_list") or [] if "rotation" in d), 0)
    if int(rotation) % 180:
        width, height = height, width
    has_audio = any(s.get("codec_type") == "audio" for s in streams)
    return width, height, video.get("codec_name") or "", has_audio


# ---------------------------------------------------------------------------
# Entrada: archivo o enlace
# ---------------------------------------------------------------------------
def is_tiktok_url(url):
    parts = urlparse(url)
    host = (parts.hostname or "").lower()
    return parts.scheme in ("http", "https") and (host == "tiktok.com" or host.endswith(".tiktok.com"))


def download_tiktok(url, workdir):
    """Descarga el video sin marca de agua cuando TikTok lo ofrece. Devuelve (ruta, autor)."""
    ytdlp = sticker._find_bin("yt-dlp")
    detail = ""
    if ytdlp:
        cmd = [
            ytdlp, "--ignore-config", "--no-playlist", "--no-warnings", "-q",
            "--socket-timeout", "15", "--max-filesize", "100M",
            "-f", "b[format_note!*=?watermark][vcodec=h264]/b[format_note!*=?watermark]/b",
            "--no-simulate", "--print", "uploader",
            "-o", os.path.join(workdir, "tiktok.%(ext)s"), "--", url,
        ]
        try:
            res = subprocess.run(cmd, capture_output=True, text=True, errors="replace", timeout=90)
            files = [f for f in os.listdir(workdir) if f.startswith("tiktok.") and not f.endswith(".part")]
            if res.returncode == 0 and files:
                author = (res.stdout.strip().splitlines() or [""])[0]
                return os.path.join(workdir, files[0]), "" if author == "NA" else author
            detail = res.stderr
        except subprocess.TimeoutExpired:
            detail = "timeout"

    try:   # los enlaces de stickers de TikTok no son videos: los resuelve sticker.py
        return sticker.download_sticker(url, workdir), ""
    except SystemExit as e:
        print(detail.strip() or e, file=sys.stderr)
    if "IP address is blocked" in detail:
        raise UserError("TikTok no permite abrir ese video desde esta conexión. Prueba con otro o sube el archivo.")
    if "private" in detail.lower() or "log in" in detail.lower():
        raise UserError("Ese video es privado o pide iniciar sesión. Si es tuyo, sube el archivo.")
    raise UserError("No se pudo traer el video de TikTok. Revisa el enlace o sube el archivo.")


def add_item(path, workdir, author=""):
    """Analiza el archivo, prepara la vista previa y lo registra."""
    try:
        meta = sticker.inspect_source(path, workdir)
    except SystemExit as e:
        print(e, file=sys.stderr)
        raise UserError("Ese archivo no es una imagen ni un video que se pueda leer.") from None
    src, in_args, animated, duration, _, _, webp = meta
    width, height, codec, has_audio = probe(path)
    if webp:
        width, height = webp["width"], webp["height"]
    if not (width and height):
        raise UserError("No se encontró ninguna imagen en ese archivo.")
    if animated and duration <= 0:
        raise UserError("No se pudo leer la duración de ese video.")

    ext = os.path.splitext(path)[1].lower().lstrip(".")
    strip = None
    if not animated:
        preview, ctype = os.path.join(workdir, "vista.png"), "image/png"
        run_ffmpeg([*in_args, "-i", src, "-frames:v", "1", preview], "No se pudo abrir esa imagen.")
    else:
        if (ext, codec) in PLAYABLE:
            preview, ctype = path, "video/webm" if ext == "webm" else "video/mp4"
        else:
            preview, ctype = os.path.join(workdir, "vista.mp4"), "video/mp4"
            run_ffmpeg(
                [*in_args, "-i", src, "-map", "0:V:0", "-map", "0:a:0?",
                 "-vf", "scale='min(1280,iw)':-2,crop=trunc(iw/2)*2:trunc(ih/2)*2,format=yuv420p",
                 "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-c:a", "aac",
                 "-movflags", "+faststart", preview],
                "No se pudo preparar la vista previa de ese video.",
            )
        strip = os.path.join(workdir, "tira.jpg")
        run_ffmpeg(
            ["-i", preview, "-an", "-vf",
             f"fps={STRIP_FRAMES / duration:.6f},scale=96:96:force_original_aspect_ratio=increase,"
             f"crop=96:96,tile={STRIP_FRAMES}x1", "-frames:v", "1", "-q:v", "4", strip],
            "No se pudieron leer los fotogramas de ese video.",
        )

    item_id = os.path.basename(workdir)
    item = {"dir": workdir, "path": path, "meta": meta, "animated": animated, "duration": duration,
            "width": width, "height": height, "audio": has_audio and animated,
            "files": {"vista": (preview, ctype), "tira": (strip, "image/jpeg")}}
    with ITEMS_LOCK:
        ITEMS[item_id] = item
        old = [ITEMS.pop(k) for k in list(ITEMS)[:-MAX_ITEMS]]
    for o in old:
        shutil.rmtree(o["dir"], ignore_errors=True)
    return {"id": item_id, "animated": animated, "duration": round(duration, 3), "width": width,
            "height": height, "audio": item["audio"], "author": author}


# ---------------------------------------------------------------------------
# Salida: sticker y video con sonido
# ---------------------------------------------------------------------------
def read_request(item, body):
    """Valida el fragmento y el encuadre pedidos por la página."""
    try:
        start, end = float(body.get("start") or 0), float(body.get("end") or 0)
        box = body.get("crop")
        box = None if box is None else tuple(float(box[k]) for k in ("x", "y", "w", "h"))
    except (TypeError, ValueError, KeyError):
        raise UserError("El fragmento o el encuadre no son válidos.") from None
    if item["animated"]:
        length = end - start
        if not (0 <= start < end <= item["duration"] + 0.05):
            raise UserError("El fragmento se sale del video.")
        if length > sticker.MAX_SECONDS + 0.01:
            raise UserError("WhatsApp admite como máximo 10 segundos.")
        if length < min(MIN_SECONDS, item["duration"]) - 0.01:
            raise UserError("El fragmento es demasiado corto.")
    if box is not None:
        x, y, w, h = box
        if not (0 <= x <= 1 and 0 <= y <= 1 and 0.01 <= w <= 1 and 0.01 <= h <= 1
                and x + w <= 1.001 and y + h <= 1.001):
            raise UserError("El encuadre se sale de la imagen.")
        box = (x, y, min(w, 1 - x), min(h, 1 - y))
    return start, end, box


def make_video(item, start, end, box, dst):
    """MP4 corto con sonido: WhatsApp lo convierte en sticker con audio."""
    filters = [sticker.crop_box_filter(box)] if box else []
    filters.append(f"scale={VIDEO_SIDE}:{VIDEO_SIDE}:force_original_aspect_ratio=decrease:"
                   "force_divisible_by=2:flags=lanczos,setsar=1,format=yuv420p")
    run_ffmpeg(
        ["-ss", f"{start:.3f}", "-t", f"{end - start:.3f}", "-i", item["path"],
         "-map", "0:V:0", "-map", "0:a:0", "-vf", ",".join(filters),
         "-c:v", "libx264", "-preset", "medium", "-crf", "20", "-c:a", "aac", "-b:a", "128k",
         "-map_metadata", "-1", "-movflags", "+faststart", dst],
        "No se pudo crear el video con sonido.",
    )


def make_photo(item, frame, box, dst):
    """Guarda en PNG el fotograma elegido, ya recortado."""
    src, in_args, _, _, _, fmt, _ = item["meta"]
    vf = ["-vf", sticker.crop_box_filter(box)] if box else []
    for t in (frame, max(0.0, frame - 0.5), 0.0):   # el sonido puede durar más que la imagen
        seek = ["-ss", f"{t:.3f}"]
        if fmt in ("webp_anim", "gif", "apng", "ffconcat"):
            source = [*in_args, "-i", src, *seek]
        else:
            source = [*seek, *in_args, "-i", src]
        run_ffmpeg([*source, "-map", "0:V:0", *vf, "-frames:v", "1", dst], "No se pudo leer ese fotograma.")
        if os.path.isfile(dst):
            return
    raise UserError("No se pudo leer ese fotograma. Elige otro.")


def make_sound(item, start, end, dst):
    """M4A con las reglas de WhatsApp: menos de 256 KB y sin lista de edición."""
    run_ffmpeg(
        ["-ss", f"{start:.3f}", "-t", f"{end - start:.3f}", "-i", item["path"], "-map", "0:a:0",
         "-ac", "1", "-c:a", "aac", "-b:a", "96k", "-use_editlist", "0", "-map_metadata", "-1", dst],
        "No se pudo extraer el sonido.",
    )


def make_still_video(photo, sound, seconds, dst):
    """MP4 con la imagen quieta y el sonido elegido."""
    run_ffmpeg(
        ["-loop", "1", "-framerate", "10", "-i", photo, "-i", sound, "-t", f"{seconds:.3f}",
         "-vf", f"scale={VIDEO_SIDE}:{VIDEO_SIDE}:force_original_aspect_ratio=decrease:"
                "force_divisible_by=2:flags=lanczos,setsar=1,format=yuv420p",
         "-c:v", "libx264", "-tune", "stillimage", "-crf", "18", "-c:a", "copy",
         "-map_metadata", "-1", "-movflags", "+faststart", dst],
        "No se pudo crear el video con la imagen fija.",
    )


def make(item, body):
    start, end, box = read_request(item, body)
    still = item["animated"] and body.get("still") is True
    if still:
        try:
            frame = float(body.get("frame") or 0)
        except (TypeError, ValueError):
            frame = -1.0
        if not 0 <= frame <= item["duration"]:
            raise UserError("Ese fotograma se sale del video.")
    version = secrets.token_hex(4)
    result = {}

    def output(kind, ext, ctype):
        """Reserva un archivo de salida; se publica cuando ya está creado."""
        path = os.path.join(item["dir"], f"{kind}-{version}.{ext}")
        return path, lambda **extra: (
            item["files"].__setitem__(f"{kind}-{version}", (path, ctype)),
            result.__setitem__(kind, {"file": f"{kind}-{version}", "bytes": os.path.getsize(path), **extra}))

    with CONVERT_LOCK, tempfile.TemporaryDirectory(dir=item["dir"]) as tmp:
        source, options = item["path"], {"start": start, "crop_box": box, "source_meta": item["meta"]}
        if item["animated"]:
            options["max_duration"] = end - start
        if still:
            source, publish = output("photo", "png", "image/png")
            make_photo(item, frame, box, source)
            publish()
            options = {}
        webp, publish = output("sticker", "webp", "image/webp")
        try:
            sticker.convert(source, webp, tmp, **options)
        except SystemExit as e:
            print(e, file=sys.stderr)
            raise UserError("No se pudo crear el sticker con ese fragmento. Prueba uno más corto.") from None
        info = sticker.inspect_webp(webp) or {}
        publish(seconds=round(info.get("duration_s") or 0, 2), animated=bool(info.get("animated")))

        if item["audio"]:
            if still:
                sound, publish = output("sound", "m4a", "audio/mp4")
                end = min(end, start + SOUND_SECONDS)
                make_sound(item, start, end, sound)
                publish()
            mp4, publish = output("video", "mp4", "video/mp4")
            if still:
                make_still_video(source, sound, end - start, mp4)
            else:
                make_video(item, start, end, box, mp4)
            publish()
    return result


# ---------------------------------------------------------------------------
# Servidor
# ---------------------------------------------------------------------------
class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def _local(self):
        """Rechaza peticiones de otras páginas web abiertas en el navegador."""
        allowed = {f"localhost:{PORT}", f"127.0.0.1:{PORT}"}
        origin = self.headers.get("Origin")
        return (self.headers.get("Host") in allowed
                and (origin is None or origin in {"http://" + h for h in allowed}))

    def _headers(self, code, ctype, length, extra=()):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(length))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        for k, v in extra:
            self.send_header(k, v)
        self.end_headers()

    def _json(self, code, data):
        raw = json.dumps(data, ensure_ascii=False).encode()
        if code >= 400:
            self.close_connection = True   # puede quedar cuerpo sin leer
        self._headers(code, "application/json; charset=utf-8", len(raw))
        self.wfile.write(raw)

    def _file(self, path, ctype):
        size = os.path.getsize(path)
        first, last, code, extra = 0, size - 1, 200, [("Accept-Ranges", "bytes")]
        m = re.fullmatch(r"bytes=(\d*)-(\d*)", self.headers.get("Range") or "")
        if m and (m[1] or m[2]):
            if m[1]:
                first, last = int(m[1]), min(int(m[2]) if m[2] else size - 1, size - 1)
            else:
                first = max(0, size - int(m[2]))
            if first > last:
                return self._headers(416, "text/plain", 0, [("Content-Range", f"bytes */{size}")])
            code = 206
            extra.append(("Content-Range", f"bytes {first}-{last}/{size}"))
        self._headers(code, ctype, last - first + 1, extra)
        with open(path, "rb") as f:
            f.seek(first)
            left = last - first + 1
            while left > 0:
                chunk = f.read(min(1 << 18, left))
                if not chunk:
                    break
                self.wfile.write(chunk)
                left -= len(chunk)

    def do_GET(self):
        if not self._local():
            return self._json(403, {"error": "Acceso no permitido."})
        path = urlparse(self.path).path
        try:
            if path in STATIC:
                name, ctype = STATIC[path]
                return self._file(os.path.join(WEB_DIR, name), ctype)
            if path == "/api/status":
                return self._json(200, {"app": "stickers-whatsapp"})
            m = re.fullmatch(r"/api/items/(\w+)/([\w-]+)", path)
            item = ITEMS.get(m[1]) if m else None
            file = item["files"].get(m[2]) if item else None
            if file and file[0] and os.path.isfile(file[0]):
                return self._file(*file)
            self._json(404, {"error": "No encontrado."})
        except (BrokenPipeError, ConnectionResetError):
            self.close_connection = True

    def _body(self, limit):
        length = int(self.headers.get("Content-Length") or 0)
        if not 0 < length <= limit:
            raise UserError("El archivo está vacío o es demasiado grande (máximo 500 MB).")
        return length

    def _read_json(self):
        try:
            data = json.loads(self.rfile.read(self._body(100_000)))
        except ValueError:
            data = None
        if not isinstance(data, dict):
            raise UserError("Petición no válida.")
        return data

    def do_POST(self):
        if not self._local():
            return self._json(403, {"error": "Acceso no permitido."})
        url = urlparse(self.path)
        workdir = None
        try:
            if url.path == "/api/upload":
                length = self._body(MAX_UPLOAD)
                name = unquote((parse_qs(url.query).get("name") or [""])[0])
                ext = os.path.splitext(name)[1].lower()
                workdir = tempfile.mkdtemp(prefix="i", dir=ROOT)
                path = os.path.join(workdir, "origen" + (ext if re.fullmatch(r"\.\w{1,5}", ext) else ""))
                with open(path, "wb") as f:
                    while length > 0:
                        chunk = self.rfile.read(min(1 << 18, length))
                        if not chunk:
                            raise UserError("La subida se interrumpió.")
                        f.write(chunk)
                        length -= len(chunk)
                return self._json(200, add_item(path, workdir))
            if url.path == "/api/link":
                link = str(self._read_json().get("url") or "").strip()
                found = re.search(r"https?://\S+", link)   # TikTok copia texto junto al enlace
                link = found[0] if found else "https://" + link
                if not is_tiktok_url(link):
                    raise UserError("Pega un enlace de TikTok. Para lo demás, sube el archivo.")
                workdir = tempfile.mkdtemp(prefix="i", dir=ROOT)
                path, author = download_tiktok(link, workdir)
                return self._json(200, add_item(path, workdir, author))
            m = re.fullmatch(r"/api/items/(\w+)/make", url.path)
            if m:
                body = self._read_json()
                item = ITEMS.get(m[1])
                if not item:
                    raise UserError("Ese video ya no está abierto. Vuelve a cargarlo.")
                return self._json(200, make(item, body))
            self._json(404, {"error": "No encontrado."})
        except UserError as e:
            self._drop(workdir)
            self._json(400, {"error": str(e)})
        except (BrokenPipeError, ConnectionResetError):
            self._drop(workdir)
            self.close_connection = True
        except Exception as e:   # la página siempre recibe una respuesta
            print(f"Error inesperado: {e!r}", file=sys.stderr)
            self._drop(workdir)
            self._json(500, {"error": "Algo falló al procesar el archivo. Mira la ventana del programa."})

    @staticmethod
    def _drop(workdir):
        if workdir and os.path.basename(workdir) not in ITEMS:
            shutil.rmtree(workdir, ignore_errors=True)


class Server(ThreadingHTTPServer):
    daemon_threads = True
    # En Windows, reutilizar la dirección dejaría que dos programas ocuparan el mismo puerto
    allow_reuse_address = os.name != "nt"


def already_open(url):
    try:
        with urlopen(url + "/api/status", timeout=2) as r:
            return json.load(r).get("app") == "stickers-whatsapp"
    except (OSError, ValueError, AttributeError):
        return False


def remove_old_temporaries():
    """Borra lo que quedó de un cierre brusco hace más de un día."""
    parent = os.path.dirname(ROOT)
    for name in os.listdir(parent):
        path = os.path.join(parent, name)
        try:
            if name.startswith("stickers-web-") and time.time() - os.path.getmtime(path) > 86400:
                shutil.rmtree(path, ignore_errors=True)
        except OSError:
            pass


def main():
    url = f"http://localhost:{PORT}"
    if already_open(url):
        print(f"La página ya estaba abierta en {url}")
        if not os.environ.get("NO_OPEN"):
            webbrowser.open(url)
        shutil.rmtree(ROOT, ignore_errors=True)
        return
    remove_old_temporaries()
    if os.name == "nt" and not sticker._find_bin("ffmpeg"):
        sys.exit("Falta ffmpeg. Vuelve a ejecutar «Instalar en Windows».")
    if not (sticker._find_bin("ffmpeg") and sticker._find_bin("ffprobe")):
        sys.exit("Falta ffmpeg. Instálalo con: brew install ffmpeg-full")
    if not (sticker._ffmpeg_has_encoder("libwebp") or sticker._ffmpeg_has_encoder("libwebp_anim")):
        sys.exit("Tu ffmpeg no crea WebP. Instala la versión completa con: brew install ffmpeg-full")
    try:
        server = Server(("127.0.0.1", PORT), Handler)
    except OSError:
        sys.exit(f"El puerto {PORT} está ocupado. Prueba con: PORT={PORT + 1} python3 web.py")
    for name in ("SIGTERM", "SIGHUP", "SIGBREAK"):   # cerrar la ventana también borra los temporales
        if hasattr(signal, name):
            signal.signal(getattr(signal, name), signal.default_int_handler)
    print(f"Listo: {url}   (Ctrl+C para cerrar)")
    if not os.environ.get("NO_OPEN"):
        webbrowser.open(url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print()
    finally:
        shutil.rmtree(ROOT, ignore_errors=True)


if __name__ == "__main__":
    main()
