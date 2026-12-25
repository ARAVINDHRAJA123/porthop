'use strict';
// Safe to Wipe: what would be lost if a phone were erased today, and a list that empties as it is moved to the new one.
// The main-process side is wipe-main.js.

function wipeView() {
  const body = h('div', { class: 'pad wipe', style: 'max-width:980px' });
  let v = null, open = false, mine = false;
  const when = (d) => new Date(d).toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
  const set = (r) => { if (r && r.error && !r.devices) r = { ...v, error: r.error }; if (r && r.error && setbacks.wipe && setbacks.wipe.trouble.why === r.error) r = { ...r, error: '' }; v = r; draw(); follow(); };
  const ask = async (name, arg) => set(await call(name, arg));
  // A reading started before this page was drawn again: look until it has ended.
  const follow = () => { if (!mine && v.devices && v.devices.some((x) => x.reading)) setTimeout(() => body.isConnected && !mine && ask('wipe:load'), 1000); };
  const read = async (d, asNew) => { mine = true; v = { ...v, error: '', devices: v.devices.map((x) => ({ ...x, reading: x.udid === d.udid })) }; clearSetback('wipe'); draw(); const r = await call('wipe:read', { udid: d.udid, asNew }); mine = false;
    if (r.error && !/this list could not be saved/i.test(r.error)) stuck('wipe', r.error, { cause: d.kind === 'android' ? 'adb' : 'locked', needsDevice: false, retry: () => pageActs.wipe.read(d, asNew) });
    set(r); };
  pageActs.wipe = { read };
  const link = (text, fn, title) => h('a', { href: '#', title: title || null, onclick: (e) => { e.preventDefault(); fn(); } }, text);

  const deviceRow = (d, label, asNew) => h('div', { class: 'wipe-dev' }, h('span', { class: 'ph-ic sm', style: '--c:var(--md-primary)' }, icon('phone')), h('b', {}, d.name),
    d.reading ? h('span', { class: 'dim wipe-reading' }, h('i', { class: 'wipe-spin' }), 'Reading…') : h('button', { class: 'btn primary', disabled: v.devices.some((x) => x.reading), onclick: () => read(d, asNew) }, label));
  const waiting = (text) => h('div', { class: 'dim wipe-wait' }, icon('cable'), h('span', {}, ['loading', 'needsTrust'].includes(state.phase) && state.message ? state.message : text));

  function intro() {
    return [
      pageHead('checklist', 'var(--md-primary)', 'Safe to Wipe', 'Selling, trading in or resetting a phone? See what would be lost before you erase it.'),
      h('div', { class: 'ideas' },
        ideaCard('phone', 'var(--md-primary)', '1. Connect the old phone', 'PortHop reads which apps are on it and finds the ones that keep something only there: sign-in codes, chats, wallets, UPI.'),
        ideaCard('checklist', '#e07b28', '2. Work through the list', 'Each app comes with the steps to move it. Tick it off when it is done.'),
        ideaCard('swap', '#2fae5f', '3. Connect the new phone', 'iPhone or Android. PortHop shows what isn’t on it yet.')),
      h('div', { class: 'card' }, h('h3', {}, 'Which phone are you giving up?'),
        v.devices.length ? v.devices.map((d) => deviceRow(d, 'Check This Phone', false)) : waiting('Connect it with a cable, unlock it, and tap Trust or Allow if it asks.'),
        v.error ? h('div', { class: 'note' }, v.error) : null, setbackSlot('wipe')),
      h('div', { class: 'dim small' }, 'PortHop reads the names of your apps and counts your photos. It can’t see inside other apps, it never erases a phone, and the list stays on this computer.'),
    ];
  }

  function phoneCard(label, p, dev, ...extra) {
    return h('div', { class: 'card wipe-phone' }, h('div', { class: 'dim wipe-role' }, h('b', {}, label), dev ? h('span', { class: 'wipe-on' }, 'Connected') : null),
      p ? h('div', { class: 'wipe-dev' }, h('span', { class: 'ph-ic sm', style: '--c:var(--md-primary)' }, icon('phone')),
        h('div', { class: 'wipe-name' }, h('b', {}, p.name), h('div', { class: 'dim small' }, `${p.model && p.model !== p.name ? p.model + ' · ' : ''}${p.os} · ${count(p.apps)} apps`))) : null,
      p ? h('div', { class: 'dim small wipe-read' }, `Read ${when(p.read)}`, dev ? (dev.reading ? h('i', { class: 'wipe-spin' }) : link('Read Again', () => { if (!v.devices.some((x) => x.reading)) read(dev, label === 'New phone'); })) : null) : null, extra.flat(3));
  }

  function newCard() {
    const c = v.check, dev = v.devices.find((d) => d.role === 'new'), others = v.devices.filter((d) => !d.role);
    const pick = (kind, name) => h('button', { class: c.target === kind ? 'on' : '', 'aria-pressed': c.target === kind, onclick: () => ask('wipe:target', kind) }, name);
    return phoneCard('New phone', c.new, dev,
      !c.new ? [h('div', { class: 'wipe-pick' }, 'It will be an', h('span', { class: 'seg words' }, pick('ios', 'iPhone'), pick('android', 'Android'))),
        others.length ? null : waiting(`The steps below are for moving to an ${c.target === 'ios' ? 'iPhone' : 'Android phone'}. Connect it when you have it, to see what’s missing there.`)] : null,
      others.map((d) => deviceRow(d, c.new ? 'Use This One' : 'Read This Phone', true)));
  }

  const PAGES = { nav_home: 'Copy photos', nav_backup: 'Open Backups', nav_files: 'Open Files' };
  async function openPage(page) {
    const old = v.devices.find((d) => d.role === 'old');
    if (old && (!state.device || state.device.udid !== old.udid)) await api.call('switch', old.udid);
    go(page);
  }
  function row(i) {
    const fixed = i.state === 'verified';
    return h('button', { class: `wipe-row ${i.state}`, role: 'checkbox', 'aria-checked': i.state !== 'todo', disabled: fixed, title: fixed ? 'Checked by PortHop' : i.state === 'done' ? 'Take the tick off' : 'Tick when it is moved', onclick: () => ask('wipe:tick', i.id) },
      h('i', { class: 'wipe-tick' }, i.state === 'todo' ? null : icon('check')), h('b', {}, i.title),
      i.note ? h('span', { class: 'wipe-note ' + (fixed ? 'ok' : i.onNew === false ? 'miss' : '') }, icon(i.onNew || fixed ? 'check' : i.onNew === false ? 'down' : 'info'), i.note) : null);
  }
  function block(b) {
    const page = v.devices.some((d) => d.role === 'old') ? b.items[0].page : null;
    // Steps for apps that are all ticked off are out of the way.
    return h('div', { class: 'wipe-block' }, b.items.map(row), b.items.some((i) => i.state !== 'done') ? h('div', { class: 'wipe-how' }, h('div', { class: 'dim' }, b.how),
      b.link || page ? h('div', { class: 'wipe-links' }, b.link ? link('Official help', () => api.call('open:link', b.link), b.link) : null, page ? link(PAGES[page], () => openPage(page)) : null) : null) : null);
  }

  function list() {
    const c = v.check, r = v.verdict, tone = !r.left ? '#2fae5f' : r.lose ? '#d64545' : '#e07b28', part = r.total ? (r.total - r.left) / r.total : 1;
    return [
      pageHead('checklist', 'var(--md-primary)', 'Safe to Wipe', `What to move off ${c.old.name} before you erase it`,
        h('button', { class: 'btn', onclick: () => call('wipe:save') }, icon('report'), 'Save as PDF…'),
        h('button', { class: 'btn', onclick: async () => { if (await confirmBox('Start over?', 'This deletes the list and your ticks from this computer. Nothing on either phone changes.', 'Delete This List', true)) ask('wipe:over'); } }, icon('refresh'), 'Start Over…')),
      h('div', { class: 'wipe-pair' }, phoneCard('Old phone', c.old, v.devices.find((d) => d.role === 'old')), h('span', { class: 'dim' }, icon('arrow')), newCard()),
      v.error ? h('div', { class: 'note' }, v.error) : null, setbackSlot('wipe'),
      h('div', { class: 'card wipe-verdict', style: `--c:${tone}` }, h('span', { class: 'wipe-ring', style: `--turn:${Math.round(part * 360)}deg` }, h('b', {}, r.left ? r.left : icon('check'))),
        h('div', {}, h('h2', {}, r.title), h('div', { class: 'dim' }, r.detail))),
      v.sections.map((s) => h('div', { class: 'card' }, h('div', { class: 'wipe-sec' }, h('div', {}, h('h3', {}, s.title), h('div', { class: 'dim small' }, s.why)),
        h('span', { class: 'wipe-left' + (s.left ? '' : ' ok') }, s.left ? `${s.left} left` : 'Done')), s.blocks.map(block))),
      v.other && v.other.length ? h('div', { class: 'card' }, h('button', { class: 'wipe-more', 'aria-expanded': open, onclick: () => { open = !open; draw(); } },
        h('h3', {}, `${count(v.other.length)} other app${v.other.length === 1 ? ' isn’t' : 's aren’t'} on the new phone`), h('span', { class: open ? 'up' : '' }, icon('chev'))),
      open ? h('div', { class: 'chips', style: 'margin-top:10px' }, v.other.map((n) => h('span', { class: 'chip' }, n))) : null) : null,
      h('div', { class: 'card' }, h('h3', {}, 'When the list is done'), h('div', { class: 'dim small' }, `You do these on ${c.old.name} yourself. PortHop never erases a phone.`),
        h('ol', { class: 'wipe-steps' }, v.steps.map((s) => h('li', {}, h('b', {}, s.title), h('div', { class: 'dim' }, s.detail))))),
      h('div', { class: 'dim small' }, 'PortHop can’t see inside other apps: a tick means you moved it, not that PortHop checked. The list stays on this computer.'),
    ];
  }

  function draw() {
    if (!v || v.missing) { body.replaceChildren(v ? emptyPage('checklist', 'var(--md-primary)', 'The app list is missing', 'PortHop’s own list of apps couldn’t be read. Install PortHop again.') : ''); return; }
    // Ticking with the keyboard keeps the focus on the same row.
    const rows = [...body.querySelectorAll('.wipe-row')], at = rows.indexOf(document.activeElement);
    body.replaceChildren(...(v.check ? list() : intro()).flat(9).filter(Boolean));
    if (at >= 0) body.querySelectorAll('.wipe-row')[at]?.focus();
  }
  ask('wipe:load');
  return viewBox(h('div', { class: 'scroll' }, body));
}
