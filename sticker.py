#!/usr/bin/env python3
"""Conversor y optimizador de stickers WebP (estáticos y animados) para WhatsApp.

Soporta imágenes (PNG, JPG, WebP), animaciones (GIF, WebP animado, APNG),
videos (MP4, MOV, WebM, M4V) y enlaces compatibles de TikTok/web.
Optimizado para macOS (Apple Silicon M1/M2/M3) sin dependencias innecesarias.
"""

import argparse
import functools
import http.cookiejar
import json
import mimetypes
import os
import re
import shutil
import ssl
import struct
import subprocess
import sys
import tempfile
from html import unescape
from urllib.error import HTTPError, URLError
from urllib.parse import urljoin, urlparse
from urllib.request import HTTPCookieProcessor, HTTPRedirectHandler, HTTPSHandler, Request, build_opener

SIZE = 512
GIF_FPS = 15                 # FPS por defecto para exportación GIF
MAX_BYTES = 500_000          # WhatsApp animado: < 500 KB
MAX_BYTES_STATIC = 100_000   # WhatsApp estático: < 100 KB
MAX_SECONDS = 10.0           # WhatsApp animado: <= 10 s
MIN_FRAME_MS = 8             # WhatsApp animado: >= 8 ms por fotograma
MAX_DOWNLOAD = 100 * 1024 * 1024
MAX_HTML_BYTES = 10 * 1024 * 1024
MIN_Q, GOOD_Q, MAX_Q = 10, 50, 90

# Niveles (fps, segundos máximos): de mayor a menor fluidez/duración
TIERS = [
    (20, MAX_SECONDS),
    (15, MAX_SECONDS),
    (12, MAX_SECONDS),
    (10, MAX_SECONDS),
    (8, 8.0),
    (8, 5.0),
    (6, 4.0),
]

UA = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36"
)

VIDEO_EXT = {"mp4", "webm", "mov", "m4v"}
ANIM_EXT = {"webp", "awebp", "gif", "apng"}
IMG_EXT = {"png", "jpg", "jpeg"}
STATIC_CODECS = {"png", "mjpeg", "bmp", "tiff", "ppm", "pgm", "pam"}

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
SEARCH_BIN_DIRS = (
    os.path.join(BASE_DIR, "herramientas", "bin"),   # lo que descargan los instaladores
    "/opt/homebrew/opt/ffmpeg-full/bin",
    "/opt/homebrew/bin",
    "/usr/local/opt/ffmpeg-full/bin",   # Homebrew en Mac con Intel
    "/usr/local/bin",
)

# Palabras clave de activos estáticos/miniaturas que NO deben confundirse con el sticker/video
IGNORE_MEDIA_KEYS = (
    "avatar", "logo", "favicon", "profile", "qrcode", "ttwstatic",
    "secsdk", "captcha", "eden-va2", "tiktok-common", "ibytedtos",
    "music", "author", "sharecover", "reflowcover",
)
STATIC_COVER_KEYS = ("origincover", "cover", "thumbnail", "poster")


@functools.lru_cache(maxsize=None)
def _find_bin(name):
    """Localiza un binario priorizando ffmpeg-full y rutas nativas de Apple Silicon sin alterar el sistema."""
    filename = name + ".exe" if os.name == "nt" else name
    for d in SEARCH_BIN_DIRS:
        candidate = os.path.join(d, filename)
        if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            return candidate
    return shutil.which(name)


def _setup_macos_path():
    """Verifica disponibilidad de binarios en macOS Apple Silicon (compatibilidad hacia atrás)."""
    return _find_bin("ffmpeg"), _find_bin("ffprobe")


def _looks_like_url(value):
    """Determina si el argumento representa una URL remota en vez de una ruta local."""
    if re.match(r"^https?://", value, re.I):
        return True
    if value.startswith(("/", "./", "../", "~")):
        return False
    host_part = value.split("/", 1)[0].lower()
    return bool(re.match(
        r"^(?:www\..+|(?:[\w-]+\.)+(?:tiktok\.com|tiktokv\.com|tiktokcdn\.com|"
        r"akamaized\.net|giphy\.com|tenor\.com))$",
        host_part,
    ))


# ---------------------------------------------------------------------------
# 1) Inspección y normalización nativa de contenedores RIFF WebP
# ---------------------------------------------------------------------------
def inspect_webp(path):
    """Analiza un archivo WebP a nivel binario (RIFF) sin requerir librerías externas."""
    try:
        with open(path, "rb") as f:
            data = f.read()
    except OSError:
        return None
    if len(data) < 16 or data[:4] != b"RIFF" or data[8:12] != b"WEBP":
        return None

    width = height = 0
    has_alpha = False
    is_anim_flag = False
    loop_count = 0
    bg_color = b"\x00\x00\x00\x00"
    durations_ms = []

    pos = 12
    n = len(data)
    while pos + 8 <= n:
        cid = data[pos:pos + 4]
        csz = struct.unpack("<I", data[pos + 4:pos + 8])[0]
        payload_start = pos + 8
        payload_end = min(payload_start + csz, n)
        payload = data[payload_start:payload_end]

        if cid == b"VP8X" and len(payload) >= 10:
            flags = payload[0]
            has_alpha = has_alpha or bool(flags & 0x10)
            is_anim_flag = bool(flags & 0x02)
            width = int.from_bytes(payload[4:7], "little") + 1
            height = int.from_bytes(payload[7:10], "little") + 1
        elif cid == b"VP8 " and width == 0 and len(payload) >= 10:
            if payload[3:6] == b"\x9d\x01\x2a":
                width = struct.unpack("<H", payload[6:8])[0] & 0x3FFF
                height = struct.unpack("<H", payload[8:10])[0] & 0x3FFF
        elif cid == b"VP8L" and len(payload) >= 5:
            if payload[0] == 0x2F:
                bits = struct.unpack("<I", payload[1:5])[0]
                if width == 0:
                    width = (bits & 0x3FFF) + 1
                    height = ((bits >> 14) & 0x3FFF) + 1
                has_alpha = has_alpha or bool((bits >> 28) & 1)
        elif cid == b"ALPH":
            has_alpha = True
        elif cid == b"ANIM" and len(payload) >= 6:
            bg_color = payload[:4]
            loop_count = struct.unpack("<H", payload[4:6])[0]
        elif cid == b"ANMF" and len(payload) >= 16:
            dur = int.from_bytes(payload[12:15], "little")
            durations_ms.append(dur)
            # Revisar subchunks dentro de ANMF para confirmar presencia de ALPH/VP8L
            sub_pos = 16
            while sub_pos + 8 <= len(payload):
                scid = payload[sub_pos:sub_pos + 4]
                scsz = struct.unpack("<I", payload[sub_pos + 4:sub_pos + 8])[0]
                if scid == b"ALPH":
                    has_alpha = True
                elif scid == b"VP8L" and sub_pos + 13 <= len(payload):
                    if payload[sub_pos + 8] == 0x2F:
                        sbits = struct.unpack("<I", payload[sub_pos + 9:sub_pos + 13])[0]
                        has_alpha = has_alpha or bool((sbits >> 28) & 1)
                sub_pos += 8 + scsz + (scsz & 1)

        pos += 8 + csz + (csz & 1)

    animated = len(durations_ms) > 1 or (is_anim_flag and len(durations_ms) >= 1)
    total_ms = sum(durations_ms)
    return {
        "width": width,
        "height": height,
        "animated": animated,
        "frames": len(durations_ms) if durations_ms else 1,
        "durations_ms": durations_ms,
        "duration_s": total_ms / 1000.0,
        "min_duration_ms": min(durations_ms) if durations_ms else 0,
        "has_alpha": has_alpha,
        "loop_count": loop_count,
        "bg_color": bg_color,
        "size_bytes": n,
    }


