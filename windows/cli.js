'use strict';
// porthop: PortHop's engine from PowerShell or Command Prompt, for scripts and power users. The same rules as the app:
// nothing on the device is changed, nothing in the destination is overwritten, and running a copy again copies only
// what is new. porthop.cmd (next to PortHop.exe) runs this file with the app's own Electron in Node mode.
const fs = require('node:fs'), path = require('node:path'), os = require('node:os');
const { locateTools, Job, bytes } = require('./core/shell');
const ios = require('./core/ios'), android = require('./core/android');
const { loadCatalog } = require('./core/catalog');
const { exportAssets, TOKENS } = require('./core/exporter');
const bk = require('./core/backup');
const spyware = require('./core/spyware'), apps = require('./core/apps'), music = require('./core/music');
const version = require('./package.json').version;

const args = process.argv.slice(2);
const flag = (n) => { const i = args.indexOf(n); if (i < 0) return false; args.splice(i, 1); return true; };
const option = (n) => { const i = args.indexOf(n); if (i < 0 || i + 1 >= args.length) return null; const v = args[i + 1]; args.splice(i, 2); return v; };
const fail = (s, code = 2) => { process.stderr.write(s + '\n'); process.exit(code); };
const emit = (v) => console.log(JSON.stringify(v, null, 2));
// An encrypted backup's password: typed at a prompt that doesn't show it, or the first line piped in. On the command line
// it would be in the process list, where other programs can read it.
function askPassword() {
  const input = process.stdin;
  return new Promise((resolve) => {
    if (input.isTTY && typeof input.setRawMode === 'function') {
      let typed = '';
      const done = (value) => { input.removeListener('data', onKey); input.setRawMode(false); input.pause(); process.stderr.write('\n'); resolve(value); };
      const onKey = (chunk) => {
        for (const ch of String(chunk)) {
          if (ch === '\r' || ch === '\n' || ch === '\u0004') return done(typed || null);
          if (ch === '\u0003') { done(null); process.exit(130); }
          if (ch === '\u001b') return;   // an arrow or function key: not part of a password
          if (ch === '\u007f' || ch === '\b') typed = Array.from(typed).slice(0, -1).join('');
          else if (ch >= ' ') typed += ch;
        }
      };
      input.setRawMode(true);   // before the prompt, so nothing typed after it is shown
      process.stderr.write('Backup password: ');
      input.setEncoding('utf8'); input.on('data', onKey); input.resume();
      return;
    }
    let text = '';
    const finish = () => { input.pause(); resolve(text.split(/\r?\n/)[0] || null); };
    input.setEncoding('utf8');
    input.on('data', (d) => { text += d; if (/\r?\n/.test(text)) finish(); });
    input.on('end', finish);
    input.on('error', () => resolve(null));
    input.resume();
  });
}
const usage = `porthop ${version}: copy photos and videos off an iPhone or iPad, from a terminal.

  porthop devices                    the connected devices
  porthop groups                     the photo groups on the device: Library, Hidden, Favorites, albums, people…
  porthop copy <group> <folder>      copy a group (its id or name); running it again copies only what is new
      --pattern "{year}/{month}"     folders inside <folder>
      --names "{year}-{month}-{day} {hour}.{minute}.{second}"   rename the copies
      --heic-to-jpeg  --edited  --live  --original-names  --no-location  --no-report  --no-dates
  porthop backup <folder> [--wait]   a full backup in the same format as Apple's; --wait waits up to 10 minutes for the
                                     device to be unlocked and trusted (a broken screen: unlock it with a keyboard)
  porthop verify <backup folder>     check a finished backup: complete, nothing missing, and what's in it
  porthop pair                       check that the device trusts this computer, or ask it to (waits up to 2 minutes)
  porthop music <folder>             copy the iPhone's songs and ringtones (Artist/Album/01 Title)
  porthop apps                       the apps installed on the iPhone, iPad or Android phone
  porthop indicators [file.stix2]    download the public spyware indicators (or add a file someone sent you)
  porthop check <backup folder>      check an iPhone backup for known spyware (exit code 1 when something matches)
  porthop check                      check a connected Android phone for known spyware and stalkerware
      an encrypted backup's password is asked for, or read from the first line piped in
  porthop vault <drive>              back up the connected iPhone or Android phone into <drive>\\PortHop Vault:
                                     only what's new is copied, each file is kept once, each backup is a dated snapshot (Pro)
  porthop vault status <drive>       the vault's phones, snapshots and size
  porthop vault verify <drive>       re-check 2% of the files plus each phone's latest snapshot (exit code 1 if any changed)
  porthop vault export <drive> <folder> [--from 2024-01-01] [--to 2024-12-31] [--album "Goa Trip"] [--no-location]
                                     copy files out of the vault into year and month folders (never overwrites)
  porthop licence [key]              show PortHop Pro's status, or enter a licence key

  Pattern tokens: ${TOKENS}
  Options: --device <id> picks a device when several are connected; --json prints machine-readable results.`;

