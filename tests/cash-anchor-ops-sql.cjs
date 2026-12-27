// ci:fast
// docs/ops/2026-12-18-cash-anchor-close-event.sql (staff request #4): a hand-made close left close_event_no NULL on the register's last
// closed shift → cash_limit of the next shift on that register = 0. The op fills it (same rule as the 20261017004849 backfill), the undo
// restores it exactly; the live dry-run block runs here whole.
const boot=require('./helpers/clinic-finance.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const {db}=await boot();
try{
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 await db.exec('reset role');await db.exec(mig('20261208920000'));
 await db.exec("alter table clinic_finance.registers add column if not exists treasury_kind text not null default 'collection'");await db.exec('alter table clinic_finance.shifts add column if not exists ended_at timestamptz, add column if not exists is_main boolean not null default false');
 const q=async(s,a)=>(await db.query(s,a)).rows;
 const reg=(await q("select id from clinic_finance.registers limit 1"))[0]||null;
 let rid=reg&&reg.id;const adm=(await q("select id from admins limit 1"))[0].id;
 await db.exec("set session_replication_role = replica");
 if(!rid){rid=(await q("insert into clinic_finance.registers(name,treasury_kind,petty_limit,created_by) values('خزينة اختبار','collection',0,$1) returning id",[adm]))[0].id;}
 const sh=async(o)=>(await q(`insert into clinic_finance.shifts(register_id,cashier_id,token,status,opened_at,closed_at,counted,close_event_no,opening_book) values($1,$2,gen_random_uuid(),$3,$4,$5,$6,$7,0) returning id`,[rid,adm,o.status,o.opened,o.closed,o.counted,o.cen]))[0].id;
 const line=async(shift,amt,at)=>{const e=(await q("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by,created_at) values('fixture',gen_random_uuid(),'x',$1,$2,$3) returning id",[shift,adm,at]))[0].id;
   await q("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,amt]);};
 // older closed shift (normal close, anchor set), then last night's hand-made close (counted 0, close_event_no NULL), then today's shift with 600
 const s0=await sh({status:'reviewed',opened:'2026-12-16T08:00Z',closed:'2026-12-16T20:00Z',counted:0,cen:null});await line(s0,100,'2026-12-16T09:00Z');
 await db.exec("set session_replication_role = origin");
 await q("update clinic_finance.shifts set close_event_no=(select max(event_no) from clinic_finance.entries) where id=$1",[s0]);
 await db.exec("set session_replication_role = replica");
 const s1=await sh({status:'reviewed',opened:'2026-12-17T08:00Z',closed:'2026-12-17T23:40Z',counted:0,cen:null});
 const s2=await sh({status:'open',opened:'2026-12-18T12:14Z',closed:null,counted:null,cen:null});await line(s2,600,'2026-12-18T13:00Z');
 await db.exec("set session_replication_role = origin");
 const lim=async s=>Number((await q('select clinic_finance.cash_limit($1) l',[s]))[0].l);
 assert.equal(await lim(s2),0,'reproduces the live bug: 600 booked, limit 0');
 // the live dry-run block, whole (its final rollback replaced so results can be read)
 const T=fs.readFileSync('tests/cash-anchor-ops-live-rollback.sql','utf8');
 const A=fs.readFileSync('docs/ops/2026-12-18-cash-anchor-close-event.sql','utf8');assert.ok(T.includes(A.split('\nbegin;\n')[1].split('\ncommit;')[0]),'live block carries the op body');
 await db.exec(T.replace(/\nselect step, ok, detail from _r order by n;\s*rollback;\s*$/,'\n'));
 const res=(await q('select step, ok, detail from _r order by n'));await db.exec('rollback');
 for(const r of res)assert.ok(r.ok,r.step+': '+r.detail);assert.equal(res.length,5,JSON.stringify(res));
 {const d=res.find(r=>r.step.startsWith('03')).detail;assert.match(d,/: 0(\.00)? → 600/,'limit 0 → 600 in the dry-run: '+d);}
 // the real op, then the undo
 await db.exec(A);assert.equal(await lim(s2),600,'fixed');
 assert.equal(Number((await q('select close_event_no c from clinic_finance.shifts where id=$1',[s1]))[0].c),Number((await q("select max(event_no) m from clinic_finance.entries where created_at<='2026-12-17T23:40Z'"))[0].m));
 await db.exec(A);assert.equal(Number((await q('select count(*) n from clinic_finance.ops_cash_anchor_20261218'))[0].n),1,'second run: nothing new');
 await db.exec(fs.readFileSync('docs/ops/2026-12-18-cash-anchor-close-event-undo.sql','utf8'));
 assert.equal((await q('select close_event_no c from clinic_finance.shifts where id=$1',[s1]))[0].c,null,'undo exact');assert.equal(await lim(s2),0);
 console.log('PASS cash anchor ops: NULL close_event_no reproduces limit 0, the op fills it (600 available), second run no-op, exact undo, live block 5/5');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
