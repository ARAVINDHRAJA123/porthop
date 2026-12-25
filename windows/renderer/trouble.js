'use strict';
// When something goes wrong: what it was, what to do about it step by step, and a button that tries again.
// The causes and their steps are the same on the Mac (Sources/Trouble.swift); Tests/golden/trouble.json holds both to it.

/// Finds the cause in a message. The first rule that fits wins, so the more exact ones come first.
const TROUBLE_RULES = [
  ['busy', ['still running', 'that is running']],
  ['incomplete', ['missing from this copy', 'missing from porthop']],
  ['password', ['protected by a password', 'password was not accepted']],
  ['iCloudOnly', ['only in icloud']],
  ['charge', ['charge the phone']],
  ['findMy', ['find my']],
  ['refused', ['not signed for', 'cannot be removed', 'not a valid', 'newer android', 'newer version', 'not built for', 'managed by', 'device administrator', 'signed by someone else', 'part of porthop pro', 'install from an']],
  ['phoneSpace', ['phone is out of space', 'phone is full', 'device is full']],
  ['space', ['out of space', 'not enough space', 'not enough room', 'no space', 'disk is full', 'drive is full']],
  ['internet', ['internet', 'download', 'server']],
  ['drive', ['holds the vault', "drive isn't connected", 'drive is not connected']],
  ['adb', ['usb debugging', 'adb']],
  ['unplugged', ['disconnect', 'connection dropped', "didn't come back", 'not connected', 'interrupted', 'unplugged']],
  ['backup', ['backup could not be opened', "backup couldn't be opened", 'backup is unfinished']],
  ['locked', ['locked', 'unlock', 'passcode', 'tap trust', 'stopped responding', "didn't answer", 'did not answer']],
  ['saving', ['not writable', 'could not be created', 'could not be saved', 'could not be written', "couldn't be saved", 'could not be made', "couldn't be made", 'permission']],
];
function troubleCause(message, android) {
  const m = String(message || '').toLowerCase().replace(/’/g, "'");
  const hit = TROUBLE_RULES.find(([, words]) => words.some((w) => m.includes(w)));
  if (!hit) return 'unknown';
  return hit[0] === 'locked' && android ? 'adb' : hit[0];
}