def normalize_animated_webp(path, max_seconds=MAX_SECONDS):
    """Garantiza fondo transparente (0x00000000), loop infinito (0) y tiempos válidos en ANMF."""
    with open(path, "rb") as f:
        data = bytearray(f.read())
    if len(data) < 16 or data[:4] != b"RIFF" or data[8:12] != b"WEBP":
        return

    anmf_duration_offsets = []
    durations = []
    changed = False
    pos = 12
    n = len(data)

    while pos + 8 <= n:
        cid = bytes(data[pos:pos + 4])
        csz = struct.unpack("<I", data[pos + 4:pos + 8])[0]
        pstart = pos + 8
        if cid == b"ANIM" and pstart + 6 <= n:
            if data[pstart:pstart + 6] != b"\x00\x00\x00\x00\x00\x00":
                data[pstart:pstart + 6] = b"\x00\x00\x00\x00\x00\x00"
                changed = True
        elif cid == b"ANMF" and pstart + 16 <= n:
            doff = pstart + 12
            dur = int.from_bytes(data[doff:doff + 3], "little")
            if dur < MIN_FRAME_MS:
                dur = 40 if dur == 0 else MIN_FRAME_MS
                data[doff:doff + 3] = dur.to_bytes(3, "little")
                changed = True
            anmf_duration_offsets.append(doff)
            durations.append(dur)
        pos += 8 + csz + (csz & 1)

    max_ms = int(round(max_seconds * 1000))
    excess = sum(durations) - max_ms
    if excess > 0 and durations:
        for idx in range(len(durations) - 1, -1, -1):
            if excess <= 0:
                break
            reducible = max(0, durations[idx] - MIN_FRAME_MS)
            if reducible > 0:
                cut = min(reducible, excess)
                durations[idx] -= cut
                excess -= cut
                doff = anmf_duration_offsets[idx]
                data[doff:doff + 3] = durations[idx].to_bytes(3, "little")
                changed = True

    if changed:
        with open(path, "wb") as f:
            f.write(data)


# ---------------------------------------------------------------------------
# 2) Extracción del video/imagen desde enlaces de TikTok o URLs directas
# ---------------------------------------------------------------------------
def _walk(obj, path=""):
    """Recorre un JSON y emite (ruta_de_claves, valor) de cada string que sea URL."""
    if isinstance(obj, dict):
        for k, v in obj.items():
            yield from _walk(v, f"{path}.{k}")
    elif isinstance(obj, list):
        for v in obj:
            yield from _walk(v, path)
    elif isinstance(obj, str) and obj.startswith(("http://", "https://")):
        yield path, obj


def _score(url, key="", *, is_tiktok_video=False):
    """Probabilidad de que `url` sea el medio del sticker/video (0 = descartar)."""
    low, key_low = url.lower(), key.lower()
    if any(b in low or b in key_low for b in IGNORE_MEDIA_KEYS):
        return 0

    # En páginas de video de TikTok, descartar portadas/miniaturas estáticas
    if is_tiktok_video and any(k in key_low for k in STATIC_COVER_KEYS):
        if "dynamic" not in key_low and "webp" not in key_low and "anim" not in key_low:
            return 0
    if is_tiktok_video and "~tplv-" in low and ("origin.image" in low or "cover" in low):
        return 0

    path = urlparse(low).path
    ext = path.rsplit(".", 1)[-1] if "." in path else ""
    if ext in VIDEO_EXT or "mime_type=video" in low:
        score = 8
    elif ext in ANIM_EXT or "webp" in low or "gif" in low:
        score = 6
    elif any(k in key_low for k in ("playaddr", "play_addr", "downloadaddr",
                                    "download_addr", "video", "stream")):
        score = 8
    elif "dynamiccover" in key_low or "animatedcover" in key_low:
        score = 5
    elif ext in IMG_EXT or "image" in key_low:
        if is_tiktok_video and "sticker" not in key_low and "sticker" not in low:
            return 0
        score = 2
    else:
        return 0

    if "sticker" in low or "sticker" in key_low:
        score += 8
    if any(k in key_low for k in ("play", "download", "animat", "origin")):
        score += 2
    return max(score, 0)


def _detect_tiktok_block(page):
    """Detecta si TikTok devolvió un reto CAPTCHA/WAF o bloqueo de estado."""
    low = page.lower()
    if any(m in low for m in ("secsdk-captcha", "waf-verify", "_wafchallengeid", "captcha_verify_container")):
        return "TikTok solicitó verificación CAPTCHA/anti-bots."

    for m in re.finditer(
        r"<script[^>]*id=[\"']__UNIVERSAL_DATA_FOR_REHYDRATION__[\"'][^>]*>(.*?)</script>",
        page,
        re.S | re.I,
    ):
        try:
            data = json.loads(m.group(1))
            detail = (
                data.get("__DEFAULT_SCOPE__", {})
                .get("webapp.video-detail", {})
            )
            status_code = detail.get("statusCode")
            status_msg = detail.get("statusMsg") or ""
            if status_code and int(status_code) != 0 and not detail.get("itemInfo", {}).get("itemStruct"):
                return f"TikTok bloqueó o restringió el contenido (código {status_code}{': ' + status_msg if status_msg else ''})."
        except (ValueError, TypeError, AttributeError):
            pass
    return None


