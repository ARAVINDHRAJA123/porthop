'use strict';
// PortHop Pro licences, the same keys as the Mac reads (Sources/Licence.swift): signed offline with the publisher's
// Ed25519 key (make_licence.py) and checked with the public half shipped with the app. No activation server.
//   PORTHOP-<payload>.<signature>   both base64url
//   payload = {"e":"<first 32 hex of SHA-256 of the email>","ed":"pro","i":"2026-12-11","u":"2027-12-11","v":1}
// "u" is when the year of updates ends: Pro stays on in every PortHop released up to that day.
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const PREFIX = 'PORTHOP-';
const PRICE = '₹999 in India or US$19 elsewhere, paid once, with a year of updates';
const BUY_URL = 'https://github.com/ARAVINDHRAJA123/porthop#porthop-pro';
const FAQ_URL = 'https://github.com/ARAVINDHRAJA123/porthop/blob/main/docs/FAQ.md';
const FEATURES = [
  ['Vault', 'Backs up every photo and video to your drive, once, and keeps each day\'s version'],
  ['Tune-up', 'Measures an Android phone, switches off ad and extra apps, and undoes it in one click'],
  ['Hops on plug-in', 'Saved hops that run by themselves when the phone is plugged in'],
  ['Chat export', 'Messages and WhatsApp conversations as web pages and PDF'],
  ['Screen recording', 'Records the phone\'s screen to a movie'],
  ['Copy reports', 'A spreadsheet of every copy: what landed, what didn\'t and why'],
];

const emailHash = (email) => crypto.createHash('sha256').update(String(email).trim().toLowerCase()).digest('hex').slice(0, 32);
const fromB64url = (s) => Buffer.from(String(s).replace(/-/g, '+').replace(/_/g, '/'), 'base64');

/// Checks a key against the public key (32 raw bytes) for an app built on `buildDate` (yyyy-mm-dd).
/// Returns { status: 'none' | 'valid' | 'updatesEnded' | 'invalid', info?, why? }.
function check(key, publicKey, buildDate) {
  const raw = String(key || '').replace(/\s+/g, '');
  if (!raw) return { status: 'none' };
  if (!raw.startsWith(PREFIX)) return { status: 'invalid', why: 'That isn\'t a PortHop licence key. It starts with PORTHOP-.' };
  const parts = raw.slice(PREFIX.length).split('.');
  const payload = parts.length === 2 ? fromB64url(parts[0]) : null, sig = parts.length === 2 ? fromB64url(parts[1]) : null;
  if (!payload || !payload.length || !sig || sig.length !== 64) return { status: 'invalid', why: 'That licence key is incomplete. Copy all of it, from PORTHOP- to the end.' };
  let ok = false;
  try {
    const k = crypto.createPublicKey({ key: Buffer.concat([Buffer.from('302a300506032b6570032100', 'hex'), Buffer.from(publicKey)]), format: 'der', type: 'spki' });
    ok = publicKey && publicKey.length === 32 && crypto.verify(null, payload, k, sig);
  } catch {}
  if (!ok) return { status: 'invalid', why: 'That licence key isn\'t valid. Check it was copied exactly.' };
  let j;
  try { j = JSON.parse(payload.toString('utf8')); } catch {}
  if (!j || j.v !== 1 || typeof j.ed !== 'string' || typeof j.u !== 'string' || typeof j.i !== 'string') return { status: 'invalid', why: 'This licence key is for a newer PortHop. Update PortHop first.' };
  const info = { edition: j.ed, updatesUntil: j.u, issued: j.i, emailHash: j.e || '' };
  if (j.ed !== 'pro') return { status: 'invalid', why: 'This licence key is for another edition.' };
  return { status: buildDate <= j.u ? 'valid' : 'updatesEnded', info };
}

/// The public key shipped with the app: licence-key.pub next to PortHop.exe, or the repository's in development.
/// Outside the packaged app (development and tests) PORTHOP_LICENCE_KEY may name another one.
function publicKey(appDir, packaged = false) {
  if (!packaged && process.env.PORTHOP_LICENCE_KEY) { const d = Buffer.from(process.env.PORTHOP_LICENCE_KEY, 'base64'); if (d.length === 32) return d; }
  for (const p of [appDir && path.join(appDir, 'licence-key.pub'), path.join(__dirname, '..', '..', 'licence-key.pub')].filter(Boolean)) {
    try { const k = Buffer.from(fs.readFileSync(p, 'utf8').trim(), 'base64'); if (k.length === 32) return k; } catch {}
  }
  return null;
}

/// The day this build was made (build-info.json, written by package-win.js); today in development.
function buildDate(packaged = false) {
  if (!packaged && /^\d{4}-\d{2}-\d{2}$/.test(process.env.PORTHOP_BUILD_DATE || '')) return process.env.PORTHOP_BUILD_DATE;
  try { const d = require('../build-info.json').buildDate; if (/^\d{4}-\d{2}-\d{2}$/.test(d)) return d; } catch {}
  return new Date().toISOString().slice(0, 10);
}

const file = (supportDir) => path.join(supportDir, 'licence.txt');
const load = (supportDir) => { try { return fs.readFileSync(file(supportDir), 'utf8'); } catch { return null; } };
function save(supportDir, key) { fs.mkdirSync(supportDir, { recursive: true }); fs.writeFileSync(file(supportDir), String(key).trim()); }
function remove(supportDir) { fs.rmSync(file(supportDir), { force: true }); }

function readable(ymd) {
  const d = new Date(`${ymd}T12:00:00`);
  return isNaN(d) ? ymd : d.toLocaleDateString(undefined, { day: 'numeric', month: 'short', year: 'numeric' });
}
function describe(c) {
  if (c.status === 'valid') return `PortHop Pro · updates until ${readable(c.info.updatesUntil)}`;
  if (c.status === 'updatesEnded') return `Your Pro year of updates ended on ${readable(c.info.updatesUntil)}. This version came out after that, so Pro is off in it; earlier versions keep Pro.`;
  if (c.status === 'invalid') return c.why;
  return 'PortHop Free';
}

module.exports = { PREFIX, PRICE, BUY_URL, FAQ_URL, FEATURES, emailHash, check, publicKey, buildDate, load, save, remove, describe, readable };
