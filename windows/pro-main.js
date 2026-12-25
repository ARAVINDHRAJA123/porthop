'use strict';
// PortHop Pro (the licence), the Vault and the Android tune-up, main-process side. Browsing, checking and restoring a
// vault, measuring a phone and undoing a tune-up stay free: a person's own files and settings are never behind a payment.
const { app, dialog, shell, clipboard, nativeImage, Notification } = require('electron');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { supportDir, bytes } = require('./core/shell');
const android = require('./core/android');
const vault = require('./core/vault');
const tuneup = require('./core/tuneup');
const licence = require('./core/licence');

module.exports = function proTools(ctx) {
  const { S, send, push, startJob, endJob, working, isAndroid, jobs } = ctx;
  const tools = () => ctx.tools();
  const settings = () => ctx.settings();
  const appDir = path.dirname(process.execPath);
  // Development and UI checks may keep the licence and tune-up journals in their own folder.
  const dataDir = () => (ctx.test && process.env.PORTHOP_LICENCE_DIR ? process.env.PORTHOP_LICENCE_DIR : supportDir());
  let lastError = '';
  const noteError = (e) => { if (e) lastError = String(e).slice(0, 300); };

  // MARK: Pro
  const status = () => licence.check(licence.load(dataDir()), licence.publicKey(appDir, app.isPackaged), licence.buildDate(app.isPackaged));
  const isPro = () => status().status === 'valid';
  const proInfo = () => { const c = status(); return { status: c.status, pro: c.status === 'valid', text: licence.describe(c), price: licence.PRICE, features: licence.FEATURES }; };

  /// App version, Windows, the phone's model and system and the last problem: nothing personal (no names, serial numbers
  /// or phone identifiers), for pasting into a support message.
  function diagnostics() {
    const d = S.details || {}, info = Object.fromEntries((d.info || []).map(([k, v]) => [k, v]));
    const lines = [`PortHop ${app.getVersion()}, ${process.platform === 'win32' ? 'Windows' : process.platform} ${os.release()} (${process.arch})`, `Edition: ${isPro() ? 'Pro' : 'Free'}`];
    if (S.device) lines.push(`Device: ${isAndroid() ? 'Android' : 'iPhone or iPad'}, ${info.Model || info['Model number'] || 'model not read'}, ${info.Android ? `Android ${info.Android}` : info.iOS ? `iOS ${info.iOS}` : info.Software || 'system version not read'}${S.device.isNetwork ? ', over Wi-Fi' : ''}`);
    else lines.push(`Device: none connected (${S.phase})`);
    const t = tools();
    lines.push(`Device tools: ${t && (t.hasApple || t.afc) ? 'found' : 'not found'}${t && t.adb ? ', adb' : ', no adb'}${S.appleDriverMissing ? ', Apple driver missing' : ''}`);
    lines.push(`Last problem: ${lastError || 'none'}`);
    return lines.join('\n');
  }

  // MARK: Vault
  const place = () => settings().vaultPlace || null;
  const root = () => (place() ? vault.root(place()) : null);
  const reachable = () => !!place() && fs.existsSync(place());
  const autoList = () => settings().vaultAuto || [];
  const vaultAutoRan = new Set();
  const thumbDir = path.join(ctx.tempRoot, 'vault-thumbs');

  async function backup(automatic = false) {
    if (!isPro()) return { error: 'Backing up into the vault is part of PortHop Pro.' };
    if (!S.device || !reachable()) return { error: 'Connect the drive that holds the vault, or choose where it goes.' };
    if (working()) return { error: 'Wait for the copy or backup that is running to finish.' };
    // Without its photo library an iPhone would look empty, and every item in the vault would be marked deleted.
    if (S.device.kind !== 'android' && (S.noPhotos || !S.smart.length)) return { error: 'The photo library couldn\'t be read, so the vault can\'t back this device up. Unlock it and choose Refresh.' };
    const job = startJob('vault');
    const name = (S.details && S.details.name) || S.names[S.device.udid] || 'Phone';
    const device = S.device;
    try {
      send('vault:progress', { done: 0, total: 0, text: `Reading what's on ${name}…` });
      const items = device.kind === 'android'
        ? vault.itemsFromAndroid(await android.shell(vault.ANDROID_QUERY, device, tools(), 180))
        : vault.itemsFromCatalog({ smart: S.smart, user: S.user });
      let last = 0;
      const s = await vault.backup({ items, device, name, root: root(), tools: tools(), job,
        onProgress: (p) => { const now = Date.now(); if (now - last > 250 || p.done === p.total) { last = now; send('vault:progress', { ...p, text: `Copying ${p.done} of ${p.total}…` }); } } });
      if (s.fatal) noteError(s.fatal); else if (s.errors.length) noteError(s.errors[0]);
      if (!s.fatal && !s.cancelled && Notification.isSupported()) new Notification({ title: `Vault: ${name}`, body: vault.line(s) }).show();
      return { ...s, errors: s.errors.slice(0, 50), errorCount: s.errors.length, line: `${name}: ${vault.line(s)}${s.cloudOnly ? ` · ${s.cloudOnly} only in iCloud` : ''}${s.deletedOnPhone ? ` · ${s.deletedOnPhone} deleted on the phone, kept here` : ''}`, automatic };
    } finally { endJob('vault'); push(); }
  }

  async function thumb(obj) {
    const r = root();
    if (!r || !/^[0-9a-f]{64}\.[a-z0-9]{1,8}$/.test(String(obj)) || !/\.(jpe?g|heic|heif|png|gif)$/.test(obj)) return null;
    fs.mkdirSync(thumbDir, { recursive: true });
    const cached = path.join(thumbDir, obj.replace(/\.[^.]+$/, '.jpg'));
    if (fs.existsSync(cached)) return 'data:image/jpeg;base64,' + fs.readFileSync(cached).toString('base64');
    try {
      const img = await nativeImage.createThumbnailFromPath(vault.objectByName(r, obj), { width: 220, height: 220 });
      if (img.isEmpty()) return null;
      const jpg = img.toJPEG(80);
      fs.writeFileSync(cached, jpg);
      return 'data:image/jpeg;base64,' + jpg.toString('base64');
    } catch { return null; }
  }

  // MARK: Tune-up
  const journals = path.join(dataDir(), 'tuneups');
  let tune = { state: null, profile: null };

  /// Once per plug-in, for a phone set to back up into the vault by itself.
  const autoVaultDue = () => {
    if (!S.device || !isPro() || !autoList().includes(S.device.udid) || vaultAutoRan.has(S.device.udid) || !reachable() || working() || ctx.test) return false;
    vaultAutoRan.add(S.device.udid);
    return true;
  };

  return {
    isPro,
    proInfo,
    noteError,
    handlers: {
      'pro:status': () => proInfo(),
      'pro:enter': (key) => {
        const c = licence.check(key, licence.publicKey(appDir, app.isPackaged), licence.buildDate(app.isPackaged));
        if (c.status !== 'valid') { noteError(licence.describe(c)); return { error: licence.describe(c) }; }
        licence.save(dataDir(), key);
        push();
        return proInfo();
      },
      'pro:remove': () => { licence.remove(dataDir()); push(); return proInfo(); },
      'pro:buy': () => shell.openExternal(licence.BUY_URL),
      'help:faq': () => shell.openExternal(licence.FAQ_URL),
      'diag:copy': () => { const text = diagnostics(); clipboard.writeText(text); return text; },

      'vault:status': () => {
        const r = root();
        const st = r && reachable() ? vault.status(r) : null;
        return { place: place(), root: r, reachable: reachable(), status: st, auto: S.device ? autoList().includes(S.device.udid) : false, pro: isPro(),
          busy: !!jobs.vault, device: S.device ? { udid: S.device.udid, name: (S.details && S.details.name) || 'Phone' } : null };
      },
      'vault:choose': async () => {
        const r = await dialog.showOpenDialog(ctx.win(), { title: 'Choose a drive for the vault', buttonLabel: 'Use for the Vault', properties: ['openDirectory', 'createDirectory'] });
        if (r.canceled || !r.filePaths[0]) return null;
        settings().vaultPlace = r.filePaths[0];
        ctx.saveSettings();
        return true;
      },
      'vault:backup': ({ automatic } = {}) => backup(!!automatic),
      'vault:stop': () => { if (jobs.vault) jobs.vault.cancel(); },
      'vault:auto': (on) => {
        if (!S.device || !isPro()) return false;
        const list = autoList().filter((u) => u !== S.device.udid);
        if (on) list.push(S.device.udid);
        settings().vaultAuto = list;
        ctx.saveSettings();
        return !!on;
      },
      'vault:autoDue': () => autoVaultDue(),
      'vault:forget': () => vaultAutoRan.clear(),   // unplugged: the next plug-in runs again
      'vault:verify': async () => {
        const r = root();
        if (!r || !reachable()) return { error: 'Connect the drive that holds the vault.' };
        const v = await vault.verify(r, { onProgress: (done, total) => send('vault:progress', { done, total, text: `Checking ${done} of ${total} files…` }) });
        if (v.damaged.length + v.missing.length) noteError(`Vault check: ${v.damaged.length + v.missing.length} damaged or missing`);
        return v;
      },
      'vault:entries': ({ device, snapshot }) => { const r = root(); return r && reachable() ? vault.entries(r, String(device), snapshot ? String(snapshot) : null) : []; },
      'vault:thumb': (obj) => thumb(obj),
      'vault:reveal': (obj) => { const r = root(); if (!r) return; if (obj && /^[0-9a-f]{64}\.[a-z0-9]{1,8}$/.test(obj)) shell.showItemInFolder(vault.objectByName(r, obj)); else shell.openPath(r); },
      'vault:export': async ({ device, snapshot, keys, removeLocation, folder }) => {
        const r = root();
        if (!r || !reachable()) return { error: 'Connect the drive that holds the vault.' };
        const pick = folder ? { filePaths: [folder] } : await dialog.showOpenDialog(ctx.win(), { title: 'Copy out of the vault', buttonLabel: 'Copy Here', properties: ['openDirectory', 'createDirectory'] });
        if (pick.canceled || !pick.filePaths[0]) return null;
        let list = vault.entries(r, String(device), snapshot ? String(snapshot) : null);
        if (Array.isArray(keys) && keys.length) { const want = new Set(keys); list = list.filter((e) => want.has(e.key)); }
        const job = startJob('transfer');
        try {
          const out = await vault.exportEntries(list, r, pick.filePaths[0], { removeLocation: !!removeLocation, job,
            onProgress: (done, total) => send('vault:progress', { done, total, text: `Copying ${done} of ${total} out of the vault…` }) });
          if (out.copied) shell.openPath(pick.filePaths[0]);
          return { ...out, folder: pick.filePaths[0], text: `Copied ${out.copied} (${bytes(out.bytes)}), ${out.skipped} already there${out.failed ? `, ${out.failed} couldn't be copied` : ''}.` };
        } finally { endJob('transfer'); }
      },

      'tune:load': async () => {
        if (!S.device || !isAndroid()) return null;
        const state = await tuneup.readState(S.device, tools());
        if (!state) return { error: 'The phone didn\'t answer. Unlock it and keep it plugged in.' };
        const profile = tuneup.profileFor(state, tuneup.profiles());
        tune = { state, profile };
        const latest = tuneup.journals(S.device.udid, journals)[0] || null;
        return { manufacturer: state.manufacturer, model: state.model, battery: state.battery, profile, candidates: profile ? tuneup.candidates(profile, state) : [],
          outstanding: tuneup.outstanding(S.device.udid, journals), journal: latest, minBattery: tuneup.MIN_BATTERY, pro: isPro() };
      },
      'tune:measure': async () => {
        if (!S.device || !isAndroid() || !tune.state) return { error: 'Open the tune-up again with the phone connected.' };
        const r = await tuneup.measure(S.device, tools(), tune.state);
        if (r.error) noteError('Tune-up: input blocked');
        return r;
      },
      'tune:saveAfter': ({ measurement, file }) => {
        if (!S.device) return null;
        const j = tuneup.journals(S.device.udid, journals).find((x) => x.file === file);
        return j ? tuneup.saveAfter(measurement, j, journals) : null;
      },
      'tune:apply': async ({ choices, before }) => {
        if (!isPro()) return { error: 'Switching apps off is part of PortHop Pro.' };
        if (!S.device || !isAndroid() || !tune.state || !tune.profile) return { error: 'Open the tune-up again with the phone connected.' };
        const byId = new Map(tune.profile.items.map((i) => [i.id, i]));
        const list = (choices || []).filter((c) => byId.has(c.id)).map((c) => ({ item: byId.get(c.id), removeForUser: !!c.removeForUser }));
        if (working()) return { error: 'Wait for the copy or backup that is running to finish.' };
        startJob('transfer', 'change');
        try {
          const r = await tuneup.apply(list, tune.profile, S.device, tools(), tune.state, before || null, journals, (t) => send('tune:progress', t));
          if (r.error) noteError(r.error);
          return r;
        } finally { endJob('transfer'); }
      },
      'tune:undo': async () => {
        if (!S.device || !isAndroid()) return null;
        if (working()) return { error: 'Wait for the copy or backup that is running to finish.' };
        startJob('transfer', 'change');
        try { return await tuneup.undoAll(S.device.udid, S.device, tools(), journals, (t) => send('tune:progress', t)); } finally { endJob('transfer'); }
      },
    },
    /// The tune-up section for the phone report (Android), from the newest journal.
    tuneReport: () => {
      if (!S.device || !isAndroid()) return '';
      const j = tuneup.journals(S.device.udid, journals)[0];
      return j ? tuneup.reportHTML(j) : '';
    },
  };
};
