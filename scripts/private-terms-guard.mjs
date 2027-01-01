// This repo is public: price terms of a named entity and pay terms belong in the private repo. CI runs this on every PR (tests.yml "scope" job):
//
//   node scripts/private-terms-guard.mjs --base origin/main
//
// It looks only at what the PR ADDS (new files and added lines), and fails on:
//   1. a new data script or office file whose path says contracts, price lists or pay (PATH_RULES);
//   2. a known entity name next to a percent, an amount, a fee word with a number, or (in SQL / data files) a bare number.
// The names are kept as hashes, so this file does not list them (one is the invented name of tests/private-terms-guard.mjs). Tests, mockups and docs use invented names («شركة تجريبية»).
// Add a name:  node scripts/private-terms-guard.mjs --hash "<name>"  → put the printed line in NAMES.
import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';

export const NAMES = new Set([
  '0abbc69d96a04fb6', '0be2acebd03ec983', '0ca65e1e503f02a5', '10caacf132d8d229', '13039b6219e8bcc4', '14256c96e80365cc',
  '18c014055432863f', '281d26bba58514af', '2ad4fc53d5625736', '2dbf420a3accd748', '2f6bf9bc5f0c5a93', '301fd039e8ffe622',
  '3091c35e7b13b4ed', '33766dc393d70429', '3cb1fd5ba3c137a0', '3f6d406205955ea1', '40e162d661ff88de', '44f8af42c6023515',
  '4632d6d75002e35b', '4b792aedabd13067', '4bae77e0e62d7aa9', '4d08d6e4fa30b0f7', '517f3340ea670a6c', '51e8080d9d445d6e',
  '606a2eb36ee7a57f', '616dd015e769c2b2', '64b38e856ec1c469', '68de6c080dd84a19', '6da8955fa05f1b71', '6fba00013f3ae7d7',
  '78b142907a4ed4ca', '85aee273c76e4a55', '901f9dd0500f258e', '9224037652074860', '948045c933652c0c', '97066f228b590206',
  '9ede755a61ea9744', 'a0c05130f7697a6a', 'a1d6ec42f41a5659', 'a43c39334c24bcf4', 'aa1c2770a9066155', 'aba50a568af58729',
  'c01bfd32336d4c4b', 'c36764ad6631901d', 'c930ceb94d2a1070', 'd387c740ec02d775', 'd823742e5ad1c2a1', 'de132517d4c930f0',
  'dffeda6bba01a338', 'e0004db94ec00f0e', 'e14af58b62e5a0cf', 'eacb5d96bbafec4b', 'ebbf3e8c3a30b1b8', 'f4272c1f2fa4d704',
  'f7066701743036c1', 'f97f0da24b21b01a', 'fcb2d2c4303a43b1', 'fd513c8d2c5a4913', 'fe0008b38f731ef3',
]);
const MAX_WORDS = 4, NEAR = 160;

