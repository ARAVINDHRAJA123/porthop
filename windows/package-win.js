'use strict';
// Builds the Windows app folder and a zip of it into ./dist. Run `python3 fetch-tools.py` first.
const fs = require('node:fs'), path = require('node:path'), os = require('node:os');
const { execFileSync } = require('node:child_process');
const { packager } = require('@electron/packager');

(async () => {
  const toolsSrc = path.join(__dirname, 'tools-win');
  if (!fs.existsSync(path.join(toolsSrc, 'afcclient.exe'))) throw new Error('Run "python3 fetch-tools.py" first: tools-win is missing.');
  const stage = fs.mkdtempSync(path.join(os.tmpdir(), 'porthop-pack-'));
  const tools = path.join(stage, 'tools');
  fs.cpSync(toolsSrc, tools, { recursive: true });
  // The interface font and icons ship inside the app; their licences go next to the tools' licences, where the Licences menu opens.
  fs.mkdirSync(path.join(tools, 'licenses'), { recursive: true });
  fs.copyFileSync(path.join(__dirname, 'renderer', 'fonts', 'OFL.txt'), path.join(tools, 'licenses', 'RobotoFlex-OFL.txt'));
  fs.copyFileSync(path.join(__dirname, 'renderer', 'icons-LICENSE.txt'), path.join(tools, 'licenses', 'MaterialSymbols-LICENSE.txt'));
  // What Safe to Wipe knows about each app ships as resources/wipecheck, the tune-up's brand profiles as resources/profiles; the build date (for PortHop Pro's year of updates) goes in build-info.json.
  const profiles = path.join(__dirname, '..', 'profiles'), wipecheck = path.join(__dirname, '..', 'wipecheck');
  const buildInfo = path.join(__dirname, 'build-info.json');
  fs.writeFileSync(buildInfo, JSON.stringify({ buildDate: new Date().toISOString().slice(0, 10) }) + '\n');
  const [out] = await packager({
    dir: __dirname, name: 'PortHop', platform: 'win32', arch: 'x64', out: path.join(__dirname, 'dist'), overwrite: true,
    icon: path.join(__dirname, 'icon.ico'), extraResource: [tools, profiles, wipecheck], prune: true, asar: true,
    // Whole folders and single files kept out of the app ("tools" must not also catch tools-main.js).
    ignore: [/^\/(test|dist|tools-win|tools|installer|\.msys-cache)(\/|$)/, /^\/(fetch-tools\.py|package-win\.js|README\.md|\.gitignore)$/],
    appCopyright: 'Bundled device tools are open source; see resources/tools/licenses.',
    win32metadata: { CompanyName: 'PortHop', FileDescription: 'PortHop', ProductName: 'PortHop' },
  });
  // PortHop's interface is English only: keep Chromium's English strings and drop the other 54 languages (~48 MB).
  // Electron falls back to en-US on any system language.
  const locales = path.join(out, 'locales');
  for (const f of fs.readdirSync(locales)) if (f !== 'en-US.pak') fs.rmSync(path.join(locales, f));
  fs.copyFileSync(path.join(__dirname, 'README.md'), path.join(out, 'READ ME FIRST.txt'));
  // The public half of the update-signing key (made by make_release.py): updates are checked against it before installing.
  const key = path.join(__dirname, '..', 'update-key.pub');
  if (fs.existsSync(key)) fs.copyFileSync(key, path.join(out, 'update-key.pub'));
  else console.warn('No update-key.pub: this build will not install updates by itself (run python3 make_release.py --key-only).');
  // The public half of the licence key (made by make_licence.py): PortHop Pro keys are checked against it.
  const lkey = path.join(__dirname, '..', 'licence-key.pub');
  if (fs.existsSync(lkey)) fs.copyFileSync(lkey, path.join(out, 'licence-key.pub'));
  else console.warn('No licence-key.pub: PortHop Pro keys cannot be checked in this build (run python3 make_licence.py --key-only).');
  fs.rmSync(buildInfo, { force: true });
  // porthop.cmd: the command line, run by the app's own Electron in Node mode (no separate Node install needed).
  fs.writeFileSync(path.join(out, 'porthop.cmd'), '@echo off\r\nsetlocal\r\nset ELECTRON_RUN_AS_NODE=1\r\n"%~dp0PortHop.exe" "%~dp0resources\\app.asar\\cli.js" %*\r\n');
  const zip = path.join(__dirname, 'dist', 'PortHop-Windows.zip');
  fs.rmSync(zip, { force: true });
  execFileSync('zip', ['-r', '-q', '-X', zip, path.basename(out)], { cwd: path.dirname(out) });
  fs.rmSync(stage, { recursive: true, force: true });
  console.log('Built', out, '\nZip', zip, Math.round(fs.statSync(zip).size / 1e6) + ' MB');
})().catch((e) => { console.error(e.message); process.exit(1); });
