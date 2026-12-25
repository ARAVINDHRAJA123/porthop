'use strict';
// Runs the cases shared with the Mac edition (../Tests/golden) against the Windows code, so the two can't drift apart.
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const { patternFolder, fileStem } = require('../core/exporter');
const { APPLE_EPOCH } = require('../core/catalog');
const dir = path.join(__dirname, '..', '..', 'Tests', 'golden');
let failed = 0;
const check = (name, ok, why = '') => { if (!ok) failed++; console.log(ok ? 'PASS' : 'FAIL', name, ok ? '' : why); };
const day = (ts) => { const d = new Date((ts + APPLE_EPOCH) * 1000); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };

// The Ask parser runs in a small sandbox holding just the page globals it reads.
const askCases = JSON.parse(fs.readFileSync(path.join(dir, 'ask.json'), 'utf8'));
const src = fs.readFileSync(path.join(__dirname, '..', 'renderer', 'ask-parse.js'), 'utf8');
const misses = [];
for (const c of askCases) {
  const ctx = c.context || {};
  const sandbox = { destCache: (ctx.destinations || []).map((d) => ({ name: d.name, kind: d.kind, path: '/tmp/' + d.name })),
    state: { smart: [], user: (ctx.userAlbums || []).map((a) => ({ id: a.id, title: a.title })), people: (ctx.people || []).map((a) => ({ id: a.id, title: a.title })) }, isAndroid: () => !!ctx.isAndroid,
    DATA_KINDS: [['messages', 'Messages'], ['whatsapp', 'WhatsApp'], ['contacts', 'Contacts'], ['notes', 'Notes'], ['calendar', 'Calendar'], ['calls', 'Call Log'], ['safari', 'Safari'], ['photos', 'Photos & Videos'], ['voiceMemos', 'Voice Memos'], ['files', 'Backup Files']],
    FILTERS: [['all', 'All'], ['photos', 'Photos'], ['videos', 'Videos'], ['live', 'Live Photos'], ['screenshots', 'Screenshots'], ['favorites', 'Favorites'], ['heic', 'HEIC']],
    bytes: (n) => String(n) };
  vm.createContext(sandbox);
  vm.runInContext(src + '\nthis.result = parseAsk(' + JSON.stringify(c.text) + ');', sandbox);
  const i = sandbox.result, got = {};
  if (i.route) got.route = i.route;
  if (i.album) got.album = i.album;
  if (i.filter) got.filter = i.filter;
  if (i.from != null) { got.from = day(i.from); got.to = day(i.to); }
  if (i.minBytes) got.minBytes = i.minBytes;
  if (i.dest) got.dest = i.dest.name;
  const want = c.expect || {};
  const same = JSON.stringify(Object.entries(got).sort()) === JSON.stringify(Object.entries(want).sort());
  if (!same) misses.push(`${c.text}: got ${JSON.stringify(got)}, expected ${JSON.stringify(want)}`);
}
check(`shared Ask cases (${askCases.length})`, askCases.length && !misses.length, '\n  ' + misses.join('\n  '));