def find_candidates(page, base_url):
    """URLs de video/imagen halladas en una página, de más a menos probable."""
    parsed_base = urlparse(base_url.lower())
    is_tiktok = "tiktok.com" in parsed_base.netloc
    is_tiktok_video = is_tiktok and ("/video/" in parsed_base.path or "/t/" in parsed_base.path)
    found = {}

    def add(url, key="", bonus=0):
        clean_url = (
            url.replace("\\u002F", "/")
            .replace("\\u0026", "&")
            .replace("\\/", "/")
            .strip()
        )
        clean_url = urljoin(base_url, unescape(clean_url))
        score = _score(clean_url, key, is_tiktok_video=is_tiktok_video)
        if score and clean_url.startswith(("http://", "https://")):
            found[clean_url] = max(found.get(clean_url, 0), score + bonus)

    # 1) Bloques JSON de hidratación (SIGI_STATE, __UNIVERSAL_DATA_FOR_REHYDRATION__, ld+json)
    for blob in re.findall(
        r"<script[^>]*type=[\"']application/(?:ld\+)?json[\"'][^>]*>(.*?)</script>",
        page,
        re.S | re.I,
    ):
        try:
            for key, val in _walk(json.loads(blob)):
                add(val, key, 2)
        except ValueError:
            pass

    for blob in re.findall(
        r"<script[^>]*id=[\"']SIGI_STATE[\"'][^>]*>(.*?)</script>",
        page,
        re.S | re.I,
    ):
        try:
            for key, val in _walk(json.loads(blob)):
                add(val, key, 2)
        except ValueError:
            pass

    # 2) Etiquetas <meta> (solo usar og:image si NO es un video de TikTok)
    for tag in re.findall(r"<meta\b[^>]*>", page, re.I):
        attrs = {
            k.lower(): v
            for k, v in re.findall(r"([\w:-]+)\s*=\s*[\"']([^\"']*)[\"']", tag)
        }
        name = (attrs.get("property") or attrs.get("name") or "").lower()
        content = attrs.get("content")
        if not content:
            continue
        if name.startswith(("og:video", "twitter:player:stream")):
            add(content, name, 4)
        elif not is_tiktok_video and name.startswith(("og:image", "twitter:image")):
            add(content, name, 2)

    # 3) URLs sueltas en el código fuente
    unescaped_page = page.replace("\\u002F", "/").replace("\\u0026", "&").replace("\\/", "/")
    for url in re.findall(r"https?://[^\s\"'<>\\]+", unescaped_page):
        add(url)

    return sorted(found, key=found.get, reverse=True)


def _sniff_media_ext(first_bytes, ctype="", url=""):
    """Verifica si los primeros bytes corresponden a un archivo multimedia real y devuelve su extensión."""
    head = first_bytes[:64]
    stripped = first_bytes.lstrip()[:32].lower()
    if stripped.startswith((b"<!doctype", b"<html", b"<head", b"<script", b"<?xml", b"{\"status")):
        return None
    if head[:4] == b"RIFF" and head[8:12] == b"WEBP":
        return ".webp"
    if head[:8] == b"\x89PNG\r\n\x1a\n":
        return ".apng" if b"acTL" in first_bytes[:4096] else ".png"
    if head[:3] == b"\xff\xd8\xff":
        return ".jpg"
    if head[:6] in (b"GIF87a", b"GIF89a"):
        return ".gif"
    if len(head) >= 12 and head[4:8] == b"ftyp":
        brand = head[8:12]
        return ".mov" if brand == b"qt  " else ".mp4"
    if head[:4] == b"\x1a\x45\xdf\xa3":
        return ".webm"

    ctype_low = ctype.split(";")[0].strip().lower()
    if any(t in ctype_low for t in ("text/", "html", "json", "xml", "javascript")):
        return None
    if ctype_low.startswith(("video/", "image/")):
        ext = os.path.splitext(urlparse(url).path)[1].lower()
        if 1 < len(ext) <= 6:
            return ext
        return mimetypes.guess_extension(ctype_low) or ".bin"
    return None


def _try_ytdlp(url, workdir):
    """Si yt-dlp está instalado en el sistema, lo utiliza como respaldo ante bloqueos de TikTok."""
    ytdlp = _find_bin("yt-dlp")
    if not ytdlp:
        return None
    out_tmpl = os.path.join(workdir, "ytdlp_origen.%(ext)s")
    cmd = [
        ytdlp, "--no-playlist", "--no-warnings", "-q",
        "--max-filesize", "100M", "-o", out_tmpl, url,
    ]
    res = subprocess.run(cmd, capture_output=True, timeout=60)
    if res.returncode == 0:
        for fname in os.listdir(workdir):
            if fname.startswith("ytdlp_origen."):
                return os.path.join(workdir, fname)
    return None


