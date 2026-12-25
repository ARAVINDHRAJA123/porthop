'use strict';
// Files on the device, and backups.

// MARK: files on the device

let pendingFolder = null;
const fileOrder = { sort: 'name', ascending: true };   // kept while moving between folders
const FILE_SORTS = [['name', 'Name, A to Z', true], ['name', 'Name, Z to A', false], ['size', 'Largest first', false], ['size', 'Smallest first', true],
  ['date', 'Newest first', false], ['date', 'Oldest first', true], ['kind', 'Kind, A to Z', true], ['kind', 'Kind, Z to A', false]];
function filesView() {
  const appId = selection.startsWith('app:') ? selection.slice(4) : null;
  const appName = appId ? (state.apps.find((a) => a.id === appId) || { name: 'App' }).name : null;
  const title = isAndroid() ? 'Phone Storage' : (appName || 'Media Files');
  let cur = { root: '/', path: '/', entries: [], canAdd: false, loading: true }, busy = false;
  const crumbs = h('div', { class: 'crumbs' }), msg = h('div', { class: 'msg' }), buttons = h('div', { style: 'display:flex;gap:10px' });
  const table = new VTable({
    rowKey: (e) => e.path,
    columns: [{ title: 'Name', flex: true, cell: (e) => h('span', { class: 'fname' + (e.isDirectory ? ' dir' : '') }, icon(e.isDirectory ? 'folder' : 'file'), e.name), tip: true, tipText: (e) => e.name, sort: 'name', ascFirst: true }, { title: 'Kind', width: 130, cls: 'sec', cell: fileKind, sort: 'kind', ascFirst: true },
      { title: 'Size', width: 110, cls: 'sec tn', cell: (e) => (e.isDirectory ? '—' : bytes(e.size)), sort: 'size' }, { title: 'Modified', width: 160, cls: 'sec tn', cell: (e) => e.modified, sort: 'date' }],
    onSort: (sort, asc) => setOrder(sort, asc),
    onOpen: (e) => { if (e.isDirectory) open(e.path); else peek(e); },
    onSelect: () => drawBar(),
    empty: () => cur.loading ? [h('span', {}, 'Reading the folder…')] : cur.silent ? [] : find && cur.entries.length ? [h('b', {}, 'Nothing matches'), h('span', {}, `No name in this folder has “${find}” in it. Other folders aren’t searched.`),
      h('button', { class: 'btn', style: 'justify-self:center;margin-top:8px', onclick: () => { find = search.value = ''; show(cur.entries); } }, 'Clear Search')] : [h('b', {}, 'This folder is empty'), cur.canAdd ? h('span', {}, 'Drag files here, or click Add Files.') : null],
  });
  const setMsg = (t) => { msg.textContent = t; };
  // A job that failed in another app's files has no place here.
  if (lastFilesApp !== appId) clearSetback('files');
  lastFilesApp = appId;
  const unread = (r, again) => { clearSetback('files', true); if (r && r.silent) stuck('files', 'The folder could not be read.', { cause: isAndroid() ? 'adb' : 'unplugged', loading: true, retry: again }); };
  let find = '';
  const search = h('input', { class: 'search', placeholder: 'Search this folder', oninput: () => { find = search.value.trim(); show(cur.entries); } });
  const show = (entries, keep) => { cur.entries = entries; const want = find.toLowerCase(); table.setRows(sortFiles(want ? entries.filter((e) => e.name.toLowerCase().includes(want)) : entries, fileOrder.sort, fileOrder.ascending), keep); };
  const orderName = () => FILE_SORTS.find(([f, , asc]) => f === fileOrder.sort && asc === fileOrder.ascending)[1];
  const sortBtn = h('button', { class: 'btn', title: 'Choose the order', onclick: (e) => popover(e.currentTarget, FILE_SORTS.map(([f, t, asc]) => [t, t === orderName() ? 'check' : '', () => setOrder(f, asc)])) }, orderName(), icon('chev'));
  const setOrder = (sort, ascending) => {
    Object.assign(fileOrder, { sort, ascending });
    table.sort = sort; table.asc = ascending; table.drawHead();
    sortBtn.firstChild.textContent = orderName();
    show(cur.entries, true);
  };
  table.sort = fileOrder.sort; table.asc = fileOrder.ascending; table.drawHead();
  const apply = (r) => {
    if (!r) return;
    if (r.path !== cur.path) find = search.value = '';
    cur = r; show(r.entries);
    const parts = r.path.slice(r.root.length).split('/').filter(Boolean);
    const list = [[appName && !isAndroid() ? appName : kindWord(), r.root]];
    let acc = r.root === '/' ? '' : r.root;
    for (const p of parts) { acc += '/' + p; list.push([p, acc]); }
    crumbs.replaceChildren(h('button', { disabled: list.length < 2, onclick: () => open(list[list.length - 2][1]) }, icon('back')),
      ...list.flatMap(([name, p], i) => [i ? h('span', {}, '›') : null, h('button', { class: i === list.length - 1 ? 'last' : '', onclick: () => open(p) }, name)]));
    drawBar();
  };
  const open = async (p) => { const r = await api.call('files:list', p); apply(r); unread(r, () => pageActs.files.open(p)); };
  const drawBar = () => {
    const n = table.selected.size, one = n === 1 ? cur.entries.find((e) => table.selected.has(e.path)) : null;
    if (!busy && !msg.dataset.keep) setMsg(n ? `${n} selected` : 'Select items to copy them to this computer.');
    buttons.replaceChildren(...(busy ? [h('button', { class: 'btn', onclick: () => api.call('files:stop') }, 'Stop')] : [
      carryOnSlot('files'), removeCopiedButton(),
      one && !one.isDirectory ? h('button', { class: 'btn', title: 'Opens a copy on this computer. Nothing changes on the device.', onclick: () => peek(one) }, icon('file'), 'Open') : null,
      cur.canAdd ? h('button', { class: 'btn', onclick: newFolder }, icon('plus'), 'New Folder') : null,
      cur.canAdd ? h('button', { class: 'btn' + (n ? '' : ' primary'), onclick: async () => upload(await api.call('pick:files')) }, icon('up'), 'Add Files…') : null,
      n || !cur.canAdd ? h('button', { class: 'btn primary', disabled: !n, onclick: download }, icon('down'), n ? `Copy ${count(n)} to Computer…` : 'Copy to Computer…') : null]));
  };
  const work = async (fn) => { busy = true; delete msg.dataset.keep; drawBar(); try { await fn(); } finally { busy = false; msg.dataset.keep = '1'; drawBar(); setTimeout(() => delete msg.dataset.keep, 50); } };
  const upload = (paths, into) => paths && paths.length && work(async () => {
    clearSetback('files'); carryOn('files', null);
    const r = await api.call('files:upload', { paths, into });
    if (!r) return setMsg('Another copy is still running.');
    show(r.entries);
    if (r.cancelled && r.left.length) carryOn('files', () => pageActs.files.upload(r.left, r.dir));
    setMsg(r.cancelled ? `Stopped. ${r.added} of ${r.total} added.` : r.added === r.total ? `Added ${plural(r.added, 'item')}.` + (appName ? ` Open ${appName} on the ${kindWord()} to see ${r.added === 1 ? 'it' : 'them'}.` : '') : '');
    if (r.failed.length && !r.cancelled) stuck('files', `Added ${r.added} of ${r.total}. ${r.failed.length} could not be added.`, { label: 'Add Those Again', retry: () => pageActs.files.upload(r.failed, r.dir) });
  });
  const download = async () => {
    const folder = await api.call('pick:folder', 'Choose where to copy');
    if (folder) fetchInto(cur.entries.filter((e) => table.selected.has(e.path)), folder);
  };
  const fetchInto = (entries, folder) => {
    work(async () => {
      clearSetback('files'); carryOn('files', null);
      const r = await api.call('files:download', { entries, folder, app: appId || null });
      if (!r) return setMsg('Another copy is still running.');
      if (r.cancelled && r.left.length) carryOn('files', () => pageActs.files.download(r.left, folder));
      setMsg(r.cancelled ? `Stopped. ${r.saved} of ${r.total} copied.` : r.saved === r.total ? `Copied ${plural(r.saved, 'item')}.` : '');
      if (r.failed.length && !r.cancelled) stuck('files', `Copied ${r.saved} of ${r.total}. ${r.failed.length} could not be copied.`, { cause: r.cause, label: 'Copy Those Again', retry: () => pageActs.files.download(r.failed, folder) });
    });
  };
  const peek = (entry) => {
    if (busy) return;
    work(async () => {
      clearSetback('files');
      setMsg(`Opening ${entry.name}…`);
      const r = await api.call('files:peek', { entry, app: appId || null });
      setMsg(!r ? 'Another copy is still running.' : '');
      if (r && r.problem) stuck('files', r.problem, { cause: isAndroid() ? 'adb' : 'locked', retry: () => pageActs.files.peek(entry) });
    });
  };
  const newFolder = async () => {
    const name = await promptBox('New folder', `Creates a folder here on your ${kindWord()}.`, 'Folder name', 'Create');
    if (name) makeFolder(name);
  };
  const makeFolder = async (name) => {
    const r = await api.call('files:mkdir', name);
    if (r && !r.ok) stuck('files', `“${name}” could not be created.`, { cause: isAndroid() ? 'adb' : 'locked', retry: () => pageActs.files.mkdir(name) });
    if (r) { show(r.entries); msg.dataset.keep = '1'; setMsg(r.ok ? `Created “${name}”.` : ''); setTimeout(() => delete msg.dataset.keep, 50); }
  };
  pageActs.files = { open, again: () => open(cur.path), upload, download: fetchInto, peek, mkdir: makeFolder, start: () => drawMain(true) };
  filesProgress = (t) => { if (busy) setMsg(t); };
  const el = viewBox(h('div', { class: 'head-wrap' }, pageHead(appId ? 'app' : 'folder', isAndroid() ? '#2fae5f' : appId ? '#1fa587' : 'var(--md-primary)', title, isAndroid() ? "Everything in the device's shared storage: Camera (DCIM), Pictures, Download and more. Drag files in, or copy them out."
      : appId ? `Files you add here appear inside ${appName} on your ${kindWord()}. Drag files in, or copy them out.` : 'The media area the device shares over USB. You can copy from here, but not add to it. For photos, use Shores.', search)),
    h('div', { class: 'crumb-row' }, crumbs, sortBtn), setbackSlot('files'), table.el, h('div', { class: 'actionbar' }, msg, buttons));
  el.addEventListener('dragover', (e) => { if (cur.canAdd && !busy) { e.preventDefault(); el.classList.add('drop'); } });
  el.addEventListener('dragleave', () => el.classList.remove('drop'));
  el.addEventListener('drop', (e) => { e.preventDefault(); el.classList.remove('drop'); if (cur.canAdd && !busy) upload([...e.dataTransfer.files].map((f) => api.pathOf(f)).filter(Boolean)); });
  (async () => {
    const first = await api.call('files:open', appId);
    apply(first); unread(first, () => pageActs.files.start());
    if (pendingFolder) { const p = pendingFolder; pendingFolder = null; await open(p); }
    if (pendingUploads) { const u = pendingUploads; pendingUploads = null; upload(u); }
  })();
  return el;
}
let filesProgress = null, lastFilesApp = null;