const patCases = JSON.parse(fs.readFileSync(path.join(dir, 'patterns.json'), 'utf8'));
const pmiss = [];
for (const c of patCases) {
  const [y, m, d] = c.date.split('-').map(Number);
  const [hh, mm, ss] = (c.time || '12:00:00').split(':').map(Number);
  const ts = new Date(y, m - 1, d, hh, mm, ss).getTime() / 1000 - APPLE_EPOCH;
  const a = { ts, directory: c.directory, filename: c.filename || 'IMG_0001.JPG', isVideo: !!c.video, isScreenshot: !!c.screenshot };
  if ('name' in c) {
    const got = fileStem(c.name, a, c.album, c.device || '', a.filename);
    if (got !== c.expectName) pmiss.push(`name ${c.name}: got ${got}, expected ${c.expectName}`);
  } else {
    const got = patternFolder(c.pattern, a, c.album, c.device || '').split(path.sep).join('/');
    if (got !== c.expect) pmiss.push(`${c.pattern}: got ${got}, expected ${c.expect}`);
  }
}
check(`shared folder-pattern cases (${patCases.length})`, patCases.length && !pmiss.length, '\n  ' + pmiss.join('\n  '));
// What is in a folder already and what is new (runs at the end: it reads files side by side).
async function alreadyCases() {
  const os = require('node:os'), { count, copied } = require('../core/already'), { MANIFEST } = require('../core/exporter');
  const g = JSON.parse(fs.readFileSync(path.join(dir, 'already.json'), 'utf8')), dest = fs.mkdtempSync(path.join(os.tmpdir(), 'porthop-already-')), miss = [];
  for (const [name, size] of Object.entries(g.files)) { fs.mkdirSync(path.dirname(path.join(dest, name)), { recursive: true }); fs.writeFileSync(path.join(dest, name), Buffer.alloc(size)); }
  fs.writeFileSync(path.join(dest, MANIFEST), JSON.stringify(Object.fromEntries(g.record.map(([remote, preferredPath, exportedPath, sourceSize, exportedSize]) => [remote, { preferredPath, exportedPath, sourceRemotePath: remote, sourceSize, exportedSize }]))));
  const ts = new Date(2024, 10, 15, 12).getTime() / 1000 - APPLE_EPOCH;
  const assets = g.assets.map((a) => ({ id: a.id, filename: a.name, originalFilename: a.name, directory: 'DCIM/100APPLE', remotePath: 'DCIM/100APPLE/' + a.name, fileSize: a.size, ts, yearMonth: '2024-11',
    isHEIC: a.name.endsWith('.HEIC'), isVideo: !!a.video, isLivePhoto: !!a.live, isEdited: !!a.edited, isCloudOnly: !!a.cloud }));
  for (const c of g.cases) {
    const got = await count(assets.filter((a) => c.only.includes(a.id)), c.options, dest), want = { there: c.there, new: c.new, newBytes: c.newBytes, cloud: c.cloud, room: c.room };
    if (JSON.stringify(got) !== JSON.stringify(want)) miss.push(`${c.name}: got ${JSON.stringify(got)}`);
  }
  const marked = [...await copied(assets, [dest])].sort();
  if (marked.join() !== g.copied.join()) miss.push(`copied: got ${marked}`);
  fs.rmSync(dest, { recursive: true, force: true });
  check(`shared cases of what is copied already (${g.cases.length})`, g.cases.length && !miss.length, '\n  ' + miss.join('\n  '));
}
// What a failure is called and what to do about it.
const troubles = JSON.parse(fs.readFileSync(path.join(dir, 'trouble.json'), 'utf8')), tmiss = [], tpage = {};
vm.createContext(tpage);
vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'renderer', 'trouble.js'), 'utf8') + '\nObject.assign(this, { troubleCause, makeTrouble, words: TROUBLE_WORDS });', tpage);
for (const [text, on, want] of troubles.causes) { const got = tpage.troubleCause(text, on === 'android'); if (got !== want) tmiss.push(`"${text}": got ${got}, expected ${want}`); }
for (const [cause, w] of Object.entries(troubles.words)) {
  const mine = tpage.words[cause], steps = w.steps || w.windows;
  if (!steps) { if (mine) tmiss.push(`${cause} is only for the Mac`); continue; }
  if (!mine || mine[0] !== w.title || JSON.stringify(mine[1]) !== JSON.stringify(steps)) { tmiss.push(`words for ${cause}`); continue; }
  const shown = tpage.makeTrouble(cause, 'x', 'iPad');
  if ((shown.title + shown.steps.join('')).includes('{') || !!shown.steps.length !== shown.canRetry) tmiss.push(`steps for ${cause}`);
}
for (const cause of Object.keys(tpage.words)) if (!troubles.words[cause]) tmiss.push(`${cause} is not in the shared list`);
check(`shared failure causes and steps (${troubles.causes.length} messages, ${Object.keys(troubles.words).length} causes)`, !tmiss.length, '\n  ' + tmiss.join('\n  '));
// The file browser's orders.
const fsort = JSON.parse(fs.readFileSync(path.join(dir, 'filesort.json'), 'utf8')), smiss = [];
const { fileStamp } = require('../core/ios'), page = {};
vm.createContext(page);
vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'renderer', 'file-sort.js'), 'utf8') + '\nthis.sortFiles = sortFiles;', page);
for (const [text, want] of fsort.stamps) if (fileStamp(text) !== want) smiss.push(`date "${text}": got ${fileStamp(text)}`);
const listing = fsort.listing.map((e) => ({ name: e.name, isDirectory: !!e.dir, size: e.size, stamp: fileStamp(e.modified) }));
for (const [how, want] of Object.entries(fsort.expect)) {
  const [field, way] = how.split(' '), got = page.sortFiles(listing, field, way === 'up').map((e) => e.name);
  if (got.join('|') !== want.join('|')) smiss.push(`${how}: got ${got.join(', ')}`);
}
check(`shared file sort cases (${Object.keys(fsort.expect).length})`, !smiss.length, '\n  ' + smiss.join('\n  '));
// Remove location: the same small files the Mac checks, scrubbed in a scratch copy.
const os = require('node:os');
const { scrub } = require('../core/location');
const locDir = path.join(dir, 'location'), work = fs.mkdtempSync(path.join(os.tmpdir(), 'porthop-loc-'));
const lmiss = [];
const locCases = JSON.parse(fs.readFileSync(path.join(locDir, 'expect.json'), 'utf8'));
for (const e of locCases) {
  const f = path.join(work, e.file);
  fs.copyFileSync(path.join(locDir, e.file), f);
  const before = fs.statSync(f).size, ok = scrub(f), after = fs.readFileSync(f);
  const has = (x) => after.indexOf(Buffer.from(x, 'latin1')) >= 0;
  const left = e.gone.filter(has), lost = e.kept.filter((k) => !has(k));
  if (!ok || before !== after.length || left.length || lost.length) lmiss.push(`${e.file}: scrubbed ${ok}, still there ${left}, lost ${lost}`);
}
fs.rmSync(work, { recursive: true, force: true });
check(`shared remove-location files (${locCases.length})`, locCases.length === 3 && !lmiss.length, '\n  ' + lmiss.join('\n  '));

