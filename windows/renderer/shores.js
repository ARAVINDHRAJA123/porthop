'use strict';
// Shores, the home screen: groups on the left, places on the right, the channel between.

// MARK: shores

function shoresView() {
  const s = state;
  const piles = isAndroid()
    ? ANDROID_FOLDERS.map(([title, ic, p]) => ({ id: 'android:' + p, title, icon: ic, color: '#5a8cff', path: p }))
    : SMART_ORDER.map((id) => s.smart.find((a) => a.id === id)).filter((a) => a && (a.count || a.id === 'smart_hidden'))
      .map((a) => ({ id: a.id, title: a.title, icon: SMART_ICONS[a.id][0], color: SMART_ICONS[a.id][1], count: a.count, bytes: a.bytes, thumbs: a.thumbs, blur: a.id === 'smart_hidden' }));
  const albums = isAndroid()
    ? (s.androidAlbums || []).map((a) => ({ id: 'android:' + a.path, title: a.name, icon: 'album', color: '#5aa2ff', count: a.count, bytes: a.bytes, path: a.path, compact: true }))
    : s.user.map((a) => ({ id: a.id, title: a.title, icon: 'album', color: '#5aa2ff', count: a.count, bytes: a.bytes, compact: true }));
  const people = isAndroid() ? [] : (s.people || []).map((a) => ({ id: a.id, title: a.title, icon: 'person', color: '#b07cff', count: a.count, bytes: a.bytes, compact: true }));
  const all = [...piles, ...albums, ...people];

  const left = h('div', { class: 'shore' },
    deviceHero(),
    h('div', { class: 'label' }, isAndroid() ? `Folders on your ${kindWord()}` : `On your ${kindWord()}`),
    h('div', { class: 'piles' }, piles.map(pileCard)),
    isAndroid() ? h('button', { class: 'btn', style: 'align-self:flex-start', onclick: () => go('nav_files') }, icon('folder'), 'Browse all storage') : null,
    albums.length ? [h('div', { class: 'label' }, 'Your albums'), h('div', { class: 'piles' }, albums.map(pileCard))] : null,
    people.length ? [h('div', { class: 'label' }, 'People'), h('div', { class: 'piles' }, people.map(pileCard))] : null,
    s.apps.length ? [h('div', { class: 'label' }, 'Send files to apps'), h('div', { class: 'chips' }, s.apps.map((a) => h('button', { class: 'chip', onclick: () => go('app:' + a.id) }, a.name)))] : null,
    h('div', { class: 'hint' }, isAndroid() ? 'Drop files here to send them to the Download folder.'
      : `Click a group to look inside. Drag it across to copy it.${s.apps.length ? ' Drop files here to send them to an app.' : ''}`));
  left.addEventListener('dragover', (e) => { if ((e.dataTransfer.types.includes('Files') || e.dataTransfer.types.includes('text/porthop-folder')) && (isAndroid() || s.apps.length)) { e.preventDefault(); left.classList.add('drop'); } });
  left.addEventListener('dragleave', (e) => { if (!left.contains(e.relatedTarget)) left.classList.remove('drop'); });
  left.addEventListener('drop', (e) => {
    left.classList.remove('drop');
    const folder = e.dataTransfer.getData('text/porthop-folder');
    if (folder) { e.preventDefault(); sendFolder(folder, left.querySelector('.label')); return; }
    if (!e.dataTransfer.files.length) return;
    e.preventDefault();
    const paths = [...e.dataTransfer.files].map((f) => api.pathOf(f)).filter(Boolean);
    if (!paths.length) return;
    if (isAndroid()) sendFiles(paths, null);
    else if (s.apps.length === 1) sendFiles(paths, s.apps[0].id);
    else popover(left.querySelector('.label'), [[null, `Send ${plural(paths.length, 'item')} to which app?`], ...s.apps.map((a) => [a.name, 'app', () => sendFiles(paths, a.id)])]);
  });

  const destList = h('div', { class: 'dests' }, h('div', { class: 'dim', style: 'padding:8px 2px' }, 'Looking for drives…'));
  const driveSlot = h('div', { class: 'drive-slot' });
  const destLabel = h('div', { class: 'label' }, 'Hop them to');
  const right = h('div', { class: 'shore' },
    driveSlot,
    destLabel,
    destList,
    h('button', { class: 'choose', onclick: async () => { const p = await api.call('pick:folder', 'Choose a folder or drive'); if (p) { destCache = await api.call('dest:remember', p); fill(); } } },
      icon('plus'), 'Choose another folder…'),
    isAndroid() ? null : hopsBlock(),
    isAndroid() ? null : [h('div', { class: 'label', style: 'margin-top:8px' }, 'Keep a full copy'), backupsCard()]);
  const fill = () => {
    // Relay: with a drive plugged in too, it gets its own side, and copies to it go through this computer.
    const drive = s.device ? destCache.find((d) => d.kind === 'drive') : null;
    relayDrive = drive || null;
    driveSlot.replaceChildren(...(drive ? [h('div', { class: 'label' }, `Through ${hostWord()} to`), driveShore(drive, all, refill)] : []));
    destLabel.textContent = drive ? `Or keep them on ${hostWord()}` : 'Hop them to';
    destList.replaceChildren(...(s.peer && !isAndroid() ? [androidTargetCard(all)] : []), ...destCache.filter((d) => d !== drive).map((d) => destCard(d, all)));
    updateLive();
  };
  const refill = async () => { destCache = await api.call('destinations'); fill(); };
  pageActs.shores = { fill: () => { if (right.isConnected && !live.export) fill(); } };
  api.call('destinations').then((d) => { destCache = d; fill(); });

  return viewBox(h('div', { class: 'shores' }, left, channelView(), right));
}

