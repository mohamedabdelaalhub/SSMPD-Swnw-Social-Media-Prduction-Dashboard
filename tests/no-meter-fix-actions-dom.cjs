// ci:fast
// «كمّل الناقص» card + window (mig 20261212700000, owner 2026-12-11 «عايز الاجراءات اللي ممكن اعملها في الحالة دي علشان اصلح الناقص»,
// sample approved 2026-12-12) — the real reception screen + real server functions (PGlite), live mode, rules 9 / 10:
// reuses the setup of tests/no-meter-pulses-dom.cjs (Candela session «بيكيني» alone + «شارب»/«تحت الإبط» with «تنفيذ الكل», all without a reading),
//   * reception member (not asked): no card;
//   * manager: one small card per SESSION (2 sessions, 3 services); «كمّل الناقص» window: ✕ and Esc close it, empty numbers refused,
//     live calc (equal → «مطابق», different per-pulse → «طلبات مستنية موافقتك»), saved → toast, the session moves to «اللي اتراجعت»
//     with the accounts note and no undo; «كله تمام ✓» + toast «تراجع» brings it back; «اطلب من» → «اتطلب من», no second ask;
//     «الصورة» opens a signed link; «اللي اتراجعت» opens / closes;
//   * the asked employee: «مطلوب منك…», only «كمّل الناقص»; count-only fix saves and the card goes away;
//   * manager again: «تراجع» on the employee's fix brings the session back.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const src=fs.readFileSync(path.join(__dirname,'no-meter-pulses-dom.cjs'),'utf8');const cut=src.indexOf(' // ---- report card: reception');
assert(cut>0,'no-meter-pulses-dom.cjs markers moved; update this test');
const body=`
 await db.exec('reset role');
 await db.exec("create table if not exists clinic_reception.laser_pulse_services(service_code text primary key); insert into clinic_reception.laser_pulse_services values('LZ-BK') on conflict do nothing");
 await db.exec(\`create table public.t_reports(id uuid primary key default gen_random_uuid(), p jsonb);
  create function public.clinic_finance_corrections(p_action text, p_payload jsonb default '{}', p_token uuid default null) returns jsonb language plpgsql security definer as $f$
  declare i uuid; begin insert into public.t_reports(p) values (p_payload) returning id into i; return jsonb_build_object('id', i, 'status', 'open'); end $f$;
  grant execute on function public.clinic_finance_corrections(text, jsonb, uuid) to authenticated;\`);
 await db.exec(fs.readFileSync('supabase/migrations/20261212700000_no_meter_fix_actions.sql','utf8'));
 await db.exec("update clinic_reception.device_uses set no_meter_evidence='u1/laser-1.jpg' where order_id='"+oBK.id+"'");
 const opened=[];w.open=u=>{opened.push(u);};
 w.SSMPDDb.client.storage={from:()=>({createSignedUrl:p=>Promise.resolve({data:{signedUrl:'https://files.test/'+p},error:null}),upload:()=>Promise.resolve({error:null})})};
 const host=q('#root'),C=()=>q('[data-no-meter-card]'),sess=()=>[...C().querySelectorAll('[data-nm-list] [data-nm-session]')],fx=()=>q('[data-nm-fx]');
 const inS=(s,sel)=>{const b=s.querySelector(sel);assert(b,'missing '+sel+' in '+s.textContent.slice(0,120));return b;};
 const bySv=t=>sess().find(s=>s.textContent.includes(t));
 const fill=(sel,v)=>{const el=fx().querySelector(sel);assert(el,sel);el.value=v;el.dispatchEvent(new w.Event('input',{bubbles:true}));};
 // ---- reception member, not asked: nothing
 await as(3);assert.equal(await w.SSMPDNoMeter.card(host,ctx),null,'reception member: no card');assert(!C());
 // ---- manager
 await as(1);w.SSMPDAuth.currentAdmin={id:id(1),role:'super_admin'};
 await w.SSMPDNoMeter.card(host,ctx);assert(C(),'manager card');
 assert.equal(sess().length,2,'two sessions');assert.equal(C().querySelectorAll('[data-no-meter-row]').length,3,'three services');
 assert.match(C().textContent,/2 جلسات محتاجة مراجعة/);
 const bk=bySv('بيكيني');assert.match(bk.textContent,/300[\\s\\S]*ناقص:[\\s\\S]*قراية العداد/);assert(!/صورة الجهاز/.test(bk.querySelector('.rnm-miss').textContent),'photo not missing');
 assert(inS(bk,'[data-nm-ask]').textContent.includes('اطلب من'));
 // «الصورة» → signed link
 inS(bk,'[data-no-meter-photo]').click();await wait(()=>opened.length===1,'photo');assert.equal(opened[0],'https://files.test/u1/laser-1.jpg');
 // window: ✕, Esc, validation, calc, save
 inS(bk,'[data-nm-fix]').click();assert(fx()&&fx().querySelector('[role="dialog"]'),'window');fx().querySelector('[data-nm-fx-close]').click();assert(!fx(),'✕ closes');
 inS(bySv('بيكيني'),'[data-nm-fix]').click();w.document.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));assert(!fx(),'Esc closes');
 inS(bySv('بيكيني'),'[data-nm-fix]').click();assert.match(fx().querySelector('[data-nm-calc]').textContent,/الموظف كتب 300 نبضة/);
 fx().querySelector('[data-nm-save]').click();await new Promise(r=>setTimeout(r,20));assert.match(fx().querySelector('[data-nm-err]').textContent,/اكتب العداد قبل الجلسة وبعدها/);
 fill('[name="meter_before"]','5000');fill('[name="meter_after"]','5300');assert(fx().querySelector('[data-nm-calc]').classList.contains('is-g'));assert.match(fx().querySelector('[data-nm-calc]').textContent,/مطابق/);
 fill('[name="meter_after"]','5350');assert.match(fx().querySelector('[data-nm-calc]').textContent,/فرق \\+50[\\s\\S]*طلبات مستنية موافقتك/);
 fx().querySelector('[data-nm-save]').click();await new Promise(r=>setTimeout(r,20));assert.match(fx().querySelector('[data-nm-err]').textContent,/اكتب السبب/);
 fill('[name="reason"]','قريت العداد من سجل الجهاز');fx().querySelector('[data-nm-save]').click();
 await wait(()=>!fx()&&C()&&sess().length===1,'fixed');
 assert.match(q('[data-nm-toast]').textContent,/اتصلّحت الجلسة: 350 نبضة · الفاتورة راحت للحسابات/);assert(!q('[data-nm-toast] [data-nm-toast-undo]'),'no undo when reported');
 await db.exec('reset role');assert.equal((await db.query('select count(*)::int n from public.t_reports')).rows[0].n,1,'one report');await as(1);
 const more=C().querySelector('[data-nm-more]');assert.match(more.textContent,/اللي اتراجعت \\(1\\)/);assert(C().querySelector('[data-nm-old]').hidden);more.click();assert(!C().querySelector('[data-nm-old]').hidden,'opens');
 assert.match(C().querySelector('[data-nm-old]').textContent,/اتصلّحت بقراية العداد: 350 نبضة · راحت للحسابات/);assert(!C().querySelector('[data-nm-old] [data-nm-undo]'),'no undo on a reported fix');
 C().querySelector('[data-nm-more]').click();assert(C().querySelector('[data-nm-old]').hidden,'closes');
 // «كله تمام ✓» + toast undo
 inS(bySv('شارب'),'[data-nm-ok]').click();await wait(()=>sess().length===0,'ok');assert.match(C().textContent,/كل الجلسات اتراجعت ✓/);
 q('[data-nm-toast] [data-nm-toast-undo]').click();await wait(()=>C()&&sess().length===1,'undo from toast');
 // «اطلب من»
 inS(bySv('شارب'),'[data-nm-ask]').click();await wait(()=>C()&&/اتطلب من/.test(bySv('شارب').textContent),'asked');
 assert.match(q('[data-nm-toast]').textContent,/اتبعت لـ .* في الإشعارات/);assert(!bySv('شارب').querySelector('[data-nm-ask]'),'no second ask');
 // ---- the asked employee
 await as(3);w.SSMPDAuth.currentAdmin={id:id(3),role:'reception'};
 await w.SSMPDNoMeter.card(host,ctx);assert(C(),'employee card');assert.match(C().textContent,/مطلوب منك تكمّل قراية العداد/);
 assert.equal(sess().length,1);const es=sess()[0];assert(es.querySelector('[data-nm-fix]'));assert(!es.querySelector('[data-nm-ok]')&&!es.querySelector('[data-nm-ask]'),'only «كمّل الناقص»');
 es.querySelector('[data-nm-fix]').click();fx().querySelector('[data-nm-mode="count"]').click();assert(fx().querySelector('[data-nm-w="meter"]').hidden&&!fx().querySelector('[data-nm-w="count"]').hidden,'count mode');
 fill('[name="pulses"]','100');fill('[name="reason"]','عديت من دفتر الجهاز');fx().querySelector('[data-nm-save]').click();
 await wait(()=>!fx()&&!C(),'employee fixed, card gone');
 // ---- manager: undo the employee's fix from «اللي اتراجعت»
 await as(1);w.SSMPDAuth.currentAdmin={id:id(1),role:'super_admin'};await w.SSMPDNoMeter.card(host,ctx);
 assert.equal(sess().length,0);C().querySelector('[data-nm-more]').click();const u2=[...C().querySelectorAll('[data-nm-old] [data-nm-session]')].find(x=>/اتصلّح العدد: 100 نبضة/.test(x.textContent));
 assert(u2,'employee fix listed');u2.querySelector('[data-nm-undo]').click();await wait(()=>C()&&sess().length===1,'undo');
 click('[data-no-meter-card] [data-no-meter-close]');assert(!C(),'✕ hides');
 assert.deepEqual(errors,[]);await db.close();console.log('PASS no-meter fix actions DOM (real server functions): reception member no card; manager sees 2 sessions / 3 services; «الصورة» signed link; «كمّل الناقص» ✕ / Esc / validation / live calc / save → report, toast, «اللي اتراجعت» opens/closes, no undo on reported; «كله تمام ✓» + toast undo; «اطلب من» once; asked employee sees only «كمّل الناقص» and fixes by count; manager undoes it; ✕ hides.');
})().catch(e=>{console.error(e);process.exit(1);});
`;
const file=path.join(require('os').tmpdir(),'nmfd-'+process.pid+'.cjs');
fs.writeFileSync(file,src.slice(0,cut).replace("require('./helpers/reception.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception.cjs'))+')')+body);
try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
