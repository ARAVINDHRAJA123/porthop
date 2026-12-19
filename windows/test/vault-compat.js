'use strict';
// One vault, both apps: the Windows engine continues a vault the Mac's engine tests wrote (Tests/run_tests.sh runs this
// with their folder). The same phone must give the same keys and files, so nothing is copied again, and both apps'
// snapshots of it must list exactly the same items.
const fs = require('node:fs'), path = require('node:path');
const T = process.argv[2];
process.env.PHONE_TOOLS_DIR = path.join(__dirname, '..', '..', 'Tests', 'fake-tools');
process.env.FAKE_PHONE = path.join(T, 'phone2');
const { locateTools, Job } = require('../core/shell');
const ios = require('../core/ios');
const { loadCatalog } = require('../core/catalog');
const vault = require('../core/vault');
(async () => {
  const tools = locateTools(null);
  const dev = (await ios.findDevices(tools))[0];
  const cat = loadCatalog(await ios.fetchCatalog(dev, tools, path.join(T, 'compat-db')));
  const r = vault.root(path.join(T, 'vaultdisk'));
  const macSnap = vault.status(r).snapshots.find((s) => s.device === dev.udid);
  const mac = JSON.parse(fs.readFileSync(path.join(r, 'snapshots', macSnap.file), 'utf8'));
  const res = await vault.backup({ items: vault.itemsFromCatalog(cat), device: dev, name: 'Test iPhone', root: r, tools, job: new Job() });
  const win = JSON.parse(fs.readFileSync(res.snapshot, 'utf8'));
  const a = JSON.stringify(mac.items), b = JSON.stringify(win.items);
  const ok = res.newFiles === 0 && res.duplicates === 0 && res.deletedOnPhone === 0 && !res.errors.length && a === b && mac.app.includes('Mac') && win.app.includes('Windows');
  if (!ok) {
    const diff = mac.items.findIndex((x, i) => JSON.stringify(x) !== JSON.stringify(win.items[i]));
    console.log('  compat:', res.newFiles, res.duplicates, res.deletedOnPhone, res.errors.slice(0, 2), diff, JSON.stringify(mac.items[diff]), JSON.stringify(win.items[diff]));
  }
  console.log(ok ? 'PASS' : 'FAIL', 'vault: the Windows app continues a vault the Mac wrote (same keys and files, identical snapshots)');
  process.exit(ok ? 0 : 1);
})();
