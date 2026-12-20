'use strict';
// PH-1 Vault, PH-2 Tune-up and PH-3 Pro licences against the simulated phones: the same cases as the Mac's engine tests.
const fs = require('node:fs'), path = require('node:path');
const { DatabaseSync } = require('node:sqlite');
const { execFileSync } = require('node:child_process');
const { Job } = require('../core/shell');
const ios = require('../core/ios'), android = require('../core/android');
const { loadCatalog } = require('../core/catalog');
const vault = require('../core/vault');
const tuneup = require('../core/tuneup');
const licence = require('../core/licence');

const filesBelow = (dir) => {
  const out = [];
  const walk = (d) => { let names = []; try { names = fs.readdirSync(d, { withFileTypes: true }); } catch { return; } for (const n of names) { const p = path.join(d, n.name); if (n.isDirectory()) walk(p); else out.push(p); } };
  walk(dir);
  return out;
};

module.exports = async function ph({ T, check, macTests, tools, dev, cat, ad, droid }) {
  let failures = 0;
  const ok = (name, cond, detail = '') => { if (!cond) failures++; check(name, cond, detail); };
  const name = 'Test iPhone';

  // Vault: the simulated iPhone twice (nothing copied the second time), then after a photo was deleted on it.
  const r = vault.root(path.join(T, 'vaultdisk'));
  const items = vault.itemsFromCatalog(cat);
  const v1 = await vault.backup({ items, device: dev, name, root: r, tools, job: new Job() });
  const objects1 = filesBelow(path.join(r, 'objects')).length;
  const v2 = await vault.backup({ items, device: dev, name, root: r, tools, job: new Job() });
  fs.cpSync(path.join(T, 'phone'), path.join(T, 'phone2'), { recursive: true });
  fs.rmSync(path.join(T, 'phone2/DCIM/101APPLE/IMG_0040.JPG'));
  const db = new DatabaseSync(path.join(T, 'phone2/PhotoData/Photos.sqlite'));
  db.exec('DELETE FROM ZASSET WHERE Z_PK=40; DELETE FROM ZADDITIONALASSETATTRIBUTES WHERE ZASSET=40;');
  db.close();
  const before = process.env.FAKE_PHONE;
  process.env.FAKE_PHONE = path.join(T, 'phone2');
  const cat2 = loadCatalog(await ios.fetchCatalog(dev, tools, path.join(T, 'db2')));
  const v3 = await vault.backup({ items: vault.itemsFromCatalog(cat2), device: dev, name, root: r, tools, job: new Job() });
  process.env.FAKE_PHONE = before;
  const st = vault.status(r);
  const kept = vault.entries(r, dev.udid, null);
  const gone = kept.find((e) => e.name === 'IMG_0040.JPG');
  const snap3 = JSON.parse(fs.readFileSync(v3.snapshot, 'utf8'));
  ok('vault: first backup stores every file once (a copy under another name is kept once), skips the iCloud-only item',
    v1.items === 51 && v1.newItems === 50 && v1.newFiles === 57 && v1.duplicates === 1 && v1.cloudOnly === 1 && !v1.errors.length && objects1 === 56
    && items.filter((i) => i.kind === 'live').length === 6 && vault.line(v1).startsWith('50 new · ') && vault.line(v1).endsWith(' · 0 errors'),
  JSON.stringify({ ...v1, errors: v1.errors.slice(0, 3), objects1 }));
  ok('vault: second backup copies nothing; a photo deleted on the phone is kept and marked',
    v2.newFiles === 0 && v2.newItems === 0 && v2.duplicates === 0 && v3.newFiles === 0 && v3.deletedOnPhone === 1 && gone && gone.deletedOn
    && fs.existsSync(vault.objectByName(r, gone.files.original)) && snap3.deletedOnPhone[0].name === 'IMG_0040.JPG' && st.snapshots.length === 3 && st.objects === 56,
  JSON.stringify({ v2: v2.newFiles, v3: v3.deletedOnPhone, snaps: st.snapshots.length, objects: st.objects }));
  ok('vault on Windows: no Browse folder (no file clones), PortHop shows the vault itself', !fs.existsSync(path.join(r, 'Browse')) && !v1.browse);

  // A crash part-way, then a clean run; verify finds a damaged file; export by date never copies twice.
  const cr = vault.root(path.join(T, 'vault-crash'));
  const crashed = await vault.backup({ items, device: dev, name, root: cr, tools, job: new Job(), crashAfterFiles: 10 });
  const leftovers = filesBelow(path.join(cr, 'tmp')).length;
  fs.writeFileSync(path.join(cr, 'tmp', 'junk.part'), 'half a file');
  const after = await vault.backup({ items, device: dev, name, root: cr, tools, job: new Job() });
  const clean = await vault.verify(cr, { sample: 1 });
  const objs = filesBelow(path.join(cr, 'objects'));
  ok('vault: a crash part-way leaves no partial file; the next run finishes cleanly',
    crashed.crashed && !crashed.snapshot && leftovers > 0 && after.newFiles === 47 && after.snapshot && !fs.existsSync(path.join(cr, 'tmp'))
    && objs.length === 56 && !objs.some((f) => f.endsWith('.part')) && clean.checked === 56 && !clean.damaged.length && !clean.missing.length,
  JSON.stringify({ crashed: crashed.crashed, leftovers, after: after.newFiles, clean }));
  const victim = vault.entries(cr, dev.udid, null).find((e) => e.name === 'IMG_0010.JPG').files.original;
  const vf = vault.objectByName(cr, victim);
  const bytes = fs.readFileSync(vf); bytes[100] ^= 0xff; fs.writeFileSync(vf, bytes);
  const bad = await vault.verify(cr);
  const pick = vault.entries(r, dev.udid, null).filter((e) => (e.taken || 0) >= 978307200 + 780000000 - 20 * 86400 * 3.3);
  const x1 = await vault.exportEntries(pick, r, path.join(T, 'vault-out')), x2 = await vault.exportEntries(pick, r, path.join(T, 'vault-out'));
  const parts = pick.reduce((t, e) => t + Object.keys(e.files).length, 0);
  ok('vault: verify reports a damaged file; export restores by date and never copies twice',
    bad.damaged.length === 1 && bad.damaged[0].endsWith(victim) && pick.length === 22 && x1.copied === parts && !x1.failed && x2.copied === 0 && x2.skipped === parts,
  JSON.stringify({ bad, pick: pick.length, parts, x1, x2 }));

  // The same photo on the Android phone is stored once: both phones' items point at one file.
  const dup = path.join(droid, 'DCIM/Camera/DUP_0005.jpg');
  if (!fs.existsSync(dup)) fs.copyFileSync(path.join(T, 'phone/DCIM/100APPLE/IMG_0005.JPG'), dup);
  const aItems = vault.itemsFromAndroid(await android.shell(vault.ANDROID_QUERY, ad, tools, 60));
  const objBefore = filesBelow(path.join(r, 'objects')).length;
  const a1 = await vault.backup({ items: aItems, device: ad, name: 'Pixel 8', root: r, tools, job: new Job() });
  const a2 = await vault.backup({ items: aItems, device: ad, name: 'Pixel 8', root: r, tools, job: new Job() });
  const h = await vault.sha256(dup);
  const both = vault.entries(r, ad.udid, null).some((e) => (e.files.original || '').startsWith(h)) && vault.entries(r, dev.udid, null).some((e) => (e.files.original || '').startsWith(h));
  ok("vault: an Android phone's photos join the same vault; a photo the iPhone already gave is stored once",
    aItems.length >= 3 && a1.newFiles === aItems.length && a1.duplicates >= 1 && !a1.errors.length && a2.newFiles === 0 && both
    && filesBelow(path.join(r, 'objects')).length === objBefore + aItems.length - a1.duplicates && aItems.every((i) => i.taken),
  JSON.stringify({ n: aItems.length, a1: { ...a1, errors: a1.errors }, a2: a2.newFiles, both }));

  // Tune-up on a simulated Xiaomi phone: measure, switch off 10 things, measure again, undo all: the phone is as it was.
  process.env.FAKE_ANDROID_BRAND = 'Xiaomi';
  process.env.FAKE_ANDROID_CMDLOG = path.join(T, 'tune-cmds.log');
  const stateFile = path.join(path.dirname(droid), path.basename(droid) + '.state.json');
  fs.rmSync(stateFile, { force: true });
  const s = await tuneup.readState(ad, tools);
  const prof = tuneup.profileFor(s, tuneup.profiles(path.join(macTests, '..', 'profiles')));
  const cands = tuneup.candidates(prof, s);
  const b = (await tuneup.measure(ad, tools, s, 0)).measurement;
  const choices = cands.filter((c) => c.status === 'available' && c.item.action === 'disable').slice(0, 7).map((c) => ({ item: c.item }));
  choices[2].removeForUser = true;
  choices.push({ item: prof.items.find((i) => i.action === 'animation') });
  const dir = path.join(T, 'tuneups');
  const { journal } = await tuneup.apply(choices, prof, ad, tools, s, b, dir);
  const s2 = await tuneup.readState(ad, tools);
  const aft = (await tuneup.measure(ad, tools, s2, 0)).measurement;
  const jj = tuneup.saveAfter(aft, journal, dir);
  const outstanding = tuneup.outstanding(ad.udid, dir);
  const report = tuneup.reportHTML(jj);
  const undo = await tuneup.undoAll(ad.udid, ad, tools, dir);
  const end = JSON.parse(fs.readFileSync(stateFile, 'utf8'));
  const log = fs.readFileSync(path.join(T, 'tune-cmds.log'), 'utf8');
  const touched = ['com.miui.home', 'com.google.android.gms', 'com.miui.securitycenter', 'com.android.settings', 'com.android.systemui']
    .some((p) => log.includes(`disable-user --user 0 ${p}`) || log.includes(`uninstall -k --user 0 ${p}`));
  ok('tune-up: Xiaomi profile, nothing pre-ticked until checked on a real phone, protected apps never offered',
    prof.id === 'xiaomi_hyperos' && s.launcher === 'com.miui.home' && cands.every((c) => !c.tickedByDefault) && tuneup.isProtected('com.miui.home', s)
    && tuneup.isProtected('com.google.android.inputmethod.latin', s) && cands.find((c) => c.item.package === 'com.miui.msa.global').status === 'available'
    && cands.find((c) => c.item.package === 'com.miui.player').status === 'not on this phone', JSON.stringify(cands.map((c) => [c.id, c.status])));
  ok('tune-up: measured before and after, 10 changes journaled, undo all puts the phone back exactly',
    b.launcherJank === 30 && b.settingsJank === 30 && b.freeRAMKB === 2000000 && b.temperatureC === 31.2 && journal.entries.length === 10
    && journal.entries.every((e) => e.state === 'applied') && aft.launcherJank === 12 && outstanding === 10 && undo.reverted === 10 && !undo.failed.length
    && !end.disabled.length && !end.removed.length && !Object.keys(end.settings).length && !touched && tuneup.outstanding(ad.udid, dir) === 0
    && report.includes('Tune-up report') && report.includes('30.0%') && report.includes('12.0%'), JSON.stringify({ b, aft, n: journal.entries.length, outstanding, undo, end, touched }));
  process.env.FAKE_BATTERY = '20';
  const low = await tuneup.apply(choices, prof, ad, tools, await tuneup.readState(ad, tools), null, dir);
  delete process.env.FAKE_BATTERY;
  process.env.FAKE_INPUT_BLOCKED = '1';
  const blocked = await tuneup.measure(ad, tools, s, 0);
  delete process.env.FAKE_INPUT_BLOCKED;
  ok("tune-up: refuses below 30% battery; explains Xiaomi's USB debugging (Security settings) switch", /30%/.test(low.error || '') && blocked.error === tuneup.INPUT_BLOCKED);
  delete process.env.FAKE_ANDROID_BRAND; delete process.env.FAKE_ANDROID_CMDLOG;

  // Pro licence keys (shared cases).
  const g = path.join(macTests, 'golden', 'licence');
  const key = Buffer.from(fs.readFileSync(path.join(g, 'test-key.pub'), 'utf8').trim(), 'base64');
  const cases = JSON.parse(fs.readFileSync(path.join(g, 'cases.json'), 'utf8'));
  const wrong = cases.cases.filter((c) => {
    const res = licence.check(c.key, key, cases.buildDate);
    return res.status !== c.status || (c.until && (!res.info || res.info.updatesUntil !== c.until));
  }).map((c) => c.name);
  // The command line: the vault needs Pro; a key from the shared cases unlocks it (checked against the test key on a fixed date).
  const env = { ...process.env, PORTHOP_LICENCE_KEY: key.toString('base64'), PORTHOP_LICENCE_DIR: path.join(T, 'lic'), PORTHOP_BUILD_DATE: cases.buildDate };
  const cli = (...a) => { try { return { code: 0, out: execFileSync(process.execPath, [path.join(__dirname, '..', 'cli.js'), ...a], { encoding: 'utf8', env, stdio: ['ignore', 'pipe', 'ignore'] }) }; } catch (e) { return { code: e.status, out: String(e.stdout || '') }; } };
  const cv = path.join(T, 'cli-vault');
  const c1 = cli('vault', cv), c2 = cli('licence', 'PORTHOP-nonsense'), c3 = cli('licence', cases.cases[0].key), c4 = cli('vault', cv, '--json'), c5 = cli('vault', cv, '--json');
  const c6 = cli('vault', 'status', cv), c7 = cli('vault', 'verify', cv), c8 = cli('vault', 'export', cv, path.join(T, 'cli-restore'), '--album', 'Goa Trip', '--json');
  ok('porthop vault and licence: Pro needed to back up; status, verify and export from the vault', c1.code === 4 && c2.code === 2 && c3.code === 0 && c3.out.includes('PortHop Pro · updates until')
    && c4.code === 0 && JSON.parse(c4.out).new === 50 && JSON.parse(c4.out).onlyInICloud === 1 && JSON.parse(c5.out).newFiles === 0 && c6.out.includes('56 files') && c7.code === 0
    && c8.code === 0 && JSON.parse(c8.out).copied === 3, JSON.stringify([c1.code, c2.code, c3, c4.out.slice(0, 200), c6.out.slice(0, 80), c7.code, c8.out]));
  const touch = path.join(T, 'unpaired'); fs.writeFileSync(touch, '');
  const pairRun = (extra) => { try { return execFileSync(process.execPath, [path.join(__dirname, '..', 'cli.js'), 'pair'], { encoding: 'utf8', env: { ...env, ...extra }, stdio: ['ignore', 'pipe', 'pipe'] }); } catch (e) { return 'FAILED ' + e.stdout + e.stderr; } };
  const p1 = pairRun({ FAKE_UNPAIRED: touch }), p2 = pairRun({});
  ok('porthop pair: an untrusted device is asked to trust this computer', p1.includes('now trusts') && p2.includes('trusts this computer.'), JSON.stringify([p1, p2]));
  ok('Pro licence keys (shared cases) and the email hash', !wrong.length && licence.emailHash(cases.email) === cases.emailHash && licence.check('x', null, '2026-12-11').status === 'invalid', JSON.stringify(wrong));
  return failures;
};
