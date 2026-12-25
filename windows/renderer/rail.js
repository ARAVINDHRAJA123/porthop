'use strict';
// The navigation pane on the left edge (as in Windows' own apps), and the pieces every page is built from.

// MARK: navigation pane

function railItems() {
  const s = state, home = ['nav_home', 'Shores', 'swap', 'Photos on one side, places to copy them on the other'], vault = ['nav_vault', 'Vault', 'box', 'Every photo, kept once on your drive'],
    wipe = ['nav_wipe', 'Wipe Check', 'checklist', 'What to move before you sell or reset a phone'];
  if (s.phase !== 'ready') return [[home, vault, wipe]];
  const a = isAndroid();
  return [
    [home, a ? null : ['nav_backup', 'Backups', 'clock', `A complete copy of the ${kindWord()}`], vault],
    [['nav_files', 'Files', 'folder', a ? 'Everything in the phone’s storage' : `The media area the ${kindWord()} shares over USB`], ['nav_apps', 'Apps', 'app', 'Install and remove apps'],
      a ? null : ['nav_music', 'Music', 'music', 'Songs and ringtones'], a ? ['nav_screen', 'Screen', 'screen', 'See the screen live, take screenshots'] : null],   // an iPhone's screen needs a Mac
    [['nav_device', a ? 'Phone' : kindWord(), 'phone', 'Battery, storage and details'], ['nav_check', 'Safety', 'shield', 'Check for known spyware'], a ? ['nav_tuneup', 'Tune-up', 'bolt', 'Switch off ad and extra apps'] : null, wipe],
  ].map((g) => g.filter(Boolean));
}
/// The pane entry a screen belongs to: a photo group is part of Shores, a backup's messages part of Backups.
const railOwner = (s) => (s.startsWith('bk:') ? 'nav_backup' : s.startsWith('app:') ? 'nav_files' : s.startsWith('nav_') ? s : 'nav_home');
/// Screens opened from another one, which need a way back.
const railParent = (s) => (s.startsWith('nav_') ? null : s.startsWith('app:') ? 'nav_home' : railOwner(s));

function drawRail() {
  const current = railOwner(selection);
  const button = ([id, title, ic, help]) => h('button', { class: 'rail-btn' + (id === current ? ' on' : ''), title: help, 'aria-current': id === current ? 'page' : null, onclick: () => go(id) }, icon(ic), h('span', {}, title));
  $('#rail').replaceChildren(...railItems().map((g) => h('div', { class: 'rail-group' }, g.map(button))), h('div', { class: 'rail-space' }), button(['nav_pro', 'Pro', state.pro ? 'check' : 'star', 'PortHop Pro']));
}
document.addEventListener('keydown', (e) => {
  if (!e.ctrlKey || e.altKey || e.shiftKey || !/^[1-9]$/.test(e.key) || !state || !$('#modal').classList.contains('hidden')) return;
  const it = railItems().flat()[Number(e.key) - 1];
  if (it) { e.preventDefault(); go(it[0]); }
});

// MARK: page pieces

/// The top of a page: icon, title, one line of explanation, and that page's own buttons.
function pageHead(ic, color, title, sub, ...actions) {
  return h('div', { class: 'page-head' }, h('span', { class: 'ph-ic', style: `--c:${color}` }, icon(ic)),
    h('div', { class: 'ph-text' }, h('h1', {}, title), sub && sub.nodeType ? sub : sub ? h('div', { class: 'dim' }, sub) : null), actions.flat().some(Boolean) ? h('div', { class: 'tool-actions' }, actions) : null);
}
const ideaCard = (ic, color, title, text) => h('div', { class: 'card idea' }, h('span', { class: 'ph-ic sm', style: `--c:${color}` }, icon(ic)), h('b', {}, title), h('div', { class: 'dim' }, text));
const emptyPage = (ic, color, title, text, ...actions) => h('div', { class: 'empty-page' }, h('span', { class: 'ph-ic lg', style: `--c:${color}` }, icon(ic)), h('h2', {}, title), h('div', { class: 'dim' }, text), h('div', { class: 'tool-actions' }, actions));

// MARK: thumbnails

