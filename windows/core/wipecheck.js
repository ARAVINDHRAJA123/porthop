'use strict';
// Wipe Check: what to move off a phone before it is sold, traded in or reset. The same as Sources/WipeCheck.swift, with the
// same catalogue (wipecheck/apps.json) and the same saved file. PortHop never erases a phone, and it can't see inside other
// apps: for those the person ticks the item themselves.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const { run, supportDir } = require('./shell');
const ios = require('./ios');
const android = require('./android');
const apps = require('./apps');
const vault = require('./vault');
const plist = require('./plist');
const { loadCatalog } = require('./catalog');

const iso = (d = new Date()) => new Date(d).toISOString().replace(/\.\d{3}Z$/, 'Z');

// MARK: catalogue

/// The catalogue bundled with the app (resources/wipecheck), or the repository's own in development and tests.
function catalogue(dir) {
  for (const d of [dir, process.env.PORTHOP_WIPECHECK_DIR, process.resourcesPath && path.join(process.resourcesPath, 'wipecheck'), path.join(__dirname, '..', '..', 'wipecheck')]) {
    if (!d) continue;
    try { const c = JSON.parse(fs.readFileSync(path.join(d, 'apps.json'), 'utf8')); if (Array.isArray(c.apps)) return c; } catch {}
  }
  return null;
}
/// Every page the list can open, so the app opens those and nothing else.
const links = (cat) => new Set([...cat.apps.flatMap((a) => [a.link, ...Object.values(a.links || {})]), ...Object.values(cat.links || {})].filter(Boolean));

// MARK: what is kept

/// A one-way code of the device's identifier, enough to tell two phones apart.
const codeFor = (udid) => crypto.createHash('sha256').update('porthop-wipecheck:' + udid).digest('hex').slice(0, 16);
const folder = () => path.join(supportDir(), 'WipeCheck');
const target = (c) => (c.new ? c.new.kind : c.newKind || c.old.kind);

function load(dir = folder()) {
  try { const c = JSON.parse(fs.readFileSync(path.join(dir, 'check.json'), 'utf8')); return c.format === 1 && c.old && Array.isArray(c.old.apps) ? { ...c, done: c.done || {} } : null; } catch { return null; }
}
/// Keeps the check, or removes it when `check` is null.
function save(check, dir = folder()) {
  const file = path.join(dir, 'check.json');
  if (!check) { try { fs.unlinkSync(file); return true; } catch { return false; } }
  try {
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(file + '.part', JSON.stringify(check, null, 2));
    fs.renameSync(file + '.part', file);
    return true;
  } catch { return false; }
}

// MARK: the list

const tokens = (a) => `${a.name} ${a.id}`.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean);
/// A word on its own in the app's name or identifier; longer words also inside another ("mybank"), so "upi" never matches "cupid".
const matches = (a, words) => { const t = tokens(a); return words.some((w) => t.some((x) => x === w || (w.length >= 4 && x.includes(w)))); };

