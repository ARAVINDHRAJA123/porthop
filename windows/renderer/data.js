'use strict';
// Messages, WhatsApp, contacts and the rest, read out of a backup.

// MARK: data read out of a backup

function dataView(kind) {
  const [, title, ic, color] = DATA_KINDS.find((k) => k[0] === kind);
  const source = h('div', { class: 'dim' }, 'Read from your newest backup. Nothing on the device or in the backup is changed.');
  const body = h('div', { style: 'flex:1;min-height:0;display:flex;flex-direction:column' });
  const loading = (t) => body.replaceChildren(h('div', { class: 'center' }, h('div', { class: 'spinner' }), h('div', { class: 'dim' }, t)));
  const load = async (password) => {
    clearSetback('data');
    loading(password ? 'Unlocking the backup… this takes a few seconds.' : 'Reading the backup…');
    const r = await api.call('data:open', { kind, password });
    if (r.source) source.textContent = `${r.source}. Nothing in it is changed.`;
    if (r.needsPassword) return askPassword(r.wrongPassword);
    if (r.note || !r.groups.length) return body.replaceChildren(h('div', { class: 'center' }, h('div', { class: 'hero', style: 'animation:none;width:70px;height:70px;border-radius:20px;opacity:.5' }, icon('box')),
      h('div', { class: 'dim', style: 'max-width:480px;font-size:16px' }, r.note || 'Nothing to show.'), h('div', { style: 'display:flex;gap:10px' }, h('button', { class: 'btn primary', onclick: () => go('nav_backup') }, icon('clock'), 'Open Backups'),
        h('button', { class: 'btn', onclick: () => load(null) }, icon('refresh'), 'Try Again'))));
    draw(r.groups);
  };
  const askPassword = (wrong) => {
    const input = h('input', { type: 'password', placeholder: 'Backup password', style: 'width:240px;background:var(--bg);border:1px solid var(--line);border-radius:9px;padding:8px 10px;outline:none' });
    const unlock = () => input.value && load(input.value);
    input.addEventListener('keydown', (e) => e.key === 'Enter' && unlock());
    body.replaceChildren(h('div', { class: 'center' }, h('div', { class: 'hero', style: 'animation:none;width:70px;height:70px;border-radius:20px' }, icon('lock')), h('h2', {}, 'This backup is protected by a password'),
      h('div', { class: 'dim', style: 'max-width:450px' }, 'Enter the backup password you chose when encrypted backups were turned on for this device. It is not your Apple Account password, and it is not saved by this app.'),
      h('div', { style: 'display:flex;gap:10px;margin-top:6px' }, input, h('button', { class: 'btn primary', onclick: unlock }, 'Unlock')),
      wrong ? h('div', { class: 'note' }, 'That password did not open the backup. Check it and try again.') : null));
    input.focus();
  };
  const draw = (groups) => {
    let current = null, all = { columns: [], rows: [] };
    const msg = h('div', { class: 'msg' }), shown = h('span', { class: 'dim', style: 'padding:0 12px;font-size:12px;white-space:nowrap' });
    const rowSearch = h('input', { class: 'rowsearch', placeholder: 'Search', oninput: () => filter() });
    const holder = h('div', { style: 'flex:1;min-height:0;display:flex;flex-direction:column' });
    let table = null;
    // Runs a save into the chosen folder. What it couldn't write is shown with its steps, and tried again in the same folder.
    const into = (question, during, run) => async () => { const folder = await api.call('pick:folder', question); if (folder) attempt(folder, during, run); };
    const attempt = async (folder, during, run) => {
      clearSetback('data');
      msg.textContent = during;
      let r;
      try { r = await run(folder); } catch { r = { problem: 'It could not be saved there.' }; }
      msg.textContent = r.problem ? '' : r.text;
      if (r.problem) stuck('data', r.problem, { cause: (await api.call('space', folder) ?? Infinity) < 5e6 ? 'space' : 'saving', needsDevice: false, retry: () => attempt(folder, during, run) });
    };
    const copyBtn = h('button', { class: 'btn primary', disabled: true, onclick: () => {
      const id = current.id, rows = [...table.selected];
      into('Choose where to copy', 'Copying…', async (folder) => {
        const r = await api.call('data:extract', { id, rows, folder });
        return r.written === r.total ? { text: `Copied ${plural(r.written, 'file')}.` } : { problem: `Copied ${r.written} of ${r.total}. The rest are not in this backup or could not be saved.` };
      })();
    } }, icon('down'), 'Copy to Computer…');
    const save = (everything) => {
      const id = current.id;
      into('Choose where to save', 'Saving…', async (folder) => {
        const r = await api.call('data:save', { id, all: everything, folder });
        return r.written === r.total ? { text: `Saved ${plural(r.written, 'spreadsheet file')}.` } : { problem: `Saved ${r.written} of ${r.total}. The rest could not be written.` };
      })();
    };
    const filter = () => {
      const q = rowSearch.value.trim().toLowerCase();
      const rows = [];
      all.rows.forEach((r, i) => { if (!q || r.some((c) => String(c).toLowerCase().includes(q))) rows.push([i, r]); });
      table.setRows(rows);
      shown.textContent = `${count(rows.length)} shown`;
    };
    const pick = async (g) => {
      current = g; rowSearch.value = ''; rowSearch.placeholder = `Search in ${g.title}`;
      all = await api.call('data:rows', g.id);
      const n = all.columns.length;
      table = new VTable({ rowKey: (r) => r[0], columns: all.columns.map((c, i) => {
        const wide = (i === n - 1 && n > 2) || (FILE_KINDS.includes(kind) && i === 1);
        return { title: c, flex: wide, width: /Date|Starts|Ends|Visited|changed|Length|Kind/.test(c) ? 150 : 210, cls: i && !wide ? 'sec' : '', cell: (r) => r[1][i] ?? '', tip: true };
      }), onSelect: (sel) => { copyBtn.disabled = !sel.size; if (FILE_KINDS.includes(kind)) msg.textContent = sel.size ? `${sel.size} selected` : 'Select files to copy them out of the backup.'; } });
      holder.replaceChildren(table.el);
      filter();
      glist.querySelectorAll('.g').forEach((b) => b.classList.toggle('on', Number(b.dataset.id) === g.id));
    };
    const glist = h('div', { class: 'glist' });
    const drawGroups = (q) => glist.replaceChildren(...groups.filter((g) => !q || (g.title + ' ' + g.subtitle).toLowerCase().includes(q)).map((g) =>
      h('button', { class: 'g' + (current && current.id === g.id ? ' on' : ''), 'data-id': g.id, onclick: () => pick(g) }, h('div', {}, h('b', {}, g.title), g.subtitle && g.subtitle !== g.title ? h('small', {}, g.subtitle) : null), h('i', {}, count(g.count)))));
    drawGroups('');
    if (!FILE_KINDS.includes(kind)) msg.textContent = 'Save as a spreadsheet file that opens in Excel.';
    // `r.error` is a rule (part of Pro, say), not something that trying again can fix.
    const chat = (question, during, name, done, failed) => () => { const id = current.id; into(question, during, async (folder) => {
      const r = await api.call(name, { id, folder });
      return r && r.error ? { text: r.error } : done(r) ? { text: done(r) } : { problem: failed };
    })(); };
    const chatMenu = h('button', { class: 'btn', title: 'Web pages open in any browser with the chat\'s photos and files; PDFs are ready to print or share', onclick: (e) => popover(e.currentTarget, [
      ['This chat as a web page…', 'globe', chat('Choose where to save the page', 'Saving…', 'data:page', (r) => r && r.page && (r.attachments ? 'Saved, with its attachments that are in the backup.' : 'Saved.'), 'The page could not be written to that folder.')],
      ['This chat as a PDF…', 'pdf', chat('Choose where to save the PDF', 'Making the PDF…', 'data:pdf', (r) => r && 'Saved as a PDF.', 'The PDF could not be made.')],
      ['Every chat as web pages…', 'chats', chat('Choose where to save the chats', `Saving ${plural(groups.length, 'chat')}…`, 'data:allChats', (r) => r && r.saved && `Saved ${plural(r.saved, 'chat')}.`, 'The chats could not be saved.')]]) }, icon('chats'), state.pro ? 'Save Chat As' : 'Save Chat As (Pro)');
    const standard = kind === 'contacts' || kind === 'calendar' ? h('button', { class: 'btn', title: kind === 'contacts' ? 'One .vcf file that Contacts, Outlook, Gmail and Android can import' : 'One .ics file for Calendar, Outlook or Google Calendar',
      onclick: into('Choose where to save', 'Saving…', async (folder) => { const r = await api.call('data:standard', { folder }); return { text: r ? `Saved ${r.split(/[\\/]/).pop()}.` : 'Nothing to save.' }; }) },
      icon(kind === 'contacts' ? 'contact' : 'event'), kind === 'contacts' ? 'Save as vCard…' : 'Save as Calendar File…') : null;
    const copyAll = kind === 'photos' || kind === 'voiceMemos' ? h('button', { class: 'btn', onclick: into('Choose where to copy', 'Copying…', async (folder) => {
      const r = await api.call('data:extractAll', { folder });
      return r && (r.written || !r.total) ? { text: `Copied ${r.written} of ${r.total} ${kind === 'voiceMemos' ? 'recordings' : 'files'}.` } : { problem: 'Nothing could be copied to that folder.' }; }) }, 'Copy All…') : null;
    body.replaceChildren(h('div', { class: 'split' },
      groups.length > 1 ? h('div', { class: 'groups' }, h('input', { placeholder: `Find in ${count(groups.length)} ${kind === 'files' ? 'areas' : kind === 'photos' ? 'folders' : kind === 'messages' || kind === 'whatsapp' ? 'conversations' : 'lists'}`, oninput: (e) => drawGroups(e.target.value.trim().toLowerCase()) }), glist) : null,
      h('div', { class: 'rows-pane' }, h('div', { class: 'rows-head' }, rowSearch, shown), holder)),
    setbackSlot('data'), h('div', { class: 'actionbar' }, msg, FILE_KINDS.includes(kind) ? [copyAll, copyBtn] : [groups.length > 1 ? h('button', { class: 'btn', onclick: () => save(true) }, 'Save All…') : null,
      kind === 'messages' || kind === 'whatsapp' ? chatMenu : null, standard, h('button', { class: 'btn primary', onclick: () => save(false) }, icon('down'), 'Save This…')]));
    pick(groups[0]);
  };
  load(null);
  return viewBox(h('div', { class: 'head' }, h('div', { class: 'big', style: `background:${color}` }, icon(ic)), h('div', {}, h('h2', {}, title), source)), body);
}