function deviceHero() {
  const d = state.details, used = d.totalBytes > 0 ? (d.totalBytes - d.freeBytes) / d.totalBytes : 0;
  return h('button', { class: 'hero-card', title: 'Battery health, storage and device details', onclick: () => go('nav_device') },
    h('span', { class: 'hero-ic' }, icon('phone')),
    h('div', { class: 'hero-text' }, h('b', {}, d.name), h('small', {}, `${d.modelName} · ${d.osName} ${d.osVersion} · ${state.device.isNetwork ? 'Wi-Fi' : 'USB'}`),
      d.totalBytes > 0 ? [h('div', { class: 'bar' }, h('i', { style: `width:${Math.round(used * 100)}%` })), h('small', { class: 'faint' }, `${bytes(d.freeBytes)} free of ${bytes(d.totalBytes)}`)] : null),
    d.battery != null ? h('div', { class: 'hero-ring' }, ring(d.battery / 100, d.battery + '%', '', d.battery < 20 ? 'var(--red)' : 'var(--green)')) : null);
}

function pileCard(p) {
  const el = h('div', { class: 'pile' + (p.compact ? ' compact' : ''), draggable: true, title: p.path || 'Click to look inside. Drag onto a place on the right to copy everything in it.',
    onclick: () => (p.path ? (pendingFolder = p.path, go('nav_files')) : go(p.id)) },
    p.compact ? h('span', { class: 'ph-ic sm' }, icon(p.icon)) : photoCover(p.thumbs, p.icon, p.blur),
    h('div', { class: 'pile-text' }, p.compact ? null : (p.thumbs && p.thumbs.length ? h('span', { class: 'pile-ic' }, icon(p.icon)) : null), h('div', {}, h('div', { class: 'pile-name' }, p.title),
      h('div', { class: 'pile-sub' }, p.count != null ? `${plural(p.count, 'item')} · ${bytes(p.bytes)}` : (p.path || '').replace('/sdcard/', 'Storage › ')))));
  el.style.setProperty('--c', p.color);
  el.dataset.pile = p.id;
  el.addEventListener('dragstart', (e) => { e.dataTransfer.setData('text/porthop-pile', p.id); e.dataTransfer.effectAllowed = 'copy'; });
  return el;
}

