'use strict';
// Android Tune-up: measures how smooth the phone is, switches off preinstalled ad and extra apps from a brand profile
// (for the phone's own user only, never removed from the system), measures again, and undoes everything in one go.
// Every change is written to a journal before it is made. Same profiles (profiles/*.json) and journal format as the Mac.
const fs = require('node:fs');
const path = require('node:path');
const android = require('./android');

const MIN_BATTERY = 30;
const ANIMATIONS = ['window_animation_scale', 'transition_animation_scale', 'animator_duration_scale'];
const NEVER = new Set([
  'android', 'com.android.systemui', 'com.android.phone', 'com.android.server.telecom', 'com.android.dialer', 'com.google.android.dialer',
  'com.android.incallui', 'com.google.android.gms', 'com.google.android.gsf', 'com.android.vending', 'com.android.packageinstaller',
  'com.google.android.packageinstaller', 'com.miui.global.packageinstaller', 'com.android.settings', 'com.android.permissioncontroller',
  'com.google.android.permissioncontroller', 'com.miui.securitycenter', 'com.miui.securitycore', 'com.lbe.security.miui', 'com.miui.home',
  'com.mi.android.globallauncher', 'com.miui.core', 'com.miui.system', 'com.miui.rom', 'com.android.shell', 'com.android.bluetooth',
  'com.android.nfc', 'com.android.networkstack', 'com.miui.powerkeeper', 'com.xiaomi.xmsf', 'com.android.inputmethod.latin',
  'com.google.android.inputmethod.latin', 'com.android.mms', 'com.google.android.apps.messaging', 'com.android.contacts',
  'com.google.android.contacts', 'com.android.emergency', 'com.android.stk',
]);
const NEVER_PREFIXES = ['com.android.providers.', 'com.google.android.ext.', 'com.android.cellbroadcast', 'com.google.android.cellbroadcast'];
const INPUT_BLOCKED = "Xiaomi phones don't let a computer tap and swipe until Developer options › USB debugging (Security settings) is on, and that switch needs a Mi account signed in on the phone. Turn it on, then measure again. Switching apps off works without it.";
const iso = (d = new Date()) => d.toISOString().replace(/\.\d{3}Z$/, 'Z');
const safe = (s) => String(s).replace(/[\\/:*?"<>|\x00-\x1f]/g, '-').trim().replace(/[. ]+$/, '') || 'Item';
const two = (n) => String(n).padStart(2, '0');

/// The profiles: bundled with the app (resources/profiles), or the repository's own in development and tests.
function profiles(dir) {
  const dirs = [dir, process.env.PORTHOP_PROFILES_DIR, process.resourcesPath && path.join(process.resourcesPath, 'profiles'), path.join(__dirname, '..', '..', 'profiles')].filter(Boolean);
  for (const d of dirs) {
    let list = [];
    try { list = fs.readdirSync(d).filter((f) => f.endsWith('.json')).sort().map((f) => JSON.parse(fs.readFileSync(path.join(d, f), 'utf8'))); } catch {}
    if (list.length) return list;
  }
  return [];
}
const profileFor = (state, list) => list.find((p) => p.match.manufacturer.includes(String(state.manufacturer).toLowerCase())) || null;

const isProtected = (pkg, state) => NEVER.has(pkg) || NEVER_PREFIXES.some((p) => pkg.startsWith(p)) || pkg === state.launcher || pkg === state.keyboard;
const packages = (out) => new Set(String(out || '').split(/\r?\n/).filter((l) => l.startsWith('package:')).map((l) => l.slice(8).trim()));
const activityPackage = (out) => { const last = String(out || '').trim().split(/\r?\n/).pop() || ''; return last.includes('/') ? last.split('/')[0].trim() : ''; };
const batteryLevel = (out) => { const l = String(out || '').split(/\r?\n/).find((x) => x.trim().startsWith('level:')); return l ? Number(l.split(':').pop().trim()) : null; };

async function readState(device, tools) {
  const sh = async (c) => String((await android.shell(c, device, tools)) || '').trim();
  const list = await android.shell('pm list packages', device, tools);
  if (list == null) return null;
  const s = { serial: device.udid, manufacturer: await sh('getprop ro.product.manufacturer'), model: await sh('getprop ro.product.model'),
    installed: packages(list), disabled: packages(await sh('pm list packages -d')), settingsApp: 'com.android.settings', animations: {} };
  s.launcher = activityPackage(await sh('cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME'));
  s.settingsApp = activityPackage(await sh('cmd package resolve-activity --brief -a android.settings.SETTINGS')) || 'com.android.settings';
  s.keyboard = (await sh('settings get secure default_input_method')).split('/')[0];
  s.battery = batteryLevel(await sh('dumpsys battery'));
  for (const k of ANIMATIONS) s.animations[k] = await sh(`settings get global ${k}`);
  return s;
}

function candidates(profile, state) {
  return profile.items.map((item) => {
    if (item.action === 'animation') {
      const value = item.value || '0.5', now = ANIMATIONS.map((k) => state.animations[k] || '');
      return { item, status: now.every((v) => v === value) ? 'already off' : 'available', current: now.map((v) => (!v || v === 'null' ? '1.0' : v)).join(' / ') };
    }
    const pkg = item.package || '';
    if (isProtected(pkg, state)) return { item, status: 'never touched', current: '' };
    if (!state.installed.has(pkg)) return { item, status: 'not on this phone', current: '' };
    if (state.disabled.has(pkg)) return { item, status: 'already off', current: 'off' };
    return { item, status: 'available', current: 'on' };
  }).map((c) => ({ ...c, id: c.item.id, tickedByDefault: c.status === 'available' && c.item.risk === 'safe' && !!c.item.verified }));
}

// MARK: measuring

function jank(out) {
  let frames = 0, pct = null;
  for (const l of String(out || '').split(/\r?\n/).map((x) => x.trim())) {
    if (l.startsWith('Total frames rendered:')) frames = Number(l.slice(22).trim()) || 0;
    const m = l.match(/^Janky frames:\s*\d+\s*\(([\d.]+)%\)/);
    if (m) pct = Number(m[1]);
  }
  return [frames > 0 ? pct : null, frames];
}
function kilobytes(out, label) {
  const l = String(out || '').split(/\r?\n/).map((x) => x.trim()).find((x) => x.startsWith(label));
  if (!l) return 0;
  const m = l.slice(label.length).match(/^[\s\d,]+/);
  return m ? Number(m[0].replace(/\D/g, '')) || 0 : 0;
}
const wait = (s) => new Promise((r) => setTimeout(r, s * 1000));

/// About a minute: scrolls the home screen and Settings ten times each and reads how many frames were late, then the free
/// memory, the number of running programs, the battery level and temperature. Resolves to { measurement } or { error }.
async function measure(device, tools, state, pause = 1) {
  const sh = async (c, t = 20) => String((await android.shell(c, device, tools, t)) || '');
  const probe = await sh('input keyevent 3 2>&1; echo rc=$?');
  if (/SecurityException|INJECT_EVENTS/.test(probe)) return { error: INPUT_BLOCKED };
  const size = (await sh('wm size')).match(/(\d+)x(\d+)/);
  const w = size ? Number(size[1]) : 1080, h = size ? Number(size[2]) : 2400;
  const m = { launcherJank: null, launcherFrames: 0, settingsJank: null, settingsFrames: 0, totalRAMKB: 0, freeRAMKB: 0, processes: 0, battery: null, temperatureC: null, at: '' };
  const scroll = async (pkg, horizontal) => {
    await sh(`dumpsys gfxinfo ${pkg} reset`);
    const [a, b] = horizontal ? [`${Math.trunc(w * 8 / 10)} ${Math.trunc(h / 2)} ${Math.trunc(w * 2 / 10)} ${Math.trunc(h / 2)}`, `${Math.trunc(w * 2 / 10)} ${Math.trunc(h / 2)} ${Math.trunc(w * 8 / 10)} ${Math.trunc(h / 2)}`]
      : [`${Math.trunc(w / 2)} ${Math.trunc(h * 3 / 4)} ${Math.trunc(w / 2)} ${Math.trunc(h * 3 / 10)}`, `${Math.trunc(w / 2)} ${Math.trunc(h * 3 / 10)} ${Math.trunc(w / 2)} ${Math.trunc(h * 3 / 4)}`];
    await sh(`for i in 1 2 3 4 5; do input swipe ${a} 220; sleep 0.4; input swipe ${b} 220; sleep 0.4; done`, 60);
    return jank(await sh(`dumpsys gfxinfo ${pkg}`));
  };
  if (state.launcher) [m.launcherJank, m.launcherFrames] = await scroll(state.launcher, true);
  await sh('am start -a android.settings.SETTINGS');
  if (pause > 0) await wait(pause);
  [m.settingsJank, m.settingsFrames] = await scroll(state.settingsApp, false);
  await sh('input keyevent 3');
  const mem = await sh('dumpsys meminfo', 60);
  m.totalRAMKB = kilobytes(mem, 'Total RAM:');
  m.freeRAMKB = kilobytes(mem, 'Free RAM:');
  m.processes = Math.max(0, (await sh('ps -A -o NAME')).split(/\r?\n/).filter((l) => l.trim()).length - 1);
  const battery = await sh('dumpsys battery');
  m.battery = batteryLevel(battery);
  const t = battery.split(/\r?\n/).find((l) => l.trim().startsWith('temperature:'));
  if (t) m.temperatureC = Number(t.split(':').pop().trim()) / 10;
  m.at = iso();
  return { measurement: m };
}

// MARK: the journal

const folder = (dir, serial) => path.join(dir, safe(serial));
function save(j, dir) {
  const f = folder(dir, j.serial);
  fs.mkdirSync(f, { recursive: true });
  const { file, ...rest } = j;
  const target = path.join(f, file);
  fs.writeFileSync(target + '.tmp', JSON.stringify(sortKeys(rest), null, 2));
  fs.renameSync(target + '.tmp', target);
}
function sortKeys(v) {
  if (Array.isArray(v)) return v.map(sortKeys);
  if (v && typeof v === 'object') return Object.fromEntries(Object.keys(v).sort().map((k) => [k, sortKeys(v[k])]));
  return v;
}
function journals(serial, dir) {
  const f = folder(dir, serial);
  let names = [];
  try { names = fs.readdirSync(f).filter((n) => n.endsWith('.json')); } catch {}
  return names.map((n) => { try { return { ...JSON.parse(fs.readFileSync(path.join(f, n), 'utf8')), file: n }; } catch { return null; } })
    .filter(Boolean).sort((a, b) => (a.started < b.started ? 1 : -1));
}
const outstanding = (serial, dir) => journals(serial, dir).reduce((t, j) => t + j.entries.filter((e) => e.state === 'applied' || e.state === 'pending').length, 0);

/// Makes the chosen changes, each written to the journal (as "pending") before it is made. Refuses below 30% battery.
/// `choices`: [{ item, removeForUser }]. Resolves to { journal } or { error }.
async function apply(choices, profile, device, tools, state, before, dir, onProgress = () => {}) {
  if (state.battery == null || state.battery < MIN_BATTERY) return { error: `Charge the phone to at least ${MIN_BATTERY}% first (it's at ${state.battery == null ? 'an unknown level' : state.battery + '%'}).` };
  const now = new Date();
  const j = { format: 1, serial: state.serial, model: state.model, profile: profile.id, started: iso(now), before: before || null, after: null, entries: [],
    file: `${now.getFullYear()}-${two(now.getMonth() + 1)}-${two(now.getDate())} ${two(now.getHours())}-${two(now.getMinutes())}-${two(now.getSeconds())}.json` };
  save(j, dir);
  const sh = async (c) => String((await android.shell(c, device, tools)) || '');
  const record = (e) => { j.entries.push(e); save(j, dir); return j.entries.length - 1; };
  for (const c of choices) {
    if (c.item.action === 'animation') {
      const value = c.item.value || '0.5';
      for (const k of ANIMATIONS) {
        const old = (await sh(`settings get global ${k}`)).trim();
        const i = record({ n: j.entries.length + 1, action: 'setting', target: `global ${k}`, what: c.item.what, before: old, value, state: 'pending', at: iso(),
          revert: !old || old === 'null' ? `settings delete global ${k}` : `settings put global ${k} ${old}` });
        onProgress(`Setting ${k}…`);
        await sh(`settings put global ${k} ${value}`);
        j.entries[i].state = (await sh(`settings get global ${k}`)).trim() === value ? 'applied' : 'failed';
        save(j, dir);
      }
      continue;
    }
    const pkg = c.item.package || '';
    if (isProtected(pkg, state) || !state.installed.has(pkg) || state.disabled.has(pkg) || !/^[A-Za-z0-9_.]+$/.test(pkg)) continue;
    const uninstall = !!c.removeForUser;
    const i = record({ n: j.entries.length + 1, action: uninstall ? 'uninstall' : 'disable', target: pkg, what: c.item.what, before: 'on', value: null, state: 'pending', at: iso(),
      revert: uninstall ? `cmd package install-existing ${pkg}` : `pm enable ${pkg}` });
    onProgress(`Switching off ${pkg}…`);
    const out = await sh(uninstall ? `pm uninstall -k --user 0 ${pkg}` : `pm disable-user --user 0 ${pkg}`);
    j.entries[i].state = (uninstall ? out.includes('Success') : out.includes('new state: disabled')) ? 'applied' : 'failed';
    save(j, dir);
  }
  return { journal: j };
}

function saveAfter(m, j, dir) { const out = { ...j, after: m }; save(out, dir); return out; }

/// Undoes every change still on the phone, newest first, across all of this phone's journals.
async function undoAll(serial, device, tools, dir, onProgress = () => {}) {
  let reverted = 0;
  const failed = [];
  const sh = async (c) => String((await android.shell(c, device, tools)) || '');
  for (const j of journals(serial, dir)) {
    for (let i = j.entries.length - 1; i >= 0; i--) {
      const e = j.entries[i];
      if (e.state !== 'applied' && e.state !== 'pending') continue;
      onProgress(`Undoing: ${e.target}…`);
      const out = await sh(e.revert);
      let ok;
      if (e.action === 'disable') ok = out.includes('new state: enabled') || !packages(await sh('pm list packages -d')).has(e.target);
      else if (e.action === 'uninstall') ok = packages(await sh('pm list packages')).has(e.target);
      else {
        const now = (await sh(`settings get global ${e.target.slice(7)}`)).trim();
        ok = !e.before || e.before === 'null' ? (now === 'null' || !now) : now === e.before;
      }
      e.state = ok ? 'reverted' : (e.state === 'pending' ? 'failed' : 'revertFailed');
      if (ok) reverted++; else if (e.state === 'revertFailed') failed.push(e.target);
      save(j, dir);
    }
  }
  return { reverted, failed };
}

// MARK: the report

/// The "Tune-up report" section added to the phone report: before and after, and every change made.
function reportHTML(j) {
  const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  const pct = (v) => (v == null ? '—' : `${Number(v).toFixed(1)}%`);
  const mb = (kb) => (kb > 0 ? `${Math.trunc(kb / 1024)} MB` : '—');
  const b = j.before, a = j.after;
  let h = '<h2 style="font-size:18px;margin-top:28px">Tune-up report</h2><table><tr><td></td><td><b>Before</b></td><td><b>After</b></td></tr>';
  h += `<tr><td>Late frames, home screen</td><td>${pct(b && b.launcherJank)}</td><td>${pct(a && a.launcherJank)}</td></tr>`;
  h += `<tr><td>Late frames, Settings</td><td>${pct(b && b.settingsJank)}</td><td>${pct(a && a.settingsJank)}</td></tr>`;
  h += `<tr><td>Free memory</td><td>${mb(b ? b.freeRAMKB : 0)}</td><td>${mb(a ? a.freeRAMKB : 0)}</td></tr>`;
  h += `<tr><td>Programs running</td><td>${b ? b.processes : '—'}</td><td>${a ? a.processes : '—'}</td></tr></table>`;
  const made = j.entries.filter((e) => e.state === 'applied' || e.state === 'reverted');
  if (made.length) {
    h += '<table>';
    for (const e of made) h += `<tr><td>${esc(e.target)}</td><td>${esc(e.action === 'setting' ? `set to ${e.value || ''}` : 'switched off')}${e.state === 'reverted' ? ' (undone since)' : ''}</td></tr>`;
    h += '</table>';
  }
  h += "<p class=dim>Measured by scrolling the home screen and Settings ten times each. Changes are switched off for the phone's user only and can be undone in PortHop (Tune-up › Undo all).</p>";
  return h;
}

module.exports = { MIN_BATTERY, ANIMATIONS, INPUT_BLOCKED, profiles, profileFor, isProtected, readState, candidates, measure, jank, kilobytes,
  journals, outstanding, apply, saveAfter, undoAll, reportHTML, packages };
