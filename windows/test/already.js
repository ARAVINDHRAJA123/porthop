'use strict';
// What a copy will do is told before it starts and matches what it does; a copy can be taken back; a lost or full drive is called that.
const fs = require('node:fs'), path = require('node:path');
const { execFileSync } = require('node:child_process');
const { Job, fileSize } = require('../core/shell');
const { exportAssets, MANIFEST } = require('../core/exporter');
const already = require('../core/already');

module.exports = async ({ T, check, tools, dev, hidden }) => {
  const go = (dest, options = {}, assets = hidden) => exportAssets({ assets, dest, options: { saveReport: false, ...options }, device: dev, tools, job: new Job() });
  const say = (x) => JSON.stringify({ ...x, files: (x.files || []).length, failures: (x.failures || []).length });

  // Live Photo videos asked for later come without the photos, and one that doesn't arrive is said.
  const later = path.join(T, 'later');
  await go(later);
  const live = await go(later, { includeLiveVideo: true }), again = await go(later, { includeLiveVideo: true });
  check('Live Photo videos asked for later come without the photos', live.copied === 0 && live.skipped === 38 && live.liveVideos === 5 && live.liveMissed === 0 && again.liveVideos === 0, say(live));

  // Another phone's photo with the same name in the same place isn't taken for this one's.
  const two = path.join(T, 'twophones'), mine = hidden.find((a) => !a.isCloudOnly && !a.isVideo);
  await go(two, {}, [mine]);
  const rec = JSON.parse(fs.readFileSync(path.join(two, MANIFEST), 'utf8'));
  rec[mine.remotePath].sourceSize += 7; fs.appendFileSync(path.join(two, mine.filename), 'another'); rec[mine.remotePath].exportedSize += 7;
  fs.writeFileSync(path.join(two, MANIFEST), JSON.stringify(rec));
  const other = await go(two, {}, [mine]);
  check('a second phone’s photo with the same name is copied too', other.copied === 1 && other.skipped === 0 && fs.readdirSync(two).filter((f) => !f.startsWith('.')).length === 2, say(other));

  const dest = path.join(T, 'partly'), o = { includeLiveVideo: true };
  const part = await go(dest, o, hidden.slice(0, 10)), c = await already.count(hidden, o, dest), all = await already.count(hidden, { ...o, skipExisting: false }, dest);
  const found = await already.copied(hidden, [path.join(T, 'nowhere'), dest]);
  const rest = await go(dest, o);
  check('new items are counted before copying', c.there === part.copied && rest.copied === c.new && rest.skipped === c.there && c.cloud === 1 && c.newBytes > 0 && c.room > c.newBytes && all.new === 38
    && [...found].sort().join() === part.files.filter((f) => !f.live).map((f) => f.id).sort().join(), JSON.stringify(c));
  const kept = rest.files.find((f) => !f.live).id, trashed = [];
  const undone = await already.undo({ dest, files: rest.files }, new Set([kept]), async (f) => { trashed.push(path.basename(f)); fs.rmSync(f); return true; });
  const after = await already.count(hidden, o, dest);
  const videos = rest.files.filter((f) => f.live && f.id !== kept).length;
  check('taking a copy back leaves what was there before, and what is no longer on the phone', undone.gone === rest.copied - 1 && undone.kept === 1 && after.there === part.copied + 1 && trashed.length === undone.gone + videos
    && (await already.undo({ dest, files: rest.files }, new Set(), async () => false)).kept === 1, JSON.stringify([undone, after, trashed.length, videos]));

  if (process.platform !== 'darwin') return;   // the test drives are disk images
  const hdi = (...a) => { try { execFileSync('/usr/bin/hdiutil', a, { stdio: 'ignore', timeout: 60000 }); return true; } catch { return false; } };
  const disk = (name, size) => {
    const image = path.join(T, name + '.dmg'), mount = path.join(T, name);
    return hdi('create', '-size', size, '-fs', 'HFS+', '-volname', name, image) && hdi('attach', image, '-nobrowse', '-mountpoint', mount) ? mount : null;
  };
  const small = disk('small', '12m'), gone = disk('gone', '40m');
  if (!small || !gone) { check('test drives could be made', false); return; }
  try {
    const need = hidden.reduce((n, a) => n + (a.isCloudOnly ? 0 : Math.max(0, a.fileSize)), 0), st = fs.statfsSync(small), filler = path.join(small, 'filler');
    fs.writeFileSync(filler, Buffer.alloc(Math.max(0, Math.floor(st.bavail * st.bsize - need / 2))));
    const full = await go(path.join(small, 'copies'));
    fs.rmSync(filler);
    const on = await go(path.join(small, 'copies'));
    check('a full drive stops the copy and says so', full.folderFull && !full.folderLost && !full.disconnected && !full.stalled && full.notAttempted > 0 && !full.failures.length && on.failures.length === 1 && on.copied > 0
      && on.copied + full.copied === 38 && on.skipped === full.copied, say(full) + say(on));
    process.env.FAKE_DELAY = '0.6';
    const { spawn } = require('node:child_process');
    setTimeout(() => spawn('/usr/bin/hdiutil', ['detach', '-force', gone], { stdio: 'ignore' }), 800);
    const lost = await go(path.join(gone, 'copies'));
    delete process.env.FAKE_DELAY;
    hdi('attach', path.join(T, 'gone.dmg'), '-nobrowse', '-mountpoint', gone);
    const back = await go(path.join(gone, 'copies'));
    check('an unplugged drive stops the copy and says so', lost.folderLost && !lost.disconnected && lost.copied === 0 && lost.notAttempted === 39 && !lost.failures.length && back.copied === 38, say(lost) + say(back));
  } finally { for (const d of [small, gone]) hdi('detach', '-force', d); }
};