def download_sticker(url, workdir):
    """Descarga el medio original del sticker/video y devuelve la ruta local."""
    if not re.match(r"^https?://", url, re.I):
        url = "https://" + url

    jar = http.cookiejar.CookieJar()
    ctx = ssl.create_default_context()
    opener = build_opener(HTTPCookieProcessor(jar), HTTPRedirectHandler(), HTTPSHandler(context=ctx))

    def _cookie_header():
        return "; ".join(f"{c.name}={c.value}" for c in jar)

    def _open(target_url, referer="https://www.tiktok.com/"):
        headers = {
            "User-Agent": UA,
            "Accept": "*/*",
            "Accept-Language": "en-US,en;q=0.9,es;q=0.8",
            "Referer": referer,
        }
        cookies = _cookie_header()
        if cookies:
            headers["Cookie"] = cookies
        req = Request(target_url, headers=headers)
        return opener.open(req, timeout=30)

    def _stream_to_file(resp, first_chunk, ext):
        path = os.path.join(workdir, "origen" + ext)
        total = len(first_chunk)
        with open(path, "wb") as f:
            f.write(first_chunk)
            while True:
                chunk = resp.read(1 << 16)
                if not chunk:
                    break
                total += len(chunk)
                if total > MAX_DOWNLOAD:
                    sys.exit("Error: El archivo remoto supera el límite de 100 MB; abortado.")
                f.write(chunk)
        return path

    try:
        with _open(url) as resp:
            final_url = resp.geturl()
            ctype = resp.headers.get("Content-Type", "")
            first_chunk = resp.read(1 << 16)
            if not first_chunk:
                sys.exit("Error: El servidor devolvió una respuesta vacía.")

            ext = _sniff_media_ext(first_chunk, ctype, final_url)
            if ext:
                return _stream_to_file(resp, first_chunk, ext)

            # Es una página HTML/JSON; leer hasta MAX_HTML_BYTES
            chunks = [first_chunk]
            read_bytes = len(first_chunk)
            while read_bytes < MAX_HTML_BYTES:
                part = resp.read(1 << 16)
                if not part:
                    break
                chunks.append(part)
                read_bytes += len(part)
            page = b"".join(chunks).decode("utf-8", errors="replace")
    except (HTTPError, URLError, TimeoutError, OSError) as e:
        fallback = _try_ytdlp(url, workdir)
        if fallback:
            return fallback
        sys.exit(f"Error de red al acceder a la URL: {e}")

    block_reason = _detect_tiktok_block(page)
    candidates = find_candidates(page, final_url)
    http_403_count = 0

    for cand in candidates[:8]:
        try:
            with _open(cand, referer=final_url) as m:
                m_ctype = m.headers.get("Content-Type", "")
                m_first = m.read(1 << 16)
                if not m_first:
                    continue
                m_ext = _sniff_media_ext(m_first, m_ctype, m.geturl())
                if m_ext:
                    return _stream_to_file(m, m_first, m_ext)
        except HTTPError as e:
            if e.code in (401, 403, 429):
                http_403_count += 1
            continue
        except (URLError, TimeoutError, OSError):
            continue

    fallback = _try_ytdlp(url, workdir)
    if fallback:
        return fallback

    if block_reason:
        sys.exit(
            f"Error: {block_reason}\n"
            "Descarga el video/sticker manualmente o instala yt-dlp "
            "y pásalo como archivo local."
        )
    if http_403_count > 0:
        sys.exit(
            "Error: TikTok bloqueó la descarga directa del video/sticker animado (HTTP 403/429). "
            "No se generó un sticker estático falso a partir de la miniatura.\n"
            "Sugerencia: descarga el archivo localmente o instala yt-dlp."
        )
    sys.exit(
        "Error: No se encontró ningún video o sticker descargable en esa URL. "
        "Si TikTok requiere inicio de sesión para este enlace, descarga el archivo y úsalo localmente."
    )


# ---------------------------------------------------------------------------
# 3) Análisis multimedia y conversión con FFmpeg
# ---------------------------------------------------------------------------
@functools.lru_cache(maxsize=None)
def _ffmpeg_has_decoder(name):
    """Comprueba si la compilación actual de ffmpeg incluye un decodificador específico."""
    ffmpeg_bin = _find_bin("ffmpeg") or "ffmpeg"
    try:
        res = subprocess.run(
            [ffmpeg_bin, "-hide_banner", "-decoders"],
            capture_output=True,
            text=True, errors="replace",
            timeout=10,
        )
        return bool(re.search(rf"\b{re.escape(name)}\b", res.stdout))
    except Exception:
        return False


@functools.lru_cache(maxsize=None)
def _ffmpeg_has_encoder(name):
    """Comprueba si la compilación actual de ffmpeg incluye un codificador específico."""
    ffmpeg_bin = _find_bin("ffmpeg") or "ffmpeg"
    try:
        res = subprocess.run(
            [ffmpeg_bin, "-hide_banner", "-encoders"],
            capture_output=True,
            text=True, errors="replace",
            timeout=10,
        )
        return bool(re.search(rf"\b{re.escape(name)}\b", res.stdout))
    except Exception:
        return False


def _extract_webp_frames_fallback(path, workdir, max_seconds=MAX_SECONDS):
    """Respaldo para WebP animado cuando ffmpeg no dispone del decodificador `webp_anim`."""
    try:
        from PIL import Image
        im = Image.open(path)
        concat_lines = ["ffconcat version 1.0"]
        durs = []
        n_frames = getattr(im, "n_frames", 1)
        for i in range(n_frames):
            im.seek(i)
            frame_name = f"f{i:05d}.png"
            im.convert("RGBA").save(os.path.join(workdir, frame_name))
            dur_ms = max(int(im.info.get("duration") or 40), MIN_FRAME_MS)
            durs.append(dur_ms)
            concat_lines.append(f"file '{frame_name}'")
            concat_lines.append(f"duration {dur_ms / 1000.0:.3f}")
            if sum(durs) / 1000.0 >= max_seconds:
                break
        if durs:
            concat_lines.append(f"file 'f{len(durs) - 1:05d}.png'")
        concat_path = os.path.join(workdir, "frames.ffconcat")
        with open(concat_path, "w", encoding="utf-8") as f:
            f.write("\n".join(concat_lines) + "\n")
        total = sum(durs) / 1000.0
        fps = len(durs) / total if total > 0 else 15.0
        return concat_path, ["-f", "concat", "-safe", "0"], len(durs) > 1, total, fps, "ffconcat"
    except Exception:
        sys.exit(
            "Error: Tu versión de FFmpeg no soporta decodificar WebP animado de forma nativa "
            "y Pillow no está instalado. Ejecuta: pip3 install Pillow"
        )


def _parse_rate(rate_str):
    """Convierte '30000/1001' o '15/1' a float."""
    if not rate_str or rate_str == "0/0":
        return 0.0
    try:
        if "/" in rate_str:
            num, den = rate_str.split("/", 1)
            den_f = float(den)
            return float(num) / den_f if den_f else 0.0
        return float(rate_str)
    except ValueError:
        return 0.0


