'use strict';
// Safe to Wipe, main-process side: which phone is read, and the list kept between visits. The checks are in core/wipecheck.js.
const fs = require('node:fs');
const wipe = require('./core/wipecheck');
const bk = require('./core/backup');
const vault = require('./core/vault');

module.exports = function wipeTools(ctx) {
  const { S } = ctx;
  const cat = wipe.catalogue();
  // UI checks keep their list in their own folder.
  const dir = ctx.test && process.env.PORTHOP_WIPE_DIR ? process.env.PORTHOP_WIPE_DIR : undefined;
  let check = wipe.load(dir), reading = null, problem = '';
  const backups = () => bk.existing(ctx.backupFolder());
  const vaultRoot = () => { const p = ctx.settings().vaultPlace; return p && fs.existsSync(p) ? vault.root(p) : null; };

  /// Everything the page draws. A phone is the old one, the new one, or one that could be the new one.
  function view(error = '') {
    const devices = S.devices.map((d) => {
      const id = wipe.codeFor(d.udid);
      return { udid: d.udid, kind: d.kind, name: S.names[d.udid] || (d.kind === 'android' ? 'Android phone' : 'iPhone'), reading: reading === d.udid,
        role: !check ? null : id === check.old.id ? 'old' : check.new && id === check.new.id ? 'new' : null };
    });
    if (!cat) return { missing: true };
    if (!check) return { devices, error, check: null };
    const sections = wipe.sections(check, cat).map((s) => ({ ...s, left: wipe.itemsOf(s).filter((i) => i.state === 'todo').length }));
    const phone = (p) => p && { name: p.name, kind: p.kind, noun: p.noun, model: p.model, os: p.os, read: p.read, apps: p.apps.length };
    return { devices, error, check: { old: phone(check.old), new: phone(check.new), target: wipe.target(check) }, sections, verdict: wipe.verdict(check, sections),
      other: wipe.otherMissing(check, cat), steps: wipe.lastSteps(check) };
  }
  const keep = () => (problem = '', view)(wipe.save(check, dir) ? '' : 'This list could not be saved, so it lasts only until PortHop closes.');

  return {
    links: cat ? wipe.links(cat) : new Set(),
    handlers: {
      'wipe:load': () => {
        // A backup made after the phone was read ticks its line without reading the phone again.
        if (check && check.old.kind === 'ios') {
          const made = wipe.backupDate(check.old.id, backups());
          if (made && (!check.old.backup || new Date(made) > new Date(check.old.backup))) { check.old.backup = made; return keep(); }
        }
        return view(problem);
      },
      'wipe:read': async ({ udid, asNew }) => {
        const device = S.devices.find((d) => d.udid === udid);
        if (!device || !cat || reading) return view();
        reading = udid; problem = '';
        try {
          // The photo library that is already open saves reading it twice.
          const open = S.device && S.device.udid === udid && device.kind !== 'android' && S.smart.length ? { smart: S.smart, user: S.user } : null;
          const r = await wipe.read(device, ctx.tools(), cat, { library: open, vaultRoot: vaultRoot(), backups: backups(), tempRoot: ctx.tempRoot });
          reading = null;
          if (r.error) return view(problem = r.error);
          if (asNew && check) check.new = r.phone; else if (check) check.old = r.phone; else check = { format: 1, old: r.phone, done: {} };
          return keep();
        } finally { reading = null; }
      },
      'wipe:tick': (id) => { if (check) { if (check.done[id]) delete check.done[id]; else check.done[id] = new Date().toISOString().replace(/\.\d{3}Z$/, 'Z'); } return keep(); },
      'wipe:target': (kind) => { if (check && ['ios', 'android'].includes(kind)) check.newKind = kind; return keep(); },
      'wipe:over': () => { check = null; wipe.save(null, dir); return view(); },
      'wipe:save': () => (check ? ctx.savePage(wipe.html(check, cat), `${String(check.old.name).replace(/[\\/:*?"<>|]/g, '-')} before wiping.pdf`) : null),
    },
  };
};
