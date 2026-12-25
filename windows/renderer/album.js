'use strict';
// Inside a group, the timeline, and the copy dialog and summary.

// MARK: albums and export

const FILTERS = [['all', 'All'], ['photos', 'Photos'], ['videos', 'Videos'], ['live', 'Live Photos'], ['screenshots', 'Screenshots'], ['favorites', 'Favorites'], ['heic', 'HEIC']];

function albumView() {
  const meta = [...state.smart, ...state.user, ...state.people].find((a) => a.id === selection);
  const init = lensInit || {};
  lensInit = null;
  const q = { album: selection, filter: init.filter || 'all', search: '', sort: 'date', ascending: false, from: init.from ?? null, to: init.to ?? null, minBytes: init.minBytes || 0, onlyNew: false };
  let info = { rows: [], bytes: 0, videos: 0 };
  const sub = h('div', { class: 'dim' });
  const msg = h('div', { class: 'msg' });
  const selBytes = () => info.rows.reduce((n, r) => (table.selected.has(r[0]) ? n + Math.max(0, r[3]) : n), 0);
  const destBtn = h('button', { class: 'dest-pick', onclick: (e) => pickDestination(e.currentTarget) });
  const exportSel = h('button', { class: 'btn', onclick: () => exportSheet(meta, q, [...table.selected], selBytes()) }, icon('arrow'), 'Copy Selected…');
  const exportAll = h('button', { class: 'btn primary', onclick: () => exportSheet(meta, q, null, info.bytes, info.rows.length) }, icon('arrow'), 'Copy All…');
  const stop = h('button', { class: 'btn', onclick: () => { stop.disabled = true; stop.textContent = 'Stopping…'; api.call('export:stop'); } }, 'Stop');
  let grid = null, gridMode = localStorage.getItem('gridMode') !== 'list';
  const table = new VTable({
    rowKey: (r) => r[0],
    columns: [
      { title: 'Name', flex: true, sort: 'name', ascFirst: true, cell: (r) => (r[8] ? r[1] + '  ♥' : r[1]), tip: true },
      { title: 'Kind', width: 90, cls: 'sec', sort: 'kind', cell: (r) => r[2].split(' · ')[0] },
      { title: 'Size', width: 90, cls: 'tn', sort: 'size', cell: (r) => bytes(r[3]) },
      { title: 'Length', width: 80, cls: 'tn', sort: 'length', cell: (r) => r[10] },
      { title: 'Dimensions', width: 115, cls: 'sec tn', sort: 'resolution', cell: (r) => r[4] },
      { title: 'Date', width: 150, cls: 'tn', sort: 'date', cell: (r) => r[5] },
      { title: 'Original Name', width: 150, cls: 'sec', sort: 'original', ascFirst: true, cell: (r) => r[6], tip: true },
      { title: 'Device Folder', width: 130, cls: 'sec', sort: 'folder', ascFirst: true, cell: (r) => r[7] },
    ],
    onSort: (sort, asc) => { q.sort = sort; q.ascending = asc; load(true); },
    onSelect: () => { drawBar(); if (grid) grid.mark(); },
    onOpen: (r) => previewSheet(r),
    empty: () => {
      const other = q.search || q.filter !== 'all' || q.from != null || q.minBytes, allCopied = q.onlyNew && !other;
      const clear = (text) => h('button', { class: 'btn', style: 'justify-self:center;margin-top:8px', onclick: () => { search.value = ''; Object.assign(q, { search: '', filter: 'all', from: null, to: null, minBytes: 0, onlyNew: false }); load(); } }, text);
      return allCopied ? [h('b', {}, 'Everything here is copied'), h('span', {}, 'Every item in this group has a copy in a folder that is connected now.'), clear('Show Everything')]
        : other || q.onlyNew ? [h('b', {}, 'Nothing matches'), h('span', {}, 'No item fits this search and these filters.'), clear('Clear Filters')]
          : [h('b', {}, 'This group is empty'), h('span', {}, `Items added to it on your ${kindWord()} show up here.`)];
    },
  });
  table.sort = 'date';
  table.drawHead();
  grid = new PhotoGrid(table, previewSheet);
  const pane = h('div', { class: 'album-pane' });
  const sizer = h('input', { type: 'range', class: 'sizer', min: 100, max: 260, value: grid.size, title: 'Thumbnail size', 'aria-label': 'Thumbnail size', oninput: (e) => grid.setSize(Number(e.target.value)) });
  const modes = h('div', { class: 'seg' }, [['grid', 'Thumbnails', true], ['list', 'Detailed list', false]].map(([ic, tip, on]) => h('button', { title: tip, 'aria-label': tip, onclick: () => setMode(on) }, icon(ic))));
  const SORTS = [['date', 'Newest first', false], ['date', 'Oldest first', true], ['name', 'Name', true], ['size', 'Largest first', false], ['size', 'Smallest first', true], ['length', 'Longest videos first', false], ['length', 'Shortest videos first', true]];
  const sortBtn = h('button', { class: 'btn', title: 'Choose the order', onclick: (e) => popover(e.currentTarget, SORTS.map(([f, t, asc]) => [t, q.sort === f && q.ascending === asc ? 'check' : '', () => { q.sort = f; q.ascending = asc; table.sort = f; table.asc = asc; table.drawHead(); load(true); }])) }, 'Newest first', icon('chev'));
  function setMode(on) {
    gridMode = on; localStorage.setItem('gridMode', on ? 'grid' : 'list');
    [...modes.children].forEach((b, i) => { b.classList.toggle('on', (i === 0) === on); b.setAttribute('aria-pressed', (i === 0) === on); });
    sizer.classList.toggle('hidden', !on);
    pane.replaceChildren(on ? grid.el : table.el);
    requestAnimationFrame(() => (on ? grid.layout() : table.draw()));
  }
  const actionbar = h('div', { class: 'actionbar' });
  function drawBar() {
    if (!actionbar.isConnected && actionbar.dataset.drawn) { liveViews.delete(drawBar); return; }
    actionbar.dataset.drawn = '1';
    const p = live.export;
    if (p) {
      actionbar.replaceChildren(h('span', { class: 'mini-ring', style: `--p:${Math.round(frac(p) * 100)}` }),
        h('div', { class: 'msg' }, h('b', {}, `Copying to ${live.destName} · ${count(Math.min(p.total, p.copied + p.skipped + p.failed + (p.inFlight || 0)))} of ${count(p.total)}`), '  ', h('span', { class: 'dim' }, progressText(p))), stop);
      return;
    }
    stop.disabled = false; stop.textContent = 'Stop';
    const n = table.selected.size;
    msg.textContent = n ? `${plural(n, 'item')} selected · ${bytes(selBytes())}` : 'Select items to copy just those, or copy everything shown.';
    exportSel.lastChild.textContent = n ? `Copy ${count(n)} Selected…` : 'Copy Selected…';
    exportSel.disabled = !n;
    exportSel.classList.toggle('primary', !!n); exportAll.classList.toggle('primary', !n);
    exportAll.lastChild.textContent = `Copy All ${count(info.rows.length)}…`;
    exportAll.disabled = !info.rows.length;
    const d = destCache.find((x) => x.path === pendingDest);
    destBtn.replaceChildren(icon('arrow'), pendingDest ? `To ${d ? d.name : pendingDest.split(/[\\/]/).pop()}` : 'Choose where', icon('chev'));
    actionbar.replaceChildren(msg, destBtn, exportSel, exportAll);
  }
  liveViews.add(drawBar);
  const load = async (keep) => {
    info = await api.call('album:rows', q);
    sub.textContent = `${plural(info.rows.length, 'item')} · ${bytes(info.bytes)}` + (info.videos ? ` · ${plural(info.videos, 'video')}` : '');
    table.setRows(info.rows, keep);
    grid.layout(true);
    const order = SORTS.find(([f, , asc]) => f === q.sort && asc === q.ascending);
    sortBtn.firstChild.textContent = order ? order[1] : 'Sorted by column';
    drawChips();
    timeline.refresh();
  };
  const chipRow = h('div', { class: 'toolbar' });
  let timer;
  const search = h('input', { class: 'search', placeholder: 'Search name, folder or date', oninput: () => { clearTimeout(timer); timer = setTimeout(() => { q.search = search.value; load(); }, 160); } });
  function drawChips() {
    chipRow.replaceChildren(...FILTERS.map(([id, text]) => h('button', { class: 'chip' + (q.filter === id ? ' on' : ''), onclick: () => { q.filter = id; load(); } }, text)),
      q.minBytes ? h('button', { class: 'chip on violet', title: 'Remove the size filter', onclick: () => { q.minBytes = 0; load(); } }, `Over ${bytes(q.minBytes)}  ✕`) : null,
      state.copiedCount || q.onlyNew ? h('button', { class: 'chip' + (q.onlyNew ? ' on' : ''), 'aria-pressed': q.onlyNew, title: 'Only items without a copy in the folders PortHop copied to, as far as they are connected now', onclick: () => { q.onlyNew = !q.onlyNew; load(); } }, 'Not Copied Yet') : null, h('span', { style: 'flex:1' }), sortBtn, sizer);
  }
  const timeline = timelineStrip(selection, q, () => load());
  pageActs.album = { copiedChanged: () => { if (chipRow.isConnected) load(true); } };
  api.call('destinations').then((d) => { destCache = d; drawBar(); });
  load();
  const [ic, color] = SMART_ICONS[selection] || ['album', '#5aa2ff'];
  setMode(gridMode);
  return viewBox(h('div', { class: 'head-wrap' }, pageHead(ic, color, meta.title, sub, search, modes)), chipRow, timeline.el, pane, actionbar);
}

