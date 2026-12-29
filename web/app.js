'use strict';
const $ = (id) => document.getElementById(id);
const MAX = 10, MIN = 0.5;
const video = $('video'), image = $('image'), box = $('box');

let item = null;          // lo que devolvió el servidor
let start = 0, end = 0;   // fragmento, en segundos
let crop = null;          // {x, y, w, h} en fracciones; siempre existe mientras hay algo abierto
let square = false;       // mantener el recorte cuadrado
let still = false;        // imagen fija con sonido
let frame = 0;            // segundo del fotograma elegido
let grabbing = false;     // esperando a que el video llegue a ese fotograma
let looping = false;
let loadToken = 0;        // descarta respuestas de una carga anterior

const clamp = (v, lo, hi) => Math.min(Math.max(v, lo), hi);
const secs = (v) => v.toLocaleString('es', { maximumFractionDigits: 1 });
const kb = (b) => b < 1e6 ? `${Math.round(b / 1000)} KB` : `${(b / 1e6).toLocaleString('es', { maximumFractionDigits: 1 })} MB`;
const fileUrl = (name) => `/api/items/${item.id}/${name}`;

function say(id, text, error = false) {
  $(id).textContent = text;
  $(id).classList.toggle('error', error);
}

async function post(url, body) {
  let res;
  try {
    res = await fetch(url, { method: 'POST', body });
  } catch {
    throw new Error('No hay conexión con el programa. Comprueba que siga abierto en Terminal.');
  }
  const data = await res.json();
  if (!res.ok) throw new Error(data.error);
  return data;
}

/* Entrada */
async function load(request, message) {
  const token = ++loadToken;
  $('intake').classList.add('busy');
  say('intake-status', message);
  try {
    const data = await request();
    if (token !== loadToken) return;
    say('intake-status', '');
    openEditor(data);
  } catch (e) {
    if (token === loadToken) say('intake-status', e.message, true);
  } finally {
    if (token === loadToken) $('intake').classList.remove('busy');
  }
}

function loadFile(file) {
  if (!file || $('intake').classList.contains('busy')) return;
  if (file.size > 500 * 1024 * 1024) return say('intake-status', 'El archivo supera los 500 MB.', true);
  load(() => post(`/api/upload?name=${encodeURIComponent(file.name)}`, file), 'Abriendo el archivo…');
}

$('link-form').addEventListener('submit', (e) => {
  e.preventDefault();
  if ($('intake').classList.contains('busy')) return;
  const url = $('link').value.trim();
  if (!url) {
    say('intake-status', 'Pega primero un enlace de TikTok.', true);
    return $('link').focus();
  }
  load(() => post('/api/link', JSON.stringify({ url })), 'Trayendo el video de TikTok…');
});

$('file').addEventListener('change', (e) => { loadFile(e.target.files[0]); e.target.value = ''; });
addEventListener('dragover', (e) => { e.preventDefault(); $('drop').classList.add('over'); });
addEventListener('dragleave', (e) => { if (!e.relatedTarget) $('drop').classList.remove('over'); });
addEventListener('drop', (e) => {
  e.preventDefault();
  $('drop').classList.remove('over');
  if (!$('intake').hidden) loadFile(e.dataTransfer.files[0]);
});

$('reset').addEventListener('click', () => {
  stop();
  video.removeAttribute('src'); video.load();
  for (const id of ['out-video', 'out-sound']) { $(id).removeAttribute('src'); $(id).load(); }
  for (const id of ['editor', 'results', 'reset']) $(id).hidden = true;
  $('intake').hidden = false;
  $('link').value = '';
  $('link').focus();
});