def inspect_source(path, workdir, max_seconds=MAX_SECONDS):
    """Analiza el archivo de entrada y devuelve:
    (ruta_entrada, args_entrada_ffmpeg, animado, duración_s, fps_origen, formato, info_webp)
    """
    webp_info = inspect_webp(path)
    if webp_info is not None:
        if webp_info["animated"]:
            if _ffmpeg_has_decoder("webp_anim"):
                dur = webp_info["duration_s"] or max_seconds
                fps = webp_info["frames"] / dur if dur > 0 else 15.0
                return path, [], True, dur, fps, "webp_anim", webp_info
            src, in_args, anim, dur, fps, fmt = _extract_webp_frames_fallback(
                path, workdir, max_seconds=max_seconds
            )
            return src, in_args, anim, dur, fps, fmt, webp_info
        return path, [], False, 0.0, 0.0, "webp", webp_info

    ffprobe_bin = _find_bin("ffprobe") or "ffprobe"
    cmd = [
        ffprobe_bin, "-v", "error",
        "-print_format", "json",
        "-show_format", "-show_streams",
        os.path.abspath(path),
    ]
    res = subprocess.run(cmd, capture_output=True, text=True, errors="replace")
    if res.returncode != 0:
        err = (res.stderr or "").strip()[-500:]
        sys.exit(f"Error: El archivo no es un video o imagen válido.\n{err}")

    try:
        info = json.loads(res.stdout or "{}")
    except ValueError:
        sys.exit("Error: No se pudo leer la información multimedia con ffprobe.")

    streams = info.get("streams") or []
    video_streams = [s for s in streams if s.get("codec_type") == "video"]
    if not video_streams:
        sys.exit("Error: El archivo no contiene ninguna pista de video ni imagen.")

    # Preferir pista principal que no sea miniatura adjunta (attached_pic)
    v = next(
        (s for s in video_streams if not s.get("disposition", {}).get("attached_pic")),
        video_streams[0],
    )

    fmt_name = (info.get("format", {}).get("format_name") or "").lower()
    codec = (v.get("codec_name") or "").lower()

    try:
        duration = float(info.get("format", {}).get("duration") or v.get("duration") or 0.0)
    except (ValueError, TypeError):
        duration = 0.0

    try:
        frames = int(v.get("nb_frames") or 0)
    except (ValueError, TypeError):
        frames = 0

    # Si no hay nb_frames ni duración en cabecera (común en WebM, APNG, GIF en streaming), contar paquetes
    if frames <= 1 and duration <= 0.1 and codec not in STATIC_CODECS:
        pkt_cmd = [
            ffprobe_bin, "-v", "error",
            "-select_streams", f"v:{v.get('index', 0)}",
            "-count_packets",
            "-show_entries", "stream=nb_read_packets",
            "-show_entries", "packet=duration_time",
            "-print_format", "json",
            os.path.abspath(path),
        ]
        pkt_res = subprocess.run(pkt_cmd, capture_output=True, text=True, errors="replace")
        if pkt_res.returncode == 0:
            try:
                pinfo = json.loads(pkt_res.stdout or "{}")
                pstreams = pinfo.get("streams") or [{}]
                frames = int(pstreams[0].get("nb_read_packets") or frames)
                if duration <= 0.0:
                    pkts = pinfo.get("packets") or []
                    duration = sum(float(p.get("duration_time") or 0.0) for p in pkts)
            except (ValueError, TypeError, IndexError):
                pass

    avg_fps = _parse_rate(v.get("avg_frame_rate")) or _parse_rate(v.get("r_frame_rate"))
    if duration > 0 and frames > 1 and (avg_fps <= 0 or avg_fps > 240):
        avg_fps = frames / duration

    # Determinar si es animado
    if codec in STATIC_CODECS and "apng" not in fmt_name and "apng" not in codec:
        animated = False
    elif codec in ("webp_anim", "apng", "gif") or fmt_name in ("webp_anim", "apng", "gif"):
        animated = frames > 1 or duration > 0.08 or codec == "webp_anim"
    else:
        animated = frames > 1 or duration > 0.1

    # Preservar canal alfa en stickers WebM (VP8/VP9 con alpha_mode=1)
    in_args = []
    tags = v.get("tags") or {}
    has_webm_alpha = str(tags.get("alpha_mode", "")) == "1" or "webm" in fmt_name
    if codec == "vp9" and has_webm_alpha and _ffmpeg_has_decoder("libvpx-vp9"):
        in_args = ["-c:v", "libvpx-vp9"]
    elif codec == "vp8" and has_webm_alpha and _ffmpeg_has_decoder("libvpx"):
        in_args = ["-c:v", "libvpx"]

    return path, in_args, animated, duration, avg_fps, fmt_name or codec, None


def crop_box_filter(box):
    """Filtro de FFmpeg para un recorte (x, y, ancho, alto) en fracciones de 0 a 1 de la imagen."""
    x, y, w, h = box
    return f"crop=iw*{w:.5f}:ih*{h:.5f}:iw*{x:.5f}:ih*{y:.5f}"


def encode(
    src,
    in_args,
    dst,
    *,
    animated,
    fps,
    secs,
    quality,
    start=0.0,
    crop=False,
    crop_box=None,
    fmt_name="",
    preserve_vfr=False,
):
    """Codifica a WebP 512x512 con lienzo transparente; devuelve el tamaño final en bytes."""
    ffmpeg_bin = _find_bin("ffmpeg") or "ffmpeg"
    seek_after_input = fmt_name in ("webp_anim", "gif", "apng", "ffconcat")
    cmd = [ffmpeg_bin, "-hide_banner", "-loglevel", "error", "-y"]

    if animated and not seek_after_input:
        if start > 0:
            cmd += ["-ss", f"{start:.3f}"]
        if secs > 0:
            cmd += ["-t", f"{secs:.3f}"]

    cmd += list(in_args) + ["-i", os.path.abspath(src)]

    if animated and seek_after_input:
        if start > 0:
            cmd += ["-ss", f"{start:.3f}"]
        if secs > 0:
            cmd += ["-t", f"{secs:.3f}"]

    filters = []
    if animated and fps > 0 and not preserve_vfr:
        filters.append(f"fps={fps}")
    filters.append("format=rgba")
    if crop_box:
        filters.append(crop_box_filter(crop_box))

    if crop:
        filters.append(
            f"scale={SIZE}:{SIZE}:force_original_aspect_ratio=increase:flags=lanczos,"
            f"crop={SIZE}:{SIZE}"
        )
    else:
        filters.append(
            f"scale={SIZE}:{SIZE}:force_original_aspect_ratio=decrease:flags=lanczos,"
            f"pad={SIZE}:{SIZE}:(ow-iw)/2:(oh-ih)/2:color=black@0"
        )

    # Garantiza SAR 1:1 y presencia del chunk ALPH incluso en entradas cuadradas 1:1 opacas
    filters.append("setsar=1")
    filters.append("drawbox=x=0:y=0:w=1:h=1:color=black@0:t=fill:replace=1")

    vcodec = "libwebp_anim" if (animated and _ffmpeg_has_encoder("libwebp_anim")) else "libwebp"
    est_frames = (fps or 15) * (secs or 1.0)
    comp_level = ("2" if est_frames > 45 else "3") if animated else "4"
    cmd += [
        "-vf", ",".join(filters),
        "-an", "-sn",
        "-c:v", vcodec,
        "-pix_fmt", "yuva420p",
        "-lossless", "0",
        "-compression_level", comp_level,
        "-q:v", str(int(quality)),
    ]
    if animated:
        cmd += ["-loop", "0"]
    else:
        cmd += ["-frames:v", "1"]

    cmd.append(os.path.abspath(dst))
    res = subprocess.run(cmd, capture_output=True, text=True, errors="replace")
    if res.returncode != 0 or not os.path.isfile(dst):
        err = (res.stderr or "").strip()[-1200:]
        sys.exit(f"Error en FFmpeg durante la conversión a WebP:\n{err}")

    if animated:
        normalize_animated_webp(dst, max_seconds=secs if secs > 0 else MAX_SECONDS)

    return os.path.getsize(dst)


