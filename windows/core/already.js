'use strict';
// What earlier copies left in a folder, what is still to come, and taking a copy back.
// Built on the copy's own rules (exporter.js) and the same as the Mac's (Sources/Already.swift); Tests/golden/already.json holds both to it.
const fs = require('node:fs');
const path = require('node:path');
const { readRecord, place, earlier, renderCandidates, pathKey, MANIFEST } = require('./exporter');

/// The sizes of many files, asked for side by side so the window stays responsive.
async function sizesOf(files) {
  const sizes = new Map(), list = [...new Set(files)];
  let next = 0;
  const worker = async () => { while (next < list.length) { const f = list[next++]; try { sizes.set(f, (await fs.promises.stat(f)).size); } catch {} } };
  await Promise.all(Array.from({ length: 32 }, worker));
  return (f) => sizes.get(f) || 0;
}
const standing = (dest, size) => (e) => !!e && e.exportedSize > 0 && size(path.join(dest, e.exportedPath)) === e.exportedSize;

/// How much of a copy is there already and how much is new, without asking the phone. `room` is what the new part takes, with what is needed on the way.
async function count(assets, options, dest) {
  const record = readRecord(dest), c = { there: 0, new: 0, newBytes: 0, cloud: 0, room: 0 }, taken = new Set();
  const items = assets.map((a) => ({ a, remote: a.remotePath, size: a.fileSize, live: false, ...place(a, options, dest) }));
  const files = [];
  for (const i of items) {
    files.push(i.preferred);
    for (const r of [i.remote, ...(i.a.isEdited ? renderCandidates(i.a) : [])]) if (record.has(r)) files.push(path.join(dest, record.get(r).exportedPath));
  }
  const size = await sizesOf(files), stands = standing(dest, size);
  for (const i of items) {
    // With edits asked for, the original being there isn't enough.
    const there = i.a.isEdited && options.editedVersions ? options.skipExisting !== false && renderCandidates(i.a).some((r) => stands(record.get(r)))
      : !!earlier(i, { record, dest, options, taken, size });
    if (!there && i.a.isCloudOnly) { c.cloud++; continue; }
    taken.add(pathKey(i.preferred));
    if (there) { c.there++; continue; }
    c.new++;
    c.newBytes += Math.max(0, i.a.fileSize);
    if (options.includeLiveVideo && i.a.isLivePhoto) c.room += 4e6;
  }
  if (c.new) c.room += c.newBytes + 20e6 + (options.convertHEIC ? 300e6 : 0);
  return c;
}

/// The items with a copy in any of these folders, wherever in it that is.
async function copied(assets, folders) {
  const found = new Set();
  let left = assets;
  for (const dest of folders) {
    const record = readRecord(dest);
    if (!record.size) continue;
    const size = await sizesOf([...record.values()].map((e) => path.join(dest, e.exportedPath))), stands = standing(dest, size);
    left = left.filter((a) => {
      const e = record.get(a.remotePath);
      const holds = (e && (e.sourceSize == null || e.sourceSize === a.fileSize) && stands(e)) || (a.isEdited && renderCandidates(a).some((r) => stands(record.get(r))));
      if (holds) found.add(a.id);
      return !holds;
    });
  }
  return found;
}

/// Takes a copy back: the files it made go to the Recycle Bin and the folder's record forgets them. `keep` stays: items no longer on the phone.
async function undo({ dest, files }, keep, trash) {
  const record = readRecord(dest), dirs = new Set();
  let gone = 0, kept = 0;
  const live = new Map(files.filter((f) => f.live).map((f) => [f.id, f]));
  for (const f of files) {
    if (f.live) continue;
    const file = path.join(dest, f.path);
    let size = 0;
    try { size = (await fs.promises.stat(file)).size; } catch { continue; }
    const e = record.get(f.remote);
    if (keep.has(f.id) || (e && e.exportedPath === f.path && e.exportedSize !== size) || !(await trash(file))) { kept++; continue; }
    gone++;
    dirs.add(path.dirname(file));
    record.delete(f.remote);
    const v = live.get(f.id);
    if (v && await trash(path.join(dest, v.path))) record.delete(v.remote);
  }
  if (gone) { try { fs.writeFileSync(path.join(dest, MANIFEST), JSON.stringify(Object.fromEntries(record))); } catch {} }
  for (const d of dirs) if (d !== dest) { try { fs.rmdirSync(d); } catch {} }   // only when it is empty again
  return { gone, kept };
}

module.exports = { count, copied, undo };
