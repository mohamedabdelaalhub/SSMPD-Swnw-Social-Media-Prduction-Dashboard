// Bug (owner 2026-11-28): the accounting side rail didn't scroll to its last items and the floating «اسأل المساعد» button covered them.
// Real CSS (styles, header-v2, accounting-shell, staff-assistant) in a real browser at 1280 and 1024: the rail starts under the sticky top bar, scrolls to its very last item with room to spare,
// and the floating button never overlaps the rail. Optional: SHOT_DIR=<dir> saves a screenshot.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
(async()=>{const browser=await chromium.launch({args:['--no-sandbox']});try{for(const [width,height] of [[1280,720],[1024,700]]){
const page=await browser.newPage({viewport:{width,height}});
const items=Array.from({length:34},(_,i)=>'<button class="acs-i" data-i="'+i+'" type="button"><span class="acs-l">بند '+i+'</span></button>').join('');
await page.route('https://rail.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body><div class="app-shell"><header class="topbar"><div class="brand"><b>لوحة</b></div></header><main><div class="acs" style="padding:12px 20px"><aside class="acs-rail" data-acs-rail><div class="acs-g"><div>'+items+'</div></div></aside><div class="acs-main" style="height:2400px">محتوى</div></div></main></div><button class="sa-fab" data-sa-fab>✦ اسأل المساعد</button></body></html>'}));
await page.goto('https://rail.test/');for(const f of ['styles','header-v2','accounting-shell','staff-assistant'])await page.addStyleTag({content:fs.readFileSync('assets/css/'+f+'.css','utf8')});
// scroll the page as far as it goes, then the rail as far as it goes
await page.evaluate(()=>{window.scrollTo(0,document.body.scrollHeight);const r=document.querySelector('[data-acs-rail]');r.scrollTop=r.scrollHeight;});await page.waitForTimeout(150);
const m=await page.evaluate(()=>{const r=document.querySelector('[data-acs-rail]').getBoundingClientRect(),last=document.querySelector('[data-i="33"]').getBoundingClientRect(),f=document.querySelector('[data-sa-fab]').getBoundingClientRect(),t=document.querySelector('.topbar').getBoundingClientRect(),rail=document.querySelector('[data-acs-rail]');
 return {rt:r.top,rb:r.bottom,lb:last.bottom,lt:last.top,fl:f.left,fr:f.right,ft:f.top,fb:f.bottom,tb:t.bottom,vh:innerHeight,rl:r.left,rr:r.right,sh:rail.scrollHeight,ch:rail.clientHeight,st:rail.scrollTop};});
if(process.env.SHOT_DIR)await page.screenshot({path:process.env.SHOT_DIR+'/rail-'+width+'.png'});
assert.ok(m.rt>=m.tb-0.5,'rail starts below the sticky top bar ('+m.rt+' vs '+m.tb+')');
assert.ok(m.lb<=m.vh-8&&m.lb<=m.rb,'last item fully visible inside the viewport and the rail ('+m.lb+' / '+m.vh+')');
assert.ok(m.lt>=m.rt&&m.lt>=m.tb,'last item not under the top bar');
assert.ok(m.fr<=m.rl||m.fl>=m.rr||m.fb<=m.rt||m.ft>=m.rb,'floating button does not overlap the rail');
assert.ok(m.sh>m.ch&&m.st+m.ch>=m.sh-1,'the rail really scrolls to its end');
await page.close();}console.log('PASS rail scrolls to the last item under the top bar and the floating assistant button never covers it (1280/1024).');}finally{await browser.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