function sections(c, cat) {
  const old = c.old, to = target(c), same = old.kind === to, way = `${old.kind}>${to}`;
  const text = (how, use) => { const h = how || {}; return h[way] || h[same ? 'same' : 'cross'] || h.any || cat.texts[use] || ''; };
  const newIDs = new Set(((c.new && c.new.apps) || []).map((a) => a.id)), present = new Set(old.apps.map((a) => a.id));
  const risk = Object.fromEntries(cat.groups.map((g) => [g.id, g.risk])), byGroup = {}, known = new Set();
  const noteFor = (onNew) => (onNew == null ? '' : onNew ? 'Installed on the new phone' : 'Not on the new phone yet');
  const item = (id, title, how, link, lose, onNew, note) => ({ id, title, how, link: link || null, lose, state: c.done[id] ? 'done' : 'todo', onNew, note, page: null });
  const add = (g, i) => (byGroup[g] = byGroup[g] || []).push(i);
  for (const e of cat.apps) {
    const mine = e[old.kind].filter((i) => present.has(i));
    if (!mine.length) continue;
    for (const i of mine) known.add(i);
    const there = e[to], onNew = !c.new || !there.length ? null : there.some((i) => newIDs.has(i));
    add(e.group, item('app:' + e.id, e.name, text(e.how, e.use), (e.links && e.links[way]) || e.link || (cat.links || {})[e.use], (e.risk || risk[e.group]) === 'lose', onNew,
      there.length ? noteFor(onNew) : `Not made for ${to === 'ios' ? 'iPhone' : 'Android'}`));
  }
  for (const a of old.apps) {
    if (known.has(a.id)) continue;
    const g = cat.guess.find((x) => matches(a, x.words));
    if (!g) continue;
    const onNew = !c.new || !same ? null : newIDs.has(a.id);
    add(g.group, item('guess:' + a.id, a.name, text(null, g.use), null, risk[g.group] === 'lose', onNew, noteFor(onNew)));
  }
  const out = [{ id: 'phone', title: 'Photos and phone number', why: 'What PortHop can check on the phone itself, and the two things every other sign-in needs.',
    blocks: phoneItems(c).map((i) => ({ how: i.how, link: i.link, items: [i] })) }];
  for (const g of cat.groups) {
    if (!byGroup[g.id]) continue;
    const blocks = [];
    for (const i of byGroup[g.id]) {
      const b = blocks.find((x) => x.how === i.how);
      if (b) { b.items.push(i); if (b.link !== i.link) b.link = null; } else blocks.push({ how: i.how, link: i.link, items: [i] });
    }
    out.push({ id: g.id, title: g.title, why: g.why, blocks });
  }
  return out;
}
const itemsOf = (s) => s.blocks.flatMap((b) => b.items);

function phoneItems(c) {
  const old = c.old, n = (v) => v.toLocaleString();
  const make = (id, title, how, { verified = false, lose = true, note = '', page = null } = {}) => ({ id: 'phone:' + id, title, how, link: null, lose,
    state: verified ? 'verified' : c.done['phone:' + id] ? 'done' : 'todo', onNew: null, note, page });
  const out = [], clouds = old.cloudPhotos || 0;
  // Photos: only a copy PortHop can see counts as checked.
  const cloud = clouds > 0 ? ` Another ${n(clouds)} ${clouds === 1 ? 'is' : 'are'} only in iCloud, and wiping the ${old.noun} doesn't touch ${clouds === 1 ? 'it' : 'those'}.` : '';
  let compared = '';
  if (c.new && c.new.photos != null && old.photos != null) {
    const a = old.photos + clouds, b = c.new.photos + (c.new.cloudPhotos || 0);
    compared = b >= a ? ` The new phone has ${n(b)}.`
      : clouds > 0 ? ` The new phone has ${n(b)}; this one has ${n(a)}, counting iCloud.` : ` The new phone has ${n(b)}, ${n(a - b)} fewer than this one.`;
  }
  if (old.photos > 0) {
    const saved = Math.min(old.inVault || 0, old.photos);
    if (saved === old.photos) out.push(make('photos', 'Photos and videos', `${old.photos === 1 ? 'The only one' : `Every one of the ${n(old.photos)}`} on this ${old.noun} is in your Vault.${cloud}${compared}`, { verified: true, note: 'In your Vault' }));
    else out.push(make('photos', 'Photos and videos', `${n(old.photos)} ${old.photos === 1 ? 'is' : 'are'} on this ${old.noun}${saved > 0 ? `, and ${n(saved)} of them ${saved === 1 ? 'is' : 'are'} in your Vault.` : '.'}${cloud}${compared} Copy them to a drive or this computer, or check on the new phone that they arrived.`,
      { note: saved > 0 ? `${n(old.photos - saved)} not in your Vault` : '', page: 'nav_home' }));
  } else if (old.photos === 0) out.push(make('photos', 'Photos and videos', `There are none on this ${old.noun}.${cloud}`, { verified: true, note: `None on the ${old.noun}` }));
  else out.push(make('photos', 'Photos and videos', `PortHop couldn't read the photo library. Unlock the ${old.noun} and read it again, or check yourself that your photos are somewhere else.`));
  if (old.kind === 'ios') {
    // A backup from the day before the phone was read, or later, has what was on it then.
    const made = old.backup ? new Date(old.backup) : null, fresh = !!made && made.getTime() > new Date(old.read).getTime() - 24 * 3600 * 1000;
    const when = made ? made.toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' }) : '';
    out.push(make('backup', 'Full backup', fresh ? `Finished ${when}. If you find something missing later, it is in there.`
      : `${when ? `The last one is from ${when}.` : `PortHop has no backup of this ${old.noun}.`} Make one now, so there is a way back. Tick this if you rely on an iCloud backup.`, { verified: fresh, note: fresh ? 'Finished' : '', page: fresh ? null : 'nav_backup' }));
  } else {
    out.push(make('files', 'Downloads and other files', 'Look through Download, Documents and Recordings in Files, and copy out what you want to keep.', { page: 'nav_files' }));
  }
  out.push(make('sim', 'Your phone number', 'Move the SIM or eSIM to the new phone, then check that it gets a call and a text there. Banks, WhatsApp and sign-in codes all need it.', { lose: false }));
  out.push(make('account', old.kind === 'ios' ? 'Apple Account' : 'Google Account', (old.kind === target(c) ? 'Sign in to it on the new phone.'
    : 'Sign in to it on another device or on the web, and add a phone number or email it can reach you on.') + ` Until you do, its sign-in codes may only go to this ${old.noun}.`, { lose: false }));
  return out;
}

