// ci:fast
// «كمّل الناقص» on «جلسات ليزر من غير قراية عداد» (mig 20261212700000, owner 2026-12-11 «عايز الاجراءات اللي ممكن اعملها … علشان اصلح الناقص»,
// sample approved 2026-12-12). Reuses the reception setup of tests/execute-all-sql.cjs (live-like workspace, Candela «shots» device,
// 3 laser services in one visit), real server functions (PGlite):
//   * the reception member: no card rows, no «كله تمام», no fix unless asked;
//   * the manager: fix with the counter reading → only the device row changes (typed count kept), the last reading comes back;
//     a per-pulse service with a different count → ONE «في غلطة» report (kind price) and no undo; wrong numbers / no reason refused;
//     «كله تمام ✓» + undo; «اطلب من» → one open ask, the employee sees ONLY that session and fixes it (ask done, bell notice read);
//     the employee may undo their own fix;
//   * rollback: the report / last reading go back to the 20261127300000 bodies, the actions are dropped.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const src=fs.readFileSync(path.join(__dirname,'execute-all-sql.cjs'),'utf8');const cut=src.indexOf(' await as(3);\n // ---- single «تنفيذ»: clear messages');
assert(cut>0,'execute-all-sql.cjs markers moved; update this test');
const body=`
 let cur=3;const as2=async n=>{cur=n;await as(n);};const qr=async(sql,a)=>{const r=await q(sql,a);await as(cur);return r;};
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/migrations/20261127300000_no_meter_pulses.sql','utf8'));
 await db.exec("create table if not exists clinic_reception.laser_pulse_services(service_code text primary key); insert into clinic_reception.laser_pulse_services values('LZ-BK') on conflict do nothing");
 // the accounts' «في غلطة» is another module: a stand-in that records the call (and refuses a second open report on the same visit)
 await db.exec(\`create table public.t_reports(id uuid primary key default gen_random_uuid(), p jsonb);
  create function public.clinic_finance_corrections(p_action text, p_payload jsonb default '{}', p_token uuid default null) returns jsonb language plpgsql security definer as $f$
  declare i uuid; begin
    if p_action <> 'report' then raise exception 'unexpected'; end if;
    if exists (select 1 from public.t_reports where p->>'appointment_id' = p_payload->>'appointment_id') then raise exception 'فيه بلاغ مفتوح بنفس النوع على الزيارة دي — الحسابات شغالة عليه'; end if;
    insert into public.t_reports(p) values (p_payload) returning id into i; return jsonb_build_object('id', i, 'status', 'open'); end $f$;
  grant execute on function public.clinic_finance_corrections(text, jsonb, uuid) to authenticated;\`);
 const F=fs.readFileSync('supabase/migrations/20261212700000_no_meter_fix_actions.sql','utf8');await db.exec(F);
 await assert.rejects(()=>db.exec(F),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 await as2(3);
 const one=(o,n)=>cmd('execute',{id:o.id,device_id:dev,minutes:5,materials:[],no_meter:true,pulses:n});
 await one(oBK,420);await one(oSH,62);await one(oAX,62);
 const act=(a,p)=>rpc('clinic_reception_no_meter_review',{p_workspace:w,p_action:a,p_payload:p});
 const use=async o=>(await qr("select meter_before::float b,meter_after::float a,no_meter_pulses::float t,no_meter_evidence e from clinic_reception.device_uses where order_id=$1",[o.id]))[0];
 const last=async()=>(await rpc('clinic_reception_device_last_reading',{p_workspace:w,p_device:dev})).meter_after;
 // ---- the reception member: nothing to see, nothing to do
 let rep=await rpc('clinic_reception_no_meter_sessions',{p_workspace:w});assert.equal(rep.allowed,false);assert.deepEqual(rep.asked,[]);assert.deepEqual(rep.rows,[]);
 await assert.rejects(()=>act('ok',{order_id:oSH.id}),/مش مسموح/);
 await assert.rejects(()=>act('fix',{order_id:oSH.id,mode:'count',pulses:60,reason:'غلط في الكتابة'}),/مش مسموح/);
 await assert.rejects(()=>act('ask',{order_id:oSH.id}),/مش مسموح/);
 // ---- the manager
 await as2(1);rep=await rpc('clinic_reception_no_meter_sessions',{p_workspace:w});assert.equal(rep.allowed,true);assert.equal(rep.rows.length,3);
 const bk=rep.rows.find(r=>r.order_id===oBK.id);assert.equal(bk.per_pulse,true);assert.equal(bk.review,null);assert.equal(bk.ask,null);assert.equal(+bk.pulses,420);
 assert(bk.appointment_id&&bk.visit_id&&bk.by_id===id(3),'row carries the visit and the employee');
 assert.equal(rep.rows.find(r=>r.order_id===oSH.id).per_pulse,false);
 await assert.rejects(()=>act('fix',{order_id:oBK.id,mode:'meter',meter_before:5000,meter_after:5000,reason:'قريت العداد'}),/أكبر من قبلها/);
 await assert.rejects(()=>act('fix',{order_id:oBK.id,mode:'meter',meter_before:'x',meter_after:5300,reason:'قريت العداد'}),/أرقام/);
 await assert.rejects(()=>act('fix',{order_id:oBK.id,mode:'count',pulses:0,reason:'قريت العداد'}),/أكبر من صفر/);
 await assert.rejects(()=>act('fix',{order_id:oBK.id,mode:'meter',meter_before:5000,meter_after:5300,reason:' '}),/اكتب السبب/);
 await assert.rejects(()=>act('fix',{order_id:oBK.id,meter_before:5000,meter_after:5300,reason:'قريت العداد'}),/اختار/);
 await assert.rejects(()=>act('fix',{order_id:'00000000-0000-4000-8000-000000000999',mode:'count',pulses:5,reason:'قريت العداد'}),/مش موجودة/);
 assert.equal(await last(),null,'no real reading yet');
 let r=await act('fix',{order_id:oBK.id,mode:'meter',meter_before:5000,meter_after:5300,reason:'قريت العداد من الجهاز'});
 assert.equal(+r.pulses,300);assert.equal(+r.typed,420);assert.equal(r.rows[0].per_pulse,true);assert.equal(r.reports,1,'per-pulse + different count → «في غلطة»');
 assert.deepEqual(await use(oBK),{b:5000,a:5300,t:420,e:null},'only the device row: the real reading, typed count kept');
 const reports=await qr("select p from public.t_reports");assert.equal(reports.length,1);assert.equal(reports[0].p.kind,'price');
 assert.match(reports[0].p.description,/على 1 نبضة.*300 نبضة.*قريت العداد من الجهاز/);assert.equal(reports[0].p.appointment_id,bk.appointment_id);
 assert.equal(+(await qr("select quantity from clinic_reception.orders where id=$1",[oBK.id]))[0].quantity,1,'the invoice quantity is not touched');
 assert.equal(+(await last()),5300,'a fixed real reading is the last reading again');
 assert.equal(r.rows[0].review.status,'fixed');assert.equal(r.rows[0].review.report,true);
 await assert.rejects(()=>act('fix',{order_id:oBK.id,mode:'count',pulses:10,reason:'تاني'}),/اتراجعت قبل كده/);
 await assert.rejects(()=>act('undo',{order_id:oBK.id}),/وصل الحسابات/);
 assert.equal((await qr("select count(*)::int n from clinic_reception.audit where action='no_meter_fix' and entity_id=$1",[oBK.id]))[0].n,1,'audited');
 // «كله تمام ✓» + undo
 r=await act('ok',{order_id:oSH.id});assert.equal(r.rows[0].review.status,'ok');assert.deepEqual(await use(oSH),{b:0,a:62,t:62,e:null});
 await assert.rejects(()=>act('ok',{order_id:oSH.id}),/اتراجعت قبل كده/);
 r=await act('undo',{order_id:oSH.id});assert.equal(r.rows[0].review,null);
 // «اطلب من» on a session of two services (same visit, same device)
 const grp=[oSH.id,oAX.id];
 await assert.rejects(()=>act('ask',{order_ids:[oSH.id,oBK.id]}),/اتراجعت قبل كده/);
 r=await act('ask',{order_ids:grp});assert.equal(r.rows.length,2);assert(r.rows.every(x=>x.ask&&x.ask.to_id===id(3)));
 await assert.rejects(()=>act('ask',{order_ids:grp}),/اتطلب من الموظف/);
 // ---- the asked employee: only that session, fix only
 await as2(3);rep=await rpc('clinic_reception_no_meter_sessions',{p_workspace:w});assert.equal(rep.allowed,false);assert.deepEqual(rep.rows,[]);
 assert.deepEqual(rep.asked.map(x=>x.order_id).sort(),grp.slice().sort());
 let feed=(await qr("select clinic_reception.no_meter_ask_feed() f"))[0].f;assert.equal(feed.length,1,'one bell notice for the session');
 assert.equal(feed[0].type,'tab');assert.equal(feed[0].id,'reception_services');assert.equal(feed[0].read,false);assert.match(feed[0].message,/طالب منك تكمّل قراية العداد/);
 await assert.rejects(()=>act('ok',{order_ids:grp}),/مش مسموح/);
 await assert.rejects(()=>act('fix',{order_id:oBK.id,mode:'count',pulses:60,reason:'غلط'}),/مش مسموح|اتراجعت/);
 r=await act('fix',{order_ids:grp,mode:'meter',meter_before:6000,meter_after:6130,reason:'راجعت سجل الجهاز'});assert.equal(+r.pulses,130);assert.equal(r.reports,0,'per session: no report');
 assert.deepEqual(await use(oSH),{b:6000,a:6065,t:62,e:null});assert.deepEqual(await use(oAX),{b:6065,a:6130,t:62,e:null},'shared like the employee shared it, counter chained');
 assert.equal(+(await last()),6130,'the session is the last real reading');
 rep=await rpc('clinic_reception_no_meter_sessions',{p_workspace:w});assert.deepEqual(rep.asked,[]);
 feed=(await qr("select clinic_reception.no_meter_ask_feed() f"))[0].f;assert.equal(feed[0].read,true,'done ask reads as read');
 r=await act('undo',{order_ids:grp});assert.deepEqual(await use(oSH),{b:0,a:62,t:62,e:null},'own undo restores the device rows');assert.deepEqual(await use(oAX),{b:0,a:62,t:62,e:null});
 assert.equal(+(await last()),5300);
 await as2(1);rep=await rpc('clinic_reception_no_meter_sessions',{p_workspace:w});assert.equal(rep.rows.find(x=>x.order_id===oAX.id).ask,null,'the ask stays done');
 // count only on the two-service session: not a reading
 r=await act('fix',{order_ids:grp,mode:'count',pulses:100,reason:'العدد من دفتر الجهاز'});assert.deepEqual(await use(oSH),{b:0,a:50,t:62,e:null});assert.deepEqual(await use(oAX),{b:50,a:100,t:62,e:null});
 assert.equal(+(await last()),5300,'a count-only fix is not a reading');
 // ---- rollback
 await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261212700000_no_meter_fix_actions.rollback.sql','utf8'));
 assert.equal((await db.query("select to_regprocedure('public.clinic_reception_no_meter_review(uuid,text,jsonb)') f")).rows[0].f,null);
 assert.equal((await db.query("select to_regclass('clinic_reception.no_meter_reviews') t")).rows[0].t,null);
 await as2(1);rep=await rpc('clinic_reception_no_meter_sessions',{p_workspace:w});assert.equal(rep.rows.length,3);assert.equal('review' in rep.rows[0],false,'old report body back');
 assert.equal(await last(),null,'old last reading body back (no_meter rows ignored)');
 await db.close();console.log('PASS no-meter fix actions SQL (reception member, manager, asked employee; real functions): reception sees and does nothing; fix with the counter reading changes only the device row (typed count kept), the last reading returns; per-pulse + different count → one «في غلطة» report, invoice untouched, no undo; wrong numbers / no reason refused; «كله تمام ✓» + undo; «اطلب من» → one open ask + bell notice, the employee sees only that session, fixes it, may undo own fix; rollback restores the previous bodies.');
})().catch(e=>{console.error(e);process.exit(1);});`;
// the live dry-run carries the exact migration body
{ const L=fs.readFileSync('tests/no-meter-fix-actions-live-rollback.sql','utf8'),M=fs.readFileSync('supabase/migrations/20261212700000_no_meter_fix_actions.sql','utf8');
  assert.equal(L.slice(L.indexOf('-- >>> body >>>\n')+16,L.indexOf('\n-- <<< body <<<')).trim(),M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('\ncommit;')).trim(),'live dry-run carries the exact migration body');
  assert.match(L.trim(),/rollback;$/); }
const file=path.join(require('os').tmpdir(),'nmf-'+process.pid+'.cjs');
fs.writeFileSync(file,src.slice(0,cut).replace("require('./helpers/reception.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception.cjs'))+')')+body);
try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