function pickDestination(anchor) {
  popover(anchor, [[null, 'Copy to'], ...destCache.map((d) => [d.name, d.path === pendingDest ? 'check' : (d.kind === 'drive' ? 'drive' : 'folder'), () => { pendingDest = d.path; updateLive(); }]),
    '-', ['Choose another folder…', 'plus', async () => { const p = await api.call('pick:folder', 'Choose where to copy'); if (p) { destCache = await api.call('dest:remember', p); pendingDest = p; updateLive(); } }],
    ...(pendingDest ? [['Ask each time', 'refresh', () => { pendingDest = null; updateLive(); }]] : [])]);
}

/// Monthly bars for a group. Drag across them to keep only that stretch of time.
function timelineStrip(albumId, q, onChange) {
  const label = h('span', { class: 'tl-label' });
  const clear = h('button', { class: 'link hidden', onclick: () => { q.from = q.to = null; onChange(); } }, 'Show all dates');
  const bars = h('div', { class: 'tl-bars' });
  const ends = h('div', { class: 'tl-ends' });
  const el = h('div', { class: 'timeline hidden' }, h('div', { class: 'tl-top' }, label, clear), bars, ends);
  let months = [], drag = null;
  const draw = () => {
    if (months.length < 2) { el.classList.add('hidden'); return; }
    el.classList.remove('hidden');
    const peak = Math.max(1, ...months.map((m) => m.photos + m.videos));
    const sel = drag || (q.from != null ? [months.findIndex((m) => m.to >= q.from), months.length - 1 - [...months].reverse().findIndex((m) => m.from <= q.to)] : null);
    bars.replaceChildren(...months.map((m, i) => h('div', { class: 'tl-col' + (sel && (i < sel[0] || i > sel[1]) ? ' dim' : '') + (sel && i >= sel[0] && i <= sel[1] ? ' sel' : '') },
      h('i', { class: 'p', style: `height:${(m.photos / peak) * 100}%` }), h('i', { class: 'v', style: `height:${(m.videos / peak) * 100}%` }))));
    // Few months: every one named under its bar, and the strip stays compact.
    const few = months.length <= 14;
    el.classList.toggle('few', few); el.style.setProperty('--n', months.length);
    ends.replaceChildren(...(few ? months.map((m, i) => h('span', {}, i && !/^(1|Jan)/.test(new Date(m.from * (m.from < 1e11 ? 1000 : 1)).toLocaleDateString('en', { month: 'short' })) ? m.label.replace(/\s*\d{4}$/, '') : m.label)) : [h('span', {}, months[0].label), h('span', {}, months[months.length - 1].label)]));
    label.textContent = drag ? `${months[drag[0]].label} – ${months[drag[1]].label}` : (q.from != null ? rangeText(q.from, q.to) : 'Drag across the months to pick a stretch of time');
    clear.classList.toggle('hidden', q.from == null);
  };
  const indexAt = (x) => { const r = bars.getBoundingClientRect(); return Math.max(0, Math.min(months.length - 1, Math.floor(((x - r.left) / r.width) * months.length))); };
  bars.addEventListener('pointerdown', (e) => { const i = indexAt(e.clientX); drag = [i, i, i]; bars.setPointerCapture(e.pointerId); draw(); });
  bars.addEventListener('pointermove', (e) => { if (!drag) return; const i = indexAt(e.clientX); drag = [Math.min(drag[2], i), Math.max(drag[2], i), drag[2]]; draw(); });
  bars.addEventListener('pointerup', () => { if (!drag) return; q.from = months[drag[0]].from; q.to = months[drag[1]].to; drag = null; onChange(); });
  api.call('album:months', albumId).then((m) => { months = m; draw(); });
  return { el, refresh: draw };
}

