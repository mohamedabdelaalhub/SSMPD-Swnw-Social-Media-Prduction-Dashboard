// Owner 2026-11-30 (mockup task-chat, help 413): the task «التعليقات وسجل التحديثات» window is a WhatsApp-style chat. Real browser, 1280 + 390,
// the REAL render-tasks.js / tasks.css / file-drop-paste.js, two real roles (a manager who may address Claude, and an employee): ✕ + «؟» in the header,
// fixed status line, oldest on top / newest at the bottom, a status change is a small grey line (not inside a comment), my bubbles on one side and the
// rest on the other (≈62% max on desktop), «لـ: الكل · Claude · شخص تاني» (search only with «شخص تاني»), 📎 = the old attach input, ➤ sends, Enter sends /
// Shift+Enter is a new line, picked/pasted/dropped files are chips with ✕ under the SAME limits (type, 10 files, 10 MB), the big upload card is gone from
// this form only, paste + drag&drop still work on the whole screen, only the writing box lights while dragging.
const assert = require('node:assert/strict'), fs = require('fs'), path = require('path'), http = require('http');
const { chromium } = require('./helpers/page-playwright.cjs');
const root = path.resolve(__dirname, '..');
const html = manage => `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/tasks.css"><link rel="stylesheet" href="/assets/css/dashboard-theme.css"><link rel="stylesheet" href="/assets/css/file-drop-paste.css"></head><body><div id="r"></div>
<script>
var day=86400000,now=Date.now(),iso=function(n){return new Date(now+n*day).toISOString()};
window.calls=[];
window.mock={projects:[{id:'p1',title:'مشروع الاستقبال',description:'',manager_id:'a2',can_manage:${manage},members:[]}],
 tasks:[{id:'t1',project_id:'p1',title:'متابعة الليدز',status:'blocked',assignee_id:'a3',assignee_name:'منار موسى',due_at:iso(3),priority:'normal',updated_at:iso(-1),can_manage:${manage}}],
 updates:{t1:[
  {id:'u3',task_id:'t1',author_id:'a1',body:'فهمني محتاج مني إيه!',created_at:iso(-0.2)},
  {id:'u2',task_id:'t1',author_id:'a1',body:'',status_from:'todo',status_to:'blocked',created_at:iso(-0.5)},
  {id:'u1',task_id:'t1',author_id:'a3',body:'تسليم الشغل للمدير: تم استقبال المرضى.',created_at:iso(-1)}]}};
window.SSMPDAuth={currentAdmin:{id:'a1'}};
window.SSMPDRoles={hasAnyRole:function(a,r){return ${manage}||!(r||[]).some(function(x){return x==='general_manager'||x==='super_admin'})},canModuleAction:function(){return true},isControlledFinance:function(){return false}};
window.SSMPDDb={taskRefreshOverdue:function(){return Promise.resolve(0)},taskListNotifications:function(){return Promise.resolve([])},
 taskPeople:function(){return Promise.resolve([{id:'a1',name:'محمد'},{id:'a2',name:'Dr. Dina'},{id:'a3',name:'منار موسى'},{id:'a4',name:'شروق'},{id:'a5',name:'شريف'}])},
 taskListProjects:function(){return Promise.resolve(mock.projects)},taskListVisible:function(){return Promise.resolve(mock.tasks)},taskProjectArchives:function(){return Promise.resolve([])},
 taskListUpdates:function(id){return Promise.resolve((mock.updates[id]||[]).slice())},taskListAttachments:function(){return Promise.resolve([])},
 taskAddComment:function(id,body,atts,to){calls.push(['comment',id,body,(atts||[]).length,to||null]);mock.updates[id].unshift({id:'n'+Math.random(),task_id:id,author_id:'a1',body:body||'مرفقات',created_at:new Date().toISOString()});return Promise.resolve()},
 taskUploadAttachment:function(id,file){calls.push(['upload',id,file.name]);return Promise.resolve({name:file.name,url:'https://drive.google.com/file/d/x/view',file_id:'x',size:file.size,mime:file.type})},
 taskChecklistCounts:function(){return Promise.resolve({})},taskChecklistList:function(){return Promise.resolve([])},taskWorkResults:function(){return Promise.resolve([])},taskMarkNotificationRead:function(){return Promise.resolve()}};
</script><script src="/assets/js/content/task-work.js"></script><script src="/assets/js/content/render-tasks.js"></script><script src="/assets/js/file-drop-paste.js"></script><script>SSMPDRenderTasks.render(document.getElementById('r'))</script></body></html>`;
(async () => {
  const pages = { true: html(true), false: html(false) };
  const server = http.createServer((req, res) => { const url = decodeURIComponent(req.url.split('?')[0]); if (url === '/') { res.setHeader('content-type', 'text/html'); return res.end(pages[req.url.includes('m=0') ? false : true]); }
    const f = path.join(root, url); if (!f.startsWith(root) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.statusCode = 404; return res.end(); } const ext = path.extname(f); res.setHeader('content-type', ext === '.css' ? 'text/css' : ext === '.js' ? 'text/javascript' : 'application/octet-stream'); res.end(fs.readFileSync(f)); }).listen(0);
  const port = server.address().port;
  const browser = await chromium.launch({ executablePath: process.env.PW_CHROMIUM || undefined, args: ['--no-sandbox'] });
  try {
    for (const manager of [true, false]) for (const width of [1280, 390]) {
      const tag = (manager ? 'manager' : 'employee') + '@' + width, page = await browser.newPage({ viewport: { width, height: 860 } }), errors = [];
      page.on('pageerror', e => errors.push(e.message)); page.on('dialog', d => { errors.push('native dialog ' + d.message()); d.dismiss(); });
      page.on('console', m => process.env.DBG && console.log('console:', m.text())); await page.goto('http://localhost:' + port + '/?m=' + (manager ? 1 : 0)); if (process.env.DBG) { await page.waitForTimeout(1500); console.log(errors, (await page.content()).slice(0, 1500)); } await page.waitForSelector('.tv-proj, .tv-row, .tv-tabs, [data-action]');
      await page.evaluate(() => SSMPDRenderTasks.focus('t1')); await page.waitForSelector('[data-action="history"]'); await page.click('[data-action="history"]'); await page.waitForSelector('.tsk-chat [data-feed]');
      /* the window the real dashboard-help.js adds its «شرح النموذج» button to — same markup, so check where it lands */
      await page.evaluate(() => { const b = document.createElement('button'); b.type = 'button'; b.className = 'btn dh-form-help'; b.dataset.dashboardHelp = '1'; b.textContent = 'شرح النموذج'; document.querySelector('.tsk-chat').prepend(b); });
      const g = await page.evaluate(() => { const r = s => { const e = document.querySelector(s); return e && e.getBoundingClientRect().toJSON(); }; const m = document.querySelector('.tsk-chat').getBoundingClientRect();
        return { modal: m.toJSON(), x: r('.tsk-chat>header .tsk-x'), help: r('.tsk-chat>.dh-form-help'), helpTxt: getComputedStyle(document.querySelector('.tsk-chat>.dh-form-help'), '::before').content, title: document.querySelector('.tsk-chat h3').textContent, task: document.querySelector('.tsk-chat header small').textContent,
          status: document.querySelector('[data-chat-status]').textContent, who: !!document.querySelector('.tsk-chat-who'), feed: r('[data-feed]'), comp: r('.tsk-composer') }; });
      assert.equal(g.title, 'التعليقات وسجل التحديثات'); assert.equal(g.task, 'متابعة الليدز'); assert.match(g.status, /الحالة: متوقفة/); assert.match(g.status, /المسؤول: منار موسى/);
      assert.ok(g.x.x + g.x.width > g.help.x + g.help.width, tag + ': ✕ on the right, ؟ on the left'); assert.match(g.helpTxt, /؟/, tag + ': «شرح النموذج» shown as «؟»');
      assert.ok(g.feed.y + g.feed.height <= g.comp.y + 1, tag + ': composer fixed below the chat'); assert.ok(g.modal.y >= 0 && g.modal.y + g.modal.height <= 860 + 1, tag + ': inside the screen');
      /* order: oldest on top, newest at the bottom; status change = grey line, not inside a comment */
      const rows = await page.evaluate(() => [...document.querySelectorAll('[data-feed]>article')].map(a => ({ cls: a.className, t: a.textContent.trim().slice(0, 40), r: a.getBoundingClientRect().toJSON() })));
      assert.deepEqual(rows.map(r => r.cls.split(' ')[0]), ['tsk-msg', 'tsk-sys', 'tsk-msg'], tag + ': oldest → newest with the status line between'); assert.match(rows[1].t, /غيّر الحالة: لم تبدأ ← متوقفة/);
      assert.ok(rows[0].r.y < rows[1].r.y && rows[1].r.y < rows[2].r.y, tag + ': newest at the bottom');
      assert.equal(await page.evaluate(() => { const f = document.querySelector('[data-feed]'); return Math.abs(f.scrollHeight - f.scrollTop - f.clientHeight) < 3; }), true, tag + ': opens scrolled to the newest message');
      const me = rows[2], them = rows[0]; assert.ok(me.r.x + me.r.width / 2 < them.r.x + them.r.width / 2, tag + ': my bubble on the left, the others on the right (RTL)');
      if (width > 600) assert.ok(me.r.width <= g.feed.width * 0.62 + 2, tag + ': desktop bubble ≤ ~62% (' + me.r.width + ' / ' + g.feed.width + ')');
      /* recipients */
      const chips = await page.locator('.tsk-to-chip span').allTextContents();
      assert.ok(chips[0] === 'الكل' && chips.includes('شخص تاني'), tag + ': لـ: الكل … شخص تاني'); assert.equal(chips.some(c => /Claude/.test(c)), manager, tag + ': Claude only for who may address it');
      assert.equal(await page.locator('[data-to-pick]').isHidden(), true, tag + ': no search until «شخص تاني»');
      /* attach (📎 = the old input), chips with ✕, same limits */
      assert.equal(await page.locator('.tsk-clip input[data-comment-files]').count(), 1, tag + ': 📎 is the attach input'); assert.equal(await page.locator('.fdp-zone').count(), 0, tag + ': the big upload card is gone from this form');
      const png = { name: 'a.png', mimeType: 'image/png', buffer: Buffer.from('x') };
      await page.setInputFiles('[data-comment-files]', [png]); assert.equal(await page.locator('.tsk-file-chip').count(), 1, tag + ': picked file → chip');
      await page.click('.tsk-file-chip button'); assert.equal(await page.locator('.tsk-file-chip').count(), 0, tag + ': ✕ removes the chip');
      await page.setInputFiles('[data-comment-files]', [{ name: 'bad.exe', mimeType: 'application/octet-stream', buffer: Buffer.from('x') }]); assert.match(await page.locator('.tsk-field-error').textContent(), /غير مسموح/, tag + ': type limit'); assert.equal(await page.locator('.tsk-file-chip').count(), 0);
      await page.setInputFiles('[data-comment-files]', [{ name: 'big.pdf', mimeType: 'application/pdf', buffer: Buffer.alloc(10485761) }]); assert.match(await page.locator('.tsk-field-error').textContent(), /أكبر من 10 ميجا/, tag + ': size limit');
      /* paste (Ctrl+V / long-press) and drag & drop on the whole screen */
      await page.focus('.tsk-box textarea');
      await page.evaluate(() => { const dt = new DataTransfer(); dt.items.add(new File(['x'], 'pasted.png', { type: 'image/png' })); document.querySelector('.tsk-box textarea').dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true })); });
      assert.equal(await page.locator('.tsk-file-chip').count(), 1, tag + ': pasted file → chip'); assert.match(await page.locator('.tsk-file-chip').first().textContent(), /pasted\.png/);
      const dragState = await page.evaluate(() => { const dt = new DataTransfer(); dt.items.add(new File(['x'], 'dropped.pdf', { type: 'application/pdf' })); const ev = (n, t) => new DragEvent(n, { dataTransfer: dt, bubbles: true, cancelable: true }); document.querySelector('[data-feed]').dispatchEvent(ev('dragenter'));
        const lit = [...document.querySelectorAll('.is-drop')].map(e => e.getAttribute('data-chat-box') !== null ? 'box' : e.className); document.querySelector('[data-feed]').dispatchEvent(ev('drop')); return { lit, after: document.querySelectorAll('.is-drop').length }; });
      assert.deepEqual(dragState.lit, ['box'], tag + ': only the writing box lights while dragging'); assert.equal(dragState.after, 0); assert.equal(await page.locator('.tsk-file-chip').count(), 2, tag + ': dropped file → chip');
      /* 10-file cap on the same list */
      await page.evaluate(() => { const dt = new DataTransfer(); for (let i = 0; i < 9; i++) dt.items.add(new File(['x'], 'f' + i + '.png', { type: 'image/png' })); const ta = document.querySelector('.tsk-box textarea'); ta.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true })); });
      assert.equal(await page.locator('.tsk-file-chip').count(), 10, tag + ': at most 10 files'); assert.match(await page.locator('.tsk-field-error').textContent(), /الحد الأقصى 10/);
      for (let i = 0; i < 9; i++) await page.click('.tsk-file-chip button'); /* keep 1 */
      /* «شخص تاني» + search, then send with the ➤ button: comment + 1 upload, addressed to the picked person */
      await page.click('.tsk-to-chip:has(input[value=other])'); assert.equal(await page.locator('[data-to-search]').isVisible(), true, tag + ': search shows with «شخص تاني»');
      await page.fill('[data-to-search]', 'شر'); assert.deepEqual(await page.locator('select[name=to_other] option').allTextContents(), ['شروق', 'شريف'], tag + ': search filters the people');
      await page.fill('[data-to-search]', 'شريف'); assert.equal(await page.locator('select[name=to_other]').inputValue(), 'a5');
      await page.fill('.tsk-box textarea', 'ده تعليق أول'); await page.click('.tsk-send');
      await page.waitForFunction(() => calls.some(c => c[0] === 'comment')); let c1 = await page.evaluate(() => calls.filter(c => c[0] === 'comment')[0]);
      assert.deepEqual(c1, ['comment', 't1', 'ده تعليق أول', 1, 'a5'], tag + ': ➤ sends text + 1 file to the picked person'); assert.equal(await page.evaluate(() => calls.filter(c => c[0] === 'upload').length), 1);
      await page.waitForFunction(() => document.querySelectorAll('[data-feed]>.tsk-msg').length === 3); assert.match(await page.locator('[data-feed]>.tsk-msg').last().textContent(), /ده تعليق أول/, tag + ': my comment is now the last bubble');
      /* Enter sends on desktop / Shift+Enter = new line (a phone's Enter is a new line) */
      await page.fill('.tsk-box textarea', 'سطر 1'); await page.press('.tsk-box textarea', 'Shift+Enter'); await page.type('.tsk-box textarea', 'سطر 2');
      assert.equal(await page.inputValue('.tsk-box textarea'), 'سطر 1\nسطر 2', tag + ': Shift+Enter = new line'); assert.equal(await page.evaluate(() => calls.filter(c => c[0] === 'comment').length), 1);
      if (width > 600) { await page.press('.tsk-box textarea', 'Enter'); await page.waitForFunction(() => calls.filter(c => c[0] === 'comment').length === 2); assert.equal(await page.evaluate(() => calls.filter(c => c[0] === 'comment')[1][2]), 'سطر 1\nسطر 2', tag + ': Enter sends'); }
      assert.equal(errors.length, 0, tag + ': no page errors / native dialogs: ' + errors.join('|'));
      if (process.env.SHOTS) await page.screenshot({ path: path.join(process.env.SHOTS, 'task-chat-' + (manager ? 'manager' : 'employee') + '-' + width + '.png') });
      /* ✕ closes the window */
      await page.click('.tsk-chat>header .tsk-x'); assert.equal(await page.locator('.tsk-chat').count(), 0, tag + ': ✕ closes');
      await page.close();
    }
    console.log('PASS task chat (manager + employee, 1280/390): header ✕ + ؟, status line, oldest→newest + grey status line, bubble sides/width, لـ + search, 📎/chips/limits, paste + drag&drop, Enter/Shift+Enter, ➤ send (comment + upload + addressed_to), ✕.');
  } finally { await browser.close(); server.close(); }
})().catch(e => { console.error(e); process.exit(1); });
