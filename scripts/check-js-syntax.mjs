// `node --check` on every assets/js/*.js file (replaces a hand-kept list in tests.yml that every PR appended to).
import { readdirSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { join } from 'node:path';
const root = new URL('..', import.meta.url).pathname;
// Module folders (assets/js/<module>/, docs/MODULES-MAP.md) are included.
const files = readdirSync(join(root, 'assets/js'), { recursive: true }).filter(f => f.endsWith('.js')).sort();
const bad = files.filter(f => spawnSync(process.execPath, ['--check', join('assets/js', f)], { cwd: root, stdio: 'inherit' }).status !== 0);
console.log(`check-js-syntax: ${files.length - bad.length}/${files.length} files OK`);
if (bad.length) { console.error('syntax errors: ' + bad.join(', ')); process.exit(1); }