def inspect_gif(path):
    """Inspecciona un archivo GIF generado y verifica dimensiones, fotogramas, duración y bucle."""
    try:
        with open(path, "rb") as f:
            data = f.read()
    except OSError:
        return None
    if len(data) < 14 or data[:6] not in (b"GIF87a", b"GIF89a"):
        return None

    width, height = struct.unpack("<HH", data[6:10])
    netscape_idx = data.find(b"NETSCAPE2.0")
    loop_count = None
    if netscape_idx >= 0 and netscape_idx + 16 <= len(data):
        loop_count = struct.unpack("<H", data[netscape_idx + 14:netscape_idx + 16])[0]

    frames = 1
    duration_s = 0.0
    ffprobe_bin = _find_bin("ffprobe") or "ffprobe"
    res = subprocess.run(
        [
            ffprobe_bin, "-v", "error",
            "-select_streams", "v:0",
            "-show_entries", "stream=width,height,nb_frames,duration",
            "-show_entries", "format=duration",
            "-print_format", "json",
            os.path.abspath(path),
        ],
        capture_output=True,
        text=True, errors="replace",
    )
    if res.returncode == 0:
        try:
            info = json.loads(res.stdout or "{}")
            st = (info.get("streams") or [{}])[0]
            frames = int(st.get("nb_frames") or 1)
            duration_s = float(st.get("duration") or info.get("format", {}).get("duration") or 0.0)
        except (ValueError, TypeError, IndexError):
            pass

    return {
        "width": width,
        "height": height,
        "frames": frames,
        "duration_s": duration_s,
        "loop_count": loop_count,
        "size_bytes": len(data),
    }


def encode_gif(
    src,
    in_args,
    dst,
    *,
    animated,
    fps=GIF_FPS,
    secs=MAX_SECONDS,
    start=0.0,
    crop=False,
    fmt_name="",
):
    """Codifica a GIF 512x512 con paleta adaptativa, bordes transparentes y bucle infinito."""
    ffmpeg_bin = _find_bin("ffmpeg") or "ffmpeg"
    seek_after_input = fmt_name in ("webp_anim", "gif", "apng", "ffconcat")

    def _build_base_cmd():
        c = [ffmpeg_bin, "-hide_banner", "-loglevel", "error", "-y"]
        if animated and not seek_after_input:
            if start > 0:
                c += ["-ss", f"{start:.3f}"]
            if secs > 0:
                c += ["-t", f"{secs:.3f}"]
        c += list(in_args) + ["-i", os.path.abspath(src)]
        if animated and seek_after_input:
            if start > 0:
                c += ["-ss", f"{start:.3f}"]
            if secs > 0:
                c += ["-t", f"{secs:.3f}"]
        return c

    base_filters = []
    if animated and fps > 0:
        base_filters.append(f"fps={fps}")
    base_filters.append("format=rgba")

    if crop:
        base_filters.append(
            f"scale={SIZE}:{SIZE}:force_original_aspect_ratio=increase:flags=lanczos,"
            f"crop={SIZE}:{SIZE},setsar=1"
        )
    else:
        base_filters.append(
            f"scale={SIZE}:{SIZE}:force_original_aspect_ratio=decrease:flags=lanczos,"
            f"pad={SIZE}:{SIZE}:(ow-iw)/2:(oh-ih)/2:color=black@0,setsar=1"
        )
    base_vf = ",".join(base_filters)

    # Método 1: Paleta optimizada (preserva transparencia y optimiza colores por rectángulo diferencial)
    palette_vf = (
        f"{base_vf},split[s0][s1];"
        f"[s0]palettegen=max_colors=192:reserve_transparent=1[p];"
        f"[s1][p]paletteuse=dither=none:diff_mode=rectangle:alpha_threshold=128"
    )
    tail_args = ["-loop", "0"] if animated else ["-frames:v", "1"]

    cmd_pal = _build_base_cmd() + ["-vf", palette_vf, "-an", "-sn"] + tail_args + [os.path.abspath(dst)]
    res = subprocess.run(cmd_pal, capture_output=True, text=True, errors="replace")
    if res.returncode == 0 and os.path.isfile(dst) and os.path.getsize(dst) > 0:
        return os.path.getsize(dst)

    # Método 2 (respaldo directo compatible verificado): escala directa con lanczos y -loop 0
    cmd_direct = _build_base_cmd() + ["-vf", base_vf, "-an", "-sn"] + tail_args + [os.path.abspath(dst)]
    res2 = subprocess.run(cmd_direct, capture_output=True, text=True, errors="replace")
    if res2.returncode != 0 or not os.path.isfile(dst):
        err = (res2.stderr or res.stderr or "").strip()[-1200:]
        sys.exit(f"Error en FFmpeg durante la conversión a GIF:\n{err}")

    return os.path.getsize(dst)


