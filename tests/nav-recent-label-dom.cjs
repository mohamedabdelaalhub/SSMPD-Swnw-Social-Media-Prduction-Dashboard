// ci:fast
// «الأكثر استخدامًا» tile name (owner 2026-12-13 «ليه مكتوب الحسابات2»): the name is the menu item's own text only — a counter another file
// appends to the item (finance-doctor-accounts.js <span data-da-badge>2</span> = «2 طبيب ملهمش عقد», or a .nav-badge) is never glued to it;
// when there is one it shows as a small badge on the tile with its meaning in the label. The live markup has the i18n comment before the text.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const dom=new JSDOM('<button id="user-menu-btn">القائمة</button><div class="user-dropdown" id="user-dropdown"><div class="mm-name">محمد</div><div class="mm-role">مدير مالي</div><div class="ud-items">'+
 '<button class="ud-item" data-goto="home">الرئيسية الشخصية</button><button class="ud-item" data-goto="tasks">المهام</button>'+
 '<button class="ud-item" data-goto="accounting"> <!--ssmpd-i18n:x-->الحسابات</button><button class="ud-item" data-goto="review">إدارة المحتوى</button></div><button class="mm-logout">خروج</button></div>',{url:'https://test.invalid',runScripts:'outside-only'}),w=dom.window,d=w.document;
w.SSMPDAuth={currentAdmin:{id:'a1'}};w.matchMedia=()=>({matches:true});
for(const f of ['section-icons','navigation-ui'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
w.localStorage.setItem('ssmpd_nav_recent_a1',JSON.stringify(['accounting','tasks','review']));
w.SSMPDNavigationUI.mount();
// the doctor-accounts badge, exactly as finance-doctor-accounts.js paints it
const acc=d.querySelector('.ud-items [data-goto="accounting"]'),b=d.createElement('span');b.setAttribute('data-da-badge','');b.title='2 طبيب في الموارد البشرية ملهمش عقد';b.textContent='2';acc.appendChild(b);
w.SSMPDNavigationUI.setAttention({review:'3 اعتماد'});
d.getElementById('user-menu-btn').click();
const tile=t=>d.querySelector('[data-recent="'+t+'"]');
assert.ok(tile('accounting'),'accounting tile shown');
assert.equal(tile('accounting').querySelector('span:not(.nav-ic)').textContent,'الحسابات','name has no counter glued to it (was «الحسابات2»)');
assert.equal(tile('accounting').querySelector('.nav-recent-badge').textContent,'2','counter as a badge');
assert.match(tile('accounting').getAttribute('aria-label'),/الحسابات — 2 طبيب في الموارد البشرية ملهمش عقد/,'badge meaning in the label');
assert.equal(tile('review').querySelector('span:not(.nav-ic)').textContent,'إدارة المحتوى');assert.equal(tile('review').querySelector('.nav-recent-badge').textContent,'3');
assert.equal(tile('tasks').querySelector('span:not(.nav-ic)').textContent,'المهام');assert.ok(!tile('tasks').querySelector('.nav-recent-badge'),'no badge without a counter');
assert.ok(!/\d/.test([...d.querySelectorAll('.nav-recent-btn span:not(.nav-ic)')].map(s=>s.textContent).join('')),'no digits in any tile name');
console.log('nav-recent-label-dom: ok');
