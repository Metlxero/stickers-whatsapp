'use strict';
const $ = (id) => document.getElementById(id);
const MAX = 10, MIN = 0.5;
const video = $('video'), image = $('image'), box = $('box');

let item = null;          // lo que devolvió el servidor
let start = 0, end = 0;   // fragmento, en segundos
let crop = null;          // {x, y, w, h} en fracciones de la imagen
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
  $('out-video').removeAttribute('src'); $('out-video').load();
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

  video.hidden = $('trim').hidden = !data.animated;
  image.hidden = data.animated;
  if (data.animated) {
    video.src = fileUrl('vista');
    $('strip').style.backgroundImage = `url(${fileUrl('tira')})`;
    for (const id of ['r-start', 'r-end', 'n-start', 'n-end']) $(id).max = data.duration;
    start = 0;
    end = Math.min(data.duration, MAX);
    drawTrim();
  } else {
    image.src = fileUrl('vista');
  }
  crop = null;
  $('size').value = 100;
  document.querySelector('[name=frame][value=fit]').checked = true;
  drawCrop();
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
  video.currentTime = Math.min(t, Math.max(0, item.duration - 0.05));
}
$('r-start').addEventListener('input', (e) => setStart(+e.target.value));
$('r-end').addEventListener('input', (e) => setEnd(+e.target.value));
$('n-start').addEventListener('change', (e) => setStart(+e.target.value || 0));
$('n-end').addEventListener('change', (e) => setEnd(+e.target.value || 0));

/* Reproducir solo el fragmento, en bucle */
function stop() {
  looping = false;
  video.pause();
  $('play').textContent = 'Reproducir fragmento';
}
$('play').addEventListener('click', async () => {
  if (looping) return stop();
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

/* Encuadre */
function sizeCrop(percent, cx = 0.5, cy = 0.5) {
  const side = Math.min(item.width, item.height) * percent / 100;
  const w = side / item.width, h = side / item.height;
  crop = { w, h, x: clamp(cx - w / 2, 0, 1 - w), y: clamp(cy - h / 2, 0, 1 - h) };
}
function drawCrop() {
  box.hidden = $('size-row').hidden = !crop;
  if (!crop) return;
  for (const [prop, v] of [['left', crop.x], ['top', crop.y], ['width', crop.w], ['height', crop.h]]) {
    box.style[prop] = `${v * 100}%`;
  }
  $('size').setAttribute('aria-valuetext', `${$('size').value} por ciento`);
}
function moveCrop(x, y) {
  crop.x = clamp(x, 0, 1 - crop.w);
  crop.y = clamp(y, 0, 1 - crop.h);
  drawCrop();
}
function resize(percent) {
  $('size').value = percent;
  sizeCrop(+$('size').value, crop.x + crop.w / 2, crop.y + crop.h / 2);
  drawCrop();
}
for (const radio of document.querySelectorAll('[name=frame]')) {
  radio.addEventListener('change', () => {
    if (radio.value === 'crop') sizeCrop(+$('size').value); else crop = null;
    drawCrop();
  });
}
$('size').addEventListener('input', (e) => resize(e.target.value));
box.addEventListener('pointerdown', (e) => {
  const stage = $('stage').getBoundingClientRect();
  const from = { px: e.clientX, py: e.clientY, x: crop.x, y: crop.y };
  box.setPointerCapture(e.pointerId);
  box.onpointermove = (m) => moveCrop(from.x + (m.clientX - from.px) / stage.width, from.y + (m.clientY - from.py) / stage.height);
  box.onlostpointercapture = () => { box.onpointermove = null; };
});
box.addEventListener('keydown', (e) => {
  const step = e.shiftKey ? 0.05 : 0.01;
  const move = { ArrowLeft: [-step, 0], ArrowRight: [step, 0], ArrowUp: [0, -step], ArrowDown: [0, step] }[e.key];
  if (move) moveCrop(crop.x + move[0], crop.y + move[1]);
  else if (e.key === '+') resize(+$('size').value + 2);
  else if (e.key === '-') resize(+$('size').value - 2);
  else return;
  e.preventDefault();
});

/* Crear */
$('make').addEventListener('click', async () => {
  const current = item, asked = end - start;
  stop();
  $('make').disabled = $('reset').disabled = true;
  say('make-status', 'Creando el sticker. Los fragmentos largos tardan más…');
  try {
    const out = await post(`/api/items/${current.id}/make`, JSON.stringify({ start, end, crop }));
    say('make-status', '');
    showResults(out, asked);
  } catch (e) {
    say('make-status', e.message, true);
  } finally {
    $('make').disabled = $('reset').disabled = false;
  }
});

function showResults({ sticker, video: clip }, asked) {
  $('results').hidden = false;
  $('out-sticker').src = fileUrl(sticker.file);
  $('sticker-info').textContent = !sticker.animated ? kb(sticker.bytes)
    : `${kb(sticker.bytes)}, ${secs(sticker.seconds)} segundos` + (sticker.seconds < asked - 0.3
      ? `. Pediste ${secs(asked)}, pero no cabían en los 500 KB de WhatsApp. Un fragmento más corto o un recorte ayudan.` : '');
  offer('sticker', sticker.file, 'sticker.webp', 'image/webp');
  $('video-card').hidden = !clip;
  $('no-audio').hidden = !!clip || !sticker.animated;
  if (clip) {
    $('out-video').src = fileUrl(clip.file);
    $('video-info').textContent = kb(clip.bytes);
    offer('video', clip.file, 'sticker-con-sonido.mp4', 'video/mp4');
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