function destCard(d, piles) {
  const sub = [d.free ? `${bytes(d.free)} free` : null, d.detail].filter(Boolean).join(' · ');
  const small = h('small', {}, sub);
  small.dataset.text = sub;
  const el = h('div', { class: 'dest', title: d.path },
    h('span', { class: 'dest-ic', style: `--c:${d.kind === 'drive' ? '#f0883e' : d.kind === 'recent' ? 'var(--md-primary)' : '#2ba8c4'}` }, icon(d.kind === 'drive' ? 'drive' : d.kind === 'recent' ? 'folder' : 'photo')),
    h('div', { class: 'dest-text' }, h('b', {}, d.name), small, h('div', { class: 'dest-bar' }, h('i'))),
    d.isFAT ? h('span', { class: 'tag-warn' }, 'FAT32: 4 GB limit') : h('span', { class: 'dest-arrow' }, icon('down')));
  el.dataset.dest = d.id;
  el.dataset.path = d.path;
  el.addEventListener('dragover', (e) => { if (e.dataTransfer.types.includes('text/porthop-pile')) { e.preventDefault(); el.classList.add('targeted'); } });
  el.addEventListener('dragleave', () => el.classList.remove('targeted'));
  el.addEventListener('drop', (e) => {
    e.preventDefault(); el.classList.remove('targeted');
    const p = piles.find((x) => x.id === e.dataTransfer.getData('text/porthop-pile'));
    if (p) hop(p, d, el);
  });
  el.addEventListener('click', () => popover(el, [[null, `Copy to ${d.name}`], ...piles.map((p) => [p.title, p.icon, () => hop(p, d, el), p.count != null ? count(p.count) : null]),
    '-', ['Show in folder', 'folder', () => api.call('reveal', d.path)],
    ...(d.kind === 'drive' && !live.export ? [[`Eject ${d.name}`, 'eject', () => ejectDrive(d)]] : [])]));
  return el;
}

function backupsCard() {
  const card = h('div', { class: 'card backups' },
    h('button', { class: 'row-btn', onclick: () => go('nav_backup') }, tile('clock', '#ffb547'),
      h('div', { style: 'flex:1;min-width:0' }, h('b', {}, `Back up ${state.details.name}`), h('small', { class: 'dim', id: 'bk-detail' }, 'Looking for backups…')), icon('arrow')));
  api.call('backup:list').then((list) => {
    const latest = list.find((b) => b.mine);
    const el = card.querySelector('#bk-detail');
    if (el) el.textContent = latest && latest.date ? `Last backup ${new Date(latest.date).toLocaleDateString()}${latest.encrypted ? ' · encrypted' : ''}` : 'Not backed up to this PC yet';
    if (list.length) card.append(h('div', { class: 'faint', style: 'font-size:12px;margin:10px 0 6px' }, latest ? 'Look inside your latest backup' : `Look inside the backup of ${list[0].deviceName}`),
      h('div', { class: 'chips' }, DATA_KINDS.map(([k, t]) => h('button', { class: 'chip', onclick: () => go('bk:' + k) }, t))));
  });
  return card;
}