/// Other apps on the old phone that aren't on the new one. Only two phones of the same kind can be compared by name.
function otherMissing(c, cat) {
  if (!c.new || c.new.kind !== c.old.kind) return null;
  const there = new Set(c.new.apps.map((a) => a.id)), known = new Set(cat.apps.flatMap((e) => e[c.old.kind]));
  return c.old.apps.filter((a) => !there.has(a.id) && !known.has(a.id) && !cat.guess.some((g) => matches(a, g.words))).map((a) => a.name);
}

function verdict(c, list) {
  const items = list.flatMap(itemsOf), todo = items.filter((i) => i.state === 'todo'), lose = todo.filter((i) => i.lose).length;
  if (!todo.length) return { total: items.length, left: 0, lose: 0, title: 'Nothing left on this list',
    detail: `PortHop can't see inside your apps, so for those it goes by your ticks. Look through ${c.old.name} once more, then follow the steps at the end.` };
  return { total: items.length, left: todo.length, lose, title: `${todo.length} thing${todo.length === 1 ? '' : 's'} to do before you wipe ${c.old.name}`,
    detail: lose > 0 ? `${lose === todo.length ? (lose === 1 ? 'It' : 'All of them') : `${lose} of them`} could be gone for good if you wiped it now.`
      : `${todo.length === 1 ? 'This' : 'These'} can be set up again later, but it is easier while this ${c.old.noun} still works.` };
}