def convert_to_gif(
    src_path,
    dst,
    workdir,
    *,
    start=0.0,
    max_duration=MAX_SECONDS,
    crop=False,
    force_static=False,
    source_meta=None,
):
    """Convierte el archivo de origen a GIF 512x512 conservando movimiento, proporción y bucle."""
    max_secs = min(max(float(max_duration), 0.5), MAX_SECONDS)
    if source_meta is None:
        src, in_args, animated, duration, src_fps, fmt_name, _ = inspect_source(
            src_path, workdir, max_seconds=max_secs
        )
    else:
        src, in_args, animated, duration, src_fps, fmt_name, _ = source_meta

    if force_static:
        animated = False

    avail_dur = max(0.0, duration - start) if duration > start else 0.0
    secs = min(avail_dur, max_secs) if avail_dur > 0 else max_secs
    # Usar 15 FPS por defecto para GIF sin aumentar innecesariamente los FPS de origen
    if animated:
        eff_fps = min(GIF_FPS, max(1, int(round(src_fps)))) if src_fps >= 1.0 else GIF_FPS
    else:
        eff_fps = 0

    tmp_gif = os.path.join(workdir, "salida_temp.gif")
    encode_gif(
        src,
        in_args,
        tmp_gif,
        animated=animated,
        fps=eff_fps,
        secs=secs,
        start=start,
        crop=crop,
        fmt_name=fmt_name,
    )
    shutil.move(tmp_gif, dst)
    size = os.path.getsize(dst)
    gif_info = inspect_gif(dst)

    if size >= 1_000_000:
        size_str = f"{size / (1024 * 1024):.2f} MB ({size / 1000:.0f} KB)"
    else:
        size_str = f"{size / 1000:.1f} KB"

    if animated and gif_info:
        real_dur = gif_info["duration_s"] or secs
        real_frames = gif_info["frames"]
        real_fps = real_frames / real_dur if real_dur > 0 else eff_fps
        detalle = f"GIF {eff_fps} fps ({real_fps:.1f} fps prom), {real_frames} frames, {real_dur:.2f} s, loop infinito"
    elif animated:
        detalle = f"GIF {eff_fps} fps, {secs:.2f} s, loop infinito"
    else:
        detalle = "GIF estático"

    print(f"Listo: {dst} | {SIZE}x{SIZE} | {size_str} | {detalle}")


def find_best_quality_for_tier(encode_fn, best_path, trial_path, limit, *, prev_failed_good=False, is_last_tier=False):
    """Busca la mayor calidad cuyo archivo resultante pese menos de `limit` bytes.
    Devuelve `(calidad, tamaño_en_GOOD_Q)` y guarda el mejor archivo en `best_path`.
    """
    if not prev_failed_good:
        size_max = encode_fn(MAX_Q, trial_path)
        if size_max < limit:
            shutil.move(trial_path, best_path)
            return MAX_Q, size_max
        # Si en MAX_Q supera por más de 3.2x el límite, en este mismo nivel difícilmente logrará buena calidad
        if size_max > limit * 3.2 and not is_last_tier:
            size_good = encode_fn(GOOD_Q, trial_path)
            if size_good >= limit:
                return 0, size_good
            shutil.copy2(trial_path, best_path)
            return GOOD_Q, size_good

    size_good = encode_fn(GOOD_Q, trial_path)
    if size_good < limit:
        shutil.copy2(trial_path, best_path)
        lo, hi = GOOD_Q, (GOOD_Q + 25 if prev_failed_good else MAX_Q)
        if prev_failed_good and encode_fn(hi, trial_path) < limit:
            shutil.copy2(trial_path, best_path)
            lo, hi = hi, MAX_Q
        while hi - lo > 6:
            mid = (lo + hi) // 2
            if encode_fn(mid, trial_path) < limit:
                lo = mid
                shutil.copy2(trial_path, best_path)
            else:
                hi = mid
        return lo, size_good

    if not is_last_tier:
        return 0, size_good

    if encode_fn(MIN_Q, trial_path) >= limit:
        return 0, size_good

    shutil.copy2(trial_path, best_path)
    lo, hi = MIN_Q, GOOD_Q
    while hi - lo > 6:
        mid = (lo + hi) // 2
        if encode_fn(mid, trial_path) < limit:
            lo = mid
            shutil.copy2(trial_path, best_path)
        else:
            hi = mid
    return lo, size_good


def convert(
    src_path,
    dst,
    workdir,
    *,
    start=0.0,
    max_duration=MAX_SECONDS,
    crop=False,
    crop_box=None,
    force_static=False,
    source_meta=None,
):
    max_secs = min(max(float(max_duration), 0.5), MAX_SECONDS)
    if source_meta is None:
        src, in_args, animated, duration, src_fps, fmt_name, webp_info = inspect_source(
            src_path, workdir, max_seconds=max_secs
        )
    else:
        src, in_args, animated, duration, src_fps, fmt_name, webp_info = source_meta
    if force_static:
        animated = False

    limit = MAX_BYTES if animated else MAX_BYTES_STATIC

    # Evitar reconversión redundante si la entrada ya es un WebP 512x512 válido para WhatsApp
    if (
        webp_info is not None
        and start <= 0.0
        and not crop
        and not crop_box
        and webp_info["animated"] == animated
        and webp_info["width"] == SIZE
        and webp_info["height"] == SIZE
        and webp_info["has_alpha"]
        and webp_info["size_bytes"] < limit
        and (not animated or (0 < webp_info["duration_s"] <= max_secs))
    ):
        tmp_out = os.path.join(workdir, "directo.webp")
        shutil.copy2(src_path, tmp_out)
        if animated:
            normalize_animated_webp(tmp_out, max_seconds=max_secs)
        shutil.move(tmp_out, dst)
        final_info = inspect_webp(dst) or webp_info
        size = os.path.getsize(dst)
        if animated:
            dur = final_info["duration_s"]
            eff_fps = final_info["frames"] / dur if dur > 0 else src_fps
            detalle = f"{eff_fps:.1f} fps, {final_info['frames']} frames, {dur:.1f} s, optimizado directo, loop infinito"
        else:
            detalle = "estático (optimizado directo)"
        print(f"Listo: {dst} | {SIZE}x{SIZE} | {size / 1000:.1f} KB | {detalle}")
        return

    # Construir niveles efectivos sin duplicar combinaciones (fps, segundos)
    if animated:
        avail_dur = max(0.0, duration - start) if duration > start else 0.0
        tiers = []
        seen = set()
        for idx, (t_fps, t_cap) in enumerate(TIERS):
            cap = min(t_cap, max_secs)
            secs = min(avail_dur, cap) if avail_dur > 0 else cap
            # No interpolar fotogramas artificialmente por encima de los FPS originales
            if src_fps >= 1.0:
                eff_fps = min(t_fps, max(1, int(round(src_fps))))
            else:
                eff_fps = t_fps
            # En el primer nivel, conservar tiempos variables (VFR) en GIF/WebP si ya están <= t_fps
            preserve_vfr = (
                idx == 0
                and fmt_name in ("gif", "webp_anim", "ffconcat")
                and (0 < src_fps <= t_fps)
                and (webp_info is None or webp_info["min_duration_ms"] >= MIN_FRAME_MS)
            )
            key = (eff_fps, round(secs, 2), preserve_vfr)
            if key not in seen:
                seen.add(key)
                tiers.append((eff_fps, secs, preserve_vfr))
    else:
        tiers = [(0, 0.0, False)]

    trial_path = os.path.join(workdir, "prueba.webp")
    tier_best_path = os.path.join(workdir, "tier_best.webp")
    best_overall_path = os.path.join(workdir, "best_overall.webp")
    best = None  # (calidad, fps, segundos)

    prev_failed_good = False
    max_feasible_frames = float("inf")
    for t_idx, (fps, secs, preserve_vfr) in enumerate(tiers):
        is_last = (t_idx == len(tiers) - 1)
        tier_frames = (fps or 15) * (secs or 1.0)
        if animated and not is_last and tier_frames > max_feasible_frames:
            continue
        q, size_good = find_best_quality_for_tier(
            lambda quality, out_p: encode(
                src,
                in_args,
                out_p,
                animated=animated,
                fps=fps,
                secs=secs,
                quality=quality,
                start=start,
                crop=crop,
                crop_box=crop_box,
                fmt_name=fmt_name,
                preserve_vfr=preserve_vfr,
            ),
            tier_best_path,
            trial_path,
            limit,
            prev_failed_good=prev_failed_good,
            is_last_tier=is_last,
        )
        if q and (best is None or q > best[0]):
            best = (q, fps, secs)
            shutil.copy2(tier_best_path, best_overall_path)
        if q >= GOOD_Q:
            break
        prev_failed_good = True
        if animated and size_good > limit:
            max_feasible_frames = min(max_feasible_frames, tier_frames * (limit / size_good) * 1.15)

    if best is None or not os.path.isfile(best_overall_path):
        sys.exit(f"Error: No se logró comprimir el sticker por debajo de {limit // 1000} KB.")

    q, fps, secs = best
    shutil.move(best_overall_path, dst)
    size = os.path.getsize(dst)
    final_info = inspect_webp(dst)

    if animated and final_info:
        real_dur = final_info["duration_s"] or secs
        real_frames = final_info["frames"]
        real_fps = real_frames / real_dur if real_dur > 0 else fps
        detalle = f"{real_fps:.1f} fps, {real_frames} frames, {real_dur:.1f} s, calidad {q}, loop infinito"
    elif animated:
        detalle = f"{fps} fps, {secs:.1f} s, calidad {q}, loop infinito"
    else:
        detalle = f"estático, calidad {q}"

    print(f"Listo: {dst} | {SIZE}x{SIZE} | {size / 1000:.1f} KB | {detalle}")