function channelView() {
  const body = h('div', { class: 'chan-body' });
  const el = h('div', { class: 'channel' },
    h('div', { class: 'arc' }, h('span', { html: '<svg class="a-one" viewBox="0 0 200 110"><path d="M20 88 Q100 -60 180 88" fill="none" stroke="currentColor" stroke-width="2.5" stroke-dasharray="1 9" stroke-linecap="round"/></svg>'
        + '<svg class="a-two" viewBox="0 0 200 110"><path d="M20 88 Q48 -10 76 88 M124 88 Q152 -10 180 88" fill="none" stroke="currentColor" stroke-width="2.5" stroke-dasharray="1 9" stroke-linecap="round"/></svg>', style: 'display:contents' }),
      h('i', { class: 'hopper' }), h('i', { class: 'hopper' }), h('i', { class: 'hopper' }),
      h('span', { class: 'arc-end a' }, icon('phone')), h('span', { class: 'arc-end b' }, icon('folder')), h('span', { class: 'arc-end b2' }, icon('drive')),
      h('div', { class: 'station' }, h('i', {}, icon('laptop')), h('b', {}, hostWord().replace(/^this/, 'This')), h('small', {}, 'passes it on'))), body);
  let mode = null, refs = null;
  const render = () => {
    if (!el.isConnected && el.dataset.drawn) { liveViews.delete(render); return; }
    el.dataset.drawn = '1';
    const p = live.export;
    const relay = !!relayDrive && (!p || onDrive(live.destPath, relayDrive));
    el.classList.toggle('active', !!p);
    el.classList.toggle('relay', relay);
    if (p) {
      if (mode !== 'export') {
        mode = 'export';
        refs = { title: h('b', { class: 'chan-title' }), count: h('div', { class: 'chan-count' }), wave: wavyBar(200), detail: h('div', { class: 'dim chan-detail' }) };
        body.replaceChildren(refs.title, refs.count, refs.wave.el, refs.detail,
          h('button', { class: 'btn', onclick: (e) => { e.currentTarget.disabled = true; e.currentTarget.textContent = 'Stopping…'; api.call('export:stop'); } }, 'Stop'));
      }
      refs.title.textContent = relay ? `Hopping to ${onDrive(live.destPath, relayDrive) && !destCache.some((d) => d.path === live.destPath) ? relayDrive.name : live.destName} through ${hostWord()}` : `Hopping to ${live.destName}`;
      refs.count.textContent = `${count(Math.min(p.total, p.copied + p.skipped + p.failed + (p.inFlight || 0)))} of ${count(p.total)}`;
      refs.wave.set(frac(p));
      refs.detail.textContent = progressText(p);
    } else {
      mode = 'idle';
      body.replaceChildren(h('b', { class: 'chan-lead' }, 'Drag a group across'),
        h('div', { class: 'dim' }, `or click a place on the right and pick what to copy. Nothing is removed from your ${kindWord()}.`),
        relay ? h('div', { class: 'dim' }, `Copies to ${relayDrive.name} go through ${hostWord()} and straight onto the drive. Nothing is kept on ${hostWord()}.`) : null,
        state.lastHop ? h('div', { class: 'faint', style: 'margin-top:8px' }, `Last hop: ${state.lastHop}`) : null,
        lastCopy ? h('div', { style: 'display:flex;flex-wrap:wrap;gap:8px;justify-content:center;align-items:center;margin-top:6px' },
          stoppedShort(lastCopy.s) ? h('button', { class: 'btn', disabled: deviceID() !== lastCopy.how.deviceId, onclick: () => lastCopy.how.again() }, icon('refresh'), 'Carry On') : null,
          h('button', { class: 'link', onclick: () => showSummary(lastCopy.s, lastCopy.how) }, 'See What Was Copied')) : null,
        lastCopyNote ? h('div', { class: 'faint', style: 'margin-top:6px' }, lastCopyNote) : null, removeCopiedButton());
    }
  };
  render();
  liveViews.add(render);
  return el;
}

/// Saved hops: one click copies whatever is new in that group to that folder.
function hopsBlock() {
  const box = h('div', { class: 'hops' });
  const draw = async () => {
    const list = await api.call('presets:list');
    box.replaceChildren(...(list.length ? [h('div', { class: 'label', style: 'margin-top:8px' }, 'Your hops'), ...list.map((p) => {
      const ready = p.onDevice && p.reachable;
      return h('div', { class: 'hop-row' },
        h('span', { class: 'tile big shape-cookie6' }, icon(p.auto ? 'bolt' : 'refresh')),
        h('div', { class: 'hop-text' }, h('b', {}, p.name),
          h('small', {}, !p.onDevice ? `Not on this ${kindWord()}` : !p.reachable ? 'Folder not connected' : `${count(p.count)} items · ${p.auto ? 'runs when plugged in' : "copies only what's new"}`)),
        h('button', { class: 'tb-btn' + (p.auto ? ' on' : ''), title: p.auto ? 'Runs by itself when this device is plugged in. Click to stop that.' : 'Run by itself whenever this device is plugged in',
          onclick: async () => { if (!state.pro) { go('nav_pro'); return; } await api.call('presets:setAuto', { id: p.id, on: !p.auto }); draw(); } }, icon('bolt')),
        h('button', { class: 'tb-btn', title: 'Rename, change the folder or remove this hop', 'aria-label': `More for ${p.name}`, onclick: (e) => popover(e.currentTarget, [
          ['Rename…', 'note', async () => { const name = await promptBox('Rename This Hop', 'The name shown under Your hops.', 'Name', 'Rename', p.name); if (name) { await api.call('presets:rename', { id: p.id, name }); draw(); } }],
          ['Change Folder…', 'swap', async () => { const to = await api.call('pick:folder', 'Choose where this hop copies to'); if (to) { await api.call('presets:move', { id: p.id, dest: to }); draw(); } }],
          ['Show Folder', 'folder', () => api.call('reveal', p.dest)], '-',
          ['Remove This Hop', 'trash', async () => { await api.call('presets:delete', p.id); draw(); }]]) }, icon('dots')),
        h('button', { class: 'btn primary', disabled: !ready || !!live.export, title: 'Hop now', onclick: () =>
          runExport({ title: p.title }, { album: p.albumID, filter: 'all', search: '', sort: 'date', ascending: false }, null, p.dest, { ...p.options, skipExisting: true, albumName: p.title }) }, icon('arrow')));
    })] : []));
  };
  draw();
  return box;
}

