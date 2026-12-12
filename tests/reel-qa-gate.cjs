// ci:fast
// Reel QA gate (owner complaint 2026-12-08, Swnw reel «وجع الأذن عند طفلك؟»): runs tests/test_reel_qa.py (cover band, fonts,
// overlap, loop / length / first frame — a bad and a good sample each), then drives scripts/reel-qa/probe.js in Chromium on
// two scene pages built like the published reel: BAD = caption box in Tajawal under a hook title still sliding up (frame 0 =
// caption only), GOOD = BigVesta everywhere, title shown from t=0, caption in its own zone. reel_qa.py must fail / pass them.
const { spawnSync } = require('child_process'), fs = require('fs'), os = require('os'), path = require('path'), assert = require('assert/strict');
const ROOT = path.resolve(__dirname, '..');
// reel_qa.py needs numpy + Pillow (the content tasks' machines have them; the CI runner's python3 does not): install them for
// this user when missing — no change to the shared workflow file (docs/NO-MERGE-CONFLICTS.md). A failed install fails the test.
const probeDeps = spawnSync('python3', ['-c', 'import numpy, PIL'], { cwd: ROOT, encoding: 'utf8' });
if (probeDeps.error && probeDeps.error.code === 'ENOENT') { console.log('SKIP python3 not installed'); process.exit(0); }
if (probeDeps.status !== 0) {
  // venv: plain install; system python: --user; PEP 668 (Ubuntu 24 runners): --user --break-system-packages (user site only)
  let pip, log = '';
  for (const extra of [[], ['--user'], ['--user', '--break-system-packages']]) {
    pip = spawnSync('python3', ['-m', 'pip', 'install', ...extra, '--quiet', '--disable-pip-version-check', 'numpy', 'Pillow'], { cwd: ROOT, encoding: 'utf8' });
    log += (pip.stdout || '') + (pip.stderr || '');
    if (pip.status === 0 && spawnSync('python3', ['-c', 'import numpy, PIL'], { cwd: ROOT }).status === 0) break;
  }
  if (spawnSync('python3', ['-c', 'import numpy, PIL'], { cwd: ROOT }).status !== 0) { process.stderr.write(log); console.error('FAIL could not install numpy / Pillow for reel_qa.py'); process.exit(1); }
}
const py = spawnSync('python3', ['-m', 'unittest', '-q', 'tests/test_reel_qa.py'], { cwd: ROOT, encoding: 'utf8' });
process.stdout.write(py.stdout || ''); process.stderr.write(py.stderr || '');
if (py.status !== 0) process.exit(py.status || 1);

const font = (fam, file, w) => `@font-face{font-family:'${fam}';font-weight:${w};src:url(data:font/${file.endsWith('.ttf') ? 'ttf' : 'woff2'};base64,${fs.readFileSync(path.join(ROOT, 'assets/fonts', file)).toString('base64')})}`;
const FONTS = font('BigVesta Arabic', 'BigVesta-Bold.woff2', 700) + font('Tajawal', 'Tajawal-Bold.ttf', 700);
const page = (bodyFont, titleAnim) => `<!doctype html><html dir="rtl"><head><meta charset="utf-8"><style>${FONTS}
*{margin:0;box-sizing:border-box}body{width:1080px;height:1920px;position:relative;overflow:hidden;background:#1f4fd8;color:#fff;font-family:${bodyFont}}
.logo{position:absolute;top:70px;left:60px;width:280px;height:110px;background:#fff;border-radius:20px}
.stage{position:absolute;inset:300px 80px 470px;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:34px;text-align:center}
h1{font-family:'BigVesta Arabic';font-weight:700;font-size:110px;line-height:1.24}
.stage>*{${titleAnim}}
.card{width:900px;padding:30px;border-radius:40px;background:rgba(255,255,255,.13);font-size:52px;font-weight:700}
.cap{position:absolute;left:50%;transform:translateX(-50%);bottom:${titleAnim ? 430 : 300}px;background:#fff;color:#0f2f8f;border-radius:30px;padding:16px 40px;font-size:62px;font-weight:700;white-space:nowrap}
@keyframes up{from{opacity:0;transform:translateY(900px)}to{opacity:1;transform:none}}
</style></head><body><div class="logo" data-qa="logo"></div>
<div class="stage"><h1>طفلك بيشد في<br>أذنه؟</h1><div class="card">التهاب في الأذن</div></div>
<div class="cap">طفلك بيشد في</div></body></html>`;
(async () => {
  const { chromium } = require('./helpers/page-playwright.cjs');
  const b = await chromium.launch();
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'reelqa-'));
  try {
    const p = await b.newPage({ viewport: { width: 1080, height: 1920 } });
    const run = async (name, html, brand) => {
      await p.setContent(html); await p.evaluate(() => document.fonts.ready); await p.waitForTimeout(100);
      await p.addScriptTag({ path: path.join(ROOT, 'scripts/reel-qa/probe.js') });
      await p.evaluate(() => document.getAnimations().forEach(a => a.pause()));
      const samples = [];
      for (const t of [0, 300, 4000]) { await p.evaluate(t => document.getAnimations().forEach(a => { a.currentTime = t; }), t); samples.push(await p.evaluate(t => SwnwReelQA.probe(t), t)); }
      if (process.env.DBG) console.log(JSON.stringify(samples.map(s => s.blocks.map(b => [b.text || b.role, b.y, b.h, b.opacity]))));
      const f = path.join(tmp, name + '.json'); fs.writeFileSync(f, JSON.stringify({ samples }));
      return spawnSync('python3', [path.join(ROOT, 'scripts/reel-qa/reel_qa.py'), '--brand', brand, '--probe', f], { encoding: 'utf8' });
    };
    const bad = await run('bad', page("'Tajawal'", 'animation:up 1s 0s both'), 'sono');
    assert.equal(bad.status, 3, bad.stdout + bad.stderr);
    assert.match(bad.stdout, /Tajawal/, 'non-brand font caught');
    assert.match(bad.stdout, /أول فريم/, 'empty first frame caught');
    assert.match(bad.stdout, /راكب على/, 'title on caption caught');
    const good = await run('good', page("'BigVesta Arabic'", ''), 'sono');
    assert.equal(good.status, 0, good.stdout + good.stderr);
    console.log('PASS reel QA gate: python checks (cover / fonts / overlap / loop / length / first frame) + probe.js in Chromium (bad page fails, good page passes)');
  } finally { await b.close(); fs.rmSync(tmp, { recursive: true, force: true }); }
})().catch(e => { console.error(e); process.exit(1); });
