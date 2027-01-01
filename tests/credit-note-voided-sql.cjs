// ci:fast
// 20261218240000 J1 — no credit note on a voided service (finance audit 2026-12-18 #6). Real reception ↔ finance bridge on PGlite (the live
// setup of tests/reception-bridge.cjs up to its first live cash collection, + reception_finance_corrections). A normal credit note still
// files and posts; then «إلغاء خدمة اتدخلت بالغلط»: a credit note filed while the void waits → refused; after the void is approved → refused;
// a credit note already pending (filed before the guard) → its approval is refused and nothing is posted, the reject still works.
// Live dry-run body == migration body, the live rollback block == the rollback file, and the live check block runs here on this data
// (a real voided service → steps 02-03 run). Exact rollback.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const src=fs.readFileSync(path.join(__dirname,'reception-bridge.cjs'),'utf8');
const cut=src.indexOf('// A legacy inventory use');
assert(cut>0&&src.includes('await boot()'),'reception-bridge.cjs setup markers moved; update this test');
const prefix=src.slice(0,cut).replace('await boot()',"await boot(['reception_finance_corrections'])").replace("require('./helpers/reception-bridge.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception-bridge.cjs'))+')');
const ROOT=JSON.stringify(path.resolve(__dirname,'..'));
const body=`
const fs=require("fs"),path=require("path"),R=${ROOT},M=fs.readFileSync(path.join(R,'supabase/migrations/20261218240000_credit_note_voided.sql'),'utf8'),RB=fs.readFileSync(path.join(R,'supabase/rollbacks/20261218240000_credit_note_voided.rollback.sql'),'utf8');
const L=fs.readFileSync(path.join(R,'tests/credit-note-voided-live-rollback.sql'),'utf8');
assert.equal(L.split('-- >>> body >>>\\n')[1].split('\\n-- <<< body <<<')[0],M.split('\\nbegin;\\n')[1].split('\\ncommit;')[0],'live dry-run body == migration body');
assert.equal(L.split('-- >>> rollback >>>\\n')[1].split('\\n-- <<< rollback <<<')[0],RB.split('\\nbegin;\\n')[1].split('\\ncommit;')[0],'live rollback block == rollback file');
const q=(sql,args)=>owner(sql,args);
await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
const inv=s.invoices[0].id;const jn=async()=>+(await q("select count(*) n from clinic_reception.journal"))[0].n;
const hintOf=async f=>{try{await f();return null;}catch(e){return e.hint||('no hint: '+e.message);}};
// a normal credit note still works
await as(1);const cn1=(await cmd(live,'request',{kind:'credit_note',subject_id:inv,amount:10,reason:'خصم متفق عليه',evidence:'موافقة المدير'})).id;
await as(3);await cmd(live,'request_review',{id:cn1,approve:true,note:'موافق'});
assert.equal((await q('select status from clinic_reception.requests where id=$1',[cn1]))[0].status,'approved');
assert.ok((await q("select 1 from clinic_reception.journal where source like 'credit_note%' and source_id=$1",[cn1])).length>=1,'posted');
// the void: amount = patient share − what was already credited
await as(1);const sv=(await cmd(live,'request',{kind:'service_void',subject_id:inv,amount:0,reason:'الموظف دخل جلسة بدل كشف',evidence:'إفادة الطبيب'})).id;
const svAmt=+(await q('select amount from clinic_reception.requests where id=$1',[sv]))[0].amount;
// a credit note while the void waits → refused
assert.equal(await hintOf(()=>cmd(live,'request',{kind:'credit_note',subject_id:inv,amount:5,reason:'تاني',evidence:'مستند'})),'credit_note_voided');
// a credit note filed BEFORE the guard existed (legacy pending row)
await db.exec("set session_replication_role = replica");
const legacy=(await q("insert into clinic_reception.requests(workspace_id,kind,subject_id,amount,payload,reason,evidence,created_by) values($1,'credit_note',$2,5,'{}','قديم','قديم',$3) returning id",[live,inv,id(1)]))[0].id;
await db.exec("set session_replication_role = origin");
await as(3);await cmd(live,'request_review',{id:sv,approve:true,note:'الخدمة لم تقدم'});
assert.equal((await q('select o.status from clinic_reception.orders o join clinic_reception.invoices i on i.order_id=o.id where i.id=$1',[inv]))[0].status,'cancelled');
// after the void: a new credit note → refused; the legacy pending one → approval refused, nothing posted; reject works
await as(1);assert.equal(await hintOf(()=>cmd(live,'request',{kind:'credit_note',subject_id:inv,amount:5,reason:'تالت',evidence:'مستند'})),'credit_note_voided');
const j0=await jn();
await as(3);assert.equal(await hintOf(()=>cmd(live,'request_review',{id:legacy,approve:true,note:'موافق'})),'credit_note_voided');
assert.equal(await jn(),j0,'nothing posted');assert.equal((await q('select status from clinic_reception.requests where id=$1',[legacy]))[0].status,'pending');
await cmd(live,'request_review',{id:legacy,approve:false,note:'الخدمة اتلغت'});assert.equal((await q('select status from clinic_reception.requests where id=$1',[legacy]))[0].status,'rejected');
// total reversed = the patient share, once
const reversed=+(await q("select coalesce(sum(amount),0) n from clinic_reception.requests where subject_id=$1 and kind in ('credit_note','service_void') and status='approved'",[inv]))[0].n;
assert.equal(reversed,10+svAmt);
// ---- the LIVE dry-run check block, unchanged, on this data (before the apply)
await db.exec('reset role');await db.exec(RB);
const res=await db.exec(L.replace(/\\nrollback;\\s*$/,'\\n'));const rows=res[res.length-1].rows;await db.exec('rollback');
for(const r of rows)assert.equal(r.ok,true,r.step+' — '+r.detail);
assert.deepEqual(rows.map(r=>r.step.slice(0,2)),['01','02','03','04','05'],JSON.stringify(rows));
assert.match(rows[1].step,/refused/,'step 02 really ran on a voided service');
// ---- exact rollback
const st=async()=>(await q("select (select count(*) from pg_trigger where tgname in ('trg_000_credit_note_void_file','trg_credit_note_void_review'))::int t, to_regprocedure('clinic_reception.credit_note_void_guard()') is not null f"))[0];
assert.deepEqual(await st(),{t:0,f:false});await db.exec(M);assert.deepEqual(await st(),{t:2,f:true});await db.exec(RB);assert.deepEqual(await st(),{t:0,f:false});
await db.close();console.log('PASS credit note on a voided service (J1): normal credit note unchanged; filing refused while a void waits and after it; a legacy pending one cannot be approved (nothing posted), reject works; reversed once; live check block runs on a real void; exact rollback');
})().catch(e=>{console.error(e);process.exit(1);});`;
const file=path.join(require('os').tmpdir(),'credit-note-voided-run-'+process.pid+'.cjs');
fs.writeFileSync(file,prefix+body);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