/// Material 3 Expressive's wavy progress bar: a moving wave for what is done, a flat track for what is left.
let wavyId = 0;
function wavyBar(W) {
  const id = 'wv' + (++wavyId);
  let d = 'M-24 7';
  for (let x = -24; x < W + 24; x += 24) d += ' q 6 -6 12 0 t 12 0';
  const el = h('span', { style: 'display:contents', html: `<svg class="wavy" style="width:${W}px;height:14px" viewBox="0 0 ${W} 14"><defs><clipPath id="${id}"><rect x="0" y="0" width="0" height="14"/></clipPath></defs><g clip-path="url(#${id})"><path class="wv-wave" d="${d}"/></g><line class="wv-track" x1="0" y1="7" x2="${W - 2}" y2="7"/><circle class="wv-stop" cx="${W - 2}" cy="7" r="2"/></svg>` });
  const svg = el.firstChild, rect = svg.querySelector('rect'), line = svg.querySelector('line');
  return {
    el: svg,
    set(f) {
      const x = Math.max(0, Math.min(1, f)) * W;
      rect.setAttribute('width', x.toFixed(1));
      line.setAttribute('x1', Math.min(W - 2, x + 8).toFixed(1));
      line.style.display = x + 8 >= W - 2 ? 'none' : '';
    },
  };
}
let lastCopyNote = '';

// MARK: ejecting

const ejectTrouble = (err) => troubleFor(err, /still running/.test(err) ? 'busy' : /no longer/.test(err) ? 'drive' : 'eject');
/// Ejects a drive from a menu, and says how it went.
async function ejectDrive(d) {
  const err = await api.call('drive:eject', d.id);
  if (err) { const t = ejectTrouble(err); askAgain('The drive is still in use', t.why, () => ejectDrive(d), t.cause); return; }
  lastCopyNote = `Safe to unplug ${d.name}.`;
  destCache = await api.call('destinations');
  if (pageActs.shores) pageActs.shores.fill();
  updateLive();
}
/// The button after a copy: ejects the drive the copies are on, then says it can be unplugged.
function ejectButton(d, gone = () => {}) {
  const el = h('span', { class: 'eject' });
  const btn = h('button', { class: 'btn idle-only', disabled: !!live.export, onclick: async () => {
    btn.disabled = true; btn.lastChild.textContent = 'Ejecting…';
    const err = await api.call('drive:eject', d.id);
    btn.disabled = false; btn.lastChild.textContent = `Eject ${d.name}`;
    if (err) return el.replaceChildren(troubleCard(ejectTrouble(err), [h('button', { class: 'btn', onclick: () => { el.replaceChildren(btn); btn.click(); } }, icon('refresh'), 'Try Again')], () => el.replaceChildren(btn)));
    el.replaceChildren(h('span', { style: 'display:inline-flex;gap:7px;align-items:center;color:var(--green)' }, icon('check'), `Safe to unplug ${d.name}`));
    gone();
    destCache = await api.call('destinations');
    if (pageActs.shores) pageActs.shores.fill();
  } }, icon('eject'), h('span', {}, `Eject ${d.name}`));
  el.append(btn);
  return el;
}

// MARK: relay

let relayDrive = null;
const hostWord = () => (state.isWindows ? 'this PC' : 'this Mac');
const onDrive = (p, d) => !!(p && d && (p === d.id || p.startsWith(d.id.replace(/[\\/]$/, '') + (d.id.includes('\\') ? '\\' : '/'))));
const joinPath = (root, name) => root.replace(/[\\/]$/, '') + (root.includes('\\') ? '\\' : '/') + name;