function openEditor(data) {
  item = data;
  $('intake').hidden = true;
  $('results').hidden = true;
  $('editor').hidden = $('reset').hidden = false;
  $('author').textContent = data.author ? `Video de @${data.author} en TikTok` : '';
  say('make-status', '');

  video.hidden = $('trim').hidden = $('motion').hidden = !data.animated;
  image.hidden = data.animated;
  if (data.animated) {
    video.src = fileUrl('vista');
    $('strip').style.backgroundImage = `url(${fileUrl('tira')})`;
    for (const id of ['r-start', 'r-end', 'n-start', 'n-end', 'frame']) $(id).max = data.duration;
    start = 0;
    end = Math.min(data.duration, MAX);
    drawTrim();
    document.querySelector('[name=motion][value=video]').checked = true;
    setStill(false);
  } else {
    $('still').hidden = true;
    image.src = fileUrl('vista');
  }
  resetCrop();
}

/* Fragmento: mover un extremo arrastra el otro si hace falta */
function setStart(v) {
  const min = Math.min(MIN, item.duration);
  start = clamp(v, 0, item.duration - min);
  end = clamp(end, start + min, Math.min(start + MAX, item.duration));
  drawTrim(); seek(start);
}
function setEnd(v) {
  const min = Math.min(MIN, item.duration);
  end = clamp(v, min, item.duration);
  start = clamp(start, Math.max(0, end - MAX), end - min);
  drawTrim(); seek(looping ? start : end);
}
function drawTrim() {
  const pct = (v) => `${v / item.duration * 100}%`;
  $('r-start').value = start; $('r-end').value = end;
  $('r-start').setAttribute('aria-valuetext', `${secs(start)} segundos`);
  $('r-end').setAttribute('aria-valuetext', `${secs(end)} segundos`);
  $('n-start').value = start.toFixed(1); $('n-end').value = end.toFixed(1);
  $('shade-l').style.width = pct(start);
  $('shade-r').style.width = pct(item.duration - end);
  $('window').style.left = pct(start);
  $('window').style.width = pct(end - start);
  $('length').textContent = `${secs(end - start)} s`;
}
function seek(t) {
  if (still && !looping) return;   // el lienzo ya muestra el fotograma elegido
  video.currentTime = Math.min(t, Math.max(0, item.duration - 0.05));
}
$('r-start').addEventListener('input', (e) => setStart(+e.target.value));
$('r-end').addEventListener('input', (e) => setEnd(+e.target.value));
$('n-start').addEventListener('change', (e) => setStart(+e.target.value || 0));
$('n-end').addEventListener('change', (e) => setEnd(+e.target.value || 0));

/* Imagen fija: un lienzo tapa el video, que sigue debajo para dar el sonido */
function setStill(on) {
  stop();
  still = on;
  $('frame-row').hidden = !on;
  $('still').hidden = true;
  $('trim-title').textContent = on ? 'Sonido' : 'Fragmento';
  $('trim-note').textContent = on || !item.audio ? 'Máximo 10 segundos.'
    : 'Máximo 10 segundos. Al crear el sticker con sonido, WhatsApp puede dejar solo 5.';
  $('play').hidden = on && !item.audio;
  if (on) setFrame(video.currentTime);
}
function setFrame(t) {
  stop();
  frame = clamp(t, 0, Math.max(0, item.duration - 0.05));
  $('frame').value = frame;
  $('frame').setAttribute('aria-valuetext', `segundo ${secs(frame)}`);
  $('still').hidden = true;
  grabbing = true;
  if (Math.abs(video.currentTime - frame) < 0.001 && !video.seeking && video.readyState >= 2) grab();
  else video.currentTime = frame;
}
function grab() {
  if (!still || !grabbing || Math.abs(video.currentTime - frame) > 0.05) return;
  const canvas = $('still');
  canvas.width = video.videoWidth;
  canvas.height = video.videoHeight;
  canvas.getContext('2d').drawImage(video, 0, 0);
  canvas.hidden = grabbing = false;
}
video.addEventListener('seeked', grab);
$('frame').addEventListener('input', (e) => setFrame(+e.target.value));
for (const radio of document.querySelectorAll('[name=motion]')) {
  radio.addEventListener('change', () => setStill(radio.value === 'still'));
}

