'use strict';
// The Vault, the Android tune-up and PortHop Pro. The main-process side is pro-main.js. Browsing, checking and restoring a
// vault, measuring a phone and undoing a tune-up stay free.

async function copyDiagnostics() {
  const text = await call('diag:copy');
  const t = h('div', { class: 'toast' }, icon('check'), h('span', {}, 'Copied: version, Windows, the phone’s model and the last problem (nothing personal).'));
  document.body.append(t);
  setTimeout(() => t.remove(), 4000);
  return text;
}

function proLock(feature) {
  return h('div', { class: 'pro-lock' }, icon('lock'), h('div', {}, h('b', {}, `${feature} is part of PortHop Pro`), h('div', { class: 'dim' }, '₹999 in India or US$19 elsewhere, paid once, with a year of updates')),
    h('button', { class: 'btn', onclick: () => go('nav_pro') }, 'About PortHop Pro'));
}

// MARK: Pro

const PRO_LOOK = { Vault: ['box', '#8a5cd6'], 'Tune-up': ['bolt', '#e07b28'], 'Hops on plug-in': ['swap', '#c99a00'], 'Chat export': ['chats', '#2fae5f'], 'Screen recording': ['record', '#d64545'] };
function proView() {
  const body = h('div', { class: 'pad tool-page', style: 'max-width:980px;overflow:auto' }, h('div', { class: 'dim' }, 'Reading…'));
  const draw = (info) => {
    const keyInput = h('input', { class: 'search', placeholder: 'PORTHOP-…', style: 'flex:1;font-family:monospace' });
    const note = h('div', { class: 'dim', style: 'min-height:18px' });
    body.replaceChildren(
      pageHead(info.pro ? 'check' : 'star', info.pro ? '#2fae5f' : 'var(--md-primary)', 'PortHop Pro', info.text, info.pro ? null : h('button', { class: 'btn primary', onclick: () => call('pro:buy') }, 'Buy PortHop Pro…')),
      info.pro ? null : h('b', {}, info.price),
      h('div', { class: 'ideas' }, info.features.map(([t, d]) => ideaCard(...(PRO_LOOK[t] || ['report', 'var(--md-primary)']), t, d))),
      h('div', { class: 'dim', style: 'font-size:12.5px' }, 'Always free: copying, albums and search, the spyware check, the phone report, and getting your files back out of a vault. Undoing a tune-up never needs Pro.'),
      h('div', { class: 'card wide' }, h('h3', {}, info.pro ? 'Your licence key' : 'Already have a key?'),
        info.pro ? h('button', { class: 'btn', onclick: async () => draw(await call('pro:remove')) }, 'Remove the key from this computer')
          : h('div', { style: 'display:flex;gap:8px' }, keyInput, h('button', { class: 'btn primary', onclick: async () => {
            const r = await call('pro:enter', keyInput.value);
            if (r && r.error) note.textContent = r.error; else { drawTopBar(); draw(r); }
          } }, 'Unlock')),
        note, h('div', { class: 'dim', style: 'font-size:12.5px' }, 'Keys are checked on this computer only: nothing is sent anywhere. One key is for up to two of your computers.')),
      h('div', { style: 'display:flex;gap:10px' }, h('button', { class: 'btn', onclick: copyDiagnostics }, icon('report'), 'Copy diagnostics'),
        h('button', { class: 'btn', onclick: () => call('help:faq') }, icon('info'), 'Help with USB and Trust')));
  };
  call('pro:status').then(draw);
  return viewBox(body);
}

// MARK: Vault