const { isNewer } = require('../core/updates');
const verCases = JSON.parse(fs.readFileSync(path.join(dir, 'versions.json'), 'utf8'));
const vmiss = verCases.filter((c) => isNewer(c.candidate, c.current) !== c.newer).map((c) => JSON.stringify(c));
check(`shared update-version cases (${verCases.length})`, verCases.length && !vmiss.length, '\n  ' + vmiss.join('\n  '));

// Wipe Check: the list, headline and last steps for the same two phones.
const wipe = require('../core/wipecheck');
const wipeCat = wipe.catalogue(), wipeCases = JSON.parse(fs.readFileSync(path.join(dir, 'wipecheck.json'), 'utf8')), wmiss = [];
for (const c of wipeCases) {
  const list = wipe.sections(c.check, wipeCat), v = wipe.verdict(c.check, list);
  const got = { left: v.left, lose: v.lose, total: v.total, title: v.title, detail: v.detail, other: wipe.otherMissing(c.check, wipeCat),
    sections: list.map((g) => ({ id: g.id, blocks: g.blocks.map((b) => ({ how: b.items[0].id === 'phone:backup' ? null : b.how, link: b.link,
      items: b.items.map((i) => [i.id, i.title, i.state, i.lose ? 'lose' : 'redo', i.onNew == null ? '-' : i.onNew ? 'yes' : 'no', i.note, i.page || '']) })) })),
    steps: wipe.lastSteps(c.check).map((x) => [x.title, x.detail]) };
  for (const k of Object.keys(c.expect)) if (JSON.stringify(got[k]) !== JSON.stringify(c.expect[k])) wmiss.push(`${c.name}, ${k}: got ${JSON.stringify(got[k])}`);
}
check(`shared Wipe Check cases (${wipeCases.length})`, wipeCases.length && !wmiss.length, '\n  ' + wmiss.join('\n  '));
alreadyCases().then(() => { console.log(failed ? `${failed} FAILED` : 'ALL PASSED'); process.exit(failed ? 1 : 0); });
