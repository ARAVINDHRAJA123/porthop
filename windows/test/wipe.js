'use strict';
// Wipe Check against the simulated phones: what it reads, what it must not keep, and that the saved list survives.
const fs = require('node:fs'), path = require('node:path');
const w = require('../core/wipecheck'), vault = require('../core/vault');

module.exports = async ({ T, check, tools, dev, ad }) => {
  const cat = w.catalogue(), dir = path.join(T, 'wipe'), read = (d, o) => w.read(d, tools, cat, { tempRoot: T, ...o });
  const ids = cat.apps.flatMap((a) => a.ios), pkgs = cat.apps.flatMap((a) => a.android), groups = new Set(cat.groups.map((g) => g.id));
  check('Wipe Check catalogue: every app has a group and steps for each pair of phones', new Set(ids).size === ids.length && new Set(pkgs).size === pkgs.length
    && [...w.links(cat)].every((l) => l.startsWith('https://')) && cat.apps.every((a) => groups.has(a.group) && [['ios', 'ios'], ['ios', 'android'], ['android', 'ios'], ['android', 'android']]
      .every(([from, to]) => !a[from].length || (a.how && (a.how[`${from}>${to}`] || a.how[from === to ? 'same' : 'cross'] || a.how.any)) || cat.texts[a.use])));

  process.env.FAKE_WIPE = '1'; process.env.FAKE_FINDMY = 'true';
  const root = vault.root(path.join(T, 'wipe-vault'));
  const a = await read(dev), old = a.phone;
  const named = (p) => p.apps.map((x) => x.id);
  check('Wipe Check reads an iPhone: apps, photos, Find My', old && old.kind === 'ios' && old.noun === 'iPhone' && old.findMy === true && named(old).includes('com.google.Authenticator')
    && old.photos === 50 && old.cloudPhotos === 1 && old.inVault === undefined && !JSON.stringify(old).includes(dev.udid), JSON.stringify(a).slice(0, 400));
  delete process.env.FAKE_FINDMY;
  const items = vault.itemsFromCatalog(require('../core/catalog').loadCatalog(path.join(process.env.FAKE_PHONE, 'PhotoData', 'Photos.sqlite')));
  await vault.backup({ items, device: dev, name: 'Test iPhone', root, tools, job: { cancelled: false, track() {} } });
  const again = (await read(dev, { vaultRoot: root })).phone;
  check('Wipe Check counts the photos the Vault holds; Find My unknown when the phone doesn\'t say', again.inVault > 0 && again.inVault <= again.photos && again.findMy === undefined, JSON.stringify([again.inVault, again.photos]));

  const b = await read(ad), fresh = b.phone;
  check('Wipe Check reads an Android phone: apps that came with it, accounts counted, no addresses kept', fresh && fresh.kind === 'android' && fresh.accounts === 2
    && fresh.apps.some((x) => x.id === 'com.samsung.android.app.notes' && x.name === 'Samsung Notes') && !named(fresh).includes('com.android.chrome') && !JSON.stringify(fresh).includes('example.com'), JSON.stringify(b).slice(0, 400));

  const c = { format: 1, old, new: fresh, done: { 'app:whatsapp': '2026-12-20T12:00:00Z' } };
  const list = w.sections(c, cat), all = list.flatMap(w.itemsOf), find = (id) => all.find((i) => i.id === id);
  check('Wipe Check: iPhone to Android list', find('app:whatsapp').state === 'done' && find('app:whatsapp').how.includes('Transfer to Android') && find('app:yono-sbi').onNew === false
    && find('app:phonepe').onNew === true && find('guess:com.example.coopbank').title === 'Town Co-op Bank' && w.lastSteps(c).some((x) => x.title === 'Turn off iMessage'), JSON.stringify(all.map((i) => i.id)));

  const kept = w.save(c, dir) && w.load(dir), gone = w.save(null, dir) && w.load(dir);
  fs.writeFileSync(path.join(dir, 'check.json'), '{"format":9}');
  check('Wipe Check list is kept, and Start Over deletes it', JSON.stringify(kept) === JSON.stringify(c) && gone === null && w.load(dir) === null);

  const bf = path.join(T, 'wipe-backups', dev.udid); fs.mkdirSync(bf, { recursive: true });
  const state = (x) => fs.writeFileSync(path.join(bf, 'Status.plist'), `<?xml version="1.0"?><plist version="1.0"><dict><key>SnapshotState</key><string>${x}</string></dict></plist>`);
  const entry = [{ path: bf, date: Date.parse('2026-12-20T09:00:00Z') }];
  state('uploading'); const half = w.backupDate(old.id, entry);
  state('finished'); const whole = w.backupDate(old.id, entry), other = w.backupDate(fresh.id, entry);
  check('Wipe Check counts only a finished backup of the same phone', half === null && whole === '2026-12-20T09:00:00Z' && other === null, JSON.stringify([half, whole, other]));

  const page = w.html({ ...c, old: { ...old, name: 'A <b> & C' } }, cat);
  check('Wipe Check page to print', page.includes('A &lt;b&gt; &amp; C') && page.includes('Town Co-op Bank') && page.includes('Transfer or Reset iPhone') && !page.includes(dev.udid));
  const locked = await read({ ...ad, unauthorized: true });
  check('Wipe Check asks for the phone to be unlocked', locked.error && locked.error.includes('Allow'), JSON.stringify(locked));

  // The page's handlers, as the app wires them (wipe-main.js).
  process.env.PORTHOP_WIPE_DIR = path.join(T, 'wipe-page');
  const S = { devices: [dev, ad], device: ad, names: { [dev.udid]: 'Test iPhone', [ad.udid]: 'Pixel 8' }, smart: [], user: [] };
  const load = () => require('../wipe-main')({ S, tools: () => tools, settings: () => ({}), backupFolder: () => path.join(T, 'none'), tempRoot: T, test: true }).handlers;
  const hs = load(), first = hs['wipe:load'](), going = hs['wipe:read']({ udid: dev.udid }), during = hs['wipe:load']();
  const v = await going, there = await hs['wipe:read']({ udid: ad.udid, asNew: true }), one = v.sections[0].blocks[0].items[0].id, ticked = hs['wipe:tick'](one), later = load()['wipe:load'](), back = hs['wipe:tick'](one);
  check('Wipe Check page: read both phones, tick, come back later, untick', first.check === null && during.devices[0].reading && !v.devices.some((d) => d.reading) && v.devices[0].role === 'old' && v.check.target === 'ios'
    && there.check.target === 'android' && there.devices[1].role === 'new' && ticked.verdict.left === there.verdict.left - 1 && later.verdict.left === ticked.verdict.left && back.verdict.left === there.verdict.left, JSON.stringify([there.verdict, ticked.verdict]));
  S.devices = [dev, { ...ad, unauthorized: true }];
  const refused = await hs['wipe:read']({ udid: ad.udid, asNew: true }), shown = hs['wipe:load'](), over = hs['wipe:over']();
  check('Wipe Check page: a phone that says no leaves the list as it was; Start Over', refused.error && shown.error === refused.error && shown.check.new.kind === 'android' && over.check === null && !fs.existsSync(path.join(T, 'wipe-page', 'check.json')), JSON.stringify([refused.error]));
  delete process.env.PORTHOP_WIPE_DIR; delete process.env.FAKE_WIPE;
};