def _resolve_outputs(output_arg, want_gif, want_both):
    """Determina las rutas de salida (webp_dst, gif_dst) según los argumentos recibidos."""
    if output_arg:
        out_expanded = os.path.expanduser(output_arg)
        base, ext = os.path.splitext(out_expanded)
        ext_low = ext.lower()
        if want_both:
            base_clean = base if ext_low in (".webp", ".gif", ".awebp") else out_expanded
            return base_clean + ".webp", base_clean + ".gif"
        if want_gif or ext_low == ".gif":
            gif_dst = out_expanded if ext_low == ".gif" else (base if ext_low == ".webp" else out_expanded) + ".gif"
            return None, gif_dst
        webp_dst = out_expanded if ext_low == ".webp" else out_expanded + ".webp"
        return webp_dst, None

    if want_both:
        return "sticker.webp", "sticker.gif"
    if want_gif:
        return None, "sticker.gif"
    return "sticker.webp", None


def main():
    ffmpeg_bin, ffprobe_bin = _setup_macos_path()
    ap = argparse.ArgumentParser(
        description="Convierte stickers de TikTok, imágenes, GIFs, AWebP y videos en WebP y/o GIF (512x512)."
    )
    ap.add_argument("url", help="Ruta a un archivo local (PNG, JPG, GIF, MP4, MOV, WebM, WebP, AWebP) o URL de TikTok")
    ap.add_argument("-o", "--output", default=None, help="Archivo de salida (.webp o .gif; por defecto: sticker.webp o sticker.gif)")
    ap.add_argument("--gif", action="store_true", help="Exportar como GIF animado (512x512, 15 FPS máx, bucle infinito)")
    ap.add_argument("--both", action="store_true", help="Generar simultáneamente ambos formatos (.webp y .gif)")
    ap.add_argument("-s", "--start", type=float, default=0.0, help="Segundo de inicio para recortar videos (por defecto: 0)")
    ap.add_argument("-d", "--duration", type=float, default=MAX_SECONDS, help="Duración máxima en segundos (máx. 10)")
    ap.add_argument("--crop", action="store_true", help="Recortar al centro para llenar 512x512 en lugar de añadir margen transparente")
    ap.add_argument("--static", action="store_true", help="Forzar la creación de un sticker estático a partir de una animación/video")
    args = ap.parse_args()

    if not (ffmpeg_bin and ffprobe_bin):
        sys.exit(
            "Error: No se encontraron 'ffmpeg' y 'ffprobe'.\n"
            "Verifica la instalación en /opt/homebrew/opt/ffmpeg-full/bin o ejecuta: brew install ffmpeg"
        )

    webp_dst, gif_dst = _resolve_outputs(args.output, args.gif, args.both)
    for target_dst in (webp_dst, gif_dst):
        if target_dst:
            os.makedirs(os.path.dirname(os.path.abspath(target_dst)), exist_ok=True)

    input_target = os.path.expanduser(args.url)
    with tempfile.TemporaryDirectory() as tmp:
        if os.path.exists(input_target):
            if os.path.isdir(input_target):
                sys.exit(f"Error: '{input_target}' es una carpeta, no un archivo.")
            src = input_target
        elif _looks_like_url(args.url):
            src = download_sticker(args.url, tmp)
        else:
            sys.exit(f"Error: No se encontró el archivo local '{args.url}'.")

        max_secs = min(max(float(args.duration), 0.5), MAX_SECONDS)
        source_meta = inspect_source(src, tmp, max_seconds=max_secs)

        if webp_dst:
            convert(
                src,
                webp_dst,
                tmp,
                start=max(0.0, args.start),
                max_duration=args.duration,
                crop=args.crop,
                force_static=args.static,
                source_meta=source_meta,
            )
        if gif_dst:
            convert_to_gif(
                src,
                gif_dst,
                tmp,
                start=max(0.0, args.start),
                max_duration=args.duration,
                crop=args.crop,
                force_static=args.static,
                source_meta=source_meta,
            )


if __name__ == "__main__":
    main()
