'use strict';
// PortHop Vault: every photo and video from each phone, kept once on a drive and versioned by date. The same layout as
// the Mac app writes (see Sources/Vault.swift), so one drive works with both:
//   objects/ab/cd/<sha256>.<ext>     each unique file once, named by its SHA-256
//   snapshots/<date>_<device>.json   what was on a phone at each backup
//   devices/<device>.json            name, kind, first and last seen
//   vault.sqlite                     the index: which file of which phone item is which object
//   tmp/                             files on their way in; cleared at the start of every run
// Windows has no file clones on NTFS or exFAT, so there is no Browse folder here: the app shows the vault itself.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const { DatabaseSync } = require('node:sqlite');
const { run, fileSize, bytes } = require('./shell');
const ios = require('./ios');
const android = require('./android');
const location = require('./location');

const FOLDER = 'PortHop Vault';
const FORMAT = 1;
const SEP = '\u0001';

const root = (place) => (path.basename(place) === FOLDER ? place : path.join(place, FOLDER));
const exists = (r) => fs.existsSync(path.join(r, 'vault.sqlite'));
const iso = (d) => d.toISOString().replace(/\.\d{3}Z$/, 'Z');
const extOf = (p) => { const e = path.posix.extname(String(p)).slice(1).toLowerCase(); return !e || e.length > 8 || /[^a-z0-9]/.test(e) ? 'bin' : e; };
const safe = (s) => String(s).replace(/[\\/:*?"<>|\x00-\x1f]/g, '-').trim().replace(/[. ]+$/, '') || 'Item';
const objectPath = (r, hash, ext) => path.join(r, 'objects', hash.slice(0, 2), hash.slice(2, 4), ext ? `${hash}.${ext}` : hash);
const objectByName = (r, obj) => { const ext = path.extname(obj).slice(1); return objectPath(r, ext ? obj.slice(0, -(ext.length + 1)) : obj, ext); };
const two = (n) => String(n).padStart(2, '0');

function sha256(file) {
  return new Promise((resolve) => {
    const h = crypto.createHash('sha256');
    const s = fs.createReadStream(file, { highWaterMark: 4 << 20 });
    s.on('data', (d) => h.update(d));
    s.on('end', () => resolve(h.digest('hex')));
    s.on('error', () => resolve(null));
  });
}

function open(r) {
  const db = new DatabaseSync(path.join(r, 'vault.sqlite'));
  db.exec(`PRAGMA busy_timeout = 10000;
    PRAGMA journal_mode = DELETE;
    CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT);
    INSERT OR IGNORE INTO meta(key, value) VALUES('format', '1');
    CREATE TABLE IF NOT EXISTS objects(hash TEXT PRIMARY KEY, ext TEXT NOT NULL, size INTEGER NOT NULL, added TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS files(device TEXT NOT NULL, key TEXT NOT NULL, part TEXT NOT NULL, hash TEXT NOT NULL, name TEXT NOT NULL,
      taken REAL, kind TEXT, albums TEXT, favorite INTEGER, hidden INTEGER, first_seen TEXT NOT NULL, last_seen TEXT NOT NULL,
      deleted_on TEXT, browse TEXT, PRIMARY KEY(device, key, part));
    CREATE TABLE IF NOT EXISTS absent(device TEXT NOT NULL, key TEXT NOT NULL, part TEXT NOT NULL, PRIMARY KEY(device, key, part));
    CREATE TABLE IF NOT EXISTS snapshots(file TEXT PRIMARY KEY, device TEXT NOT NULL, taken_at TEXT NOT NULL, items INTEGER, new_items INTEGER, new_bytes INTEGER, errors INTEGER);
    CREATE INDEX IF NOT EXISTS files_hash ON files(hash);
    CREATE INDEX IF NOT EXISTS files_taken ON files(taken);`);
  return db;
}

// MARK: what is on a phone

/// Every item in an iPhone's library (hidden ones included, Recently Deleted left out): the original, a Live Photo's
/// video and the rendered edit, each as it is on the phone. `cat` is what catalog.loadCatalog returned.
function itemsFromCatalog(cat) {
  const albums = new Map();
  for (const al of cat.user || []) for (const a of al.assets) { if (!albums.has(a.id)) albums.set(a.id, new Set()); albums.get(a.id).add(al.title); }
  const pick = (id) => ((cat.smart || []).find((s) => s.id === id) || { assets: [] }).assets;
  const seen = new Set(), out = [];
  for (const a of [...pick('smart_all'), ...pick('smart_hidden')]) {
    if (seen.has(a.id)) continue;
    seen.add(a.id);
    const dir = a.directory.startsWith('/') ? a.directory.slice(1) : a.directory;
    const original = `${dir}/${a.filename}`;
    const parts = [{ part: 'original', remotes: [original], size: a.fileSize || 0 }];
    if (a.isLivePhoto) parts.push({ part: 'live', remotes: [original.replace(/\.[^./]*$/, '') + '.MOV'], size: 0, optional: true });
    if (a.isEdited) {
      const base = `PhotoData/Mutations/${dir}/${a.filename.replace(/\.[^.]*$/, '')}/Adjustments/FullSizeRender`;
      parts.push({ part: 'edited', remotes: a.isVideo ? [base + '.mov'] : [base + '.heic', base + '.jpg'], size: 0, optional: true });
    }
    out.push({ key: [a.uuid || original, a.filename, String(a.fileSize || 0), String(Math.trunc(a.modified || 0))].join('|'), name: a.filename,
      taken: a.ts ? new Date((a.ts + 978307200) * 1000) : null, kind: a.isVideo ? 'video' : a.isLivePhoto ? 'live' : 'photo',
      albums: [...(albums.get(a.id) || [])].sort(), favorite: !!a.isFavorite, hidden: !!a.isHidden, cloudOnly: !!a.isCloudOnly, parts });
  }
  return out;
}

/// Android's media index (MediaStore): every photo and video with its path, size, change date and type.
const ANDROID_QUERY = "content query --uri content://media/external/file --projection _id:_data:_size:date_modified:mime_type:datetaken --where 'media_type=1 OR media_type=3'";

function itemsFromAndroid(out) {
  const list = [], seen = new Set();
  for (const line of String(out || '').split(/\r?\n/)) {
    const m = line.match(/^Row: \d+ _id=\d+, _data=(.*), _size=(\d+|NULL), date_modified=(\d+|NULL), mime_type=(.*?), datetaken=(\d+|NULL)\s*$/);
    if (!m) continue;
    let p = m[1];
    for (const pre of ['/storage/emulated/0', '/sdcard']) if (p.startsWith(pre + '/')) p = '/sdcard' + p.slice(pre.length);
    if (!p.startsWith('/') || seen.has(p)) continue;
    seen.add(p);
    const size = Number(m[2]) || 0, modified = Number(m[3]) || 0, takenMS = Number(m[5]) || 0;
    const folder = path.posix.basename(path.posix.dirname(p));
    list.push({ key: `${p}|${size}|${modified}`, name: path.posix.basename(p), taken: takenMS ? new Date(takenMS) : modified ? new Date(modified * 1000) : null,
      kind: m[4].startsWith('video/') ? 'video' : 'photo', albums: folder ? [folder] : [], favorite: false, hidden: false, cloudOnly: false,
      parts: [{ part: 'original', remotes: [p], size }] });
  }
  return list;
}

// MARK: running a backup

/// Copies phone files into the vault's tmp folder. A file that couldn't be copied is simply missing afterwards.
async function fetch(files, expected, device, tools, tmp, job) {
  const timeout = 120 + expected / 5e6;
  if (device.kind !== 'android') {
    let cmds = '';
    for (const f of files) { const r = ios.quote(f.remote), l = ios.quote(f.local); if (r && l) cmds += `get ${r} ${l}\n`; }
    await run(tools.afc, ios.base(device), { stdin: cmds + 'quit\n', timeout, onStart: (c) => job.track(c) });
    return;
  }
  // adb pull takes several files into one folder; files with the same name go in separate pulls.
  const groups = [];
  for (const f of files) {
    const n = path.posix.basename(f.remote);
    const g = groups.find((x) => !x.some((y) => path.posix.basename(y.remote) === n));
    if (g) g.push(f); else groups.push([f]);
  }
  for (const group of groups) {
    if (job.cancelled) return;
    const dir = path.join(tmp, `pull-${crypto.randomUUID()}`);
    fs.mkdirSync(dir, { recursive: true });
    await run(tools.adb, [...android.args(device), 'pull', '-a', ...group.map((f) => f.remote), dir], { timeout, onStart: (c) => job.track(c) });
    for (const f of group) { try { fs.renameSync(path.join(dir, path.posix.basename(f.remote)), f.local); } catch {} }
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

/// Backs up one phone into the vault at `r`. `items` is what the phone has now; only files the vault lacks are copied.
async function backup({ items, device, name, root: r, tools, job, onProgress = () => {}, crashAfterFiles = null }) {
  const started = Date.now();
  const s = { items: items.length, newItems: 0, newFiles: 0, duplicates: 0, cloudOnly: 0, deletedOnPhone: 0, newBytes: 0, errors: [],
    cancelled: false, crashed: false, browse: false, snapshot: null, fatal: null, elapsed: 0 };
  const tmp = path.join(r, 'tmp');
  try {
    for (const d of ['objects', 'snapshots', 'devices']) fs.mkdirSync(path.join(r, d), { recursive: true });
    fs.rmSync(tmp, { recursive: true, force: true });   // what a stopped or crashed run left: never part of the vault
    fs.mkdirSync(tmp, { recursive: true });
  } catch (e) { s.fatal = `The vault folder can't be written to (${e.code || e.message}).`; return s; }
  let db;
  try { db = open(r); } catch { s.fatal = "The vault's index (vault.sqlite) can't be opened."; return s; }
  try {
    const now = new Date(), stamp = iso(now);
    writeDevice(r, device, name, stamp);
    const known = new Map();
    for (const row of db.prepare('SELECT f.key, f.part, f.hash, o.ext FROM files f JOIN objects o ON o.hash = f.hash WHERE f.device = ?').all(device.udid)) known.set(row.key + SEP + row.part, row);
    const absent = new Set(db.prepare('SELECT key, part FROM absent WHERE device = ?').all(device.udid).map((x) => x.key + SEP + x.part));
    const knownKeys = new Set(db.prepare('SELECT DISTINCT key FROM files WHERE device = ?').all(device.udid).map((x) => x.key));

    const queue = [], stored = new Map();   // item index → { part: object name }
    const put = (i, part, obj) => { if (!stored.has(i)) stored.set(i, {}); stored.get(i)[part] = obj; };
    items.forEach((item, i) => item.parts.forEach((part, p) => {
      const id = item.key + SEP + part.part, k = known.get(id);
      if (k && fs.existsSync(objectPath(r, k.hash, k.ext))) { put(i, part.part, `${k.hash}.${k.ext}`); return; }
      if (part.optional && absent.has(id)) return;
      if (part.part === 'original' && item.cloudOnly) { s.cloudOnly++; return; }
      for (const remote of part.remotes) {
        const ext = extOf(remote);
        queue.push({ item: i, part: p, remote, local: path.join(tmp, `${queue.length}.${ext}`), size: part.size || 0, optional: !!part.optional, ext });
      }
    }));

    const pr = { done: 0, total: queue.length, bytes: 0, totalBytes: queue.reduce((t, w) => t + Math.max(0, w.size), 0), current: '' };
    onProgress({ ...pr });
    let storedCount = 0;
    const newKeys = new Set();
    const insertObject = db.prepare('INSERT OR IGNORE INTO objects(hash, ext, size, added) VALUES(?, ?, ?, ?)');
    const upsertFile = db.prepare(`INSERT INTO files(device, key, part, hash, name, taken, kind, albums, favorite, hidden, first_seen, last_seen, deleted_on, browse)
      VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL)
      ON CONFLICT(device, key, part) DO UPDATE SET hash = excluded.hash, last_seen = excluded.last_seen, deleted_on = NULL, browse = NULL`);
    const ingest = async (w) => {
      const hash = await sha256(w.local);
      if (!hash) return false;
      const size = fileSize(w.local), dest = objectPath(r, hash, w.ext);
      if (fs.existsSync(dest)) { fs.rmSync(w.local, { force: true }); s.duplicates++; }
      else {
        try { fs.mkdirSync(path.dirname(dest), { recursive: true }); fs.renameSync(w.local, dest); } catch { return false; }
        s.newBytes += size;
        insertObject.run(hash, w.ext, size, stamp);
      }
      const item = items[w.item], part = item.parts[w.part];
      upsertFile.run(device.udid, item.key, part.part, hash, item.name, item.taken ? item.taken.getTime() / 1000 : null, item.kind,
        item.albums.join('\n'), item.favorite ? 1 : 0, item.hidden ? 1 : 0, stamp, stamp);
      put(w.item, part.part, `${hash}.${w.ext}`);
      s.newFiles++;
      if (!knownKeys.has(item.key)) newKeys.add(item.key);
      storedCount++;
      return true;
    };

    const batchSize = device.kind === 'android' ? 40 : 20;
    for (let start = 0; start < queue.length && !job.cancelled; start += batchSize) {
      const batch = queue.slice(start, start + batchSize);
      await fetch(batch, batch.reduce((t, w) => t + Math.max(0, w.size), 0), device, tools, tmp, job);
      if (job.cancelled) break;   // a transfer stopped part-way is never stored
      db.exec('BEGIN');
      try {
        for (const w of batch) {
          pr.done++; pr.current = items[w.item].name;
          const got = fileSize(w.local);
          let good = got > 0 && (w.size <= 0 || got === w.size);
          if (got > 0 && w.size > 0 && got !== w.size && device.kind !== 'android') good = (await ios.remoteSize(w.remote, device, tools)) === got;
          if (got > 0 && device.kind === 'android') good = true;   // adb checks every transfer itself; the media index can lag behind
          const partName = items[w.item].parts[w.part].part;
          if (good && !(stored.get(w.item) || {})[partName] && await ingest(w)) {
            pr.bytes += got;
            if (crashAfterFiles != null && storedCount >= crashAfterFiles) { db.exec('COMMIT'); s.crashed = true; return s; }
            continue;
          }
          fs.rmSync(w.local, { force: true });
        }
        // Optional files that weren't on the phone are remembered, so they aren't asked for again next time.
        for (const w of batch) {
          const partName = items[w.item].parts[w.part].part;
          if (!w.optional || (stored.get(w.item) || {})[partName]) continue;
          const same = batch.filter((x) => x.item === w.item && x.part === w.part);
          if (same[same.length - 1].remote === w.remote) db.prepare('INSERT OR IGNORE INTO absent(device, key, part) VALUES(?, ?, ?)').run(device.udid, items[w.item].key, partName);
        }
        db.exec('COMMIT');
      } catch (e) { try { db.exec('ROLLBACK'); } catch {} throw e; }
      onProgress({ ...pr });
    }
    fs.rmSync(tmp, { recursive: true, force: true });
    s.newItems = newKeys.size;
    if (!job.cancelled) items.forEach((item, i) => { if (!item.cloudOnly && !(stored.get(i) || {}).original) s.errors.push(`${item.name}: the copy did not complete.`); });
    if (job.cancelled) { s.cancelled = true; s.elapsed = (Date.now() - started) / 1000; return s; }

    // Items the vault holds for this phone that are no longer on it: deleted on the phone, kept here and marked.
    const present = new Set(items.map((x) => x.key));
    const gone = db.prepare('SELECT DISTINCT key FROM files WHERE device = ? AND deleted_on IS NULL').all(device.udid).map((x) => x.key).filter((k) => !present.has(k));
    db.exec('BEGIN');
    const mark = db.prepare('UPDATE files SET deleted_on = ? WHERE device = ? AND key = ? AND deleted_on IS NULL');
    for (const k of gone) mark.run(stamp, device.udid, k);
    db.prepare('UPDATE files SET deleted_on = NULL, last_seen = ? WHERE device = ? AND deleted_on IS NOT NULL AND key IN (SELECT value FROM json_each(?))')
      .run(stamp, device.udid, JSON.stringify([...present]));
    db.exec('COMMIT');
    s.deletedOnPhone = gone.length;

    const byKey = new Map();
    if (gone.length) {
      for (const row of db.prepare('SELECT f.key, f.part, f.hash, o.ext, f.name FROM files f JOIN objects o ON o.hash = f.hash WHERE f.device = ? AND f.deleted_on = ?').all(device.udid, stamp)) {
        if (!byKey.has(row.key)) byKey.set(row.key, { files: {}, key: row.key, name: row.name });
        byKey.get(row.key).files[row.part] = `${row.hash}.${row.ext}`;
      }
    }
    const snapshot = sortKeys({
      format: FORMAT, app: 'PortHop (Windows)', takenAt: stamp,
      device: { id: device.udid, name, kind: device.kind === 'android' ? 'android' : 'ios' },
      counts: { items: items.length, new: s.newItems, newBytes: s.newBytes, errors: s.errors.length, deletedOnPhone: gone.length, cloudOnly: s.cloudOnly },
      items: items.map((item, i) => Object.assign({ key: item.key, name: item.name, kind: item.kind, albums: item.albums, favorite: item.favorite, hidden: item.hidden,
        taken: item.taken ? iso(item.taken) : null, files: stored.get(i) || {} }, item.cloudOnly ? { cloudOnly: true } : {})),
      deletedOnPhone: [...byKey.keys()].sort().map((k) => byKey.get(k)),
    });
    let fileName = `${stamp.replace(/:/g, '-').replace(/Z$/, '')}_${safe(device.udid)}.json`;
    for (let n = 2; fs.existsSync(path.join(r, 'snapshots', fileName)); n++) fileName = `${stamp.replace(/:/g, '-').replace(/Z$/, '')}_${safe(device.udid)}-${n}.json`;   // two backups in one second
    const target = path.join(r, 'snapshots', fileName);
    try {
      fs.writeFileSync(target + '.tmp', JSON.stringify(snapshot));
      fs.renameSync(target + '.tmp', target);
      s.snapshot = target;
      db.prepare('INSERT OR REPLACE INTO snapshots(file, device, taken_at, items, new_items, new_bytes, errors) VALUES(?, ?, ?, ?, ?, ?, ?)')
        .run(fileName, device.udid, stamp, items.length, s.newItems, s.newBytes, s.errors.length);
    } catch { s.errors.push('The snapshot could not be written.'); }
    s.elapsed = (Date.now() - started) / 1000;
    return s;
  } finally { try { db.close(); } catch {} }
}

/// The same key order as the Mac's JSONSerialization with .sortedKeys, so both apps write identical snapshots.
function sortKeys(v) {
  if (Array.isArray(v)) return v.map(sortKeys);
  if (v && typeof v === 'object' && !(v instanceof Date)) return Object.fromEntries(Object.keys(v).sort().map((k) => [k, sortKeys(v[k])]));
  return v;
}

function writeDevice(r, device, name, now) {
  const file = path.join(r, 'devices', safe(device.udid) + '.json');
  let j = {};
  try { j = JSON.parse(fs.readFileSync(file, 'utf8')); } catch {}
  Object.assign(j, { id: device.udid, name, kind: device.kind === 'android' ? 'android' : 'ios', lastSeen: now });
  if (!j.firstSeen) j.firstSeen = now;
  fs.writeFileSync(file, JSON.stringify(sortKeys(j), null, 2));
}

function deviceNames(r) {
  const out = {};
  try {
    for (const f of fs.readdirSync(path.join(r, 'devices'))) {
      if (!f.endsWith('.json')) continue;
      try { const j = JSON.parse(fs.readFileSync(path.join(r, 'devices', f), 'utf8')); if (j.id) out[j.id] = j.name || j.id; } catch {}
    }
  } catch {}
  return out;
}

// MARK: verify

/// Re-reads a random 2% of everything stored plus every file in each phone's latest snapshot, and compares each with its
/// SHA-256 (its name). A damaged or missing file is reported, never "repaired".
async function verify(r, { sample = 0.02, onProgress = () => {} } = {}) {
  const v = { checked: 0, damaged: [], missing: [] };
  if (!exists(r)) { v.missing.push('vault.sqlite'); return v; }
  const db = open(r);
  try {
    const objects = new Map(db.prepare('SELECT hash, ext FROM objects').all().map((o) => [o.hash, o.ext]));
    const all = [...objects.keys()];
    const n = all.length ? Math.max(1, Math.ceil(all.length * sample)) : 0;
    const chosen = new Set();
    for (let i = all.length - 1; i > 0; i--) { const j = Math.floor(Math.random() * (i + 1)); [all[i], all[j]] = [all[j], all[i]]; }
    all.slice(0, n).forEach((h) => chosen.add(h));
    for (const row of db.prepare('SELECT s.file FROM snapshots s WHERE s.taken_at = (SELECT MAX(t.taken_at) FROM snapshots t WHERE t.device = s.device)').all()) {
      try {
        const j = JSON.parse(fs.readFileSync(path.join(r, 'snapshots', row.file), 'utf8'));
        for (const item of j.items || []) for (const obj of Object.values(item.files || {})) chosen.add(String(obj).replace(/\.[^.]*$/, ''));
      } catch {}
    }
    const list = [...chosen].sort();
    let i = 0;
    for (const hash of list) {
      const file = objectPath(r, hash, objects.get(hash) || '');
      v.checked++;
      const rel = path.relative(r, file).split(path.sep).join('/');
      if (!fs.existsSync(file)) v.missing.push(rel);
      else if ((await sha256(file)) !== hash) v.damaged.push(rel);
      if (++i % 20 === 0) onProgress(i, list.length);
    }
    onProgress(list.length, list.length);
    return v;
  } finally { db.close(); }
}

// MARK: looking inside

function status(r) {
  const st = { objects: 0, bytes: 0, snapshots: [], devices: {} };
  if (!exists(r)) return st;
  const db = open(r);
  try {
    const o = db.prepare('SELECT COUNT(*) n, COALESCE(SUM(size), 0) b FROM objects').get();
    st.objects = Number(o.n); st.bytes = Number(o.b);
    st.devices = deviceNames(r);
    st.snapshots = db.prepare('SELECT file, device, taken_at, items, new_items, new_bytes, errors FROM snapshots ORDER BY taken_at DESC, rowid DESC').all()
      .map((x) => ({ file: x.file, device: x.device, deviceName: st.devices[x.device] || x.device, takenAt: x.taken_at, items: Number(x.items), newItems: Number(x.new_items),
        newBytes: Number(x.new_bytes), errors: Number(x.errors) }));
    return st;
  } finally { db.close(); }
}

/// The items of one snapshot (what was on the phone then), or with `snapshot` null everything ever kept from `device`.
function entries(r, device, snapshot) {
  if (!exists(r)) return [];
  const db = open(r);
  try {
    const all = new Map();
    for (const row of db.prepare('SELECT f.key, f.part, f.hash, o.ext, f.name, f.kind, f.taken, f.albums, f.favorite, f.hidden, f.deleted_on FROM files f JOIN objects o ON o.hash = f.hash WHERE f.device = ?').all(device)) {
      if (!all.has(row.key)) all.set(row.key, { device, key: row.key, name: row.name, kind: row.kind, taken: row.taken == null ? null : Number(row.taken),
        albums: String(row.albums || '').split('\n').filter(Boolean), favorite: !!row.favorite, hidden: !!row.hidden, files: {}, deletedOn: row.deleted_on || null });
      all.get(row.key).files[row.part] = `${row.hash}.${row.ext}`;
    }
    let keys = [...all.keys()];
    if (snapshot) {
      try { keys = (JSON.parse(fs.readFileSync(path.join(r, 'snapshots', path.basename(snapshot)), 'utf8')).items || []).map((x) => x.key).filter((k) => all.has(k)); } catch {}
    }
    return keys.map((k) => { const e = all.get(k); return snapshot ? { ...e, deletedOn: null } : e; }).sort((a, b) => (b.taken || 0) - (a.taken || 0));
  } finally { db.close(); }
}

// MARK: export (restore to a folder)

/// Copies entries out of the vault into `dest`/<YYYY>/<MM>/, with their original names and dates. Never overwrites: a
/// name that is taken gets " (2)". `removeLocation` wipes the GPS position from the copies (the vault keeps it).
async function exportEntries(list, r, dest, { removeLocation = false, job = { cancelled: false }, onProgress = () => {} } = {}) {
  const out = { copied: 0, skipped: 0, failed: 0, bytes: 0 };
  const total = list.reduce((t, e) => t + Object.keys(e.files).length, 0);
  let done = 0;
  for (const e of list) {
    if (job.cancelled) break;
    for (const [part, obj] of Object.entries(e.files).sort((a, b) => (a[0] < b[0] ? -1 : 1))) {
      if (job.cancelled) break;
      done++;
      const src = objectByName(r, obj), ext = path.extname(obj).slice(1);
      const d = e.taken ? new Date(e.taken * 1000) : null;
      const folder = d ? path.join(dest, String(d.getFullYear()), two(d.getMonth() + 1)) : path.join(dest, 'Unknown Date');
      const stem = safe(e.name.replace(/\.[^.]*$/, ''));
      const fileName = part === 'edited' ? `${stem} (edited).${ext}` : `${stem}.${ext}`;
      let target = path.join(folder, fileName);
      if (fs.existsSync(target) && fileSize(target) === fileSize(src) && (await sha256(target)) === obj.replace(/\.[^.]*$/, '')) { out.skipped++; continue; }
      for (let n = 2; fs.existsSync(target); n++) target = path.join(folder, `${fileName.replace(/\.[^.]*$/, '')} (${n}).${ext}`);
      try {
        fs.mkdirSync(folder, { recursive: true });
        fs.copyFileSync(src, target, fs.constants.COPYFILE_EXCL);
        if (removeLocation) location.scrub(target);
        if (d) fs.utimesSync(target, d, d);
        out.copied++; out.bytes += fileSize(target);
      } catch { out.failed++; }
      if (done % 10 === 0) onProgress(done, total);
    }
  }
  onProgress(done, total);
  return out;
}

const line = (s) => `${s.newItems} new · ${bytes(s.newBytes)} · ${s.errors.length} error${s.errors.length === 1 ? '' : 's'}`;

module.exports = { FOLDER, FORMAT, ANDROID_QUERY, root, exists, itemsFromCatalog, itemsFromAndroid, backup, verify, status, entries, exportEntries,
  objectPath, objectByName, sha256, line, deviceNames };