/// The drive's side of Shores: where new copies go, the folders already on it, a backup, and Eject.
function driveShore(d, piles, refill) {
  const root = d.id;
  const note = h('div', { class: 'drive-note' });
  const eject = h('button', { class: 'btn idle-only', title: `Eject ${d.name} so it can be unplugged`, disabled: !!live.export, onclick: async () => {
    eject.disabled = true; eject.lastChild.textContent = 'Ejecting…';
    const err = await api.call('drive:eject', root);
    if (!err) return refill();
    eject.disabled = false; eject.lastChild.textContent = 'Eject';
    note.replaceChildren(troubleCard(ejectTrouble(err), [h('button', { class: 'btn', onclick: () => { note.replaceChildren(); eject.click(); } }, icon('refresh'), 'Try Again')], () => note.replaceChildren()));
  } }, icon('eject'), 'Eject');
  const folderName = d.path.split(/[\\/]/).filter(Boolean).pop();
  const tileEl = destCard({ ...d, kind: 'recent', name: folderName, detail: 'New copies go here', free: null }, piles);
  const rows = h('div', { class: 'frows' });
  const box = h('div', { class: 'card drive-shore' },
    h('div', { class: 'drive-head' }, h('span', { class: 'dest-ic', style: '--c:#f0883e' }, icon('drive')),
      h('div', { class: 'drive-text' }, h('b', {}, d.name), h('small', {}, [d.free ? `${bytes(d.free)} free` : null, d.detail].filter(Boolean).join(' · '))), eject),
    note, tileEl, rows,
    isAndroid() ? null : backupRow(d));
  api.call('drive:folders', root).then((list) => {
    if (!list.length) return;
    const canSend = isAndroid() || state.apps.length > 0;
    rows.replaceChildren(h('div', { class: 'label' }, `Already on ${d.name}`), ...list.map((f) => {
      const send = h('button', { class: 'btn' + (canSend ? ' idle-only' : ''), disabled: !canSend || !!live.export, title: canSend ? (isAndroid() ? `Send this folder to the Download folder on your ${kindWord()}` : `Send this folder to an app on your ${kindWord()} that takes files`)
        : `No app on this ${kindWord()} takes files over USB, so there is nowhere to send it.`, onclick: () => sendFolder(f.path, send) }, icon('back'), 'Send');
      const row = h('div', { class: 'frow', draggable: canSend, title: f.path }, icon('folder'),
        h('div', { class: 'frow-text' }, h('b', {}, f.name), h('small', {}, plural(f.items, 'item'))), send);
      row.addEventListener('dragstart', (e) => { e.dataTransfer.setData('text/porthop-folder', f.path); e.dataTransfer.effectAllowed = 'copy'; });
      return row;
    }), h('div', { class: 'faint', style: 'font-size:11px' }, `Drag a folder onto your ${kindWord()} on the left, or press Send.`));
  });
  return box;
}

function backupRow(d) {
  const here = onDrive(state.backupFolder, d);
  return h('button', { class: 'row-btn drive-backup', onclick: async () => {
    if (!here) await api.call('backup:folder', joinPath(d.id, 'Phone Backups'));
    go('nav_backup');
  } }, tile('clock', '#ffb547'),
    h('div', { style: 'flex:1;min-width:0' }, h('b', {}, `Back up to ${d.name}…`), h('small', { class: 'dim' }, here ? 'Backups already go here. Opens Backup.' : 'Opens Backup, where you start it.')), icon('arrow'));
}

/// A folder from the drive, sent to the device: Android's Download folder, or an app that takes files.
function sendFolder(p, anchor) {
  if (live.export) return;
  if (isAndroid()) sendFiles([p], null);
  else if (state.apps.length === 1) sendFiles([p], state.apps[0].id);
  else if (state.apps.length) popover(anchor, [[null, 'Send it to which app?'], ...state.apps.map((a) => [a.name, 'app', () => sendFiles([p], a.id)])]);
}

function progressText(p) {
  const parts = [];
  if (p.bytesTotal > 0) parts.push(`${bytes(p.bytesDone)} of ${bytes(p.bytesTotal)}`);
  if (p.bytesPerSecond > 0) { parts.push(`${bytes(p.bytesPerSecond)}/s`); const e = eta((p.bytesTotal - p.bytesDone) / p.bytesPerSecond); if (e) parts.push(e); }
  if (p.skipped) parts.push(`${count(p.skipped)} already there`);
  return parts.length ? parts.join(' · ') : `Keep the ${kindWord()} connected and unlocked.`;
}

