'use strict';
// The phone tools: the phone's screen, apps, music and ringtones, the spyware check, sending a group to an Android phone,
// and removing copied files from an Android phone. The main-process side is tools-main.js.

/// Calls the main process; a failure there comes back as { error } instead of leaving the screen waiting.
const call = (name, arg) => api.call(name, arg).catch((e) => ({ error: String((e && e.message) || e).replace(/^Error invoking remote method '[^']+': (Error: )?/, '') }));

// MARK: on the device screen

/// A PDF with the model, battery health, storage and serial number.
function reportButton() {
  const label = h('button', { class: 'btn', onclick: async () => { const p = await call('report:phone'); label.lastChild.textContent = p && p.error ? 'Not saved. Try Again…' : p ? 'Report saved' : 'Save Phone Report…'; } }, icon('report'), 'Save Phone Report…');
  return label;
}

// MARK: the phone's screen (Android over USB; an iPhone's screen needs a Mac)

function screenView() {
  const canvas = h('canvas', { class: 'screen-canvas' });
  const status = h('div', { class: 'screen-status' }, h('div', { class: 'spinner' }), h('div', {}, 'Waiting for the phone’s screen… unlock it if it is locked.'));
  const wrap = h('div', { class: 'screen-wrap' }, canvas, status);
  const note = h('div', { class: 'dim', style: 'min-height:20px' });
  const recordBtn = h('button', { class: 'btn primary', disabled: true, title: state.pro ? 'Records the phone\'s screen to a movie' : 'Screen recording is part of PortHop Pro; the live view and screenshots are free' }, icon('record'), state.pro ? 'Record' : 'Record (Pro)');
  const shotBtn = h('button', { class: 'btn', disabled: true }, icon('camera'), 'Screenshot');
  const parser = new AnnexB();
  let decoder = null, codec = '', size = null, recorder = null, recordStart = 0, timer = null;
  const g = canvas.getContext('2d');
  const fit = () => {
    if (!size) return;
    const r = wrap.getBoundingClientRect(), scale = Math.min(r.width / size.w, r.height / size.h);
    if (!(scale > 0)) return;
    canvas.style.width = Math.floor(size.w * scale) + 'px';
    canvas.style.height = Math.floor(size.h * scale) + 'px';
  };
  const resize = new ResizeObserver(fit);
  resize.observe(wrap);
  const setLive = () => { status.classList.add('hidden'); recordBtn.disabled = !state.pro; shotBtn.disabled = false; };
  const configure = () => {
    if (decoder) { try { decoder.close(); } catch {} }
    codec = AnnexB.codec(parser.sps);
    decoder = new VideoDecoder({
      output: (frame) => {
        if (!size || size.w !== frame.displayWidth || size.h !== frame.displayHeight) {
          size = { w: frame.displayWidth, h: frame.displayHeight };
          canvas.width = size.w; canvas.height = size.h;
          fit();
          setLive();
        }
        g.drawImage(frame, 0, 0);
        frame.close();
      },
      error: () => { decoder = null; },
    });
    decoder.configure({ codec, optimizeForLatency: true });   // no description: the frames stay in Annex B form
  };
  let t = 0;
  const offData = api.on('screen:data', (chunk) => {
    for (const f of parser.append(new Uint8Array(chunk))) {
      if (f.isKey && (!decoder || decoder.state === 'closed' || AnnexB.codec(parser.sps) !== codec)) configure();
      if (!decoder || decoder.state !== 'configured') continue;
      if (decoder.decodeQueueSize > 8 && !f.isKey) continue;   // fall behind? skip to the next whole picture
      try { decoder.decode(new EncodedVideoChunk({ type: f.isKey ? 'key' : 'delta', timestamp: (t += 33333), data: f.data })); } catch {}
    }
  });
  const offEnd = api.on('screen:end', (why) => { status.classList.remove('hidden'); status.replaceChildren(troubleCard(troubleFor(why, 'adb'), [retryButton('Try Again', deviceID(), () => drawMain(true))])); recordBtn.disabled = true; shotBtn.disabled = true; });
  const stopRecording = () => new Promise((resolve) => {
    if (!recorder) return resolve();
    const r = recorder;
    recorder = null;
    clearInterval(timer);
    r.onstop = async () => {
      const blob = new Blob(r.chunks, { type: r.mimeType });
      const out = await call('screen:save', { data: await blob.arrayBuffer(), ext: r.mimeType.includes('mp4') ? 'mp4' : 'webm' });
      note.textContent = out && !out.error ? 'Recording saved in Videos › PortHop.' : (out && out.error) || 'The recording could not be saved. Check that this PC has room, then record again.';
      recordBtn.replaceChildren(icon('record'), 'Record');
      resolve();
    };
    r.stop();
  });
  recordBtn.onclick = async () => {
    if (recorder) return stopRecording();
    const type = ['video/mp4;codecs=avc1.42E01E', 'video/webm;codecs=vp9', 'video/webm'].find((x) => MediaRecorder.isTypeSupported(x));
    const r = new MediaRecorder(canvas.captureStream(30), { mimeType: type, videoBitsPerSecond: 8e6 });
    r.chunks = [];
    r.ondataavailable = (e) => { if (e.data.size) r.chunks.push(e.data); };
    r.start(1000);
    recorder = r;
    recordStart = Date.now();
    api.call('screen:restart');   // the stream starts again with a whole picture
    const tick = () => { const s = Math.round((Date.now() - recordStart) / 1000); recordBtn.replaceChildren(icon('stop'), `Stop ${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`); };
    tick(); timer = setInterval(tick, 1000);
  };
  shotBtn.onclick = async () => { note.textContent = 'Taking a screenshot…'; const p = await call('screen:shot'); note.textContent = p && !p.error ? 'Screenshot saved in Pictures › PortHop.' : (p && p.error) || 'The phone did not send a screenshot. Unlock it and try again.'; };
  // Click to tap, drag to swipe.
  let down = null;
  canvas.addEventListener('pointerdown', (e) => { down = { x: e.offsetX, y: e.offsetY }; });
  canvas.addEventListener('pointerup', (e) => {
    if (!down || !size) return;
    const w = canvas.clientWidth, hgt = canvas.clientHeight;
    const a = { x: down.x / w, y: down.y / hgt }, b = { x: e.offsetX / w, y: e.offsetY / hgt };
    if (Math.hypot(e.offsetX - down.x, e.offsetY - down.y) < 6) api.call('screen:tap', { x: a.x, y: a.y, w: size.w, h: size.h });
    else api.call('screen:swipe', { x1: a.x, y1: a.y, x2: b.x, y2: b.y, w: size.w, h: size.h });
    down = null;
  });
  const key = (code, ic, label) => h('button', { class: 'btn', title: label, 'aria-label': label, onclick: () => api.call('screen:key', code) }, icon(ic));
  const session = `${Date.now()}-${Math.random()}`;
  onLeave(async () => { resize.disconnect(); offData(); offEnd(); await stopRecording(); api.call('screen:stop', session); if (decoder) { try { decoder.close(); } catch {} } });
  api.call('screen:start', session).then((r) => {
    if (r && r.error) { status.replaceChildren(h('div', {}, r.error)); }
  });
  return viewBox(h('div', { class: 'pad screen-page' },
    pageHead('screen', '#1fa5b8', 'Screen', isAndroid() ? `${state.details.name}, live over USB. Click to tap, drag to swipe.` : state.details.name, isAndroid() ? [key(4, 'back', 'Back'), key(3, 'circle', 'Home'), key(187, 'square', 'Recent apps')] : null, shotBtn, recordBtn),
    wrap, note));
}

// MARK: apps

function appsView() {
  let list = [], search = '';
  const rows = h('div', { class: 'tool-list' }, h('div', { class: 'dim', style: 'padding:14px' }, 'Reading the app list…'));
  const sub = h('div', { class: 'dim' }, 'Reading the app list…');
  const msg = h('div', { class: 'dim', style: 'min-height:20px' });
  const draw = () => {
    const q = search.trim().toLowerCase();
    const shown = q ? list.filter((a) => a.name.toLowerCase().includes(q) || a.id.toLowerCase().includes(q)) : list;
    rows.replaceChildren(...shown.map((a) => h('div', { class: 'tool-row' },
      h('span', { class: 'tile', style: `--c:hsl(${[...a.id].reduce((n, c) => n + c.charCodeAt(0), 0) % 360} 55% 52%)` }, h('b', { style: 'color:#fff' }, a.name.slice(0, 1).toUpperCase())),
      h('div', { class: 'tool-main' }, h('b', {}, a.name), h('small', { class: 'dim' }, a.version ? `${a.id} · ${a.version}` : a.id)),
      a.bytes ? h('span', { class: 'dim' }, bytes(a.bytes)) : null,
      h('button', { class: 'btn', onclick: async () => {
        if (!await confirmBox(`Remove ${a.name}?`, `This deletes ${a.name} and everything it stores on ${state.details.name}. It can't be undone from PortHop.`, 'Remove App and Its Data', true)) return;
        remove(a);
      } }, icon('trash'), 'Remove'))));
    sub.textContent = `${plural(list.length, 'app')} you installed on ${state.details.name}`;
  };
  const remove = async (a) => {
    clearSetback('apps');
    msg.textContent = `Removing ${a.name}…`;
    const r = await call('apps:remove', a.id), why = r && (r.error || r.problem);
    if (r && !why) { list = list.filter((x) => x.id !== a.id); draw(); }
    msg.textContent = !r ? 'Another job is running.' : why ? '' : `Removed ${a.name} and its data.`;
    if (why) stuck('apps', why, { retry: () => pageActs.apps.remove(a) });
  };
  const install = async (file) => {
    clearSetback('apps');
    msg.textContent = file ? 'Installing…' : 'Choose the app file…';
    const r = await call('apps:install', file);
    if (!r) { msg.textContent = ''; return; }
    if (r.list) { list = r.list; draw(); }
    const why = r.error || r.problem;
    msg.textContent = why ? '' : `Installed ${r.name}.`;
    if (why) stuck('apps', why, { retry: () => pageActs.apps.install(r.file) });
  };
  const load = async () => {
    clearSetback('apps', true);
    const r = await call('apps:list');
    list = Array.isArray(r) ? r : [];
    if (!Array.isArray(r)) stuck('apps', 'The app list could not be read.', { cause: isAndroid() ? 'adb' : 'locked', loading: true, retry: () => pageActs.apps.load() });
    draw();
  };
  pageActs.apps = { load, install, remove };
  const offProgress = api.on('apps:progress', (p) => { msg.textContent = `Installing… ${p}%`; });
  onLeave(() => offProgress());
  load();
  return viewBox(h('div', { class: 'pad tool-page' },
    pageHead('app', '#5b5fc7', 'Apps', sub, h('input', { class: 'search', placeholder: 'Search apps', oninput: (e) => { search = e.target.value; draw(); } }),
        h('button', { class: 'btn', title: 'Refresh', 'aria-label': 'Refresh', onclick: load }, icon('refresh')),
        h('button', { class: 'btn primary', onclick: () => install() }, icon('install'), 'Install App…')),
    setbackSlot('apps'), msg, rows,
    h('div', { class: 'dim', style: 'font-size:12.5px' }, isAndroid() ? 'Installs .apk files. Removing an app deletes everything it stores on the phone.'
      : 'Installs .ipa files that are signed for this device: your own builds, ad-hoc and company apps. App Store apps can’t be installed this way. Removing an app deletes everything it stores on the device.')));
}

// MARK: music and ringtones (iPhone)

function musicView() {
  let songs = [], chosen = new Set(), search = '', loaded = false;
  const find = h('input', { class: 'search', placeholder: 'Search songs', oninput: (e) => { search = e.target.value; draw(); } });
  const rows = h('div', { class: 'tool-list' }, h('div', { class: 'dim', style: 'padding:14px' }, 'Reading the music library…'));
  const sub = h('div', { class: 'dim' }, 'Reading the music library…');
  const msg = h('div', { class: 'dim', style: 'min-height:20px' });
  const time = (s) => (s > 0 ? `${Math.floor(s / 60)}:${String(Math.round(s % 60)).padStart(2, '0')}` : '');
  const draw = () => {
    const q = search.trim().toLowerCase();
    const shown = q ? songs.filter((s) => `${s.title} ${s.artist} ${s.album}`.toLowerCase().includes(q)) : songs;
    rows.replaceChildren(...(shown.length || !loaded ? [] : [songs.length ? h('div', { class: 'empty-page' }, h('h2', {}, 'Nothing matches'), h('div', { class: 'dim' }, `No song, artist or album has “${search.trim()}” in it.`), h('button', { class: 'btn', onclick: () => { search = find.value = ''; draw(); } }, 'Clear Search'))
      : h('div', { class: 'empty-page' }, h('h2', {}, `No music on this ${kindWord()}`), h('div', { class: 'dim' }, 'Songs synced from a computer, bought in the iTunes Store, and ringtones show up here.'), h('button', { class: 'btn', onclick: () => load() }, 'Look Again'))]), ...shown.map((s) => h('label', { class: 'tool-row' },
      h('input', { type: 'checkbox', checked: chosen.has(s.id), onchange: (e) => { if (e.target.checked) chosen.add(s.id); else chosen.delete(s.id); } }),
      icon(s.isRingtone ? 'bell' : 'music'),
      h('div', { class: 'tool-main' }, h('b', {}, s.title), h('small', { class: 'dim' }, [s.albumArtist || s.artist, s.album].filter(Boolean).join(' · '))),
      h('span', { class: 'dim' }, !s.onPhone ? 'In the cloud' : s.isProtected ? 'Apple Music' : time(s.seconds)),
      h('span', { class: 'dim', style: 'width:70px;text-align:right' }, s.size ? bytes(s.size) : ''))));
    const tones = songs.filter((s) => s.isRingtone).length;
    sub.textContent = `${plural(songs.length - tones, 'song')} and videos · ${plural(tones, 'ringtone')} on ${state.details.name}`;
  };
  const ids = () => (chosen.size ? [...chosen] : null);
  const stop = h('button', { class: 'btn hidden', onclick: () => api.call('music:stop') }, 'Stop');
  const offProgress = api.on('music:progress', (t) => { msg.textContent = t; stop.classList.remove('hidden'); });
  onLeave(() => offProgress());
  const finish = (text) => { stop.classList.add('hidden'); msg.textContent = text; };
  const load = async () => {
    clearSetback('music', true);
    msg.textContent = 'Reading the music library…';
    const r = await call('music:list'), why = r && (r.error || r.problem);
    songs = (r && r.songs) || []; msg.textContent = ''; loaded = !why;
    if (why) stuck('music', why, { cause: 'locked', loading: true, retry: () => pageActs.music.load() });
    draw();
  };
  // Protected and cloud songs can never be copied; anything else that failed is worth another go.
  const move = async (name, arg) => {
    clearSetback('music'); carryOn('music', null);
    const o = await call(name, arg);
    if (o && o.error) { finish(''); return stuck('music', 'The songs could not be saved there.', { retry: () => pageActs.music.move(name, name === 'music:copy' ? { ids: arg.ids } : arg) }); }
    finish(result(o, o && o.to));
    if (o && o.cancelled) carryOn('music', () => pageActs.music.move(name, { ids: arg.ids, folder: o.folder }));   // what arrived is skipped
    if (o && !o.cancelled && o.again.length) stuck('music', `${plural(o.again.length, 'song')} didn’t come across.`, { retry: () => pageActs.music.move(name, { ids: o.again, folder: o.folder }) });
  };
  pageActs.music = { load, move };
  load();
  const result = (o, to) => (!o ? '' : `${o.cancelled ? 'Stopped. ' : ''}${to ? 'Sent' : 'Copied'} ${count(o.copied)}${o.skipped ? `, ${count(o.skipped)} already there` : ''}`
    + (o.failed.length > o.again.length ? `, ${count(o.failed.length - o.again.length)} can't be copied (protected by Apple Music, or only in the cloud)` : '') + (to ? ` to ${to}.` : '.'));
  return viewBox(h('div', { class: 'pad tool-page' },
    pageHead('music', '#d6457f', 'Music & Ringtones', sub, find, h('button', { class: 'btn', title: 'Read the music library again', 'aria-label': 'Refresh', onclick: () => load() }, icon('refresh')),
        h('button', { class: 'btn', onclick: () => ringtoneSheet() }, icon('bell'), 'Make a Ringtone…')),
    h('div', { class: 'tool-actions', style: 'justify-content:flex-start' },
      h('button', { class: 'btn primary', onclick: () => move('music:copy', { ids: null }) }, icon('down'), 'Copy All to PC…'),
      h('button', { class: 'btn', onclick: () => { if (chosen.size) move('music:copy', { ids: ids() }); else msg.textContent = 'Tick the songs to copy first.'; } }, 'Copy Ticked…'),
      state.peer ? h('button', { class: 'btn', onclick: () => move('music:send', { ids: ids() }) }, icon('send'), `Send to ${state.peer.name}`) : null,
      stop, carryOnSlot('music')),
    setbackSlot('music'), msg, rows,
    h('div', { class: 'dim', style: 'font-size:12.5px' }, 'Copies songs synced from a computer or bought in the iTunes Store, and ringtones. Apple Music downloads play only in the Music app, and songs not downloaded to the device stay in the cloud; both are listed but not copied. Adding music to it needs Apple Devices or iTunes.')));
}

function ringtoneSheet() {
  let buffer = null, duration = 0, name = '';
  const note = h('div', { class: 'dim', style: 'min-height:20px' });
  const startIn = h('input', { type: 'range', min: 0, max: 0, step: 0.5, value: 0, style: 'width:100%' });
  const lenIn = h('input', { type: 'range', min: 5, max: 40, step: 1, value: 30, style: 'width:100%' });
  const startText = h('div', {}), lenText = h('div', {});
  const fmt = (s) => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, '0')}`;
  const sync = () => { startText.textContent = `Starts at ${fmt(Number(startIn.value))} of ${fmt(duration)}`; lenText.textContent = `Lasts ${lenIn.value} seconds`; };
  startIn.oninput = sync; lenIn.oninput = sync;
  const toPhone = h('input', { type: 'checkbox', checked: true });
  const target = isAndroid() ? state.details.name : state.peer ? state.peer.name : null;
  const file = h('input', { type: 'file', accept: 'audio/*,video/*', onchange: async (e) => {
    const f = e.target.files[0];
    if (!f) return;
    name = f.name.replace(/\.[^.]+$/, '') + ' ringtone';
    buffer = await f.arrayBuffer();
    try {
      duration = (await new AudioContext().decodeAudioData(buffer.slice(0))).duration;
      startIn.max = Math.max(0, duration - 1); lenIn.max = Math.min(40, Math.max(5, Math.floor(duration)));
      note.textContent = '';
    } catch { buffer = null; note.textContent = `“${f.name}” can’t be read as a sound file. Songs protected by Apple Music can’t be used. Choose another file.`; }
    sync();
  } });
  const save = h('button', { class: 'btn primary', onclick: async () => {
    if (!buffer) { note.textContent = 'Choose a song or sound file first.'; return; }
    save.disabled = true; note.textContent = 'Making the ringtone…';
    try {
      const bytesOut = await makeRingtoneBytes(buffer.slice(0), Number(startIn.value), Number(lenIn.value));
      const r = await api.call('music:saveTone', { data: bytesOut.buffer, name, toAndroid: !!target && toPhone.checked });
      if (r) {
        closeModal();
        lastCopyNote = r.sent ? 'Ringtone saved, and put on the Android phone: pick it in Settings › Sound › Ringtone.'
          : 'Ringtone saved. To put it on an iPhone, drag it onto the iPhone in Apple Devices (or iTunes › Tones), then pick it in Settings › Sounds & Haptics.';
        updateLive();
        return;
      }
      note.textContent = '';
    } catch { note.textContent = 'The ringtone could not be made from this file. Try again, or choose another song.'; }
    save.disabled = false;
  } }, 'Save Ringtone…');
  openModal(h('div', { class: 'sheet' }, h('h2', {}, 'Make a Ringtone'),
    h('div', { class: 'dim' }, 'Pick a song or sound file on this PC (songs from your device can be copied over first). Ringtones are up to 40 seconds.'),
    file, startText, startIn, lenText, lenIn,
    target ? h('label', {}, toPhone, `Also put it on ${target}`) : null, note,
    h('div', { class: 'foot' }, h('button', { class: 'btn', onclick: closeModal }, 'Cancel'), save)));
  sync();
}

// MARK: spyware check

function spywareView() {
  const sourcesBox = h('div', {}), checkBox = h('div', {}), resultBox = h('div', {});
  const msg = h('span', { class: 'dim' });
  const stop = h('button', { class: 'btn hidden', onclick: () => api.call('spy:stop') }, 'Stop');
  const checkNow = h('button', { class: 'btn primary', onclick: () => run(pw.value || null) }, icon('shield'), 'Check Now');
  const pw = h('input', { class: 'search hidden', type: 'password', placeholder: 'Backup password', style: 'width:240px;margin:0' });
  const drawSources = (list) => {
    const total = list.reduce((n, s) => n + (s.count || 0), 0);
    const newest = list.map((s) => s.updated).filter(Boolean).sort().pop();
    sourcesBox.replaceChildren(list.length
      ? h('div', {}, h('div', { class: 'dim' }, `${count(total)} indicators from ${plural(list.length, 'investigation')}${newest ? `, updated ${new Date(newest).toLocaleDateString()}` : ''}`),
        h('div', { class: 'chips', style: 'margin-top:8px' }, list.map((s) => h('span', { class: 'chip' }, s.name.replace(' Indicators of Compromise', '')))))
      : h('div', { class: 'dim' }, 'None yet. Download the public list (about 2 MB from GitHub), or add a file an investigator sent you.'));
  };
  const drawCheck = async () => {
    if (isAndroid()) { checkBox.replaceChildren(h('div', { class: 'dim' }, 'Reads the installed apps, the programs running now, and which apps have powerful access.')); return; }
    const got = await call('spy:backup'), b = got && !got.error ? got : null;
    checkBox.replaceChildren(b ? h('div', { class: 'dim' }, `Reads the backup made ${new Date(b.date).toLocaleString()}${b.encrypted ? ' (encrypted)' : ''}. For the most complete check, make an encrypted backup first: it includes more.`)
      : h('div', { class: 'dim' }, `There is no backup of ${state.details.name} yet. The check reads a backup, so make one first. `, h('a', { href: '#', onclick: (e) => { e.preventDefault(); go('nav_backup'); } }, 'Go to Backups')));
  };
  const show = (r) => {
    const rep = r.report;
    resultBox.replaceChildren(h('div', { class: 'card wide spy-result' },
      h('div', { class: 'tool-head' }, h('div', { style: 'display:flex;gap:12px;align-items:center' },
        h('span', { class: 'spy-ic ' + (rep.findings.length ? 'bad' : 'ok') }, icon(rep.findings.length ? 'warn' : 'shield')),
        h('div', {}, h('h2', { style: 'margin:0' }, rep.findings.length ? `${rep.findings.length} match${rep.findings.length === 1 ? '' : 'es'} with known spyware` : 'No known spyware found'),
          h('div', { class: 'dim' }, rep.findings.length ? 'A match can be a false alarm, but take it seriously and get expert help.'
            : `Checked against ${count(rep.indicatorCount)} indicators. This finds only spyware that has been publicly documented.`))),
      h('button', { class: 'btn', onclick: () => api.call('spy:save') }, icon('down'), 'Save Report…')),
      rep.findings.map((f) => h('div', { class: 'spy-row' }, icon('warn'), h('div', {}, h('b', {}, f.found),
        h('small', { class: 'dim' }, `${f.area} · linked to ${f.indicator.malware} (${f.indicator.source})${f.when ? ' · ' + f.when : ''}`)))),
      rep.findings.length ? h('div', { style: 'display:flex;gap:14px;margin-top:8px' },
        h('a', { href: '#', onclick: (e) => { e.preventDefault(); api.call('open:link', 'https://securitylab.amnesty.org/get-help/'); } }, 'Amnesty Security Lab'),
        h('a', { href: '#', onclick: (e) => { e.preventDefault(); api.call('open:link', 'https://www.accessnow.org/help/'); } }, 'Access Now Helpline')) : null,
      rep.warnings.map((w) => h('div', { class: 'note' }, w)),
      rep.review.map((g) => h('div', { style: 'margin-top:10px' }, h('b', {}, g.title), h('div', { class: 'dim' }, g.detail + ' Check you recognise each one.'),
        h('div', { style: 'font-family:Consolas,monospace;font-size:12.5px;margin-top:4px' }, g.apps.join(', ')))),
      h('div', { class: 'dim', style: 'font-size:12.5px;margin-top:10px' }, `Checked: ${rep.checked.join(', ')}.` + (rep.missing.length ? ` Not available: ${rep.missing.join(', ')}.` : ''))));
  };
  const run = async (password) => {
    clearSetback('spy');
    msg.textContent = isAndroid() ? `Checking ${state.details.name}…` : 'Reading the backup…';
    stop.classList.remove('hidden'); checkNow.disabled = true;
    const r = await call('spy:check', { password });
    stop.classList.add('hidden'); checkNow.disabled = false;
    if (r && r.stopped) { msg.textContent = 'Stopped. Nothing was checked completely.'; return; }
    pw.classList.toggle('hidden', !(r && r.needsPassword));
    const why = r && !r.report && !r.needsPassword && (r.error || r.message);
    msg.textContent = why || (r && r.report) ? '' : (r && r.message) || '';
    if (why) stuck('spy', why, { cause: isAndroid() ? 'adb' : 'backup', retry: () => pageActs.spy.run(password) });
    if (r && r.report) show(r);
  };
  const fetchLatest = async () => {
    clearSetback('spy');
    msg.textContent = 'Downloading the latest indicator files…';
    const r = await call('spy:download'), why = r.error || r.problem;
    if (r.sources) drawSources(r.sources);
    msg.textContent = why ? '' : 'Indicators updated.';
    if (why) stuck('spy', why, { cause: 'internet', needsDevice: false, retry: () => pageActs.spy.fetchLatest() });
  };
  pageActs.spy = { run, fetchLatest };
  api.call('spy:sources').then(drawSources);
  drawCheck();
  pw.addEventListener('keydown', (e) => { if (e.key === 'Enter' && pw.value) run(pw.value); });
  return viewBox(h('div', { class: 'scroll' }, h('div', { class: 'pad', style: 'max-width:980px' },
    pageHead('shield', '#2fae5f', 'Spyware Check', isAndroid() ? 'Checked live over USB. Nothing is installed or changed on the phone.' : `Checked through the newest backup, so nothing on the ${kindWord()} is touched.`),
    h('div', { class: 'dim' }, 'Looks for traces of known spyware: the websites, programs, accounts and apps that investigators at Amnesty International, Citizen Lab and others have published for Pegasus, Predator, stalkerware and more.'),
    h('div', { class: 'cards' },
      h('div', { class: 'card wide' }, h('div', { class: 'tool-head' }, h('h3', { style: 'margin:0' }, 'Known spyware indicators'),
        h('div', { class: 'tool-actions' },
          h('button', { class: 'btn', onclick: async () => { const r = await call('spy:add'); if (r) { if (r.sources) drawSources(r.sources); msg.textContent = r.error || r.problem || 'Added.'; } } }, icon('plus'), 'Add File…'),
          h('button', { class: 'btn', onclick: async (e) => { const b = e.currentTarget; b.disabled = true; await fetchLatest(); b.disabled = false; } }, icon('down'), 'Download Latest'))),
      sourcesBox, h('div', { class: 'dim', style: 'font-size:12.5px;margin-top:8px' }, 'From the Mobile Verification Toolkit project’s public index. Downloaded only when you ask; nothing about you or your phone is sent.')),
      h('div', { class: 'card wide' }, h('h3', {}, `Check ${state.details.name}`), checkBox,
        h('div', { style: 'display:flex;gap:10px;align-items:center;margin-top:10px;flex-wrap:wrap' }, pw,
          checkNow, stop, msg))),
    setbackSlot('spy'), resultBox)));
}

// MARK: an iPhone group straight to the Android phone plugged in next to it

function androidTargetCard(piles) {
  const el = h('div', { class: 'dest android-dest', title: 'Photos and videos go into the phone’s DCIM › PortHop folder, where its Gallery shows them.' },
    h('span', { class: 'dest-ic' }, icon('phone')),
    h('div', { class: 'dest-text' }, h('b', {}, state.peer.name), h('small', { 'data-text': 'Android phone · drop a group here' }, 'Android phone · drop a group here')),
    h('span', { class: 'dest-arrow' }, icon('send')));
  el.addEventListener('dragover', (e) => { if (e.dataTransfer.types.includes('text/porthop-pile')) { e.preventDefault(); el.classList.add('targeted'); } });
  el.addEventListener('dragleave', () => el.classList.remove('targeted'));
  el.addEventListener('drop', (e) => {
    e.preventDefault(); el.classList.remove('targeted');
    const p = piles.find((x) => x.id === e.dataTransfer.getData('text/porthop-pile'));
    if (p && !p.path) androidSheet(p, el);
  });
  el.addEventListener('click', () => popover(el, [[null, `Send to ${state.peer.name}`], ...piles.filter((p) => !p.path).map((p) => [p.title, p.icon, () => androidSheet(p, el), p.count != null ? count(p.count) : null])]));
  return el;
}

function androidSheet(p, el) {
  if (live.export) return;
  const pileEl = document.querySelector(`.pile[data-pile="${CSS.escape(p.id)}"]`);
  const query = { album: p.id, filter: 'all', search: '', sort: 'date', ascending: false };
  const opt = { convertHEIC: true, includeLiveVideo: false, setDates: true, subfolder: 'flat', useOriginalNames: false, removeLocation: false };
  const check = (key, text) => h('label', {}, h('input', { type: 'checkbox', checked: opt[key], onchange: (e) => (opt[key] = e.target.checked) }), text);
  openModal(h('div', { class: 'sheet' }, h('h2', {}, `Send ${plural(p.count || 0, 'item')} from ${p.title} to ${state.peer.name}`),
    h('div', { class: 'dim' }, `Into DCIM › PortHop › ${p.title.replace(/[\\/:*?"<>|]/g, '-')} on the phone, where its Gallery and Google Photos find them. Nothing is removed from your ${kindWord()}.`),
    check('convertHEIC', 'Convert HEIC photos to JPEG (every Android phone can show JPEG)'), check('includeLiveVideo', 'Include the short video of each Live Photo'),
    check('removeLocation', 'Remove location from the copies'),
    h('div', { class: 'foot' }, h('button', { class: 'btn', onclick: closeModal }, 'Cancel'),
      h('button', { class: 'btn primary', onclick: async function send() {
        closeModal();
        const deviceId = deviceID();
        pendingFlight = pileEl && el ? [pileEl, el] : null;
        live.export = { copied: 0, skipped: 0, failed: 0, total: p.count || 0, bytesDone: 0, bytesTotal: 0, bytesPerSecond: 0 };
        live.destName = state.peer.name; live.destPath = null;
        updateLive(); launchFlight();
        let s;
        try { s = await call('hop:android', { query, ids: null, options: opt, albumName: p.title }); } finally { live.export = null; updateLive(); }
        if (!s) return;
        const problems = s.error || s.sendFailures.length + s.failures.length;
        if (s.error) { openModal(h('div', { class: 'sheet' }, h('h2', {}, 'Nothing was sent'), troubleCard(troubleFor(s.error), [retryButton('Try Again', deviceId, send)]), h('div', { class: 'foot' }, h('button', { class: 'btn', onclick: closeModal }, 'Close')))); return; }
        const stat = (v, label) => h('div', { class: 'stat' }, h('b', {}, count(v)), h('small', {}, label));
        openModal(h('div', { class: 'sheet' }, h('h2', {}, s.cancelled ? 'Stopped' : s.sendFailures.length || s.failures.length ? 'Sent, with problems' : 'Sent'),
          h('div', { class: 'dim' }, `To ${s.sentTo}.`),
          h('div', { class: 'stats' }, stat(s.sentCount, 'sent'), stat(s.sentAlready, 'already on the phone'), stat(s.failures.length + s.sendFailures.length, 'could not be sent')),
          s.failures.length ? h('div', { class: 'fails' }, s.failures.slice(0, 200).map((f) => h('div', {}, `${f.filename} — ${f.reason}`))) : null,
          s.sendFailures.length && !s.cancelled ? troubleCard(makeTrouble('adb', '', 'phone', state.isWindows ? 'PC' : 'Mac'), [retryButton('Try Again', deviceId, send)]) : null,
          h('div', { class: 'foot' }, (s.cancelled || problems) && !(s.sendFailures.length && !s.cancelled) ? retryButton(s.cancelled ? 'Carry On Sending' : 'Try Again', deviceId, send) : null,
            h('button', { class: 'btn' + (problems || s.cancelled ? '' : ' primary'), onclick: closeModal }, 'Done'))));
      } }, icon('send'), 'Send'))));
}

// MARK: removing what was copied from an Android phone

function removeCopiedButton() {
  if (!isAndroid() || !state.androidCopied) return null;
  const remove = async () => {
    const deviceId = deviceID(), r = await call('android:removeCopied');
    lastCopyNote = r && !r.error && !r.left ? r.removed ? `Removed ${plural(r.removed, 'file')} from the phone (only ones whose copy matched).`
      : 'Nothing was removed: no copy on this PC matches the phone’s files. Copy the folder again, then remove.' : '';
    updateLive();
    if (r && r.removed && selection === 'nav_files') pageActs.files.again();
    if (!r || (!r.error && !r.left)) return;
    openModal(h('div', { class: 'sheet' }, h('h2', {}, r.removed ? 'Some files are still on the phone' : 'Nothing was removed'),
      troubleCard(troubleFor(r.error || `Removed ${count(r.removed)} of ${count(r.removed + r.left)} files. The phone kept the rest.`, 'adb'), [retryButton('Try Again', deviceId, () => { closeModal(); remove(); })]),
      h('div', { class: 'foot' }, h('button', { class: 'btn', onclick: closeModal }, 'Close'))));
  };
  return h('button', { class: 'btn', title: 'Removes the copied files from the phone, only where the copy on this PC is complete', onclick: async (e) => {
    const button = e.currentTarget;
    if (!await confirmBox(`Remove the copied files from ${state.details.name}?`, 'Each file is checked against its copy on this PC first; files whose copy is missing or incomplete stay on the phone. Removed files can’t be brought back by PortHop.', 'Remove from Phone', true)) return;
    button.disabled = true;
    await remove();
    button.disabled = false;
  } }, icon('trash'), 'Remove from Phone…');
}