async function previewSheet(r) {
  const img = h('div', { class: 'dim', style: 'text-align:center;padding:30px' }, 'Loading preview…'), owner = deviceID();
  openModal(h('div', { class: 'sheet preview' }, img, h('h2', {}, r[1]), h('div', { class: 'dim' }, `${r[2]} · ${bytes(r[3])} · ${r[4]} · ${r[5]}`),
    h('div', { class: 'dim', style: 'margin-top:4px' }, `Original name: ${r[6]} · Folder: ${r[7]}`),
    h('div', { class: 'foot' }, h('button', { class: 'btn primary', onclick: closeModal }, 'Close'))));
  const look = async () => {
    img.replaceChildren('Loading preview…');
    const p = await api.call('thumb', r[0]);
    if (p) { thumbCache.set(r[0], fileURL(p)); return img.replaceWith(h('img', { src: fileURL(p) })); }
    img.replaceChildren(h('p', {}, `No preview came back. The ${kindWord()} may be locked or busy, or it keeps none for this item: a copy of it opens on this ${state.isWindows ? 'PC' : 'Mac'} either way.`), retryButton('Try Again', owner, look));
  };
  look();
}

async function exportSheet(meta, query, ids, totalBytes, n, preset) {
  const total = ids ? ids.length : n;
  const defaults = await api.call('defaults');
  const sep = state.isWindows ? '\\' : '/';
  let dest = preset || pendingDest || `${defaults.pictures}${sep}${meta.title.replace(/[\\/:*?"<>|]/g, '-')}`;
  const destText = h('span', {}), spaceNote = h('div', {}), thereNote = h('div', {}), toCopy = h('div', { class: 'dim' }), copyLabel = document.createTextNode('');
  const drivesRow = h('div', { class: 'drives' });
  const opt = { includeLiveVideo: false, useOriginalNames: false, subfolder: 'flat', skipExisting: true, setDates: true,
    editedVersions: false, convertHEIC: false, folderPattern: '{year}/{month}', albumName: meta.title, namePattern: '', removeLocation: false, saveReport: true };
  const [drives, facts] = await Promise.all([api.call('drives'), api.call('export:facts', { query, ids })]);
  // A whole group (no selection, no filter or search) can be saved as a one-click hop.
  const whole = !ids && query.filter === 'all' && !query.search && !query.from && !query.minBytes;
  let saveHop = false, hopName = '', autoHop = false, turn = 0, typing;
  // What is in the chosen folder already and what is new, told before anything is copied.
  const refresh = async () => {
    const mine = ++turn;
    destText.textContent = '‎' + dest;
    copyLabel.textContent = `Copy ${plural(total, 'Item')}`;
    toCopy.textContent = `${bytes(totalBytes)} to copy. Nothing is removed from your ${kindWord()}.`;
    thereNote.replaceChildren(h('div', { class: 'dim', style: 'margin-top:6px;font-size:12.5px' }, 'Checking what is there already…'));
    spaceNote.replaceChildren();
    const [free, c] = await Promise.all([api.call('space', dest), api.call('export:count', { query, ids, dest, options: opt })]);
    if (mine !== turn) return;
    const isAre = (n) => (n === 1 ? 'is' : 'are');
    thereNote.replaceChildren(c.there ? h('div', { class: 'note ok' }, c.new ? `${count(c.there)} ${isAre(c.there)} in this folder already. ${count(c.new)} ${isAre(c.new)} new (${bytes(c.newBytes)}).`
      : `${c.there === 1 ? 'It is' : `All ${count(c.there)} are`} in this folder already.`) : null);
    if (c.there) copyLabel.textContent = c.new ? `Copy ${plural(c.new, 'New Item')}` : 'Continue';
    toCopy.textContent = `${c.there && !c.new ? 'Nothing new to copy.' : `${bytes(c.newBytes)} to copy.`} Nothing is removed from your ${kindWord()}.`;
    spaceNote.replaceChildren();
    if (free != null && free < c.room) spaceNote.append(h('div', { class: 'note' }, `Not enough room: ${bytes(free)} free, about ${bytes(c.room)} needed. Make room, or choose another folder.`));
    else if (free != null) spaceNote.append(h('div', { class: 'dim', style: 'margin-top:6px;font-size:12.5px' }, `${bytes(free)} free on this disk.`));
    const d = drives.find((x) => dest.toLowerCase().startsWith(x.path.toLowerCase()));
    if (d && /^FAT/i.test(d.format)) spaceNote.append(h('div', { class: 'note' }, 'This drive uses the FAT32 format, which cannot hold a file larger than 4 GB. Big videos will fail to copy.'));
  };
  for (const d of drives) drivesRow.append(h('button', { class: 'chip', onclick: () => { dest = d.path + (/[\\/]$/.test(d.path) ? '' : sep) + 'Phone Export'; refresh(); } }, `${d.name} · ${bytes(d.free)} free`));
  const check = (key, text) => h('label', {}, h('input', { type: 'checkbox', checked: opt[key], onchange: (e) => { opt[key] = e.target.checked; refresh(); } }), text);
  const later = () => { clearTimeout(typing); typing = setTimeout(refresh, 250); };   // a pattern is typed letter by letter
  const patternRow = h('div', { class: 'hidden pattern' },
    h('input', { class: 'search', style: 'margin:6px 0 4px;width:100%', value: opt.folderPattern, oninput: (e) => { opt.folderPattern = e.target.value; later(); } }),
    h('div', { class: 'dim', style: 'font-size:12px' }, 'Use {year} {month} {monthName} {day} {hour} {minute} {second} {album} {folder} {device} {kind}; “\\” or “/” makes a folder inside a folder.'));
  const nameExample = h('div', { class: 'dim', style: 'font-size:12px' }, 'Keep the device’s names, or use e.g. {year}-{month}-{day} {hour}.{minute}.{second} or {device} {name}.');
  const nameRow = h('label', { class: 'name-row' }, 'File names: ', h('input', { class: 'search', placeholder: `Keep the ${kindWord()}'s names`, style: 'flex:1;margin:0',
    oninput: (e) => { opt.namePattern = e.target.value; later(); nameExample.textContent = opt.namePattern.trim() ? 'Same-second shots get (2), (3)… at the end.' : 'Keep the device’s names, or use e.g. {year}-{month}-{day} {hour}.{minute}.{second} or {device} {name}.'; } }));
  const autoRow = h('label', { class: 'hidden' }, h('input', { type: 'checkbox', onchange: (e) => (autoHop = e.target.checked) }), `Run it by itself whenever this ${kindWord()} is plugged in (copies only what’s new, then lets you know)`);
  const hopName_ = h('input', { class: 'search hidden', style: 'margin:6px 0 0;width:100%', oninput: (e) => (hopName = e.target.value) });
  const top = [
    facts.edited ? check('editedVersions', `Copy edited versions (${plural(facts.edited, 'item')} edited in Photos)`) : null,
    facts.cloud ? h('div', { class: 'note' }, `${plural(facts.cloud, 'item')} ${facts.cloud === 1 ? 'is' : 'are'} stored only in iCloud, not on the ${kindWord()}, so ${facts.cloud === 1 ? 'it' : 'they'} can't be copied over USB. Turn off “Optimise Storage” in the ${kindWord()}'s Photos settings to bring ${facts.cloud === 1 ? 'it' : 'them'} back first.`) : null,
    whole ? h('label', {}, h('input', { type: 'checkbox', onchange: (e) => { saveHop = e.target.checked; hopName_.classList.toggle('hidden', !saveHop); autoRow.classList.toggle('hidden', !saveHop);
      if (!hopName) { hopName = `${meta.title} → ${dest.split(/[\\/]/).filter(Boolean).pop()}`; hopName_.value = hopName; } } }), 'Save as a one-click hop (next time it copies only what’s new)') : null,
    hopName_, autoRow];
  const more = h('div', { class: 'hidden' },
    facts.heic ? check('convertHEIC', `Convert HEIC photos to JPEG (${plural(facts.heic, 'photo')})`) : null,
    check('includeLiveVideo', 'Include the short video of each Live Photo'), check('useOriginalNames', 'Use original file names when the device kept them'),
    check('skipExisting', 'Skip files already in this folder (same name and size)'), check('setDates', 'Set each file’s date to when it was taken'),
    check('removeLocation', 'Remove location from the copies (nothing is re-encoded)'), state.pro ? check('saveReport', 'Save a copy report (a list of what was and wasn’t copied, in “PortHop Reports”)') : h('div', { class: 'dim', style: 'font-size:12.5px' }, 'Copy reports (a list of what was and wasn’t copied) are part of PortHop Pro.'),
    nameRow, nameExample,
    h('label', {}, 'Folders: ', h('select', { onchange: (e) => { opt.subfolder = e.target.value; refresh(); patternRow.classList.toggle('hidden', opt.subfolder !== 'custom'); } }, h('option', { value: 'flat' }, 'One folder'), h('option', { value: 'yearMonth' }, 'By month (2026-11)'), h('option', { value: 'iphoneFolder' }, 'By device folder (100APPLE)'), h('option', { value: 'custom' }, 'Custom pattern…'))), patternRow);
  openModal(h('div', { class: 'sheet' }, h('h2', {}, `Copy ${plural(total, 'item')} from ${meta.title}`), toCopy,
    h('div', { class: 'stepno' }, h('div', { class: 'num' }, 1), 'Where should they go?'),
    h('div', { class: 'dest-row' }, icon('folder'), destText, h('button', { class: 'btn', onclick: async () => { const p = await api.call('pick:folder', 'Choose where to copy'); if (p) { dest = p; refresh(); } } }, 'Choose…')),
    drivesRow, thereNote, spaceNote,
    h('div', { class: 'stepno' }, h('div', { class: 'num' }, 2), 'Copy'),
    h('div', { class: 'dim' }, 'Files already there are recognised and skipped. Nothing is ever overwritten.'), ...top,
    h('button', { class: 'btn', style: 'margin-top:10px', onclick: () => more.classList.toggle('hidden') }, 'More options'), more,
    h('div', { class: 'foot' }, h('button', { class: 'btn', onclick: () => { pendingFlight = null; closeModal(); } }, 'Cancel'),
      h('button', { class: 'btn primary', onclick: async () => {
        if (saveHop) await api.call('presets:save', { name: hopName || meta.title, albumID: query.album, dest, options: opt, auto: autoHop });
        runExport(meta, query, ids, dest, opt);
      } }, icon('arrow'), copyLabel))));
  refresh();
}