(async () => {
  const json = flag('--json'), wanted = option('--device');
  const command = args.shift();
  if (!command || ['-h', '--help', 'help'].includes(command)) { console.log(usage); return; }
  if (command === 'version' || command === '--version') { console.log(`porthop ${version}`); return; }
  // Prints a spyware check and exits: 0 when nothing matched, 1 when something did.
  const report = (r) => {
    if (json) {
      emit({ matches: r.findings.map((f) => ({ area: f.area, found: f.found, spyware: f.indicator.malware, source: f.indicator.source, when: f.when })),
        checked: r.checked, notAvailable: r.missing, indicators: r.indicatorCount, warnings: r.warnings, review: r.review.map((g) => ({ title: g.title, apps: g.apps })) });
    } else {
      console.log(r.findings.length ? `${r.findings.length} match(es) with known spyware:` : `No known spyware found (checked against ${r.indicatorCount} indicators).`);
      for (const f of r.findings) console.log(`  ${f.area}: ${f.found}  [${f.indicator.malware}, ${f.indicator.source}]${f.when ? '  ' + f.when : ''}`);
      for (const w of r.warnings) console.log(`Warning: ${w}`);
      for (const g of r.review) console.log(`${g.title}: ${g.apps.join(', ')}`);
      if (r.findings.length) console.log('A match can be a false alarm, but get expert help: securitylab.amnesty.org, accessnow.org/help');
    }
    process.exit(r.findings.length ? 1 : 0);
  };
  const indicators = () => { const set = spyware.load(); if (set.isEmpty) fail('No spyware indicators yet. Run: porthop indicators', 3); return set; };
  if (command === 'indicators') {
    if (args[0]) { const problem = spyware.addFile(path.resolve(args[0])); if (problem) fail(problem); }
    else {
      const problem = await spyware.download();
      if (problem && spyware.load().isEmpty) fail(problem, 1);
      if (problem) process.stderr.write(problem + '\n');
    }
    const n = spyware.load().count, sources = spyware.sources().length;
    if (json) emit({ indicators: n, sources }); else console.log(`${n} indicators from ${sources} source${sources === 1 ? '' : 's'}.`);
    return;
  }
  const password = option('--password');
  if (password !== null) process.stderr.write('Note: other programs can read a password given with --password. Leave it out and porthop asks for it.\n');
  if (command === 'check' && args[0]) {
    const set = indicators();
    let o = await bk.BackupReader.open(path.resolve(args[0]), password);
    if (o.needsPassword && password === null) {
      const typed = await askPassword();
      if (typed) o = await bk.BackupReader.open(path.resolve(args[0]), typed);
    }
    if (o.needsPassword) fail('This backup is encrypted. Run porthop in a terminal to type its password, or pipe it in: porthop check <folder> < password-file');
    if (o.wrongPassword) fail("That password didn't open the backup.");
    if (!o.reader) fail("That folder isn't a readable backup (it should hold Manifest.db).", 3);
    let r;
    try { r = await spyware.scanBackup(o.reader, set); } finally { o.reader.close(); }
    report(r);
  }
  // Checks a finished backup: did it complete, is every file it lists there, and what's in it (no device needed).
  if (command === 'verify' && args[0]) {
    const folder = path.resolve(args[0]);
    let r = await bk.inspect(folder, password);
    if (r.needsPassword && password === null) { const typed = await askPassword(); if (typed) r = await bk.inspect(folder, typed); }
    if (json) emit({ finished: r.finished, encrypted: r.encrypted, opened: r.opened, files: r.files, bytes: r.bytes, missing: r.missing,
      passwordsIncluded: r.passwordsIncluded, healthIncluded: r.healthIncluded, verdict: r.verdict, contents: Object.fromEntries(r.items.map((i) => [i.id, i.detail])) });
    else { console.log(r.verdict); console.log(`${r.files} files, ${(r.bytes / 1e9).toFixed(2)} GB${r.encrypted ? ', password protected' : ''}`); for (const i of r.items) console.log(`  ${i.ok ? '✓' : '–'} ${i.title}: ${i.detail}`); }
    process.exit(r.good ? 0 : 1);
  }
  // PortHop Pro: checked here against the key shipped with PortHop (nothing is sent anywhere). porthop.cmd runs the app's own
  // Electron; plain Node (development and tests) may point at another key and folder.
  const lic = require('./core/licence'), vault = require('./core/vault');
  const packaged = !!process.versions.electron;
  const licDir = !packaged && process.env.PORTHOP_LICENCE_DIR ? process.env.PORTHOP_LICENCE_DIR : require('./core/shell').supportDir();
  const checkKey = (k) => lic.check(k, lic.publicKey(path.dirname(process.execPath), packaged), lic.buildDate(packaged));
  const licence = checkKey(lic.load(licDir));
  if (command === 'licence' || command === 'license') {
    if (args[0]) {
      const c = checkKey(args[0]);
      if (c.status !== 'valid') fail(lic.describe(c));
      lic.save(licDir, args[0]);
      console.log(lic.describe(c)); return;
    }
    console.log(lic.describe(licence)); process.exit(licence.status === 'valid' ? 0 : 1);
  }
  // The vault's own commands need no phone; restoring and checking stay free.
  if (command === 'vault' && ['status', 'verify', 'export'].includes(args[0])) {
    const sub = args[0];
    if (!args[1]) fail(`Usage: porthop vault ${sub} <drive>`);
    const r = vault.root(path.resolve(args[1]));
    if (!vault.exists(r)) fail(`There is no PortHop Vault at ${r}.`, 3);
    if (sub === 'status') {
      const st = vault.status(r);
      if (json) emit({ files: st.objects, bytes: st.bytes, phones: st.devices, snapshots: st.snapshots.map((s) => ({ file: s.file, phone: s.deviceName, takenAt: s.takenAt, items: s.items, new: s.newItems, errors: s.errors })) });
      else { console.log(`${st.objects} files, ${bytes(st.bytes)}, ${Object.keys(st.devices).length} phone${Object.keys(st.devices).length === 1 ? '' : 's'}`); for (const s of st.snapshots) console.log(`${s.takenAt}\t${s.deviceName}\t${s.items} items\t${s.newItems} new`); }
      return;
    }
    if (sub === 'verify') {
      const v = await vault.verify(r);
      if (json) emit(v); else { console.log(`Checked ${v.checked} files: ${v.damaged.length} damaged, ${v.missing.length} missing.`); for (const f of v.damaged) console.log(`  damaged: ${f}`); for (const f of v.missing) console.log(`  missing: ${f}`); }
      process.exit(v.damaged.length || v.missing.length ? 1 : 0);
    }
    const from = option('--from'), to = option('--to'), albumName = option('--album'), noLocation = flag('--no-location');
    if (!args[2]) fail('Usage: porthop vault export <drive> <folder> [--from yyyy-mm-dd] [--to yyyy-mm-dd] [--album name]');
    const day = (s) => (/^\d{4}-\d{2}-\d{2}$/.test(s) ? new Date(`${s}T00:00:00`).getTime() / 1000 : NaN);
    const start = from ? day(from) : null, end = to ? day(to) + 86400 : null;
    if (Number.isNaN(start) || Number.isNaN(end)) fail('Dates are written like 2024-12-31.');
    const phones = Object.keys(vault.status(r).devices).filter((d) => !wanted || d === wanted).sort();
    const list = phones.flatMap((d) => vault.entries(r, d, null)).filter((e) => (start == null || (e.taken != null && e.taken >= start)) && (end == null || (e.taken != null && e.taken < end))
      && (!albumName || e.albums.some((a) => a.toLowerCase() === albumName.toLowerCase())));
    const out = await vault.exportEntries(list, r, path.resolve(args[2]), { removeLocation: noLocation });
    if (json) emit(out); else console.log(`Copied ${out.copied} (${bytes(out.bytes)}), already there ${out.skipped}, couldn't copy ${out.failed}.`);
    process.exit(out.failed ? 1 : 0);
  }
  const tools = locateTools(path.join(path.dirname(process.execPath), 'resources'), true);
  if (!tools.hasApple && !tools.adb) fail('The device tools were not found. Run porthop.cmd from the PortHop folder.');
  const found = [...await ios.findDevices(tools), ...await android.findDevices(tools)];
  // Trust: idevicepair checks the pairing, or asks the device for it (useful when the screen is broken and the device is
  // unlocked some other way: a keyboard, VoiceOver, an external display).
  const { run } = require('./core/shell');
  const paired = async (d) => !!tools.pair && /SUCCESS/.test((await run(tools.pair, ['-u', d.udid, 'validate'], { timeout: 15 })).output);
  const waitForTrust = async (d, seconds) => {
    const end = Date.now() + seconds * 1000;
    let said = '';
    do {
      if (await paired(d) && await ios.details(d, tools)) return true;
      const out = tools.pair ? (await run(tools.pair, ['-u', d.udid, 'pair'], { timeout: 20 })).output : '';
      if (/SUCCESS/.test(out) && await ios.details(d, tools)) return true;
      const say = /passcode/.test(out) ? 'Unlock the device (enter its passcode), then it can be paired…'
        : /trust dialog/.test(out) ? 'Tap Trust on the device (with a keyboard: Tab to Trust, then Space), then enter the passcode…'
        : 'Waiting for the device to be unlocked and to trust this computer…';
      if (say !== said) { process.stderr.write(say + '\n'); said = say; }
      await new Promise((r) => setTimeout(r, 2000));
    } while (Date.now() < end);
    return false;
  };
  if (command === 'pair' || command === 'trust') {
    const d = wanted ? found.find((x) => x.udid === wanted) : found.find((x) => x.kind !== 'android');
    if (!d) fail('No iPhone or iPad is plugged in.', 3);
    if (await paired(d)) { console.log(`${d.udid} trusts this computer.`); return; }
    if (!(await waitForTrust(d, 120))) fail('The device didn\'t trust this computer within 2 minutes. Unlock it, tap Trust, and run porthop pair again.', 3);
    console.log(`${d.udid} now trusts this computer.`); return;
  }
  if (command === 'devices') {
    const list = [];
    for (const d of found) {
      const info = d.kind === 'android' ? await android.details(d, tools) : await ios.details(d, tools);
      list.push({ id: d.udid, kind: d.kind === 'android' ? 'android' : 'ios', name: info ? info.name : (d.unauthorized ? '(not allowed yet)' : '(locked)'), wifi: !!d.isNetwork });
    }
    if (json) emit(list); else if (!list.length) console.log('No device. Plug one in, unlock it and tap Trust (or Allow on Android).');
    else for (const d of list) console.log(`${d.kind}\t${d.name}\t${d.id}`);
    return;
  }
  const androidToo = ['apps', 'check', 'vault'].includes(command);
  const device = wanted ? found.find((d) => d.udid === wanted) : (found.find((d) => d.kind !== 'android') || (androidToo ? found[0] : null));
  if (!device) fail(wanted ? `No connected device has the id ${wanted}.` : 'No iPhone or iPad. Plug it in, unlock it and tap Trust.', 3);
  if (device.kind === 'android' && !androidToo) fail('Android phones are copied from the app for now; the command line copies from iPhones and iPads.');
  if (command === 'check') {
    if (device.kind !== 'android') fail('Give the backup folder to check: porthop check <backup folder>. Make one with: porthop backup <folder>');
    report(await spyware.scanAndroid(device, tools, indicators()));
  }
  if (command === 'apps') {
    const list = await apps.list(device, tools);
    if (!list) fail('The app list could not be read. Unlock the device.', 3);
    if (json) emit(list.map((a) => ({ id: a.id, name: a.name, version: a.version, bytes: a.bytes })));
    else for (const a of list) console.log(`${a.id}\t${a.name}\t${a.version}`);
    return;
  }
  if (command === 'music') {
    if (!args[0]) fail('Usage: porthop music <folder>');
    const lib = await music.load(device, tools);
    if (lib.problem) fail(lib.problem, 3);
    const o = await music.copy(lib.songs, path.resolve(args[0]), device, tools, new Job(), (n, all, title) => { if (!json) process.stderr.write(`\r${n + 1}/${all} ${title}                    `); });
    const locked = lib.songs.filter((s) => !s.canCopy).length;
    if (json) emit({ copied: o.copied, skipped: o.skipped, failed: o.failed.length - locked, notCopyable: locked });
    else console.log(`\nCopied ${o.copied}, already there ${o.skipped}` + (locked ? `, ${locked} not copyable (Apple Music or only in the cloud)` : '') + (o.failed.length > locked ? `, ${o.failed.length - locked} failed.` : '.'));
    process.exit(o.failed.length > locked ? 1 : 0);
  }

  const catalog = async () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'PortHop-cli-'));
    try {
      const db = await ios.fetchCatalog(device, tools, dir);
      if (!db) fail('The photo library could not be read. Unlock the device and tap Trust.', 3);
      let cat = loadCatalog(db);
      if (cat.error) { for (const f of [db + '-wal', db + '-shm']) fs.rmSync(f, { force: true }); cat = loadCatalog(db); }
      if (cat.error) fail('This version of iOS stores its photo library in a way PortHop can’t read yet.', 3);
      return cat;
    } finally { fs.rmSync(dir, { recursive: true, force: true }); }
  };
  const total = (g) => g.assets.reduce((n, a) => n + Math.max(0, a.fileSize), 0);

  if (command === 'vault') {
    if (!args[0]) fail('Usage: porthop vault <drive>   (see porthop help)');
    if (licence.status !== 'valid') fail(`The vault is part of PortHop Pro (${lic.PRICE}). Enter a key with: porthop licence <key>`, 4);
    const items = device.kind === 'android' ? vault.itemsFromAndroid(await android.shell(vault.ANDROID_QUERY, device, tools, 180)) : vault.itemsFromCatalog(await catalog());
    const info = device.kind === 'android' ? await android.details(device, tools) : await ios.details(device, tools);
    const name = (info && info.name) || 'Phone';
    let lastShown = 0;
    const s = await vault.backup({ items, device, name, root: vault.root(path.resolve(args[0])), tools, job: new Job(),
      onProgress: (p) => { if (!json && Date.now() - lastShown > 1000) { lastShown = Date.now(); process.stderr.write(`\rCopying ${p.done} of ${p.total}…`); } } });
    if (s.fatal) fail(s.fatal, 3);
    if (json) emit({ items: s.items, new: s.newItems, newFiles: s.newFiles, newBytes: s.newBytes, duplicates: s.duplicates, onlyInICloud: s.cloudOnly, deletedOnPhone: s.deletedOnPhone, errors: s.errors, snapshot: s.snapshot ? path.basename(s.snapshot) : null });
    else {
      if (lastShown) process.stderr.write('\r');
      console.log(`${name}: ${vault.line(s)}${s.cloudOnly ? ` · ${s.cloudOnly} only in iCloud` : ''}${s.deletedOnPhone ? ` · ${s.deletedOnPhone} deleted on the phone, kept` : ''}`);
      for (const e of s.errors.slice(0, 20)) console.log(`  ${e}`);
    }
    process.exit(s.errors.length ? 1 : 0);
  }

  if (command === 'groups') {
    const cat = await catalog();
    const groups = [...cat.smart.filter((g) => g.assets.length || g.id === 'smart_hidden'), ...cat.user, ...(cat.people || [])];
    if (json) emit(groups.map((g) => ({ id: g.id, title: g.title, count: g.assets.length, bytes: total(g) })));
    else for (const g of groups) console.log(`${g.id}\t${g.title}\t${g.assets.length} items\t${bytes(total(g))}`);
    return;
  }
  if (command === 'copy') {
    if (args.length < 2) fail('Usage: porthop copy <group> <folder>   (see porthop help)');
    const options = { skipExisting: true, subfolder: 'flat', setDates: !flag('--no-dates'), convertHEIC: flag('--heic-to-jpeg'), editedVersions: flag('--edited'),
      includeLiveVideo: flag('--live'), useOriginalNames: flag('--original-names'), removeLocation: flag('--no-location'), saveReport: !flag('--no-report') && licence.status === 'valid' };   // copy reports are part of Pro
    const pattern = option('--pattern'), names = option('--names');
    if (pattern) { options.subfolder = 'custom'; options.folderPattern = pattern; }
    if (names) options.namePattern = names;
    const [want, folder] = args;
    const cat = await catalog();
    const all = [...cat.smart, ...cat.user, ...(cat.people || [])];
    const group = all.find((g) => g.id === want) || all.find((g) => g.title.toLowerCase() === want.toLowerCase());
    if (!group) fail(`No group called “${want}”. See the list with: porthop groups`);
    options.albumName = group.title;
    const info = await ios.details(device, tools);
    options.deviceName = info ? info.name : 'iPhone';
    const job = new Job();
    process.on('SIGINT', () => { process.stderr.write('\nStopping…\n'); job.cancel(); });
    let last = 0;
    const s = await exportAssets({ assets: group.assets, dest: path.resolve(folder), options, device, tools, job, onProgress: (p) => {
      if (json || Date.now() - last < 500) return;
      last = Date.now();
      process.stderr.write(`\r${p.copied + p.skipped + p.failed}/${p.total} · ${bytes(p.bytesDone)} of ${bytes(p.bytesTotal)}${p.bytesPerSecond ? ` · ${bytes(p.bytesPerSecond)}/s` : ''}   `);
    } });
    if (!json) process.stderr.write('\n');
    const clean = !s.failures.length && !s.cancelled && !s.disconnected && !s.stalled && !s.folderLost && !s.folderFull && !s.fatalError;
    if (json) {
      emit({ copied: s.copied, skipped: s.skipped, failed: s.failures.map((f) => ({ file: f.filename, reason: f.reason })), notCopied: s.notAttempted, bytes: s.bytesCopied,
        report: s.reportPath || null, stopped: s.cancelled || s.disconnected || s.stalled || s.folderLost || s.folderFull, error: s.fatalError || null });
    } else {
      if (s.fatalError) fail(s.fatalError, 1);
      console.log(`Copied ${s.copied}, already there ${s.skipped}, couldn't copy ${s.failures.length}${s.notAttempted ? `, not copied ${s.notAttempted}` : ''} · ${bytes(s.bytesCopied)}`);
      for (const f of s.failures.slice(0, 10)) console.log(`  ${f.filename}: ${f.reason}`);
      if (s.failures.length > 10) console.log(`  …and ${s.failures.length - 10} more`);
      if (s.folderLost || s.folderFull) console.log(s.folderLost ? 'The folder is no longer there: was its drive unplugged? Run the same command again to carry on.' : 'The drive is full. Make room, then run the same command again to carry on.');
      if (s.reportPath) console.log(`Report: ${s.reportPath}`);
    }
    process.exit(clean ? 0 : 1);
  }
  if (command === 'backup') {
    const wait = flag('--wait');
    const folder = args[0];
    if (folder && wait && device.kind !== 'android' && !(await waitForTrust(device, 600))) fail('The device wasn\'t unlocked and trusted within 10 minutes.', 3);
    if (!folder) fail('Usage: porthop backup <folder>');
    process.stderr.write('Backing up… enter the passcode on the device if it asks.\n');
    const problem = await bk.runBackup(device, tools, path.resolve(folder), new Job(), (percent, phase) => { if (percent != null && !json) process.stderr.write(`\r${phase} ${Math.round(percent * 100)}%   `); });
    if (json) emit({ ok: !problem, error: problem || null }); else console.log(problem ? '\n' + problem : '\nBackup complete.');
    process.exit(problem ? 1 : 0);
  }
  fail(`Unknown command “${command}”.\n\n${usage}`);
})().catch((e) => fail(String(e && e.message ? e.message : e), 1));