/* Reproducir solo el fragmento, en bucle */
function stop() {
  looping = false;
  video.pause();
  $('play').textContent = 'Reproducir fragmento';
}
$('play').addEventListener('click', async () => {
  if (looping) return stop();
  if (still && grabbing) return;
  looping = true;
  $('play').textContent = 'Pausar';
  seek(start);
  try { await video.play(); } catch { stop(); }
  requestAnimationFrame(tick);
});
function tick() {
  if (!looping) return;
  if (video.currentTime >= end || video.currentTime < start - 0.3 || video.ended) {
    seek(start);
    if (video.paused) video.play().catch(stop);
  }
  requestAnimationFrame(tick);
}
function drawHead() {
  if (item?.animated) $('head').style.left = `${clamp(video.currentTime / item.duration, 0, 1) * 100}%`;
  requestAnimationFrame(drawHead);
}
requestAnimationFrame(drawHead);

/* Recorte de la imagen */
const SMALLEST = 0.08;   // lado mínimo, respecto al lado corto de la imagen
const isFull = () => crop.w > 0.999 && crop.h > 0.999;

function resetCrop() {
  square = false;
  document.querySelector('[name=shape][value=free]').checked = true;
  crop = { x: 0, y: 0, w: 1, h: 1 };
  drawCrop();
}
function drawCrop() {
  for (const [prop, v] of [['left', crop.x], ['top', crop.y], ['width', crop.w], ['height', crop.h]]) {
    box.style[prop] = `${v * 100}%`;
  }
  $('full').disabled = isFull();
}
function moveCrop(from, dx, dy) {
  crop = { ...from, x: clamp(from.x + dx, 0, 1 - from.w), y: clamp(from.y + dy, 0, 1 - from.h) };
  drawCrop();
}
/* dirX y dirY dicen qué borde se mueve: -1 izquierda o arriba, 1 derecha o abajo, 0 ninguno */
function resizeCrop(from, dirX, dirY, dx, dy) {
  const { width: W, height: H } = item, min = Math.min(W, H) * SMALLEST;
  let l = from.x * W, t = from.y * H, r = l + from.w * W, b = t + from.h * H;
  dx *= W; dy *= H;
  if (square) {
    const grow = Math.max(dirX ? dirX * dx : -Infinity, dirY ? dirY * dy : -Infinity);
    const room = Math.min(dirX < 0 ? r : dirX > 0 ? W - l : W, dirY < 0 ? b : dirY > 0 ? H - t : H);
    const side = clamp(r - l + grow, min, room);
    l = dirX < 0 ? r - side : dirX > 0 ? l : clamp((l + r - side) / 2, 0, W - side);
    t = dirY < 0 ? b - side : dirY > 0 ? t : clamp((t + b - side) / 2, 0, H - side);
    r = l + side; b = t + side;
  } else {
    if (dirX < 0) l = clamp(l + dx, 0, r - min);
    if (dirX > 0) r = clamp(r + dx, l + min, W);
    if (dirY < 0) t = clamp(t + dy, 0, b - min);
    if (dirY > 0) b = clamp(b + dy, t + min, H);
  }
  crop = { x: l / W, y: t / H, w: (r - l) / W, h: (b - t) / H };
  drawCrop();
}
/* El mayor cuadrado que cabe dentro del recorte actual */
function makeSquare() {
  const w = crop.w * item.width, h = crop.h * item.height, side = Math.min(w, h);
  crop = {
    x: crop.x + (w - side) / 2 / item.width, y: crop.y + (h - side) / 2 / item.height,
    w: side / item.width, h: side / item.height,
  };
  drawCrop();
}
for (const radio of document.querySelectorAll('[name=shape]')) {
  radio.addEventListener('change', () => {
    square = radio.value === 'square';
    if (square) makeSquare();
  });
}
$('full').addEventListener('click', resetCrop);