/// The last things to do on the old phone, in order. PortHop never does these itself.
function lastSteps(c) {
  const old = c.old, out = [], step = (title, detail) => out.push({ title, detail });
  if (old.kind === 'ios') {
    if (old.noun === 'iPhone') step('Unpair your Apple Watch, if you have one', 'Do it in the Watch app on this iPhone. That also backs the watch up.');
    if (target(c) === 'android') step('Turn off iMessage', "It's in Settings, under Messages. Otherwise texts from people with iPhones may keep going to Apple instead of your new phone.");
    const lock = old.findMy === true ? `Find My is on, so it asks for your Apple Account password. Entering it takes the lock off: without that, the next owner can't use the ${old.noun}.`
      : old.findMy === false ? 'Find My is already off, so the next owner can set it up.'
        : `If Find My is on, it asks for your Apple Account password. Entering it takes the lock off, so the next owner can use the ${old.noun}.`;
    step('Erase it from Settings', `Settings › General › Transfer or Reset ${old.noun} › Erase All Content and Settings. ${lock} If it asks about an eSIM, erase it only if your number already works on the new phone.`);
    step('Take it off your account', `At account.apple.com, open Devices and remove this ${old.noun}.`);
    return out;
  }
  const k = old.accounts;
  step('Take out the SIM and memory card', "A memory card isn't always erased with the phone.");
  step('Remove your accounts', (k == null ? 'Remove each Google account in Settings, under Accounts.' : k === 0 ? 'PortHop found no Google account on it, so there may be nothing to remove.'
    : `It has ${k} Google account${k === 1 ? '' : 's'}. Remove ${k === 1 ? 'it' : 'each one'} in Settings, under Accounts.`)
    + ' If one is left on, the phone can ask its next owner for your password. On a Samsung or Xiaomi phone, sign out of that account too.');
  step('Erase it from Settings', 'Settings › System › Reset options › Erase all data. On a Samsung: Settings › General management › Reset › Factory data reset.');
  step('Take it off your account', 'At myaccount.google.com, open Security › Your devices and sign the old phone out.');
  return out;
}

// MARK: reading a phone

/// Reads the phone: its apps, how many photos it has, and what stands in the way of the next owner. Nothing on it changes.
/// `library` is { smart, user } when the photo library is already open. Returns { phone } or { error }.
async function read(device, tools, cat, { library = null, vaultRoot = null, backups = [], tempRoot = os.tmpdir() } = {}) {
  const droid = device.kind === 'android';
  const d = device.unauthorized ? null : await (droid ? android : ios).details(device, tools);
  if (!d) return { error: droid ? 'Unlock the phone and tap Allow on the “Allow USB debugging?” message, then try again.' : 'Unlock it and tap Trust if it asks, then try again.' };
  const phone = { id: codeFor(device.udid), name: d.name, kind: droid ? 'android' : 'ios', noun: droid ? 'phone' : d.kindWord, model: d.modelName, os: `${d.osName} ${d.osVersion}`, read: iso(), apps: [], cloudPhotos: 0 };
  let items = null;
  if (droid) {
    const own = await android.shell('pm list packages -3', device, tools, 60);
    if (own == null) return { error: 'The app list could not be read. Unlock the phone and try again.' };
    // Some of the apps that matter come with the phone (Samsung Notes, Google Pay), so those are looked for by name.
    phone.apps = androidApps(own, (await android.shell('pm list packages', device, tools, 60)) || '', cat);
    const k = googleAccounts(await android.shell('dumpsys account', device, tools, 20));
    if (k != null) phone.accounts = k;
    const media = await android.shell(vault.ANDROID_QUERY, device, tools, 180);
    if (media != null) items = vault.itemsFromAndroid(media);
  } else {
    const list = await apps.list(device, tools);
    if (!list) return { error: `The app list could not be read. Unlock the ${phone.noun} and try again.` };
    phone.apps = list.map((a) => ({ id: a.id, name: a.name }));
    const r = await run(tools.ideviceInfo, [...ios.base(device), '-q', 'com.apple.fmip', '-k', 'IsAssociated'], { timeout: 10 });
    const f = findMy(r.ok ? r.output : null);
    if (f != null) phone.findMy = f;
    const lib = library || await readLibrary(device, tools, tempRoot);
    if (lib) items = vault.itemsFromCatalog(lib);
  }
  if (items) {
    const here = items.filter((i) => !i.cloudOnly);
    phone.photos = here.length;
    phone.cloudPhotos = items.length - here.length;
    if (vaultRoot && vault.exists(vaultRoot)) {
      const kept = new Set(vault.entries(vaultRoot, device.udid, null).filter((e) => e.files.original).map((e) => e.key));
      if (kept.size) phone.inVault = here.filter((i) => kept.has(i.key)).length;
    }
  }
  const made = backupDate(phone.id, backups);
  if (made) phone.backup = made;
  return { phone };
}