/// Copies and shows the result. A quiet run (a hop that ran by itself) only opens the result when something went wrong.
async function runExport(meta, query, ids, dest, options, quiet = false) {
  closeModal();
  if (!ids) { const r = await api.call('album:rows', query); ids = r.rows.map((x) => x[0]); }
  query = { ...query, onlyNew: false };   // the items are settled now
  const deviceId = deviceID();
  live.export = { copied: 0, skipped: 0, failed: 0, total: ids.length, bytesDone: 0, bytesTotal: 0, bytesPerSecond: 0 };
  const d = destCache.find((x) => x.path === dest);
  live.destName = d ? d.name : dest.split(/[\\/]/).filter(Boolean).pop();
  live.destPath = dest;
  const drive = destCache.find((x) => x.kind === 'drive' && onDrive(dest, x)) || null;
  lastCopy = null;
  updateLive();
  launchFlight();
  let s;
  try { s = await api.call('export:start', { query, ids, dest, options, quiet }); }
  finally { live.export = null; updateLive(); }
  if (!s) return null;
  const again = (to = dest) => runExport(meta, query, s.failedIds.length && !stoppedShort(s) && !s.fatalError && !s.liveMissed ? s.failedIds : ids, to, options);
  // Elsewhere, only what isn't in the first folder yet.
  const rest = (to) => { const missed = new Set(s.failedIds), left = s.fatalError ? ids : ids.filter((id) => !s.doneIds || !s.doneIds.has(id) || missed.has(id)); return runExport(meta, query, left, to, options); };
  s.doneIds = new Set(s.done || []);
  lastCopy = { s, how: { deviceId, drive, again, rest } };
  updateLive();
  if (quiet && !s.failures.length && !s.fatalError && !stoppedShort(s)) return s;
  showSummary(s, lastCopy.how);
  return s;
}
/// The newest copy of this session, to look at again from Shores.
let lastCopy = null;