const fileURL = (p) => 'file:///' + p.replace(/\\/g, '/').replace(/^\//, '').split('/').map(encodeURIComponent).join('/').replace(/^([A-Za-z])%3A/, '$1:');
const thumbCache = new Map();
let thumbKey = '';
const thumbJobs = [];
let thumbsRunning = 0;
/// Fetches one thumbnail from the phone, a few at a time, newest request first; `wanted` lets scrolled-away ones be skipped.
function loadThumb(id, wanted = () => true) {
  const owner = state.device ? state.device.udid : '';
  if (owner !== thumbKey) { thumbKey = owner; thumbCache.clear(); }
  if (thumbCache.has(id)) return Promise.resolve(thumbCache.get(id));
  return new Promise((resolve) => { thumbJobs.push({ id, wanted, resolve, owner }); pumpThumbs(); });
}
function pumpThumbs() {
  while (thumbsRunning < 4 && thumbJobs.length) {
    const j = thumbJobs.pop();
    if (!j.wanted() || j.owner !== thumbKey) { j.resolve(null); continue; }
    if (thumbCache.has(j.id)) { j.resolve(thumbCache.get(j.id)); continue; }
    thumbsRunning++;
    api.call('thumb', j.id).then((p) => { const url = p ? fileURL(p) : null; if (j.owner === thumbKey) thumbCache.set(j.id, url); j.resolve(url); }, () => j.resolve(null))
      .finally(() => { thumbsRunning--; pumpThumbs(); });
  }
}

/// The group's newest photos as its cover: one large, two beside it. Hidden items stay blurred until opened.
function photoCover(ids, ic, blur) {
  const shots = (ids || []).slice(0, 3);
  const el = h('div', { class: `cover n${shots.length}` + (blur ? ' blur' : '') });
  if (!shots.length) { el.append(icon(ic)); return el; }
  for (const id of shots) {
    const cell = h('span');
    el.append(cell);
    loadThumb(id).then((url) => { if (url) cell.append(h('img', { src: url, alt: '' })); });
  }
  if (blur) el.append(h('i', { class: 'cover-lock' }, icon('eyeoff')));
  return el;
}

// MARK: photo grid

/// Thumbnails under month headings. It draws a VTable's rows and shares its selection, and only builds what is on screen.
class PhotoGrid {
  constructor(table, onOpen) {
    Object.assign(this, { table, onOpen, size: Number(localStorage.getItem('thumbSize')) || 150, lines: [], cells: new Map() });
    this.spacer = h('div', { class: 'spacer' });
    this.el = h('div', { class: 'pgrid', tabIndex: 0 }, this.spacer);
    this.el.addEventListener('scroll', () => this.draw());
    this.el.addEventListener('keydown', (e) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'a') { e.preventDefault(); table.selected = new Set(table.rows.map(table.rowKey)); table.changed(); }
      if (e.key === 'Escape') { table.selected.clear(); table.changed(); }
    });
    new ResizeObserver(() => { if (this.el.clientWidth && this.el.clientWidth !== this.width) this.layout(); else this.draw(); }).observe(this.el);
  }
  setSize(px) { this.size = px; localStorage.setItem('thumbSize', px); this.layout(); }
  layout(reset) {
    const rows = this.table.rows, gap = 6, pad = 24;
    this.width = this.el.clientWidth;
    if (!this.width) return;
    const inner = this.width - pad * 2, cols = Math.max(2, Math.floor((inner + gap) / (this.size + gap)));
    this.cell = (inner - gap * (cols - 1)) / cols;
    this.lines = [];
    let y = 8, i = 0;
    const byDate = this.table.sort === 'date', key = (r) => (/^\d{4}-\d\d/.test(r[5]) ? r[5].slice(0, 7) : '');
    while (i < rows.length) {
      const k = byDate ? key(rows[i]) : null;
      let end = i;
      if (byDate) { while (end < rows.length && key(rows[end]) === k) end++; } else end = rows.length;
      if (byDate) { this.lines.push({ y, h: 40, head: k ? new Date(`${k}-15T12:00`).toLocaleDateString(undefined, { month: 'long', year: 'numeric' }) : 'No date', from: i, to: end }); y += 40; }
      for (let j = i; j < end; j += cols) { this.lines.push({ y, h: this.cell, from: j, to: Math.min(end, j + cols) }); y += this.cell + gap; }
      y += byDate ? 12 : 0;
      i = end;
    }
    this.spacer.style.height = y + 8 + 'px';
    if (reset) this.el.scrollTop = 0;
    this.cells.clear(); this.spacer.replaceChildren();
    if (!rows.length && this.table.empty) this.spacer.replaceChildren(h('div', { class: 'empty', style: 'height:240px' }, this.table.empty()));
    this.draw();
  }
  draw() {
    const top = this.el.scrollTop - 400, bottom = this.el.scrollTop + this.el.clientHeight + 400, keep = new Set();
    // First line on screen, found by halving: long libraries have thousands of lines.
    let lo = 0, hi = this.lines.length;
    while (lo < hi) { const mid = (lo + hi) >> 1; if (this.lines[mid].y + this.lines[mid].h < top) lo = mid + 1; else hi = mid; }
    for (let n = lo; n < this.lines.length && this.lines[n].y < bottom; n++) {
      const l = this.lines[n];
      if (l.head) { const k = 'h' + n; keep.add(k); if (!this.cells.has(k)) this.add(k, this.heading(l)); continue; }
      for (let i = l.from; i < l.to; i++) { const k = 'c' + i; keep.add(k); if (!this.cells.has(k)) this.add(k, this.photo(i, l, i - l.from)); }
    }
    for (const [k, el] of this.cells) if (!keep.has(k)) { el.remove(); this.cells.delete(k); }
    this.mark();
  }
  add(k, el) { this.cells.set(k, el); this.spacer.append(el); }
  mark() {
    for (const [k, el] of this.cells) {
      if (k[0] === 'c') { const on = this.table.selected.has(Number(el.dataset.id)); el.classList.toggle('sel', on); el.setAttribute('aria-selected', on); }
      else el.lastChild.textContent = this.headOn(el.range) ? 'Deselect' : 'Select';
    }
  }
  headOn([from, to]) { for (let i = from; i < to; i++) { const r = this.table.rows[i]; if (!r || !this.table.selected.has(r[0])) return false; } return true; }
  heading(l) {
    const t = this.table, el = h('div', { class: 'pg-head', style: `top:${l.y}px` }, h('b', {}, l.head), h('span', { class: 'dim' }, count(l.to - l.from)), h('button', { class: 'link', onclick: () => {
      const on = this.headOn(el.range);
      for (let i = l.from; i < l.to; i++) { if (on) t.selected.delete(t.rows[i][0]); else t.selected.add(t.rows[i][0]); }
      t.changed();
    } }, 'Select'));
    el.range = [l.from, l.to];
    return el;
  }
  photo(i, l, col) {
    const r = this.table.rows[i], mark = r[9] ? h('span', { class: 'pg-mark' }, icon('video'), (r[2].split(' · ')[1] || '')) : r[2] === 'Live Photo' ? h('span', { class: 'pg-mark' }, icon('live')) : null;
    const el = h('div', { class: 'pg', title: `${r[1]} · ${bytes(r[3])}${r[11] ? ' · copied' : ''}`, style: `left:${24 + col * (this.cell + 6)}px;top:${l.y}px;width:${this.cell}px;height:${this.cell}px` },
      icon(r[9] ? 'video' : 'photo'), h('div', { class: 'pg-marks' }, mark, r[8] ? h('span', { class: 'pg-mark' }, icon('heart')) : null),
      h('div', { class: 'pg-name' }, h('b', {}, r[1]), bytes(r[3])), h('i', { class: 'pg-check' }, icon('check')));
    el.dataset.id = r[0];
    el.setAttribute('role', 'option');
    el.addEventListener('click', (e) => this.table.click(i, r[0], e));
    el.addEventListener('dblclick', () => this.onOpen(r));
    // Asked for once the cell is on the page: until then it counts as scrolled away and would be skipped.
    Promise.resolve().then(() => loadThumb(r[0], () => el.isConnected)).then((url) => { if (url && el.isConnected) el.prepend(h('img', { src: url, alt: '' })); });
    return el;
  }
}