const direction = (el) => el.dataset.dir?.split(',').map(Number);
box.addEventListener('pointerdown', (e) => {
  if (e.button) return;
  const dir = direction(e.target), from = { ...crop }, px = e.clientX, py = e.clientY;
  const stage = $('stage').getBoundingClientRect();
  e.target.setPointerCapture(e.pointerId);
  e.target.onpointermove = (m) => {
    const dx = (m.clientX - px) / stage.width, dy = (m.clientY - py) / stage.height;
    if (dir) resizeCrop(from, ...dir, dx, dy); else moveCrop(from, dx, dy);
  };
  e.target.onlostpointercapture = () => { e.target.onpointermove = null; };
});
box.addEventListener('keydown', (e) => {
  const step = e.shiftKey ? 0.05 : 0.01;
  const move = { ArrowLeft: [-step, 0], ArrowRight: [step, 0], ArrowUp: [0, -step], ArrowDown: [0, step] }[e.key];
  if (!move) return;
  const dir = direction(e.target);
  if (dir) resizeCrop({ ...crop }, ...dir, ...move); else moveCrop({ ...crop }, ...move);
  e.preventDefault();
});

/* Crear */
$('make').addEventListener('click', async () => {
  const current = item, asked = end - start;
  stop();
  $('make').disabled = $('reset').disabled = true;
  say('make-status', still ? 'Creando el sticker…' : 'Creando el sticker. Los fragmentos largos tardan más…');
  try {
    const out = await post(`/api/items/${current.id}/make`, JSON.stringify({ start, end, crop: isFull() ? null : crop, still, frame }));
    say('make-status', '');
    showResults(out, asked);
  } catch (e) {
    say('make-status', e.message, true);
  } finally {
    $('make').disabled = $('reset').disabled = false;
  }
});

function showResults({ sticker, video: clip, photo, sound }, asked) {
  $('results').hidden = false;
  $('out-sticker').src = fileUrl(sticker.file);
  $('sticker-info').textContent = !sticker.animated ? kb(sticker.bytes)
    : `${kb(sticker.bytes)}, ${secs(sticker.seconds)} segundos` + (sticker.seconds < asked - 0.3
      ? `. Pediste ${secs(asked)}, pero no cabían en los 500 KB de WhatsApp. Un fragmento más corto o un recorte ayudan.` : '');
  offer('sticker', sticker.file, 'sticker.webp', 'image/webp');
  $('video-card').hidden = !clip;
  $('parts-card').hidden = !(photo && sound);
  $('no-audio').hidden = !!clip || !item.animated;
  if (clip) {
    $('out-video').src = fileUrl(clip.file);
    $('video-title').textContent = photo ? 'Video de imagen fija con sonido' : 'Video con sonido';
    $('video-info').textContent = `${kb(clip.bytes)}, ${secs(asked)} segundos`;
    offer('video', clip.file, photo ? 'imagen-con-sonido.mp4' : 'sticker-con-sonido.mp4', 'video/mp4');
  }
  if (photo && sound) {
    $('out-photo').src = fileUrl(photo.file);
    $('out-sound').src = fileUrl(sound.file);
    offer('photo', photo.file, 'foto-sticker.png', 'image/png');
    offer('sound', sound.file, 'sonido-sticker.m4a', 'audio/mp4');
  }
  $('results-title').focus({ preventScroll: true });
  $('results').scrollIntoView({ behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
}

/* Descargar, o compartir (AirDrop en Safari) si el navegador lo permite */
async function offer(kind, name, filename, type) {
  const url = fileUrl(name), link = $(`dl-${kind}`), share = $(`sh-${kind}`);
  link.href = url;
  link.download = filename;
  share.hidden = true;
  const file = new File([await (await fetch(url)).blob()], filename, { type });
  if (link.getAttribute('href') !== url || !navigator.canShare?.({ files: [file] })) return;
  share.hidden = false;
  share.onclick = () => navigator.share({ files: [file] }).catch(() => {});
}
