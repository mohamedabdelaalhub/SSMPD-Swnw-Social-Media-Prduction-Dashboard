// ci:fast
// A test must not expect a fixed `?v=` of a real file. The commit after each merge (stamp-versions.yml) writes the file's own hash
// there, so such a test passes in its own PR and turns red on main and in every PR after it (#1813 and #1921, both in one week).
// Loading a file with any ?v= is fine, and so is a made-up file: only what an assert expects of a file in the repo is checked.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), root = path.join(__dirname, '..');
const FIXED = /([\w./-]+\.(?:js|css))\?v=(?:\d+|h-[0-9a-f]+)(?![\w[-])/g;
// → [{line, file}]: fixed versions inside an assert statement of this source
function fixed(src, exists) {
  const out = []; let at = 0;
  for (const part of src.split(';')) {
    const a = part.search(/\bassert\s*[.(]/);
    if (a >= 0) {
      const said = part.slice(a), plain = said.replace(/\\/g, '');   // 'x\.js\?v=1' inside a regular expression
      for (const m of plain.matchAll(FIXED)) if (exists(m[1].replace(/^\.?\//, ''))) out.push({ line: src.slice(0, at + a).split('\n').length, file: m[1] });
    }
    at += part.length + 1;
  }
  return out;
}

// the rule itself, on samples (put together here, so that this file does not trip over them)
const v = n => '?v=' + n, has = f => f === 'assets/js/app.js' || f === 'assets/css/a.css';
const bad = ["assert.equal(t.css,'assets/css/a.css" + v(1) + "');", 'x();\nassert.match(app, /script\\(\'assets\\/js\\/app\\.js\\' + v(1) + "'\\)/);", "assert.ok(h.includes('assets/js/app.js" + v('h-0a1b2c') + "'));", "assert(h.includes('assets/js/app.js" + v(12) + "'));"];
const good = ["assert.match(t.css,/^assets\\/css\\/a\\.css\\?v=/);", 'assert.match(app, /assets\\/js\\/app\\.js\\?v=[\\w-]+\'/);', 'assert.match(app, /assets\\/js\\/app\\.js\\?v=\\d+/);', "await page.evaluate(() => SSMPDLazy.script(['assets/js/app.js" + v(1) + "']));", "assert.ok(h.includes('assets/js/made-up.js" + v(1) + "'));"];
for (const s of bad) assert.equal(fixed(s, has).length, 1, 'must be refused: ' + s);
for (const s of good) assert.deepEqual(fixed(s, has), [], 'must pass: ' + s);
assert.equal(fixed(bad[1], has)[0].line, 2, 'the line of the assert');

const found = [];
(function walk(dir) {
  for (const e of fs.readdirSync(path.join(root, dir), { withFileTypes: true })) {
    const f = dir + '/' + e.name;
    if (e.isDirectory()) walk(f);
    else if (/\.(cjs|mjs|js)$/.test(e.name)) for (const x of fixed(fs.readFileSync(path.join(root, f), 'utf8'), p => fs.existsSync(path.join(root, p)))) found.push(f + ':' + x.line + ' expects a fixed version of ' + x.file);
  }
})('tests');
for (const e of fs.readdirSync(path.join(root, 'test'))) if (/\.(cjs|mjs|js)$/.test(e)) for (const x of fixed(fs.readFileSync(path.join(root, 'test', e), 'utf8'), p => fs.existsSync(path.join(root, p)))) found.push('test/' + e + ':' + x.line + ' expects a fixed version of ' + x.file);
assert.deepEqual(found, [], 'The version after ?v= changes by itself after every merge, so this test will turn red on main. Accept any version: \\?v=[\\w-]+ \n' + found.join('\n'));
console.log('PASS stamped-version-guard: no test expects a fixed ?v= of a real file');