/// It ended before the last item: carrying on copies the rest into the same folder and skips what is there.
const stoppedShort = (s) => s.stalled || s.disconnected || s.cancelled || s.folderLost || s.folderFull;

/// How a copy went, and what to do about whatever didn't get through.
function showSummary(s, how) {
  const { deviceId, drive, again, rest } = how, pc = state.isWindows ? 'PC' : 'Mac';
  const kind = kindWord(), folder = s.destination.split(/[\\/]/).filter(Boolean).pop();
  const left = Math.max(0, s.total - s.copied - s.skipped), short = stoppedShort(s), missed = s.failures.length;
  const nothingNew = !s.fatalError && !short && !missed && !s.copied && s.skipped > 0;
  const trouble = s.fatalError ? troubleFor(s.fatalError, /ENOSPC|space/i.test(s.fatalError) ? 'space' : 'saving') : s.folderLost ? troubleFor('', drive ? 'drive' : 'saving') : s.folderFull ? troubleFor('', 'space') : s.stalled ? troubleFor('', isAndroid() ? 'adb' : 'locked') : s.disconnected ? troubleFor('', 'unplugged')
    : !s.cancelled && s.failures.some((f) => /only in iCloud/i.test(f.reason)) ? troubleFor('', 'iCloudOnly') : null;
  const title = s.fatalError ? 'The copy couldn’t start' : s.folderLost ? (drive ? 'The drive was disconnected' : 'The folder is no longer there') : s.folderFull ? (drive ? 'The drive is full' : `This ${pc} is full`) : s.stalled ? `The ${kind} stopped responding` : s.disconnected ? `The ${kind} was disconnected` : s.cancelled ? 'Copy stopped'
    : nothingNew ? 'Everything is already there' : missed ? `Done, but ${plural(missed, 'item')} couldn’t be copied` : 'All done';
  const text = s.fatalError ? 'Nothing was copied. Follow these steps, or choose another folder.'
    : short ? `${s.copied + s.skipped ? 'Everything copied so far is safe.' : 'Nothing was copied yet.'}${left ? ` ${count(left)} ${left === 1 ? 'is' : 'are'} left.` : ''} ${s.cancelled ? 'Carry on whenever you like.' : 'Follow these steps, then carry on from where it stopped.'}`
      : nothingNew ? `${s.skipped === 1 ? 'This item is' : `All ${count(s.skipped)} are`} in “${folder}”, so nothing had to be copied.`
        : `${bytes(s.bytesCopied)} saved to “${folder}”${s.elapsed >= 1 ? ` in ${Math.round(s.elapsed)} s` : ''}.`;
  const stat = (v, label) => h('div', { class: 'stat' }, h('b', {}, count(v)), h('small', {}, label));
  const driveGone = () => (s.folderLost && drive && !destCache.some((d) => d.id === drive.id) ? 'Waiting for the drive…' : null);
  const retry = trouble || s.cancelled || missed ? [retryButton(short ? 'Carry On Copying' : 'Try Again', deviceId, () => again(), driveGone),
    s.fatalError || s.folderLost || s.folderFull ? h('button', { class: 'btn', onclick: async () => { const p = await api.call('pick:folder', 'Choose where to copy'); if (p) rest(p); } }, s.fatalError ? 'Choose Another Folder…' : 'Copy the Rest Elsewhere…') : null] : null;
  const undo = h('button', { class: 'btn', onclick: async () => {
    if (!await confirmBox(`Move the ${plural(s.copied, 'copied item')} to the Recycle Bin?`, `Only what this copy added to “${folder}” goes. What was there before stays, and nothing changes on the ${kind}.`, 'Move to Recycle Bin')) return showSummary(s, how);
    openModal(h('div', { class: 'sheet' }, h('h2', {}, 'Moving the copies to the Recycle Bin…'), h('div', { class: 'spinner' })));
    how.undone = await api.call('export:undo', s.copyId) || 'This copy can’t be undone any more.';
    s.copyId = null;
    showSummary(s, how);
  } }, icon('back'), 'Undo This Copy…');
  openModal(h('div', { class: 'sheet' }, h('h2', {}, title), h('div', { class: 'dim' }, text),
    s.fatalError ? null : h('div', { class: 'stats' }, stat(s.copied, 'copied'), stat(s.skipped, 'already there'), stat(missed + s.notAttempted, s.notAttempted ? 'not copied yet' : 'couldn’t be copied')),
    s.liveVideos ? h('div', { class: 'dim' }, `${plural(s.liveVideos, 'Live Photo video')} also copied.`) : null,
    s.liveMissed && !short ? h('div', { class: 'note', style: 'display:flex;gap:12px;align-items:center' }, h('span', { style: 'flex:1' }, `${plural(s.liveMissed, 'Live Photo video')} didn’t come across. The photos did.`), retryButton('Fetch Them', deviceId, () => again())) : null,
    missed ? h('div', { class: 'fails' }, s.failures.slice(0, 200).map((f) => h('div', {}, `${f.filename} — ${f.reason}`))) : null,
    trouble ? troubleCard(trouble, retry) : null,
    how.undone ? h('div', { class: 'dim', style: 'margin-top:12px' }, how.undone) : null,
    !s.fatalError && !s.folderLost && (drive || s.copyId) ? h('div', { style: 'display:flex;flex-wrap:wrap;gap:10px;margin-top:14px' }, drive ? ejectButton(drive, () => undo.remove()) : null, s.copyId && deviceId === deviceID() ? undo : null) : null,
    h('div', { class: 'foot' },
      s.reportPath ? h('button', { class: 'btn', onclick: () => api.call('reveal', s.reportPath) }, icon('file'), 'Copy Report') : null,
      s.fatalError ? null : h('button', { class: 'btn', disabled: !!driveGone(), onclick: () => api.call('reveal', s.destination) }, icon('folder'), 'Show Folder'),
      trouble ? null : retry, h('button', { class: 'btn' + (retry ? '' : ' primary'), onclick: closeModal }, 'Done'))));
}