// MARK: backups

let backupProgress = null, backupWaiting = null, backupRunning = false, pendingAutoBackup = false;
/// Backups: the backup itself on the left (start it, watch it, see what's in it), everything around it on the right.
function backupView() {
  const kind = kindWord();
  const list = h('div', {}), folderText = h('span', { class: 'bk-path' }), drivesRow = h('div', { class: 'drives' });
  let restoringNow = false, stopped = false, latest = null, started = 0, timer = null, encrypted = null;
  // The hero: device, flowing dots, this computer; the title and what is happening.
  const flow = h('div', { class: 'bk-flow' }, h('div', { class: 'bk-end' }, icon('phone')), h('div', { class: 'bk-line' }, ...[0, 1, 2, 3, 4, 5].map((i) => h('i', { style: `animation-delay:${i * 0.3}s` }))), h('div', { class: 'bk-end' }, icon('drive')));
  const title = h('div', { class: 'bk-title' }), sub = h('div', { class: 'dim bk-sub' });
  const ring = h('div', { class: 'bk-ring hidden' }, h('span', {}));
  const bar = h('div', { class: 'bk-bar hidden' }, h('div', {}));
  const steps = h('div', { class: 'bk-steps hidden' }, ...['Getting ready', 'Copying files', 'Checking', 'Done'].map((t) => h('span', {}, t)));
  const stats = h('div', { class: 'bk-stats hidden' });
  const start = h('button', { class: 'btn primary', onclick: () => run(null) }, icon('backup'), 'Back Up Now');
  const addPw = h('button', { class: 'btn hidden', onclick: () => protectSheet() }, icon('lock'), 'Include passwords too…');
  const stop = h('button', { class: 'btn hidden', onclick: async () => {
    if (restoringNow && !await confirmBox('Stop the restore?', `The ${kind} may be left incomplete until you run the restore again.`, 'Stop Restore')) return;
    stopped = true; stop.disabled = true; api.call('backup:stop');
  } }, 'Stop');
  const hero = h('div', { class: 'card bk-hero' }, h('div', { class: 'bk-top' }, flow, h('div', { class: 'bk-words' }, title, sub), ring), bar, steps, stats,
    h('div', { class: 'bk-actions' }, state.canBackup ? start : h('div', { class: 'note' }, 'The backup tool is missing from this copy of the app.'), addPw, stop));
  const setStep = (i) => [...steps.children].forEach((el, k) => { el.className = k < i ? 'done' : k === i ? 'now' : ''; });
  const setPercent = (p) => {
    if (p == null) { bar.classList.add('busy'); ring.classList.add('hidden'); return; }
    bar.classList.remove('busy'); ring.classList.remove('hidden');
    bar.firstChild.style.width = `${Math.round(p * 100)}%`; ring.style.setProperty('--p', p); ring.firstChild.textContent = `${Math.round(p * 100)}%`;
    setStep(p >= 1 ? 2 : 1);
  };
  const idleText = () => {
    title.textContent = latest && latest.date ? `Last backed up ${relative(latest.date)}` : `${state.details ? state.details.name : 'This ' + kind} isn’t backed up here yet`;
    sub.textContent = latest ? `Back up again to save what changed since then. Nothing on the ${kind} is changed.` : `The first backup takes a while. Later ones only copy what changed. Nothing on the ${kind} is changed.`;
  };
  const relative = (t) => { const d = new Date(t), now = new Date(); const time = d.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
    if (d.toDateString() === now.toDateString()) return `today at ${time}`;
    const y = new Date(now); y.setDate(now.getDate() - 1); if (d.toDateString() === y.toDateString()) return `yesterday at ${time}`;
    return 'on ' + d.toLocaleString(); };
  const elapsed = () => { const t = Math.round((Date.now() - started) / 1000); return t >= 3600 ? `${Math.floor(t / 3600)}h ${String(Math.floor(t / 60) % 60).padStart(2, '0')}m` : `${Math.floor(t / 60)}m ${String(t % 60).padStart(2, '0')}s`; };

  // The check of the latest backup.
  const checkBox = h('div', { class: 'card hidden' });
  async function check(folder, password) {
    checkBox.classList.remove('hidden');
    checkBox.replaceChildren(h('h3', {}, 'Is the backup complete?'), h('div', { class: 'dim' }, 'Checking…'));
    const r = await api.call('backup:check', { path: folder, password: password || null });
    if (!r) { checkBox.classList.add('hidden'); return; }
    const pills = h('div', { class: 'bk-stats' }, h('span', { class: 'pill' }, bytes(r.bytes)), h('span', { class: 'pill' }, `${r.files.toLocaleString()} files`),
      r.encrypted ? h('span', { class: 'pill' }, icon('lock'), ' Password protected') : null);
    let pwRow = null;
    if (r.needsPassword) {
      const pw = h('input', { type: 'password', placeholder: 'Backup password', style: 'width:240px' });
      pwRow = h('div', { style: 'display:flex;gap:8px;align-items:center;margin-top:10px' }, pw, h('button', { class: 'btn', onclick: () => check(folder, pw.value) }, 'Look inside'),
        r.wrongPassword ? h('span', { class: 'dim', style: 'color:var(--orange)' }, 'That password didn’t open it.') : null);
    }
    const items = h('div', { class: 'bk-items' }, ...r.items.map((i) => h('div', { class: 'bk-item' + (i.ok ? '' : ' warn') }, icon(i.ok ? 'check' : 'warn'), h('div', {}, h('b', {}, i.title), h('small', {}, i.detail)))));
    checkBox.replaceChildren(h('div', { class: 'bk-head' }, h('h3', {}, 'Is the backup complete?'), h('button', { class: 'link', onclick: () => check(folder) }, 'Check again')),
      h('div', { class: 'note' + (r.good ? ' ok' : '') }, r.verdict), pills, pwRow, items);
    checkedGood = r.good; drawSafety();
  }
  let checkedGood = false;

  // Right column.
  const protect = h('div', { class: 'card bk-side' });
  const drawProtect = () => protect.replaceChildren(h('h3', {}, icon('lock'), ' Passwords & Health'),
    encrypted === true ? h('div', { class: 'note ok' }, 'Included. Backups are protected with your backup password. Keep it somewhere safe: without it the backup can’t be restored or opened.')
      : encrypted === false ? h('div', {}, h('div', { class: 'dim' }, 'Not included yet. Saved passwords, Wi-Fi and Health only go into a backup that has a password.'),
        h('button', { class: 'btn primary', style: 'margin-top:10px', onclick: () => protectSheet() }, icon('lock'), 'Add a backup password…'))
      : h('div', { class: 'dim' }, state.device ? 'Checking…' : `Connect the ${kind} to see this.`));
  const tip = (ic, t) => h('div', { class: 'bk-tip' }, icon(ic), h('span', {}, t));
  const connection = h('div', { class: 'card bk-side' }, h('h3', {}, icon('cable'), ' Connection'),
    tip('lock', `Keep the ${kind} unlocked. For a long backup, set Auto-Lock to Never (Settings › Display & Brightness).`),
    tip('refresh', 'If it disconnects, the backup waits and carries on by itself.'),
    tip('cable', 'A USB-C or USB 3 data cable plugged straight into the computer is much faster than an old or charge-only cable.'));
  const safety = h('div', { class: 'card bk-side' });
  const drawSafety = () => {
    const today = latest && latest.date && new Date(latest.date).toDateString() === new Date().toDateString();
    const row = (ok, t) => h('div', { class: 'bk-check' + (ok ? ' ok' : '') }, icon(ok ? 'check' : 'circle'), t);
    safety.replaceChildren(h('h3', {}, icon('shield'), ' Before you erase or replace it'), row(today, 'A backup from today'), row(checkedGood, 'The backup checked out complete'),
      row(latest && latest.encrypted, 'Passwords and Health included'),
      tip('globe', 'Anything kept only in iCloud (iCloud Photos, iCloud Drive) isn’t in a backup: it stays in iCloud.'),
      tip('photo', 'Drawings in apps like Procreate: also export the important ones from the app.'));
  };
  const autoBox = h('input', { type: 'checkbox', onchange: (e) => api.call('backup:auto', e.target.checked) });
  const wifiNote = h('span', { class: 'dim' });
  const wifiBox = h('input', { type: 'checkbox', onchange: async (e) => { const r = await api.call('backup:wifi', e.target.checked); showWifi(r); } });
  const showWifi = (r) => { wifiBox.checked = !!(r && r.on); wifiNote.textContent = r && r.on && r.phone === false ? ` Plug the ${kind} in once to switch this on.` : ''; };
  const automatic = h('div', { class: 'card bk-side' }, h('h3', {}, icon('clock'), ' Automatic backups'),
    h('label', { class: 'bk-toggle' }, autoBox, 'Back up once a day when plugged in'),
    h('label', { class: 'bk-toggle', title: `Turns on “Show this ${kind} when on Wi-Fi”. While PortHop is open, it is then backed up once a day without the cable.` }, wifiBox, 'Also back up over Wi-Fi once a day', wifiNote));
  const where = h('div', { class: 'card bk-side' }, h('h3', {}, icon('folder'), ' Saved in'), folderText,
    h('div', { style: 'margin-top:8px' }, h('button', { class: 'btn', onclick: async () => { const p = await api.call('pick:folder', 'Choose a backup folder'); if (p) setFolder(p); } }, 'Change…')), drivesRow);

  let sizes = {}, listed = [];
  const loadSizes = async () => { const s = await api.call('backup:sizes'); if (!list.isConnected) return; sizes = s; drawList(listed); };
  const trashBackup = async (b, items) => {
    const only = items.filter((x) => x.deviceName === b.deviceName).length === 1;
    if (!await confirmBox('Move this backup to the Recycle Bin?', `${b.deviceName}${b.date ? `, made ${new Date(b.date).toLocaleString()}` : ''}. ${only ? 'It is the only backup of this device here. ' : ''}It takes up room until you empty the Recycle Bin. Nothing changes on the device.`, 'Move to Recycle Bin')) return;
    clearSetback('backup');
    const problem = await api.call('backup:trash', b.path);
    if (problem) stuck('backup', problem, { cause: 'saving', needsDevice: false, retry: () => pageActs.backup.trash(b, items) });
    drawList(await api.call('backup:list'));
  };
  const drawList = (items) => {
    listed = items;
    latest = items.find((b) => b.mine) || null;
    if (!backupRunning) idleText();
    list.replaceChildren(...(items.length ? items.map((b) => h('div', { class: 'bk-row' },
      h('div', { class: 'bk-row-main' }, h('b', {}, b.deviceName), h('div', { class: 'dim' }, [b.date ? new Date(b.date).toLocaleString() : 'Unfinished', b.osVersion ? `iOS ${b.osVersion}` : null, b.encrypted ? 'Password protected' : 'Passwords not included', sizes[b.path] ? bytes(sizes[b.path]) : null].filter(Boolean).join(' · '))),
      b.encrypted ? icon('lock') : null,
      h('button', { class: 'btn', onclick: () => check(b.path) }, 'Check'),
      h('button', { class: 'btn', onclick: () => api.call('reveal', b.path) }, 'Show'),
      h('button', { class: 'btn', disabled: !b.date || !state.canBackup, onclick: () => restoreSheet(b) }, 'Restore…'),
      h('button', { class: 'tb-btn', disabled: backupRunning, title: 'Move this backup to the Recycle Bin…', 'aria-label': 'Move to Recycle Bin', onclick: () => trashBackup(b, items) }, icon('trash')))) : [h('div', { class: 'dim' }, 'No backups in this folder yet.')]));
    drawSafety();
  };
  const setFolder = async (p) => { drawList(await api.call('backup:folder', p)); loadSizes(); folderText.textContent = '‎' + p; };
  async function refreshProtection() {
    const p = await api.call('backup:preflight');
    encrypted = p ? p.encrypted : null;
    addPw.classList.toggle('hidden', encrypted !== false || backupRunning);
    drawProtect();
  }
  // A backup password: chosen here, then the device asks for its own passcode on its screen.
  function protectSheet() {
    const pw = h('input', { type: 'password', placeholder: 'Backup password', style: 'width:100%' }), again = h('input', { type: 'password', placeholder: 'Type it again', style: 'width:100%;margin-top:8px' });
    const wrote = h('input', { type: 'checkbox' }), msg = h('div', {});
    const goBtn = h('button', { class: 'btn primary', disabled: true, onclick: async () => {
      goBtn.disabled = true;
      msg.replaceChildren(h('div', { class: 'note' }, `Look at the ${kind}: type the passcode you unlock it with, on the ${kind} itself. It’s not the password you just chose.`));
      const problem = await api.call('backup:encrypt', { on: true, password: pw.value });
      if (problem) { msg.replaceChildren(h('div', { class: 'note' }, problem)); goBtn.disabled = false; return; }
      closeModal(); await refreshProtection();
      if (await confirmBox('Backups now include passwords', 'Back up again so the backup on this computer includes them.', 'Back Up Now')) run(null);
    } }, 'Continue');
    const valid = () => { goBtn.disabled = !(pw.value.length >= 4 && pw.value === again.value && wrote.checked); };
    for (const el of [pw, again, wrote]) { el.addEventListener('input', valid); el.addEventListener('change', valid); }
    const step = (n, t) => h('div', { class: 'bk-tip' }, h('b', { class: 'bk-num' }, n), h('span', {}, t));
    openModal(h('div', { class: 'sheet' }, h('h2', {}, 'Add a backup password'), h('div', { class: 'dim' }, 'So saved passwords, Wi-Fi and Health go into the backup too.'),
      h('div', { class: 'note', style: 'color:var(--text)' }, step('1', 'Choose a password for the backup. Letters and numbers are both fine.'),
        step('2', `The ${kind} then asks for its own passcode, the one you unlock it with. Type it on the ${kind}.`),
        step('3', 'Write the backup password down. Without it, the backup can’t be restored, and Apple can’t recover it.')),
      h('div', { style: 'margin-top:12px' }, pw, again), h('label', { style: 'margin-top:10px;display:flex;gap:8px;align-items:center' }, wrote, 'I’ve written the password down'), msg,
      h('div', { class: 'foot' }, h('button', { class: 'btn', onclick: closeModal }, 'Cancel'), goBtn)));
  }
  // Nothing starts until the box is ticked and RESTORE is typed.
  function restoreSheet(b) {
    const name = state.details.name;
    const tick = h('input', { type: 'checkbox' }), word = h('input', { type: 'text', placeholder: 'RESTORE', style: 'width:140px' });
    const pw = b.encrypted ? h('input', { type: 'password', placeholder: 'Backup password', style: 'width:100%;margin-bottom:8px' }) : null;
    const goBtn = h('button', { class: 'btn primary', disabled: true, onclick: () => { const password = pw ? pw.value : null; closeModal(); run({ path: b.path, password, entry: b }); } }, 'Restore Now');
    const ok = () => { goBtn.disabled = !(tick.checked && word.value.trim().toUpperCase() === 'RESTORE' && (!pw || pw.value)); };
    for (const el of [tick, word, pw]) if (el) { el.addEventListener('input', ok); el.addEventListener('change', ok); }
    const point = (t) => h('div', { style: 'display:flex;gap:9px;padding:3px 0' }, h('span', { style: 'color:var(--orange)' }, '▲'), h('span', {}, t));
    openModal(h('div', { class: 'sheet' }, h('h2', {}, `Restore ${name} from a backup?`),
      h('div', { class: 'dim' }, `Backup of ${b.deviceName}` + (b.date ? `, made ${new Date(b.date).toLocaleString()}` : '')),
      h('div', { class: 'note', style: 'color:var(--text)' },
        point(`Settings, messages and app data on ${name} are replaced with what is in this backup. Anything newer than the backup can be lost, and this cannot be undone.`),
        point(`Find My must be turned off on the ${kind} first (Settings, your name, Find My).`),
        point(`Keep the ${kind} plugged in and unlocked until it restarts. Unplugging part-way can leave it incomplete.`),
        point('If there is anything on it you want to keep, make a fresh backup first.')),
      h('div', { style: 'margin-top:12px' }, pw),
      h('label', {}, tick, `I understand that this replaces data on ${name}`),
      h('label', {}, 'Type RESTORE to confirm:', word),
      h('div', { class: 'foot' }, h('button', { class: 'btn', onclick: closeModal }, 'Cancel'), goBtn)));
  }
  async function run(restore) {
    restoringNow = !!restore; stopped = false;
    clearSetback('backup');
    backupRunning = true; started = Date.now();
    hero.classList.add('running'); hero.classList.remove('waiting');
    start.classList.add('hidden'); addPw.classList.add('hidden'); stop.classList.remove('hidden'); stop.disabled = false;
    bar.classList.remove('hidden'); steps.classList.toggle('hidden', !!restore); stats.classList.remove('hidden'); setPercent(null); setStep(0);
    title.textContent = restore ? `Restoring ${state.details.name}` : `Backing up ${state.details ? state.details.name : 'the ' + kind}`;
    sub.textContent = `Getting ready… if the ${kind} asks for its passcode, type it on the ${kind}.`;
    timer = setInterval(() => stats.replaceChildren(h('span', { class: 'pill' }, icon('clock'), ' ', elapsed())), 1000);
    backupProgress = (p) => { setPercent(p.percent); sub.textContent = p.phase; };
    backupWaiting = (w) => { hero.classList.toggle('waiting', !!w); if (w) title.textContent = `Waiting for the ${kind} to reconnect`; else title.textContent = `Backing up ${state.details ? state.details.name : 'the ' + kind}`; };
    const auto = !restore && pendingAutoBackup;
    pendingAutoBackup = false;
    const told = restore ? await call('backup:restore', { path: restore.path, password: restore.password }) : await call('backup:start', { automatic: auto });
    const problem = told && told.error ? told.error : told;
    backupRunning = false; loadSizes(); backupProgress = null; backupWaiting = null; clearInterval(timer);
    if (auto) api.call('notify', problem ? { title: 'The automatic backup didn’t finish', body: problem } : { title: 'Backup complete', body: `${state.details ? state.details.name : 'The device'} is backed up.` });
    hero.classList.remove('running', 'waiting'); start.classList.remove('hidden'); stop.classList.add('hidden'); bar.classList.add('hidden'); steps.classList.add('hidden'); stats.classList.add('hidden'); ring.classList.add('hidden');
    drawList(await api.call('backup:list'));
    // A restore is never started again without its warning and the word RESTORE.
    if (problem && !stopped) stuck('backup', problem, restore ? { label: 'Restore Again…', retry: () => pageActs.backup.restore(restore.entry) } : { label: /disconnect|locked|come back/i.test(problem) ? 'Carry On Backing Up' : 'Try Again', retry: () => pageActs.backup.start() });
    else sub.textContent = problem || (restore ? `Restore complete. The ${kind} is restarting and will reappear here when it is back.` : 'Backup complete.');
    if (!problem && !restore && latest) check(latest.path);
    refreshProtection();
  }
  (async () => {
    folderText.textContent = '‎' + state.backupFolder;
    drawList(await api.call('backup:list'));
    loadSizes();
    if (latest) check(latest.path);
    autoBox.checked = await api.call('backup:auto');
    showWifi(await api.call('backup:wifi'));
    refreshProtection();
    if (pendingAutoBackup && state.canBackup && !backupRunning) run();
    for (const d of await api.call('drives')) drivesRow.append(h('button', { class: 'chip', onclick: () => setFolder(d.path + (/[\\/]$/.test(d.path) ? '' : '/') + 'Phone Backups') }, `${d.name} · ${bytes(d.free)} free`));
  })();
  idleText(); drawProtect(); drawSafety();
  pageActs.backup = { start: () => run(null), restore: restoreSheet, trash: trashBackup };
  return viewBox(h('div', { class: 'scroll' }, h('div', { class: 'pad bk-page' },
    pageHead('clock', '#f0883e', 'Backups', `A complete copy of the ${kind} on this computer: messages, apps and their data, settings and photos. Restore it onto this ${kind} or a new one.`),
    state.noPhotos && state.warnings[0] ? libraryTrouble(state.warnings[0]) : null,
    h('div', { class: 'bk-grid' },
      h('div', { class: 'bk-main' }, setbackSlot('backup'), hero, checkBox, h('div', { class: 'card' }, h('h3', {}, 'Backups in this folder'), list),
        h('button', { class: 'link', onclick: () => go('nav_check') }, icon('shield'), ' Check the newest backup for spyware')),
      h('div', { class: 'bk-aside' }, protect, connection, safety, automatic, where)))));
}
