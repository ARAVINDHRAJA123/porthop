'use strict';
const fs = require('node:fs'), path = require('node:path');
const { execFileSync } = require('node:child_process');
const bk = require('../core/backup');
module.exports = async function (T, check, macTests) {
  const before = process.exitCode;
  let failed = 0;
  const ck = (n, ok, d) => { if (!ok) failed++; check(n, ok, d); };
  const plain = path.join(T, 'backup', '0000-TEST'), secure = path.join(T, 'backup', '0000-SECURE');
  execFileSync(path.join(macTests, 'make_fake_backup.py'), [plain]);
  execFileSync(path.join(macTests, 'encrypt_fake_backup.py'), [plain, secure, 'correct horse']);
  const list = bk.existing(path.join(T, 'backup'));
  ck('backup list', list.length === 2 && list.filter((b) => b.encrypted).length === 1 && list[0].deviceName === 'Test iPhone' && list[0].osVersion === '27.2', JSON.stringify(list));
  for (const [label, folder, pw] of [['plain', plain, null], ['encrypted', secure, 'correct horse']]) {
    const { reader } = await bk.BackupReader.open(folder, pw);
    if (!reader) { ck(`${label} backup opens`, false); continue; }
    const g = async (k) => (await reader.load(k)).groups;
    const msg = await g('messages');
    ck(`${label} backup messages`, msg.length === 2 && msg[0].title === 'Weekend Trip' && msg[0].rows[0][1] === 'Sam Lee' && msg[0].rows.length === 2 && msg[0].rows[1][2].length === 70005 && msg[1].title === 'Asha Rao' && msg[1].rows.length === 5
      && msg[1].rows[1][1] === 'Me' && msg[1].rows[2][2] === 'From the archive' && msg[1].rows[3][2].length === 309 && msg[1].rows[4][2] === '(attachment)' && msg[1].rows[0][0].startsWith('2025-'), JSON.stringify(msg).slice(0, 600));
    const wa = await g('whatsapp');
    ck(`${label} backup whatsapp`, wa.length === 2 && wa[0].title === 'Family' && wa[0].rows[0][1] === 'Uncle Ravi' && wa[0].rows[1][2].startsWith('(photo') && wa[1].rows[1][2] === 'Yes', JSON.stringify(wa));
    const people = (await g('contacts'))[0].rows, notes = (await g('notes'))[0].rows, cals = await g('calendar'), web = await g('safari');
    ck(`${label} backup contacts, notes, calendar, safari`, people.length === 3 && people.some((p) => p.join('|') === 'Asha Rao||(415) 555-0101|asha@example.com') && notes.map((n) => n[0]).join() === 'Ideas,Shopping'
      && cals.length === 2 && cals.find((c) => c.title === 'Home').rows[0][2] === 'All day' && web.map((w) => w.title).join() === 'Bookmarks,History' && web[1].rows.length === 2, JSON.stringify([people, notes, cals, web]).slice(0, 600));
    const calls = await reader.load('calls'), fg = await g('files'), roll = fg.find((x) => x.subtitle === 'CameraRollDomain');
    const out = path.join(T, `bkout-${label}`); fs.mkdirSync(out);
    const e1 = await reader.extract(roll, [0], out), e2 = await reader.extract(roll, [0], out);
    const text = bk.csv(msg[1]);
    ck(`${label} backup files, extract, csv`, calls.groups.length === 0 && calls.note.length > 10 && fg.length === 8 && roll.title === 'Camera Roll' && e1.length === 1 && e2.length === 1 && e1[0] !== e2[0]
      && fs.readFileSync(e1[0]).equals(Buffer.from('jpegbytes'.repeat(100))) && text.startsWith('"Date","From","Message"\r\n') && text.includes('"Hi ""Asha"", how are you?"'), JSON.stringify([calls, e1, e2]));
    // Backup extras: full note text, voice memos, photos and videos, contacts as vCard and calendars as .ics.
    const fullNote = (notes.find((n) => n[0] === 'Shopping') || [])[1], locked = (notes.find((n) => n[0] === 'Ideas') || [])[1];
    const memos = await g('voiceMemos'), cam = await g('photos');
    const mout = path.join(T, `memos-${label}`); fs.mkdirSync(mout);
    const pulled = memos.length ? await reader.extract(memos[0], memos[0].rows.map((_, i) => i), mout) : [];
    const vcf = (await reader.vCard()) || '', ics = (await reader.iCalendar()) || '';
    ck(`${label} backup extras: note text, voice memos, photos, vCard, ics`, fullNote === 'Shopping\nMilk, eggs, bread\nAsk about the café ☕' && locked === 'App names'
      && memos[0].rows.map((r) => r[0]).join('|') === 'Lecture- week 3.m4a|Song idea.m4a' && memos[0].rows[1][2] === '1:05'
      && pulled.map((p) => path.basename(p)).sort().join('|') === 'Lecture- week 3.m4a|Song idea.m4a' && fs.statSync(pulled[0]).size === 700
      && cam.map((c) => c.title).join() === '100APPLE,101APPLE' && JSON.stringify(cam[1].rows) === '[["IMG_0050.MOV","Video"]]'
      && vcf.split('BEGIN:VCARD').length === 4 && vcf.includes('N:Rao;Asha;;;\r\nFN:Asha Rao\r\nTEL;TYPE=VOICE:(415) 555-0101\r\nEMAIL;TYPE=INTERNET:asha@example.com')
      && vcf.includes('FN:City Garage\r\nORG:City Garage') && ics.startsWith('BEGIN:VCALENDAR\r\n') && ics.split('BEGIN:VEVENT').length === 4
      && ics.includes('SUMMARY:Birthday') && ics.includes('DTSTART;VALUE=DATE:') && ics.endsWith('END:VCALENDAR\r\n'), JSON.stringify([fullNote, locked, memos[0] && memos[0].rows, cam.map((c) => c.rows)]));
    const pages = path.join(T, `pages-${label}`); fs.mkdirSync(pages);
    const p1 = await reader.webPage(msg[1], 'Messages', pages), p2 = await reader.webPage(wa[0], 'WhatsApp', pages);
    const h1 = p1 ? fs.readFileSync(p1, 'utf8') : '', h2 = p2 ? fs.readFileSync(p2, 'utf8') : '';
    ck(`${label} chats saved as web pages with attachments`, path.basename(path.dirname(p1 || '')) === 'Asha Rao (Messages)'
      && h1.includes('<img src="attachments/IMG_5001.jpeg"') && h1.includes('Hi &quot;Asha&quot;, how are you?') && fs.statSync(path.join(path.dirname(p1), 'attachments', 'IMG_5001.jpeg')).size === 600
      && h2.includes('attachments/photo1.jpg') && fs.statSync(path.join(path.dirname(p2), 'attachments', 'photo1.jpg')).size === 550, JSON.stringify([p1, p2]));
    const temp = reader.temp; reader.close();
    ck(`${label} backup working copies removed`, !fs.existsSync(temp));
  }
  const a = await bk.BackupReader.open(secure, null), b = await bk.BackupReader.open(secure, 'wrong one');
  ck('encrypted backup refuses a missing or wrong password', a.needsPassword === true && b.wrongPassword === true
    && !fs.readFileSync(path.join(secure, 'Manifest.db')).subarray(0, 15).equals(Buffer.from('SQLite format 3')), JSON.stringify([a, b]));
  const dev = { udid: 'x', isNetwork: false }, { locateTools, Job } = require('../core/shell');
  const seen = [];
  const problem = await bk.runBackup(dev, locateTools(null), path.join(T, 'newbackup'), new Job(), (p) => seen.push(p));
  ck('run a backup', problem === null && seen.includes(1) && bk.existing(path.join(T, 'newbackup')).length === 1, JSON.stringify([problem, seen.slice(-3)]));
  const tools = locateTools(null), entries = bk.existing(path.join(T, 'backup'));
  const pe = entries.find((e) => e.path.endsWith('0000-TEST')), se = entries.find((e) => e.path.endsWith('0000-SECURE')), pcts = [];
  const asked = () => fs.readFileSync(path.join(T, 'backup', 'restore-request.txt'), 'utf8');
  const r1 = await bk.runRestore(pe, dev, tools, null, new Job(), (p) => p != null && pcts.push(p)), a1 = asked();
  const r2 = await bk.runRestore(se, dev, tools, null, new Job(), () => {});
  const r3 = await bk.runRestore(se, dev, tools, 'correct horse', new Job(), () => {}), a3 = asked();
  process.env.FAKE_FINDMY = '1';
  const r4 = await bk.runRestore(pe, dev, tools, null, new Job(), () => {});
  delete process.env.FAKE_FINDMY;
  process.env.FAKE_REFUSED = '1';
  const r5 = await bk.runRestore(pe, dev, tools, null, new Job(), () => {});
  delete process.env.FAKE_REFUSED;
  ck('restore asks the tool correctly and explains failures', r1 === null && pcts.at(-1) === 1 && a1.includes('--source 0000-TEST restore --system --settings --reboot') && a1.includes('password=none')
    && !a1.includes('--remove') && /password/.test(r2) && r3 === null && a3.includes('password=correct horse') && !a3.split(' | ')[0].includes('correct horse') && /Find My/.test(r4) && /ErrorCode 211/.test(r5) && /Find My/.test(r5), JSON.stringify([r1, pcts, a1, r2, r3, a3, r4]));
  // The cable drops part-way: the backup waits for the device and carries on; one that keeps dropping gives up plainly.
  const phone = { udid: '00008140-000A11223344001C', isNetwork: false };
  process.env.FAKE_STEP = '0.05'; process.env.FAKE_DROP = '1';
  const waits = [];
  const resumed = await bk.runBackup(phone, tools, path.join(T, 'bk-drop'), new Job(), () => {}, { onWaiting: (w) => waits.push(w) });
  delete process.env.FAKE_DROP; process.env.FAKE_DROP_ALWAYS = '1';
  const gaveUp = await bk.runBackup(phone, tools, path.join(T, 'bk-drop2'), new Job(), () => {}, { attempts: 2 });
  delete process.env.FAKE_DROP_ALWAYS;
  ck('backup carries on after the connection drops', resumed === null && JSON.stringify(waits) === '[true,false]' && /kept disconnecting/.test(gaveUp)
    && bk.droppedConnection('ERROR: Could not receive from mobilebackup2 (-4)'), JSON.stringify([resumed, waits, gaveUp]));
  // Backup passwords on and off.
  const encBefore = await bk.encryptionOn(phone, tools), on = await bk.setEncryption(true, 'letters and 123', phone, tools, new Job()), after = await bk.encryptionOn(phone, tools);
  const wrongOff = await bk.setEncryption(false, 'nope', phone, tools, new Job()), off = await bk.setEncryption(false, 'letters and 123', phone, tools, new Job());
  ck('backup password on and off', encBefore === false && on === null && after === true && /current backup password/.test(wrongOff) && off === null && await bk.encryptionOn(phone, tools) === false,
    JSON.stringify([encBefore, on, after, wrongOff, off]));
  // The check of a finished backup.
  const ip = await bk.inspect(plain, null), is = await bk.inspect(secure, null), iw = await bk.inspect(secure, 'nope'), io = await bk.inspect(secure, 'correct horse');
  const holed = path.join(T, 'backup-missing'); fs.cpSync(plain, holed, { recursive: true });
  const sub = fs.readdirSync(holed).filter((n) => n.length === 2).sort()[0]; fs.rmSync(path.join(holed, sub, fs.readdirSync(path.join(holed, sub))[0]));
  const ih = await bk.inspect(holed, null);
  const det = (r, id) => (r.items.find((i) => i.id === id) || {}).detail || '';
  ck('backup check says what\'s in it', ip.finished && ip.opened && ip.missing === 0 && ip.good && det(ip, 'memos') === '2 recordings' && /Not included/.test(det(ip, 'passwords'))
    && is.needsPassword && is.good && iw.wrongPassword && io.opened && io.encrypted && io.missing === 0 && det(io, 'messages') !== '' && ih.missing === 1 && !ih.good,
    JSON.stringify([ip.verdict, ip.items, is.verdict, io.verdict, ih.missing]));
  return failed;
};