function hop(p, d, destEl) {
  if (live.export) return;
  const pileEl = document.querySelector(`.pile[data-pile="${CSS.escape(p.id)}"]`);
  pendingFlight = pileEl && destEl ? [pileEl, destEl] : null;
  if (p.path) {
    launchFlight();
    const deviceId = deviceID();
    lastCopyNote = `Copying ${p.title} to ${d.name}…`; updateLive();
    api.call('folders:copy', { paths: [p.path], folder: d.path }).then((r) => {
      lastCopyNote = !r ? 'Another copy is still running.' : r.cancelled ? `Stopped. ${r.saved} of ${r.total} copied.` : r.saved === r.total ? `Copied ${p.title} to ${d.name}.` : `${p.title} could not be copied completely.`;
      updateLive();
      if (r && r.failed.length && !r.cancelled) {
        openModal(h('div', { class: 'sheet' }, h('h2', {}, `${p.title} wasn’t copied completely`), h('div', { class: 'dim' }, 'What did arrive is safe. Copying again makes a new, complete folder next to it.'),
          troubleCard(troubleFor('', r.cause || (isAndroid() ? 'adb' : 'unplugged')), [retryButton('Copy Again', deviceId, () => { closeModal(); hop(p, d, null); })]), h('div', { class: 'foot' }, h('button', { class: 'btn', onclick: closeModal }, 'Close'))));
      }
    });
    return;
  }
  exportSheet({ title: p.title, count: p.count }, { album: p.id, filter: 'all', search: '', sort: 'date', ascending: false }, null, p.bytes, p.count, d.path);
}

function launchFlight() {
  if (!pendingFlight) return;
  const [a, b] = pendingFlight.map((x) => x.getBoundingClientRect());
  pendingFlight = null;
  const from = [a.left + a.width / 2, a.top + a.height / 2], to = [b.left + 40, b.top + b.height / 2];
  const c = [(from[0] + to[0]) / 2, Math.min(from[1], to[1]) - 160];
  const frames = [];
  for (let k = 0; k <= 24; k++) {
    const t = k / 24, x = (1 - t) ** 2 * from[0] + 2 * (1 - t) * t * c[0] + t * t * to[0], y = (1 - t) ** 2 * from[1] + 2 * (1 - t) * t * c[1] + t * t * to[1];
    frames.push({ transform: `translate(${x - 19}px, ${y - 15}px) rotate(${(t - 0.5) * 50}deg) scale(${1 - 0.25 * t})`, opacity: t > 0.92 ? (1 - t) / 0.08 : 1 });
  }
  for (let i = 0; i < 3; i++) {
    const f = h('div', { class: 'flight' }, icon('photo'));
    document.body.append(f);
    f.animate(frames, { duration: 950, delay: i * 130, easing: 'ease-in-out', fill: 'both' }).finished.then(() => f.remove());
  }
}

function sendFiles(paths, appId) {
  pendingUploads = paths;
  if (isAndroid()) { pendingFolder = '/sdcard/Download'; go('nav_files'); } else go('app:' + appId);
}