const TROUBLE_WORDS = {
  locked: ['Unlock the {phone}, then try again', [
    'Wake the {phone} and unlock it with its passcode.',
    'If it asks “Trust This Computer?”, tap Trust and enter the passcode.',
    'Keep the screen on until this finishes.']],
  adb: ['Unlock the {phone} and allow this {computer}', [
    'Unlock the {phone}. If it asks “Allow USB debugging?”, tap Allow.',
    'No question on its screen? Unplug the cable, wait a few seconds and plug it back in.',
    'Still nothing? Check that USB debugging is on in Settings › Developer options.']],
  unplugged: ['Plug the {phone} back in', [
    'Connect the {phone} straight to this {computer}, not through a hub.',
    'Unlock it, and tap Trust or Allow if it asks.',
    'If it drops out again, use another cable or port.']],
  findMy: ['Turn off Find My on the {phone}', [
    'On the {phone}, open Settings and tap your name.',
    'Tap Find My, then Find My {phone}, turn it off and enter your Apple Account password.',
    'Try again here. Turn Find My back on when the restore is done.']],
  space: ['Make room, then try again', [
    'Free some space on that drive, and empty its Recycle Bin.',
    'Or choose another drive or folder with more room.']],
  phoneSpace: ['Make room on the {phone}', [
    "On the {phone}, remove apps or videos you don't need.",
    'Then try again here.']],
  internet: ['Check the internet connection', [
    'Open any web page to see that this {computer} is online.',
    'Turn off a VPN or firewall that may be in the way.',
    'Then try again. Nothing was changed.']],
  drive: ['Connect the drive', [
    'Plug the drive in and wait a few seconds for it to appear.',
    'Using another drive now? Choose its folder instead.']],
  saving: ["It couldn't be saved there", [
    'Check that the drive is still connected and has room.',
    'Choose a folder you can change, such as one inside Documents or Pictures.',
    'If Windows Security blocked it, allow PortHop under Ransomware protection › Controlled folder access.']],
  backup: ['The backup needs to be made again', [
    'Open the Backups page and choose Back Up Now. It keeps what is already saved.',
    'When it finishes, come back here and try again.']],
  wireless: ["The phone didn't connect", [
    'Put the phone and this {computer} on the same Wi-Fi, with any VPN off.',
    "Keep the phone's Wireless debugging screen open. Its address and code change every time.",
    'Type the address from “IP address & Port” under Connect. The pairing address is a different one.']],
  vaultDamage: ['Some files in the vault are damaged or missing', [
    'Connect the phone they came from and back it up again: missing files are copied again.',
    "A damaged file can't be repaired here. If you have another copy of this vault, use that one.",
    'Damage often means the drive is failing. Check it, and copy the vault to another drive soon.']],
  connect: ['Plugged in, but nothing happens?', [
    'Use a cable that carries data: some only charge. Plug it straight into this {computer}.',
    'Unlock the {phone} and tap Trust, then enter its passcode. On Android, tap Allow.',
    'For an iPhone or iPad, install the free Apple Devices app from the Microsoft Store, then plug it in again.',
    'Still nothing? Restart the {phone}, then try another cable or port.']],
  tapping: ["The {phone} doesn't let a computer tap and scroll", [
    'On the {phone}, open Settings › Additional settings › Developer options.',
    'Turn on “USB debugging (Security settings)”. Xiaomi phones ask you to sign in first.',
    'Unplug the cable, plug it back in and try again.']],
  eject: ['The drive is still in use', [
    'Close any window, photo or document that is open from it.',
    'Wait for copies to it to finish, then try again.']],
  charge: ['Charge the {phone} first', [
    'Leave the {phone} plugged in until it has enough charge.',
    'Then try again. Nothing was changed.']],
  busy: ['Something else is still running', [
    'Wait for the copy or backup that is running to finish, or stop it.',
    'Then try again.']],
  incomplete: ['A part of PortHop is missing', [
    'Download PortHop again from its page on GitHub.',
    'Replace this copy with the new one. Your backups, vault and settings stay.']],
  password: ['The backup needs its password', [
    "Type the password that was chosen for backups. It isn't the {phone}'s passcode or an Apple Account password.",
    'Forgotten it? On the {phone}: Settings › General › Transfer or Reset › Reset › Reset All Settings (your data stays), then make a new backup.']],
  iCloudOnly: ['Some items are only in iCloud', [
    'On the {phone}: Settings › your name › iCloud › Photos, then choose Download and Keep Originals.',
    'Leave it on Wi-Fi and power until Photos has downloaded them. It needs enough free space for them.',
    'Then try again. No room on the {phone}? Download them from icloud.com/photos instead.']],
  refused: ["That isn't possible here", []],
  unknown: ["That didn't work", [
    'Unlock the {phone} and keep it plugged in.',
    'Unplug the cable, wait a few seconds and plug it back in.',
    'Still not working? Restart the {phone}, then try again.']],
};
function makeTrouble(cause, why, phone, computer = 'PC') {
  const fill = (s) => s.replaceAll('{phone}', phone).replaceAll('{computer}', computer), [title, steps] = TROUBLE_WORDS[cause];
  return { cause, why: why || '', title: fill(title), steps: steps.map(fill), canRetry: cause !== 'refused' };
}

// MARK: the card

const phoneWord = () => (isAndroid() ? 'phone' : kindWord());
const troubleFor = (why, cause) => makeTrouble(cause || troubleCause(why, isAndroid()), why, phoneWord(), state && !state.isWindows ? 'Mac' : 'PC');
/// Whether the device a failure was about is connected and answering again.
const isBack = (udid) => !udid || !!(state && state.phase === 'ready' && state.device && state.device.udid === udid);
const deviceID = () => (state && state.device ? state.device.udid : null);

/// "Try Again", which waits (and says so) until the device it needs is connected and answering.
/// `missing` says what else it waits for (the drive the copies were on), or null when nothing is.
function retryButton(label, udid, fn, missing = () => null) {
  const btn = h('button', { class: 'btn primary', onclick: fn }, icon('refresh'), label || 'Try Again');
  const wait = h('span', { class: 'dim retry-wait' }, h('i', { class: 'wipe-spin' }), h('span', {}));
  const el = h('span', { class: 'retry' }, btn, wait);
  el.refresh = () => {
    const what = isBack(udid) ? missing() : `Waiting for the ${kindWord()}…`;
    btn.disabled = !!what; wait.classList.toggle('hidden', !what); wait.lastChild.textContent = what || '';
  };
  el.refresh();
  return el;
}