function vaultView() {
  const body = h('div', { class: 'pad tool-page' });
  const msg = h('div', { class: 'dim', style: 'min-height:20px' });
  let st = null, device = null, snapshot = null, entries = [], selected = new Set(), deletedOnly = false, removeLocation = false;
  const offProgress = api.on('vault:progress', (p) => { msg.textContent = p.text || ''; });
  onLeave(() => offProgress());
  const monthName = (t) => (t ? new Date(t * 1000).toLocaleDateString(undefined, { month: 'long', year: 'numeric' }) : 'Unknown date');
  const loadEntries = async () => { entries = device ? await call('vault:entries', { device, snapshot }) : []; if (!Array.isArray(entries)) entries = []; selected = new Set(); drawItems(); };
  const items = h('div', { class: 'vault-items' });
  const exported = (r, keys) => {
    if (!r) return;
    msg.textContent = r.error || r.failed ? '' : r.text;
    const from = { device, snapshot, keys, removeLocation };
    if (r.error || r.failed) stuck('vault', r.error || `${plural(r.failed, 'item')} couldn’t be copied out of the vault.`, { cause: r.error ? undefined : 'saving', needsDevice: false,
      retry: async () => exported(await call('vault:export', { ...from, folder: r.folder }), keys) });
  };
  const verify = async () => {
    clearSetback('vault');
    const v = await call('vault:verify'), bad = v.error ? 0 : v.damaged.length + v.missing.length;
    msg.textContent = v.error || bad ? '' : `Checked ${count(v.checked)} files: all intact.`;
    if (v.error || bad) stuck('vault', v.error || `${bad} of ${count(v.checked)} files checked are damaged or missing: ${[...v.damaged, ...v.missing].slice(0, 3).join(', ')}`,
      { cause: bad ? 'vaultDamage' : undefined, label: 'Check Again', needsDevice: false, retry: () => pageActs.vault.verify() });
  };
  const backUp = async () => {
    clearSetback('vault');
    const s = await call('vault:backup', {});
    msg.textContent = s.error || s.fatal ? '' : s.line;
    vaultTrouble(s);
    refresh();
  };
  pageActs.vault = { verify, backUp };
  const drawItems = () => {
    const shown = deletedOnly ? entries.filter((e) => e.deletedOn) : entries;
    const groups = [];
    for (const e of shown) { const k = monthName(e.taken); if (!groups.length || groups[groups.length - 1][0] !== k) groups.push([k, []]); groups[groups.length - 1][1].push(e); }
    const shownCount = h('span', { class: 'dim' }, `${plural(shown.length, 'item')}${selected.size ? ` · ${count(selected.size)} selected` : ''}`);
    const exportBtn = h('button', { class: 'btn', disabled: !shown.length, onclick: async () => {
      const keys = selected.size ? [...selected] : shown.map((e) => e.key);
      const r = await call('vault:export', { device, snapshot, keys, removeLocation });
      exported(r, keys);
    } }, icon('down'), selected.size ? `Copy ${count(selected.size)} to a folder…` : 'Copy all shown to a folder…');
    items.replaceChildren(h('div', { class: 'vault-bar' }, shownCount,
      snapshot ? null : h('label', { class: 'dim' }, h('input', { type: 'checkbox', checked: deletedOnly, onchange: (e) => { deletedOnly = e.target.checked; drawItems(); } }), ' Deleted on the phone only'),
      h('span', { style: 'flex:1' }),
      h('label', { class: 'dim', title: 'Wipes the GPS position from the copies; the vault keeps it' }, h('input', { type: 'checkbox', checked: removeLocation, onchange: (e) => { removeLocation = e.target.checked; } }), ' Remove location'),
      exportBtn),
    ...groups.slice(0, 60).map(([month, list]) => h('div', {}, h('h3', { class: 'vault-month' }, month),
      h('div', { class: 'vault-grid' }, ...list.slice(0, 400).map((e) => {
        const img = h('img', { alt: '' });
        const obj = e.files.edited || e.files.original;
        if (obj) call('vault:thumb', obj).then((src) => { if (src) img.src = src; else img.replaceWith(icon(e.kind === 'video' ? 'video' : 'photo')); });
        const tile = h('div', { class: 'vault-tile' + (selected.has(e.key) ? ' on' : ''), title: e.deletedOn ? `Deleted on the phone on ${new Date(e.deletedOn).toLocaleDateString()}; kept in the vault` : [e.name, ...e.albums].join(' · '),
          onclick: () => { if (selected.has(e.key)) selected.delete(e.key); else selected.add(e.key); tile.classList.toggle('on'); shownCount.textContent = `${plural(shown.length, 'item')}${selected.size ? ` · ${count(selected.size)} selected` : ''}`; },
          ondblclick: () => call('vault:reveal', e.files.original) },
        h('div', { class: 'vault-pic' }, img, h('div', { class: 'vault-badges' }, e.files.live ? icon('live') : null, e.files.edited ? icon('photo') : null, e.deletedOn ? icon('trash') : null)),
        h('small', {}, e.name));
        return tile;
      })))),
    groups.length > 60 ? h('div', { class: 'dim' }, 'Showing the newest 60 months. Copy out by date with the command line: porthop vault export.') : null);
  };
  const draw = (r) => {
    st = r.status;
    const ready = r.place && r.reachable;
    const choose = async () => { if (await call('vault:choose')) refresh(); };
    const head = pageHead('box', '#8a5cd6', 'Vault', ready ? `${r.root} · ${plural(st.objects, 'file')} · ${bytes(st.bytes)} · ${plural(st.snapshots.length, 'snapshot')}`
      : r.place || 'Every photo and video from your phones, kept once on your drive, with each day’s version.', r.place ? h('button', { class: 'btn', onclick: choose }, icon('drive'), 'Change…') : null);
    if (!r.place) {
      body.replaceChildren(head, h('div', { class: 'ideas' },
        ideaCard('album', 'var(--md-primary)', 'Each photo once', 'A backup copies only what the vault doesn’t have yet. The same picture on two phones isn’t stored twice.'),
        ideaCard('cal', '#e07b28', 'Every day kept', 'Each backup is a dated snapshot, so you can go back to how the library looked on any of them.'),
        ideaCard('shield', '#2fae5f', 'Deleted isn’t gone', 'Photos you delete on the phone stay in the vault, marked as deleted. Originals, edits and Live Photo videos are kept as they are.')),
      h('div', { style: 'display:flex;gap:14px;align-items:center;margin-top:8px' }, h('button', { class: 'btn primary', onclick: choose }, icon('drive'), 'Choose a Drive…'),
        h('span', { class: 'dim' }, 'PortHop makes a “PortHop Vault” folder on it and never formats the drive.')));
      return;
    }
    if (!ready) { body.replaceChildren(head, emptyPage('drive', '#e07b28', 'The vault’s drive isn’t connected', `Plug in the drive that holds ${r.place}, or choose another place.`, h('button', { class: 'btn', onclick: choose }, 'Choose Another Place…'))); return; }
    const devices = Object.entries(st.devices);
    if (!device || !st.devices[device]) device = (r.device && st.devices[r.device.udid]) ? r.device.udid : (st.snapshots[0] || {}).device || null;
    const actions = h('div', { style: 'display:flex;gap:10px;align-items:center;flex-wrap:wrap' },
      r.busy ? h('button', { class: 'btn', onclick: () => call('vault:stop') }, icon('stop'), 'Stop')
        : h('button', { class: 'btn primary', disabled: !r.pro || !r.device, onclick: backUp }, icon('backup'), r.device ? `Back up ${r.device.name} now` : 'Back up now'),
      h('button', { class: 'btn', disabled: r.busy, title: 'Re-reads 2% of all files plus every file in each phone’s latest snapshot, and reports any that changed', onclick: verify }, icon('check'), 'Check the vault'),
      r.device ? h('label', { class: 'dim', style: r.pro ? '' : 'opacity:.5' }, h('input', { type: 'checkbox', checked: r.auto, disabled: !r.pro, onchange: async (e) => { await call('vault:auto', e.target.checked); } }),
        ` Back up ${r.device.name} by itself when plugged in`) : null,
      h('span', { style: 'flex:1' }), h('button', { class: 'btn', onclick: () => call('vault:reveal', null) }, icon('folder'), 'Show in Explorer'));
    const side = h('div', { class: 'vault-side' },
      devices.length > 1 ? h('select', { class: 'search', onchange: (e) => { device = e.target.value; snapshot = null; draw(r); } },
        ...devices.map(([id, name]) => h('option', { value: id, selected: id === device }, name))) : null,
      h('button', { class: 'vault-snap' + (snapshot ? '' : ' on'), onclick: () => { snapshot = null; draw(r); } }, h('b', {}, 'Everything kept')),
      ...st.snapshots.filter((s) => s.device === device).map((s) => h('button', { class: 'vault-snap' + (snapshot === s.file ? ' on' : ''), onclick: () => { snapshot = s.file; draw(r); } },
        h('b', {}, new Date(s.takenAt).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' })),
        h('small', { class: 'dim' }, `${count(s.items)} items · ${s.newItems} new${s.errors ? ` · ${s.errors} errors` : ''}`))));
    body.replaceChildren(head, r.pro ? null : proLock('Backing up into the vault'), actions, setbackSlot('vault'), msg,
      h('div', { class: 'dim', style: 'font-size:12.5px' }, 'Windows drives can’t clone files, so the vault is browsed here rather than in a Browse folder. Files are stored once, named by their content, in the vault’s “objects” folder.'),
      h('div', { class: 'vault-body' }, side, items));
    loadEntries();
  };
  const refresh = async () => draw(await call('vault:status'));
  refresh();
  return viewBox(body);
}

/// Shows what kept a vault backup from finishing (one started by itself, too).
function vaultTrouble(s) {
  if (!s || s.cancelled) return;
  const again = () => (pageActs.vault ? pageActs.vault.backUp() : call('vault:backup', {}).then(vaultTrouble));
  if (s.error && /photo library/.test(s.error)) stuck('vault', s.error, { cause: 'locked', label: 'Read the Photos Again', needsDevice: false, retry: () => api.call('refresh') });
  else if (s.error || s.fatal) stuck('vault', s.error || s.fatal, { retry: again });
  else if (s.errorCount) stuck('vault', `${plural(s.errorCount, 'item')} didn’t get into the vault. ${s.errors[0]}`, { label: 'Back Those Up Again', retry: again });
}

// MARK: Tune-up

function tuneView() {
  const body = h('div', { class: 'pad tool-page', style: 'overflow:auto' }, h('div', { class: 'dim' }, 'Reading the phone…'));
  const msg = h('div', { class: 'dim', style: 'min-height:20px' });
  let info = null, before = null, after = null, journal = null, ticked = null, remove = new Set(), busy = false;
  const offProgress = api.on('tune:progress', (t) => { msg.textContent = t; });
  onLeave(() => offProgress());
  const pct = (v) => (v == null ? '—' : `${Number(v).toFixed(1)}%`);
  const stat = (title, b, a, f) => h('div', { class: 'card tune-stat' }, h('small', { class: 'dim' }, title),
    h('div', {}, h('b', {}, b == null ? '—' : f(b)), a == null ? null : h('span', { class: 'dim' }, ' → '), a == null ? null : h('b', { style: 'color:var(--ok, #2e7d32)' }, f(a))));
  const tag = (text) => h('span', { class: 'chip' }, text);
  const run = async (fn) => { if (busy) return; busy = true; draw(); try { await fn(); } finally { busy = false; draw(); } };
  const card = setbackSlot('tune');
  const load = async () => {
    clearSetback('tune', true);
    const r = await call('tune:load');
    if (!r || r.error) {
      info = null; msg.textContent = r ? '' : 'Tune-up is for Android phones.';
      if (r) stuck('tune', r.error, { cause: 'adb', loading: true, retry: () => pageActs.tune.load() });
      return draw();
    }
    info = r;
    if (r.journal && !journal) { journal = r.journal; before = r.journal.before; after = r.journal.after; }
    if (!ticked) ticked = new Set(r.candidates.filter((c) => c.tickedByDefault).map((c) => c.id));
    draw();
  };
  const failed = (why, retry, cause, label) => { msg.textContent = ''; stuck('tune', why, { cause, label, retry }); };
  const measure = (again) => run(async () => {
    clearSetback('tune');
    msg.textContent = again ? 'Measuring again…' : 'Measuring: PortHop scrolls the home screen and Settings for about a minute. Don’t touch the phone.';
    const r = await call('tune:measure');
    if (r.error) return failed(r.error, () => pageActs.tune.measure(again), /Security settings/.test(r.error) ? 'tapping' : 'adb');
    if (again && journal) { after = r.measurement; journal = await call('tune:saveAfter', { measurement: after, file: journal.file }) || journal; } else { before = r.measurement; after = null; journal = null; }
    msg.textContent = 'Measured.';
  });
  const apply = (choices) => run(async () => {
    clearSetback('tune');
    const r = await call('tune:apply', { choices, before });
    if (r.error) return failed(r.error, () => pageActs.tune.apply(choices));
    journal = r.journal;
    const done = journal.entries.filter((e) => e.state === 'applied').length, refused = journal.entries.filter((e) => e.state === 'failed').length;
    msg.textContent = `Made ${plural(done, 'change')}${refused ? `; ${refused} the phone refused` : ''}. Measure again to see the difference.`;
    ticked = null; await load();
  });
  const undo = () => run(async () => {
    clearSetback('tune');
    const r = await call('tune:undo');
    if (!r || r.error) return failed((r && r.error) || 'The phone didn’t answer.', () => pageActs.tune.undo(), 'adb');
    if (r.failed.length) failed(`Undid ${r.reverted}; these didn’t switch back: ${r.failed.join(', ')}.`, () => pageActs.tune.undo(), 'adb', 'Undo the Rest');
    else msg.textContent = `Undid ${plural(r.reverted, 'change')}: the phone is as it was.`;
    journal = null; after = null; await load();
  });
  pageActs.tune = { load, measure, apply, undo };
  const draw = () => {
    if (!info) { body.replaceChildren(pageHead('bolt', '#e07b28', 'Tune-up', ''), card, msg); return; }
    const avail = (c) => c.status === 'available';
    const chosen = info.candidates.filter((c) => ticked.has(c.id) && avail(c));
    const lowBattery = info.battery == null || info.battery < info.minBattery;
    const actions = h('div', { style: 'display:flex;gap:10px;align-items:center;flex-wrap:wrap' },
      h('button', { class: 'btn', disabled: busy, onclick: () => measure(false) }, icon('bolt'), before ? 'Measure again from scratch' : 'Measure'),
      journal ? h('button', { class: 'btn', disabled: busy, onclick: () => measure(true) }, icon('bolt'), 'Measure after') : null,
      h('button', { class: 'btn primary', disabled: busy || !info.pro || !chosen.length || lowBattery, onclick: async () => {
        if (!await confirmBox(`Switch off ${plural(chosen.length, 'item')} on ${state.details.name}?`,
          `Each change is written to the undo journal first. Apps are switched off for your user only; Undo all turns them back on.\n\n${chosen.map((c) => c.item.package || c.item.what).join('\n')}`, 'Switch off')) return;
        apply(chosen.map((c) => ({ id: c.id, removeForUser: remove.has(c.id) })));
      } }, icon('install'), `Switch off ${count(chosen.length)}…`),
      info.outstanding ? h('button', { class: 'btn', disabled: busy, onclick: async () => {
        if (!await confirmBox(`Undo every tune-up change on ${state.details.name}?`, 'PortHop switches back on everything it switched off and puts the settings back, newest change first.', 'Undo all')) return;
        undo();
      } }, icon('back'), `Undo all (${info.outstanding})`) : null);
    const rows = info.profile ? info.candidates.map((c) => h('div', { class: 'tool-row', style: 'align-items:flex-start' },
      h('input', { type: 'checkbox', checked: ticked.has(c.id), disabled: !avail(c), onchange: (e) => { if (e.target.checked) ticked.add(c.id); else ticked.delete(c.id); draw(); } }),
      h('div', { class: 'tool-main' },
        h('div', { style: 'display:flex;gap:6px;flex-wrap:wrap;align-items:center' }, h('b', { style: c.item.package ? 'font-family:monospace' : '' }, c.item.package || 'Animations'),
          tag(c.item.risk === 'safe' ? 'low risk' : 'caution'), c.item.verified ? null : tag('not yet checked on a real phone'), avail(c) ? null : tag(c.status)),
        h('small', { class: 'dim' }, c.item.what + (c.item.action === 'animation' ? ` Now: ${c.current}.` : '')),
        ticked.has(c.id) && c.item.action === 'disable' ? h('label', { class: 'dim', style: 'font-size:12px' }, h('input', { type: 'checkbox', checked: remove.has(c.id),
          onchange: (e) => { if (e.target.checked) remove.add(c.id); else remove.delete(c.id); } }), ' Remove for this user instead of switching off (undo reinstalls it from the phone)') : null))) : [];
    body.replaceChildren(
      pageHead('bolt', '#e07b28', 'Tune-up', info.profile ? info.profile.name
        : `PortHop has no profile for ${info.manufacturer || 'this phone'} yet. Measuring works; switching apps off is for Xiaomi, Redmi and POCO phones for now.`, h('button', { class: 'btn', title: 'Refresh', 'aria-label': 'Refresh', disabled: busy, onclick: () => { ticked = null; load(); } }, icon('refresh'))),
      info.pro ? null : proLock('Switching apps off'), actions, card, msg,
      lowBattery ? h('div', { class: 'dim', style: 'color:#e65100' }, `Battery at ${info.battery == null ? 'an unknown level' : info.battery + '%'}: charge to ${info.minBattery}% before switching anything off.`) : null,
      h('div', { class: 'tune-stats' }, stat('Late frames, home screen', before && before.launcherJank, after && after.launcherJank, pct),
        stat('Late frames, Settings', before && before.settingsJank, after && after.settingsJank, pct),
        stat('Free memory', before && before.freeRAMKB, after && after.freeRAMKB, (v) => `${Math.trunc(v / 1024)} MB`),
        stat('Programs running', before && before.processes, after && after.processes, String)),
      info.profile ? h('div', { class: 'dim', style: 'font-size:12.5px' }, `Dry run: nothing changes until you choose Switch off. ${info.profile.about}`) : null,
      info.profile ? h('div', { class: 'tool-list', style: 'flex:none;overflow:visible' }, ...rows) : null,
      info.profile && info.profile.adSwitches.length ? h('div', { class: 'card wide' }, h('h3', {}, 'Ad switches only you can turn off, on the phone'),
        ...info.profile.adSwitches.map((s) => h('label', { class: 'dim', style: 'display:block;margin:3px 0' }, h('input', { type: 'checkbox' }), ' ' + s))) : null,
      h('div', { class: 'dim', style: 'font-size:12.5px' }, 'Never touched, whatever the list says: the system interface, phone calls, Google Play services and the Play Store, package installers, Settings, security and permission apps, and the launcher and keyboard you’re using.'));
  };
  load();
  return viewBox(body);
}