function deviceView() {
  const d = state.details;
  const kv = (k, v) => h('div', { class: 'kv' }, h('span', {}, k), h('span', {}, v));
  const msg = h('div', { class: 'dim', style: 'margin-top:10px;min-height:20px' });
  const act = async (action, sure = false) => {
    const restart = action === 'restart';
    clearSetback('power');
    if (!sure && !await confirmBox(restart ? `Restart the ${kindWord()}?` : `Put the ${kindWord()} to sleep?`,
      restart ? 'It will turn off and on again, and reappear here when it is back. Anything unsaved in open apps may be lost.' : 'The screen turns off. Nothing is closed or lost.', restart ? 'Restart' : 'Sleep')) return;
    msg.textContent = restart ? `Asking the ${kindWord()} to restart…` : `Putting the ${kindWord()} to sleep…`;
    const ok = await api.call('power', action);
    msg.textContent = ok ? (restart ? `The ${kindWord()} is restarting. It will reappear here when it is back.` : `The ${kindWord()} is asleep.`) : '';
    if (!ok) stuck('power', `The ${kindWord()} did not ${restart ? 'restart' : 'go to sleep'}.`, { cause: isAndroid() ? 'adb' : 'locked', retry: () => pageActs.device.act(action, true) });
  };
  pageActs.device = { act };
  const copyAll = h('button', { class: 'btn', onclick: () => { api.call('copy', d.info.map((r) => `${r[0]}: ${r[1]}`).join('\n')); copyAll.lastChild.textContent = 'Copied'; setTimeout(() => (copyAll.lastChild.textContent = 'Copy All'), 1500); } }, icon('file'), 'Copy All');
  return viewBox(h('div', { class: 'scroll' }, h('div', { class: 'pad', style: 'max-width:980px' },
    h('div', { class: 'card dev-hero' }, h('div', { class: 'dev-pic' + (d.battery != null && d.battery < 20 ? ' low' : ''), style: `--b:${d.battery == null ? 100 : d.battery}%` }, h('i')),
      h('div', {}, h('h1', {}, d.name), h('div', { class: 'dim', style: 'font-size:15px;margin:2px 0 12px' }, `${d.modelName} · ${d.osName} ${d.osVersion}`),
        h('div', { class: 'chips' }, h('span', { class: 'pill' }, icon(state.device.isNetwork ? 'wifi' : 'cable'), state.device.isNetwork ? 'Wi-Fi' : 'USB'), d.battery != null ? h('span', { class: 'pill' }, icon('bolt'), `${d.battery}%`) : null,
          d.totalBytes > 0 ? h('span', { class: 'pill' }, icon('drive'), `${bytes(d.freeBytes)} free`) : null))),
    h('div', { class: 'cards' },
      h('div', { class: 'card' }, h('h3', {}, 'Battery'), h('div', { style: 'display:flex;gap:18px;align-items:center' },
        d.battery != null ? ring(d.battery / 100, d.battery + '%', '', d.battery < 20 ? 'var(--red)' : 'var(--green)') : null,
        h('div', { style: 'flex:1' }, kv('Charging', d.charging == null ? 'Not reported' : d.charging ? 'Yes' : 'No'), kv('Health', d.health != null ? d.health + '%' : 'Not reported'), kv('Charge cycles', d.cycles != null ? count(d.cycles) : 'Not reported')))),
      h('div', { class: 'card' }, h('h3', {}, 'Storage'), h('div', { class: 'bar', style: 'height:9px' }, h('i', { style: `width:${d.totalBytes > 0 ? Math.round(((d.totalBytes - d.freeBytes) / d.totalBytes) * 100) : 0}%` })),
        kv('Used', bytes(d.totalBytes - d.freeBytes)), kv('Available', bytes(d.freeBytes)), kv('Capacity', bytes(d.totalBytes))),
      h('div', { class: 'card wide' }, h('div', { style: 'display:flex;justify-content:space-between;align-items:center;margin-bottom:8px' }, h('h3', { style: 'margin:0' }, 'Device information'), copyAll),
        h('div', { class: 'infogrid' }, d.info.map((r) => kv(r[0], r[1])))),
      h('div', { class: 'card wide' }, h('h3', {}, 'Quick actions'), h('div', { style: 'display:flex;gap:10px;flex-wrap:wrap' },
        h('button', { class: 'btn', disabled: !state.canPower, onclick: () => act('restart') }, icon('restart'), 'Restart'),
        h('button', { class: 'btn', disabled: !state.canPower, onclick: () => act('sleep') }, icon('moon'), 'Sleep'),
        !isAndroid() ? h('button', { class: 'btn', onclick: () => go('nav_backup') }, icon('clock'), 'Back Up…') : null,
        h('button', { class: 'btn', onclick: () => api.call('refresh') }, icon('refresh'), 'Refresh Details'), reportButton(),
        h('button', { class: 'btn', title: 'See what to move before you sell or reset it', onclick: () => go('nav_wipe') }, icon('checklist'), 'Safe to Wipe?')), msg, setbackSlot('power'))),
    state.warnings.length ? state.noPhotos ? libraryTrouble(state.warnings[0]) : h('div', { class: 'note' }, state.warnings.join(' ')) : null)));
}