/// What went wrong, numbered steps, and the buttons that get past it.
function troubleCard(t, buttons = [], close = null) {
  return h('div', { class: 'trouble', role: 'alert' },
    h('div', { class: 'trouble-head' }, icon('warn'), h('div', {}, h('b', {}, t.title), t.why ? h('div', { class: 'dim' }, t.why) : null),
      close ? h('button', { class: 'trouble-x', title: 'Dismiss', 'aria-label': 'Dismiss', onclick: close }, '✕') : null),
    t.steps.length ? h('ol', {}, t.steps.map((s) => h('li', {}, s))) : null,
    h('div', { class: 'trouble-foot' }, buttons));
}

// MARK: one failure per page, kept until it is tried again, dismissed, or another device takes its place

const setbacks = {};
/// What each page can do again, by name, so a retry works after the page has been drawn anew.
const pageActs = {};
const drawSetbacks = (area) => document.querySelectorAll(`.setback[data-area="${area}"]`).forEach((el) => el.fill());

/// Where a page shows its failure.
function setbackSlot(area) {
  const el = h('div', { class: 'setback', 'data-area': area });
  el.fill = () => {
    const s = setbacks[area];
    el.replaceChildren(s ? troubleCard(s.trouble, s.retry && s.trouble.canRetry ? [retryButton(s.label, s.device, () => { clearSetback(area); s.retry(); })] : [], () => clearSetback(area)) : null);
  };
  el.fill();
  return el;
}
/// `loading`: the page itself couldn't be read, so reading it again replaces this, and it never hides a failed job.
function stuck(area, why, { cause, label, needsDevice = true, loading = false, retry } = {}) {
  if (loading && setbacks[area] && !setbacks[area].loading) return;
  setbacks[area] = { trouble: troubleFor(why, cause), label, device: needsDevice ? deviceID() : null, loading, retry };
  drawSetbacks(area);
}
function clearSetback(area, loading = false) {
  if (!setbacks[area] || (loading && !setbacks[area].loading)) return;
  delete setbacks[area];
  drawSetbacks(area);
}

// MARK: carrying on what was stopped

const carryOns = {};
const drawCarryOns = () => document.querySelectorAll('.carry-on').forEach((el) => el.fill());
/// After Stop: a button that does the rest. Gone once anything else is started there.
function carryOn(area, fn) { if (fn) carryOns[area] = { fn, device: deviceID() }; else delete carryOns[area]; drawCarryOns(); }
function carryOnSlot(area) {
  const el = h('span', { class: 'carry-on' });
  el.fill = () => {
    const c = carryOns[area];
    el.replaceChildren(c && c.device === deviceID() ? h('button', { class: 'btn', onclick: () => { carryOn(area, null); c.fn(); } }, icon('refresh'), 'Carry On') : null);
  };
  el.fill();
  return el;
}
/// Called with every change of state: buttons come alive when their device is back.
function refreshRetries() {
  const now = deviceID();
  if (now) for (const [area, s] of Object.entries(setbacks)) if (s.device && s.device !== now) clearSetback(area);
  document.querySelectorAll('.retry').forEach((el) => el.refresh());
}

/// The photo library couldn't be read, though the device is connected.
const libraryTrouble = (why) => troubleCard(troubleFor(why, 'locked'), [retryButton('Read the Photos Again', null, () => api.call('refresh'))]);

/// A failure with no page of its own: the steps in a dialog, and the choice to try again.
function askAgain(title, why, retry, cause) {
  const t = troubleFor(why, cause);
  openModal(h('div', { class: 'sheet' }, h('h2', {}, title), troubleCard(t),
    h('div', { class: 'foot' }, h('button', { class: 'btn', onclick: closeModal }, 'Not Now'), t.canRetry ? h('button', { class: 'btn primary', onclick: () => { closeModal(); retry(); } }, icon('refresh'), 'Try Again') : null)));
}
