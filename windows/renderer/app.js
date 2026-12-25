'use strict';
// Start-up and error reporting.

// Anything that fails unexpectedly is shown briefly instead of leaving the window stuck.
window.addEventListener('unhandledrejection', (e) => {
  const raw = String((e.reason && e.reason.message) || e.reason || 'unknown error');
  const t = h('div', { class: 'toast' }, icon('warn'), h('span', {}, 'Something went wrong: ' + raw.replace(/^Error invoking remote method '[^']+': (Error: )?/, '')));
  document.body.append(t);
  setTimeout(() => t.remove(), 7000);
});

// MARK: start

api.on('state', (s) => {
  // A device whose photo library can't be read opens on Backups, which works without it.
  if (s.noPhotos && s.phase === 'ready' && selection === 'nav_home' && !(state && state.noPhotos)) selection = 'nav_backup';
  const copied = state && state.copiedVersion !== s.copiedVersion;
  if (s.phase === 'ready' && state && state.phase !== 'ready') for (const [id, url] of thumbCache) if (!url) thumbCache.delete(id);   // what couldn't be read before may be there now
  state = s; drawTopBar(); drawMain(false); refreshRetries(); drawCarryOns(); autoHops(s);
  if (copied && pageActs.album) pageActs.album.copiedChanged();
});
// A drive was plugged in or taken out.
api.on('drives', async () => {
  destCache = await api.call('destinations');
  refreshRetries(); updateLive();
  if (pageActs.shores) pageActs.shores.fill();
});
document.addEventListener('keydown', (e) => {
  if (e.key !== 'F5' && !(e.ctrlKey && !e.shiftKey && !e.altKey && e.key.toLowerCase() === 'r')) return;
  e.preventDefault();
  if (state && $('#modal').classList.contains('hidden')) api.call('refresh');
});

// Saved hops marked to run by themselves: once each time their device is plugged in, one after another.
let autoRanFor = null;
async function autoHops(s) {
  if (s.phase === 'noDevice') { if (autoRanFor) api.call('vault:forget'); autoRanFor = null; return; }
  if (s.phase !== 'ready' || !s.device || autoRanFor === s.device.udid || live.export || api.test) return;
  autoRanFor = s.device.udid;
  const presets = s.device.kind === 'android' ? [] : await api.call('presets:auto');
  for (const p of presets) {
    if (live.export) break;
    const r = await runExport({ title: p.title }, { album: p.albumID, filter: 'all', search: '', sort: 'date', ascending: false }, null, p.dest,
      { ...p.options, skipExisting: true, albumName: p.title }, true);
    if (r && (r.folderLost || r.folderFull)) break;
    if (r && (r.copied || r.failures.length)) {
      api.call('notify', r.failures.length ? { title: `${p.name} needs a look`, body: `${count(r.copied)} copied, ${count(r.failures.length)} could not be copied.` }
        : { title: `Copied ${plural(r.copied, 'new item')}`, body: `${p.name} · ${p.dest.split(/[\\/]/).filter(Boolean).pop()}` });
    }
  }
  // Then the vault, for a phone set to back up into it by itself (Pro), and the daily backup, when it is turned on and due.
  if (!live.export && await api.call('vault:autoDue')) vaultTrouble(await call('vault:backup', { automatic: true }));
  if (s.device.kind !== 'android' && !live.export && await api.call('backup:autoDue')) { pendingAutoBackup = true; go('nav_backup'); }
}
api.on('export:progress', (p) => { if (live.export) { live.export = p; updateLive(); } });
api.on('files:progress', (t) => filesProgress && filesProgress(t));
api.on('backup:progress', (p) => backupProgress && backupProgress(p));
api.on('backup:waiting', (w) => backupWaiting && backupWaiting(w));
(async () => {
  state = await api.call('state');
  document.body.append(askPanel);
  drawTopBar(); drawMain(true);
  if (api.test.startsWith('select:')) {
    const want = api.test.slice(7);
    const wait = setInterval(() => { if (state.phase === 'ready') { clearInterval(wait); if (want.startsWith('ask:')) { askInput.value = want.slice(4); askInput.focus(); askPanel.classList.remove('hidden'); api.call('destinations').then((d) => { destCache = d; drawAskPanel(); }); } else if (want.startsWith('hop:')) { const [al, ...rest] = want.slice(4).split(':'); const dest = rest.join(':'); api.call('destinations').then((d) => { destCache = d; go('nav_home'); setTimeout(() => runExport({ title: al }, { album: al, filter: 'all', search: '', sort: 'date', ascending: false }, null, dest, {}), 800); }); } else if (want.startsWith('sheet:')) { const [al, ...rest] = want.slice(6).split(':'); const p = rest.join(':'); go('nav_home'); setTimeout(() => exportSheet({ title: 'Hidden' }, { album: al, filter: 'all', search: '', sort: 'date', ascending: false }, null, 6.7e6, 39, p), 800); } else if (want.startsWith('export:')) { go('smart_hidden'); runExport({ title: 'Hidden' }, { album: 'smart_hidden', filter: 'all', search: '', sort: 'date', ascending: false }, null, want.slice(7), {}); } else if (want.startsWith('folder:')) { pendingFolder = want.slice(7); go('nav_files'); } else go(want); } }, 200);
  }
})();
