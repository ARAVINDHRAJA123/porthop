'use strict';
// Looking after what is running and what was copied, the main-process side: asking before the window closes, saying when something
// finished, what a copy will do, taking a copy back, and knowing which items already have a copy. The Mac's is Sources/ManagerCare.swift.
const { app, dialog, shell, Notification } = require('electron');
const fs = require('node:fs');
const path = require('node:path');
const already = require('./core/already');
const android = require('./core/android');
const ios = require('./core/ios');
const { fileSize } = require('./core/shell');

// Pictures, videos, sounds and documents open; anything that could run as a program is only shown in its folder.
const SAFE = new Set(('jpg jpeg png gif heic heif webp tif tiff bmp dng mov mp4 m4v avi mkv webm 3gp mpg mpeg mp3 m4a m4b m4r wav aac flac ogg opus caf aif aiff amr '
  + 'pdf txt log csv rtf doc docx xls xlsx ppt pptx odt ods odp pages numbers key epub').split(' '));
const opensSafely = (name) => SAFE.has(path.extname(name).slice(1).toLowerCase());
const n = (x) => Number(x).toLocaleString();

module.exports = function care(ctx) {
  const { S, send, push, jobs, startJob, endJob, working, isAndroid, backupFolder, tempRoot, rowsFor, albums, settings, saveSettings, tools, win } = ctx;
  S.copied = new Set(); S.copiedVersion = 0;
  let progress = null, leaving = false, asking = false, token = 0, lastLook = 0;
  let last = null;   // the newest copy, for taking it back: { id, dest, files, reportPath, udid, removed }

  // MARK: what is running

  /// The work quitting would cut short, and what that would mean. Null when nothing is running.
  function underway() {
    const kind = S.details ? S.details.kindWord : 'device', name = (S.details && S.details.name) || `The ${kind}`;
    if (jobs.backup && jobs.backup.what === 'restore') return { serious: true, what: `${name} is being restored`, meaning: `Stopping a restore part-way can leave the ${kind} unfinished, so it has to be restored again before it can be used.` };
    if (jobs.backup) return { what: 'A backup is running', meaning: 'What it has saved so far is kept. Choose Back Up Now later to carry on.' };
    if (jobs.export) {
      const p = progress || { copied: 0, skipped: 0, failed: 0, total: 0 };
      return { what: p.total ? `${n(Math.min(p.total, p.copied + p.skipped + p.failed + (p.inFlight || 0)))} of ${n(p.total)} items are copied` : 'Items are being copied', meaning: 'Everything copied so far is safe. Copy to the same folder later to carry on from there.' };
    }
    if (jobs.vault) return { what: 'The vault is being used', meaning: 'What is in the vault already is safe. Back up again later to carry on.' };
    if (jobs.transfer) {
      const what = jobs.transfer.what;
      if (what === 'remove') return { what: `Items are being removed from the ${kind}`, meaning: `Items that are gone already stay gone: each one has a copy. The rest stay on the ${kind}.` };
      if (what === 'change') return { what: `Something is being changed on the ${kind}`, meaning: 'Wait for it to finish, so nothing is left half done.' };
      if (what === 'music') return { what: 'Music is being copied', meaning: 'Songs that are finished stay. Copy again later to carry on.' };
      return { what: 'Files are being copied', meaning: 'Files that are finished stay. The one being copied now is left out.' };
    }
    return null;
  }

  /// Closing the window quits PortHop, so while something runs it asks first; then everything stops and puts its unfinished files away.
  async function closing(e) {
    const u = underway();
    if (leaving || !u) return;
    e.preventDefault();
    if (asking) return;
    asking = true;
    const r = await dialog.showMessageBox(win(), { type: 'warning', title: 'PortHop', message: `${u.what}. Quit anyway?`, detail: u.meaning, buttons: ['Keep Going', 'Stop and Quit'], defaultId: 0, cancelId: 0, noLink: true });
    asking = false;
    if (r.response !== 1) return;
    leaving = true;
    for (const j of Object.values(jobs)) if (j) j.cancel();
    for (let i = 0; i < 40 && Object.values(jobs).some(Boolean); i++) await new Promise((ok) => setTimeout(ok, 150));
    app.quit();
  }

  /// Says that a long job ended when PortHop isn't in front: its taskbar button flashes and a notification shows.
  function finished(title, body) {
    const w = win();
    if (!w || w.isDestroyed() || w.isFocused() || leaving) return;
    w.flashFrame(true);
    if (Notification.isSupported()) new Notification({ title, body }).show();
  }

  /// The bar on the taskbar button while something is copied, backed up or restored.
  function bar(fraction, mode = 'normal') {
    const w = win();
    if (w && !w.isDestroyed()) w.setProgressBar(fraction == null ? -1 : Math.max(0, Math.min(1, fraction)), { mode });
  }
  let backupAt = null;
  function sent(channel, p) {
    if (channel === 'export:progress') { progress = p; bar(p.bytesTotal > 0 ? p.bytesDone / p.bytesTotal : p.total ? (p.copied + p.skipped + p.failed) / p.total : null); }
    if (channel === 'backup:progress') { backupAt = p.percent; bar(p.percent); }
    if (channel === 'backup:waiting') bar(backupAt ?? 0, p ? 'paused' : 'normal');
  }
  function jobEnded(kind) { if (kind === 'export') progress = null; if (kind === 'backup') backupAt = null; if (['export', 'backup'].includes(kind)) bar(null); }

  // MARK: what already has a copy

  const allAssets = () => { const seen = new Map(); for (const a of albums()) for (const x of a.assets) seen.set(x.id, x); return [...seen.values()]; };

  /// Finds the items with a copy in one of the folders copies went to and that can be reached now.
  async function refreshCopied() {
    const mine = ++token;
    let found = new Set();
    if (S.device && !isAndroid() && albums().length) {
      const folders = [...(await ctx.destinations()).map((d) => d.path), ...(settings().presets || []).map((p) => p.dest), ...(settings().recents || [])];
      found = await already.copied(allAssets(), [...new Set(folders)]);
    }
    if (mine !== token) return;
    lastLook = Date.now();
    if (found.size === S.copied.size && [...found].every((id) => S.copied.has(id))) return;
    S.copied = found; S.copiedVersion++;
    push();
  }
  /// Folders may have changed while PortHop was in the background.
  function lookAgain() { if (Date.now() - lastLook > 8000 && !working()) refreshCopied().catch((e) => console.error('copied', e)); }

  // MARK: drives that come and go

  let seen = null, looking = false;
  /// Whether drives came or went since the last look, asked for in a way that costs next to nothing.
  async function watchDrives() {
    if (looking) return;
    looking = true;
    try {
      const now = process.platform === 'win32'
        ? (await Promise.all([...'DEFGHIJKLMNOPQRSTUVWXYZ'].map((l) => fs.promises.access(l + ':\\').then(() => l, () => '')))).join('')
        : (await fs.promises.readdir('/Volumes').catch(() => [])).join('|');
      if (seen != null && now !== seen) { ctx.drivesChanged(); send('drives', null); refreshCopied().catch(() => {}); }
      seen = now;
    } finally { looking = false; }
  }

  /// Notes a finished copy, so it can be taken back; what it saved stays here, out of the window's way.
  function noteCopy(summary, dest) {
    const { files = [], ...rest } = summary;
    if (files.some((f) => !f.live)) last = { id: Date.now(), dest, files, reportPath: summary.reportPath, udid: S.device && S.device.udid };
    return { ...rest, copyId: files.some((f) => !f.live) ? last.id : null };
  }

  async function sizeOf(dir) {
    let total = 0;
    for (const e of await fs.promises.readdir(dir, { withFileTypes: true }).catch(() => [])) {
      const p = path.join(dir, e.name);
      if (e.isDirectory()) total += await sizeOf(p);
      else if (e.isFile()) total += (await fs.promises.stat(p).catch(() => ({ size: 0 }))).size;
    }
    return total;
  }
  const sizes = new Map();
  const trash = (p) => shell.trashItem(p).then(() => true, () => false);

  return {
    underway, closing, finished, sent, jobEnded, refreshCopied, lookAgain, watchDrives, noteCopy,
    handlers: {
      /// What a copy to this folder would do: how many are there, how many are new, and the room they need.
      'export:count': ({ query, ids, dest, options }) => {
        let assets = rowsFor(query);
        if (ids) { const set = new Set(ids); assets = assets.filter((a) => set.has(a.id)); }
        return already.count(assets, { ...options, deviceName: S.details ? S.details.name : '' }, dest);
      },
      /// Moves what the newest copy added to the Recycle Bin. An item no longer on the phone keeps its copy: it may be the only one.
      'export:undo': async (id) => {
        if (!last || last.id !== id || working() || !S.device || S.device.udid !== last.udid) return null;
        const c = last, there = new Set(allAssets().map((a) => a.id)), kind = S.details ? S.details.kindWord : 'phone';
        last = null;
        const r = await already.undo(c, new Set(c.files.map((f) => f.id).filter((x) => !there.has(x))), trash);
        if (r.gone && c.reportPath) await trash(c.reportPath);
        refreshCopied().catch(() => {});
        return (r.gone ? `${n(r.gone)} item${r.gone === 1 ? '' : 's'} moved to the Recycle Bin.` : 'Nothing was moved.')
          + (r.kept ? ` ${n(r.kept)} stayed in the folder: changed since, no longer on the ${kind}, or on a drive without a Recycle Bin.` : '');
      },

      'presets:rename': ({ id, name }) => { const p = (settings().presets || []).find((x) => x.id === id), clean = String(name || '').trim(); if (p && clean) { p.name = clean; saveSettings(); } },
      /// Points a saved hop at another folder: its drive was replaced, or the folder was moved.
      'presets:move': ({ id, dest }) => { const p = (settings().presets || []).find((x) => x.id === id); if (p && dest) { p.dest = String(dest); saveSettings(); refreshCopied().catch(() => {}); } },

      'backup:trash': async (folder) => {
        if (jobs.backup) return 'Wait for the backup to finish first.';
        if (!ctx.backups().some((b) => b.path === folder)) return 'That backup is no longer in the folder.';
        try { await shell.trashItem(folder); return null; } catch { return 'The backup could not be moved to the Recycle Bin.'; }
      },
      'backup:sizes': async () => {
        const out = {};
        for (const b of ctx.backups()) {
          const key = `${b.path}|${b.date}`;
          if (!sizes.has(key)) sizes.set(key, await sizeOf(b.path));
          out[b.path] = sizes.get(key);
        }
        return out;
      },

      /// Copies one file to a temporary folder and opens it. What is changed there never reaches the phone.
      'files:peek': async ({ entry, app: from }) => {
        if (!S.device || working() || !entry || entry.isDirectory) return null;
        const job = startJob('transfer', 'files');
        try {
          const dir = fs.mkdtempSync(path.join(tempRoot, 'open-')), local = path.join(dir, entry.name.replace(/[\\/:*?"<>|]/g, '-'));
          const ok = isAndroid() ? await android.pull(entry, local, S.device, tools(), job) : await ios.pull(entry, local, from, S.device, tools(), job);
          if (job.cancelled) return { cancelled: true };
          if (!ok || (entry.size > 0 && fileSize(local) !== entry.size)) return { problem: `“${entry.name}” could not be read.` };
          try { fs.chmodSync(local, 0o444); } catch {}   // opens as a locked copy, so nobody saves work into a temporary file
          if (!opensSafely(local) || await shell.openPath(local)) shell.showItemInFolder(local);
          return { opened: true };
        } finally { endJob('transfer'); }
      },
    },
  };
};
