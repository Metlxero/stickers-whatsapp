#!/usr/bin/env python3
"""Abre la copia instalada, convierte un video y una foto y comprueba el resultado.

Uso, con el Python que trae la copia: PYTHON tests/prueba_instalacion.py CARPETA_INSTALADA
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request

DEST = os.path.abspath(sys.argv[1])
sys.path.insert(0, DEST)
import sticker  # noqa: E402  (la copia instalada)

PORT = "8031"
BASE = f"http://localhost:{PORT}"


def request(path, data=None):
    with urllib.request.urlopen(BASE + path, data=data, timeout=120) as r:
        return r.read()


def post(path, data):
    return json.loads(request(path, data))


def info(path):
    out = subprocess.run([sticker._find_bin("ffprobe"), "-v", "error", "-print_format", "json",
                          "-show_streams", "-show_format", path], capture_output=True, check=True).stdout
    data = json.loads(out)
    return {s["codec_type"] for s in data["streams"]}, float(data["format"].get("duration") or 0)


def check(ok, text):
    print("bien " if ok else "FALLA", text, flush=True)
    if not ok:
        raise SystemExit(1)


def main():
    for name in ("ffmpeg", "ffprobe", "yt-dlp"):
        path = sticker._find_bin(name) or ""
        check(path.startswith(DEST), f"{name} es el instalado: {path}")
    version = subprocess.run([sticker._find_bin("yt-dlp"), "--version"], capture_output=True, text=True)
    check(version.returncode == 0, f"yt-dlp arranca: {version.stdout.strip()}")

    tmp = tempfile.mkdtemp(prefix="prueba ñ ")   # con espacio y ñ, como muchos usuarios de Windows
    video, photo = os.path.join(tmp, "vídeo.mp4"), os.path.join(tmp, "foto.png")
    ffmpeg = [sticker._find_bin("ffmpeg"), "-loglevel", "error", "-y", "-f", "lavfi"]
    subprocess.run([*ffmpeg, "-i", "testsrc2=s=360x640:r=30:d=8", "-f", "lavfi", "-i", "sine=440:d=8",
                    "-pix_fmt", "yuv420p", "-c:a", "aac", video], check=True)
    subprocess.run([*ffmpeg, "-i", "testsrc2=s=400x300", "-frames:v", "1", photo], check=True)

    env = {**os.environ, "PORT": PORT, "NO_OPEN": "1"}
    cmd = ["cmd", "/c", "abrir.bat"] if os.name == "nt" else [sys.executable, "web.py"]
    app = subprocess.Popen(cmd, cwd=DEST, env=env, stdin=subprocess.DEVNULL)
    try:
        for _ in range(60):
            try:
                request("/api/status")
                break
            except OSError:
                time.sleep(0.5)
        for path in ("/", "/app.js", "/style.css", "/icono.ico"):
            check(request(path), f"responde {path}")

        def upload(path):
            with open(path, "rb") as f:
                return post("/api/upload?name=" + urllib.parse.quote(os.path.basename(path)), f.read())["id"]

        def save(item, file):
            target = os.path.join(tmp, file)
            with open(target, "wb") as f:
                f.write(request(f"/api/items/{item}/{file}"))
            return target

        crop = {"x": 0, "y": 0.25, "w": 1, "h": 0.5}
        item = upload(video)
        made = post(f"/api/items/{item}/make", json.dumps({"start": 1, "end": 7, "crop": crop}).encode())
        path = save(item, made["sticker"]["file"])
        check(os.path.getsize(path) <= 500 * 1024, f"sticker animado de {os.path.getsize(path) // 1024} KB")
        kinds, seconds = info(save(item, made["video"]["file"]))
        check(kinds == {"video", "audio"} and 5.8 < seconds < 6.3, f"video con sonido de {seconds:.1f} s")

        item = upload(photo)
        made = post(f"/api/items/{item}/make", json.dumps({"start": 0, "end": 0, "crop": None}).encode())
        path = save(item, made["sticker"]["file"])
        check(os.path.getsize(path) <= 100 * 1024, f"sticker fijo de {os.path.getsize(path) // 1024} KB")
    finally:
        if os.name == "nt":
            subprocess.run(["taskkill", "/F", "/T", "/PID", str(app.pid)], capture_output=True)
        else:
            app.terminate()
        app.wait(20)
        shutil.rmtree(tmp, ignore_errors=True)
    print("Todo bien.")


if __name__ == "__main__":
    main()
