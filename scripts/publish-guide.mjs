#!/usr/bin/env node
// «دليل النظام» — publish one guide PDF (owner 2026-12-08, migration 20261208300000_system_guides.sql).
//
//   node scripts/publish-guide.mjs <guide.pdf> --slug booking --title "حجز موعد — كل الخيارات" \
//        --summary "الحجز بالخطوات من أول المريض لحد التأكيد" --roles reception,customer_service [--titles titles.json] [--sort 10] [--publish]
//
// Without --publish it is a DRY RUN: it renders the pages into ./.guide-out/<slug>/ and prints what it would upload — nothing
// leaves the machine. With --publish it needs SSMPD_SUPABASE_URL (e.g. https://api.swnwclinics.com) and SSMPD_SERVICE_KEY
// (service role key — never commit it) and then:
//   1. upsert_system_guide(meta) → the guide id + current version (a guide that already exists gets version + 1: «قريته» resets);
//   2. uploads system-guides/<id>/v<version>/guide.pdf and p-001.webp … p-NNN.webp (upsert);
//   3. upsert_system_guide again with pdf_path / pages_prefix / pages / page_titles of that version.
// Pages: pdftoppm (poppler) at ~1200px wide → PNG → WebP with cwebp or sharp (one of them is required for --publish; the dry run
// works without them and keeps the PNGs). Page titles: --titles <json array> if given, otherwise the
// PDF outline (pdftotext per page, first non-empty line, max 80 chars).
import { execFileSync } from 'node:child_process';
import { mkdirSync, readFileSync, writeFileSync, readdirSync } from 'node:fs';
import { join, resolve } from 'node:path';

const argv = process.argv.slice(2);
const pdf = argv.find(a => !a.startsWith('--') && /\.pdf$/i.test(a));
const opt = k => { const i = argv.indexOf('--' + k); return i >= 0 ? argv[i + 1] : undefined; };
const has = k => argv.includes('--' + k);
if (!pdf || !opt('slug') || !opt('title')) { console.error('usage: publish-guide.mjs <guide.pdf> --slug s --title t [--summary x] --roles a,b [--titles t.json] [--publish]'); process.exit(2); }
const slug = opt('slug'), out = resolve('.guide-out', slug); mkdirSync(out, { recursive: true });
const sh = (cmd, args) => execFileSync(cmd, args, { encoding: 'utf8', maxBuffer: 1 << 28 });
const which = c => { try { sh('which', [c]); return true; } catch { return false; } };

const pages = Number((sh('pdfinfo', [pdf]).match(/^Pages:\s+(\d+)/m) || [])[1] || 0);
if (!pages) { console.error('could not read the page count'); process.exit(1); }
sh('pdftoppm', ['-png', '-scale-to-x', '1200', '-scale-to-y', '-1', pdf, join(out, 'p')]);
const pngs = readdirSync(out).filter(f => /^p-\d+\.png$/.test(f)).sort((a, b) => parseInt(a.slice(2)) - parseInt(b.slice(2)));
let sharp = null; try { sharp = (await import('sharp')).default; } catch { /* optional */ }
const webps = [];
for (let i = 0; i < pngs.length; i++) {
  const src = join(out, pngs[i]), dst = join(out, 'p-' + String(i + 1).padStart(3, '0') + '.webp');
  if (which('cwebp')) sh('cwebp', ['-quiet', '-q', '78', src, '-o', dst]);
  else if (sharp) await sharp(src).webp({ quality: 78 }).toFile(dst);
  else { webps.push(null); continue; }
  webps.push(dst);
}
let titles = [];
if (opt('titles')) titles = JSON.parse(readFileSync(opt('titles'), 'utf8'));
else for (let n = 1; n <= pages; n++) {
  // first real line of the page: bidi marks removed, lines that are only a step number / punctuation skipped
  const t = sh('pdftotext', ['-f', String(n), '-l', String(n), pdf, '-']).split('\n')
    .map(s => s.replace(/[\u200e\u200f\u202a-\u202e\u2066-\u2069]/g, '').replace(/\s+/g, ' ').trim())
    .find(s => (s.match(/[\p{L}]/gu) || []).length >= 3) || '';
  titles.push(t.slice(0, 80));
}
const meta = { slug, title: opt('title'), summary: opt('summary') || '', roles: (opt('roles') || '').split(',').map(s => s.trim()).filter(Boolean),
  pages, page_titles: titles, sort: opt('sort') ? Number(opt('sort')) : undefined };
writeFileSync(join(out, 'meta.json'), JSON.stringify(meta, null, 2));

if (!has('publish')) {
  console.log(`DRY RUN — ${pages} pages rendered to ${out} (${webps.filter(Boolean).length} webp). meta.json written. Nothing uploaded.`);
  console.log('Re-run with --publish (SSMPD_SUPABASE_URL + SSMPD_SERVICE_KEY) to upload and register the guide.');
  process.exit(0);
}
const base = process.env.SSMPD_SUPABASE_URL, key = process.env.SSMPD_SERVICE_KEY;
if (!base || !key) { console.error('SSMPD_SUPABASE_URL and SSMPD_SERVICE_KEY are required for --publish'); process.exit(2); }
if (webps.some(w => !w)) { console.error('cwebp or sharp is required to publish page images'); process.exit(2); }
const H = { apikey: key, Authorization: 'Bearer ' + key };
async function rpc(name, body) {
  const r = await fetch(`${base}/rest/v1/rpc/${name}`, { method: 'POST', headers: { ...H, 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
  if (!r.ok) throw new Error(`${name}: ${r.status} ${await r.text()}`); return r.json();
}
async function put(path, file, type) {
  const r = await fetch(`${base}/storage/v1/object/system-guides/${path}`, { method: 'POST', headers: { ...H, 'Content-Type': type, 'x-upsert': 'true' }, body: readFileSync(file) });
  if (!r.ok) throw new Error(`upload ${path}: ${r.status} ${await r.text()}`);
}
// an existing slug answers with its id (no change); a new slug fails here (no title) → it is created below at version 1
const existed = await rpc('upsert_system_guide', { p: { slug }, p_bump: false }).catch(() => null);
const g = await rpc('upsert_system_guide', { p: meta, p_bump: !!existed });
const prefix = `${g.id}/v${g.version}`;
await put(`${prefix}/guide.pdf`, pdf, 'application/pdf');
for (let i = 0; i < webps.length; i++) await put(`${prefix}/p-${String(i + 1).padStart(3, '0')}.webp`, webps[i], 'image/webp');
const done = await rpc('upsert_system_guide', { p: { id: g.id, pdf_path: `${prefix}/guide.pdf`, pages_prefix: prefix, pages, page_titles: titles }, p_bump: false });
console.log(`PUBLISHED ${slug}: id ${done.id}, version ${done.version}, ${pages} pages → system-guides/${prefix}/`);