/// The newest finished backup of the phone with this code.
function backupDate(id, backups) {
  const dates = backups.filter((b) => !b.isSnapshot && b.date && codeFor(path.basename(b.path)) === id && finished(b.path)).map((b) => new Date(b.date).getTime());
  return dates.length ? iso(Math.max(...dates)) : null;
}
function finished(dir) {
  try { return plist.parse(fs.readFileSync(path.join(dir, 'Status.plist'))).SnapshotState === 'finished'; } catch { return false; }
}

function androidApps(own, all, cat) {
  const ids = (t) => String(t).split(/\r?\n/).map((l) => l.trim()).filter((l) => l.startsWith('package:')).map((l) => l.slice(8));
  const names = {};
  for (const e of cat.apps) for (const i of e.android) names[i] = e.name;
  return [...new Set([...ids(own), ...ids(all).filter((i) => names[i])])].sort((a, b) => (a < b ? -1 : 1)).map((id) => ({ id, name: names[id] || id }));
}
function findMy(out) { const t = String(out || '').trim().toLowerCase(); return t === 'true' ? true : t === 'false' ? false : null; }
/// How many Google accounts are on the phone. Only the number is kept, never the addresses.
function googleAccounts(out) {
  if (!out || !out.includes('Accounts:')) return null;
  return new Set([...out.matchAll(/Account \{name=([^}]*), type=com\.google\}/g)].map((m) => m[1])).size;
}

async function readLibrary(device, tools, tempRoot) {
  const dir = fs.mkdtempSync(path.join(tempRoot, 'wipe-'));
  try {
    const db = await ios.fetchCatalog(device, tools, dir);
    if (!db) return null;
    let cat = loadCatalog(db);
    if (cat.error) { for (const f of [db + '-wal', db + '-shm']) fs.rmSync(f, { force: true }); cat = loadCatalog(db); }
    return cat.error ? null : cat;
  } finally { fs.rmSync(dir, { recursive: true, force: true }); }
}

// MARK: checklist to print

function html(c, cat) {
  const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  const list = sections(c, cat), v = verdict(c, list), day = (d) => new Date(d).toLocaleString(undefined, { dateStyle: 'long', timeStyle: 'short' });
  let b = "<!doctype html><meta charset=utf-8><title>Safe to Wipe</title><style>body{font:13.5px -apple-system,Segoe UI,sans-serif;margin:36px;color:#1d2433}h1{font-size:24px;margin:0 0 4px}h2{font-size:15px;margin:22px 0 2px}.dim{color:#667;font-size:12.5px}.i{border-bottom:1px solid #dde;padding:8px 0 8px 26px;position:relative;break-inside:avoid}.i:before{content:'\\2610';position:absolute;left:0;font-size:16px}.i.ok:before{content:'\\2611'}ol{padding-left:20px}li{margin:8px 0;break-inside:avoid}</style>";
  b += `<h1>${esc(v.title)}</h1><div class=dim>${esc(c.old.name)} (${esc(c.old.os)}), read by PortHop on ${esc(day(c.old.read))}.${c.new ? ` New phone: ${esc(c.new.name)} (${esc(c.new.os)}).` : ''}</div>`;
  for (const g of list) {
    b += `<h2>${esc(g.title)}</h2><div class=dim>${esc(g.why)}</div>`;
    for (const i of itemsOf(g)) b += `<div class='i${i.state === 'todo' ? '' : ' ok'}'><b>${esc(i.title)}</b>${i.note ? ` <span class=dim>${esc(i.note)}</span>` : ''}${i.state === 'done' ? '' : `<br>${esc(i.how)}`}</div>`;
  }
  b += `<h2>When the list is done</h2><ol>${lastSteps(c).map((s) => `<li><b>${esc(s.title)}</b><br>${esc(s.detail)}</li>`).join('')}</ol>`;
  return b + "<p class=dim>PortHop can't see inside other apps. Ticks on those are yours.</p>";
}

module.exports = { catalogue, links, codeFor, load, save, target, matches, sections, itemsOf, otherMissing, verdict, lastSteps, read, backupDate, androidApps, findMy, googleAccounts, html };