const TERMS = /contract|syndicate|insur|entit(y|ies)|price-?list|admin-?fee|cash-?back|discount|payroll|salar|commission|case-?rate|(nurse|nursing|doctor|dr|staff|employee)s?-(\w+-)*(rate|fee|pay|contract|share|percent)/i;
export const PATH_RULES = [
  { re: /^(supabase\/ops|scripts\/(sql|data)|docs\/(ops|apply|one-off-sql))\/.+/i, words: true, why: 'a data script about contracts, prices or pay' },
  { re: /^contracts\//i, why: 'a contracts folder' },
  { re: /\.(xlsx?|xlsm|ods|csv|tsv|docx?)$/i, words: true, why: 'an office / data file about contracts, prices or pay' },
];
export const badPath = f => { const p = f.replace(/[_\s]+/g, '-'); return (PATH_RULES.find(r => r.re.test(f) && (!r.words || TERMS.test(p))) || {}).why || null; };

export const normalize = s => s.toLowerCase().normalize('NFKC').replace(/[\u064b-\u0652\u0640]/g, '').replace(/[أإآٱ]/g, 'ا').replace(/ى/g, 'ي').replace(/ة/g, 'ه')
  .replace(/[٠-٩]/g, d => String(d.charCodeAt(0) - 0x660));
const WORD = /[\p{L}\p{N}]+/gu;
export const hash = name => createHash('sha256').update('swnw-terms:' + (normalize(name).match(WORD) || []).join(' ')).digest('hex').slice(0, 16);

const cache = new Map(), known = (t, names) => { let h = cache.get(t); if (!h) cache.set(t, h = createHash('sha256').update('swnw-terms:' + t).digest('hex').slice(0, 16)); return names.has(h); };
const PERCENT = /\d\s*[%٪]|[%٪]\s*\d/, MONEY = /\d\s*(ج\.?م|ج(?![\p{L}])|جنيه|egp|l\.?e\b)/iu;
const FEE_WORD = '(خصم|كاش باك|مصاريف اداريه|اداريه|نسبه|سعر|كشف|discount|cash_?back|admin_?fee|percent|rate|price|coverage|تغطيه)', FEE = new RegExp(FEE_WORD + '.{0,40}\\d|\\d.{0,40}' + FEE_WORD, 'iu');
const DATA_FILE = /\.(sql|csv|tsv|json)$/i;
// dates, times, ids, codes, html attributes and css sizes are not amounts
const strip = s => s.replace(/[\w-]+=(\\?["'])\d+\1/g, ' ').replace(/[\w-]+:\s*\d+(px|em|rem)?(?=[;"'])/g, ' ').replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f-]{17,}/gi, ' ').replace(/\b\d{4}-\d{2}-\d{2}([t ]\d{2}:\d{2}(:\d{2})?)?/gi, ' ').replace(/\b(19|20)\d{2}\b/g, ' ').replace(/\b\d{6,}\b/g, ' ').replace(/#\d+/g, ' ').replace(/[a-z_]+-?\d+/gi, ' ');

export function badLine(file, line, names = NAMES) {
  if (!/[\d٠-٩]/.test(line)) return null;
  const s = normalize(line), words = [...s.matchAll(WORD)];
  for (let i = 0; i < words.length; i++) for (let n = 1, t = ''; n <= MAX_WORDS && i + n <= words.length; n++) {
    t += (n > 1 ? ' ' : '') + words[i + n - 1][0];
    // a leading «و / ب / ل» stuck to the name («ولشركة …»)
    if (![t, t.replace(/^(وال|بال|وب|ول|و|ب|ل)/, '')].some(x => known(x, names))) continue;
    const from = words[i].index, to = words[i + n - 1].index + words[i + n - 1][0].length;
    const near = strip(s.slice(Math.max(0, from - NEAR), from) + ' ' + s.slice(to, to + NEAR));
    if (PERCENT.test(near) || MONEY.test(near) || (DATA_FILE.test(file) ? /\d/.test(near) : FEE.test(near))) return 'a known entity name next to a number or percent';
  }
  return null;
}

// Files rebuilt after merge are not written by the PR; the sources they come from are checked.
const GENERATED = /^(assets\/js\/dashboard-help(-data|-fields)?\.js|docs\/dashboard-help-fields\.json|docs\/OWNER-DECISIONS\.md|package-lock\.json)$/;
export function check(added, lines, names = NAMES) {
  const bad = [];
  for (const f of added) { const why = badPath(f); if (why) bad.push(`${f}: ${why}`); }
  for (const { file, no, text } of lines) if (!GENERATED.test(file)) { const why = badLine(file, text, names); if (why) bad.push(`${file}:${no}: ${why}`); }
  return bad;
}

const git = (...a) => execFileSync('git', ['-c', 'core.quotepath=false', ...a], { encoding: 'utf8', maxBuffer: 1 << 29 });
export function readDiff(base) {
  const range = base + '...HEAD', added = git('diff', '--name-only', '--no-renames', '--diff-filter=A', range).split('\n').filter(Boolean), lines = [];
  let file = null, no = 0, head = false;
  for (const l of git('diff', '-U0', '--no-renames', '--no-color', '--no-ext-diff', range).split('\n')) {
    if (l.startsWith('diff --git ')) { file = null; head = true; continue; }
    if (head && l.startsWith('+++ ')) { file = l === '+++ /dev/null' ? null : l.slice(4).replace(/\t$/, '').replace(/^b\//, ''); continue; }
    const m = /^@@ -\S+ \+(\d+)/.exec(l); if (m) { no = +m[1]; head = false; continue; }
    if (!head && file && l[0] === '+') lines.push({ file, no: no++, text: l.slice(1) });
  }
  return { added, lines };
}

if (process.argv[1] && new URL(import.meta.url).pathname === process.argv[1]) {
  const arg = k => { const i = process.argv.indexOf(k); return i < 0 ? null : process.argv[i + 1]; };
  if (arg('--hash')) { console.log(`  '${hash(arg('--hash'))}',`); process.exit(0); }
  if (!arg('--base')) { console.error('usage: node scripts/private-terms-guard.mjs --base <git-ref> | --hash "<name>"'); process.exit(2); }
  const { added, lines } = readDiff(arg('--base')), bad = check(added, lines);
  if (bad.length) {
    console.error('This PR adds contract or pay terms to a public repo:');
    for (const b of bad) console.error('  - ' + b);
    console.error('Put the file in the private repo. In a test, mockup or doc use an invented name («شركة تجريبية») and invented numbers.');
    process.exit(1);
  }
  console.log(`private-terms-guard: OK (${added.length} new files, ${lines.length} added lines)`);
}
