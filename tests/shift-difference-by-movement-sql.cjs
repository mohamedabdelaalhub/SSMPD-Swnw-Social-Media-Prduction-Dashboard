// ci:fast
// 20270104150000: the difference of a shift takes the movements that were in the book when the count was saved, by their number. Before, the platform money that left in the
// same call as the count (same time) and a collection saved while the count waited (later time) were left out, and the amount was put on the cashier.
const assert=require('node:assert/strict'),{make,def,mig,rollback,id}=require('./helpers/round-two-db.cjs');
const M='shift_difference_by_movement';
(async()=>{const {db,val,fns,file}=await make(`
 create table clinic_finance.registers(id uuid primary key,treasury_kind text); insert into clinic_finance.registers values('${id(2)}','collection'),('${id(3)}','main');
 create table clinic_finance.shifts(id uuid primary key,register_id uuid,status text default 'open',is_main boolean default false,end_counted numeric,ended_at timestamptz,closed_at timestamptz,note text);
 create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),source text,shift_id uuid,created_at timestamptz not null default now(),event_no bigint generated always as identity);
 create table clinic_finance.lines(entry_id uuid,account text,debit numeric,credit numeric); create table clinic_finance.cash_cases(shift_id uuid unique,difference numeric);
 create table clinic_finance.cash_accounts(code text primary key); insert into clinic_finance.cash_accounts values('1111');
 create function clinic_finance.move(p_shift uuid,p_amount numeric,p_at timestamptz default now()) returns void language plpgsql as $$declare e uuid;begin insert into clinic_finance.entries(source,shift_id,created_at) values('x',p_shift,p_at) returning id into e;
  insert into clinic_finance.lines values(e,'1111',greatest(p_amount,0),greatest(-p_amount,0)),(e,'4',greatest(-p_amount,0),greatest(p_amount,0));end$$;
 ${def('clinic_finance.is_cash_account','clinic_finance.shift_own_difference','clinic_finance.cash_case_new_difference')}
 revoke all on function clinic_finance.shift_own_difference(uuid),clinic_finance.cash_case_new_difference() from public;
 create trigger cash_case_new_difference before insert on clinic_finance.cash_cases for each row execute function clinic_finance.cash_case_new_difference();`);
 let n=100;const shift=async(reg=2)=>{const s=id(++n);await db.query('insert into clinic_finance.shifts(id,register_id) values($1,$2)',[s,id(reg)]);return s;};
 const own=s=>val('select clinic_finance.shift_own_difference($1)::float v',[s]),move=(s,a,at)=>db.query('select clinic_finance.move($1,$2'+(at?','+at:'')+')',[s,a]),end=(s,c,at='now()')=>db.query('update clinic_finance.shifts set ended_at='+at+',end_counted=$2 where id=$1',[s,c]);
 const open=async s=>{await db.query('insert into clinic_finance.cash_cases values($1,-10)',[s]);return val('select difference::float from clinic_finance.cash_cases where shift_id=$1',[s]);};
 // 400 in the drawer; in ONE transaction the platform share 100 leaves and the count is saved
 const together=async counted=>{const s=await shift();await move(s,400,"now()-interval '1 hour'");await db.exec(`begin; select clinic_finance.move('${s}',-100); update clinic_finance.shifts set ended_at=now(),end_counted=${counted} where id='${s}'; commit`);return s;};
 const race=async()=>{const s=await shift();await move(s,400,"now()-interval '1 hour'");await move(s,400,"now()+interval '2 seconds'");await end(s,790);return s;};   // saved before the count, stamped after it began
 const oldShort=await together(290);assert.equal(await own(oldShort),-110,'the fault: 10 short is written as 110');assert.equal(await own(await together(400)),0,'the fault: 100 over has no case');assert.equal(await own(await race()),390,'the fault: a collection of the same moment');
 const t0=await fns();await file(mig(M));await assert.rejects(()=>file(mig(M)));
 let s=await together(290);assert.equal(await own(s),-10);assert.equal(await open(s),-10);assert.equal(await own(await together(400)),100);s=await together(300);assert.equal(await own(s),0);assert.equal(await open(s),undefined,'matched: no case');assert.equal(await own(await race()),-10);
 // the hand-in itself is posted after the end, at the very same time: still outside; so is what comes later
 s=await shift();await move(s,500,"now()-interval '1 hour'");await db.exec(`begin; update clinic_finance.shifts set ended_at=now(),end_counted=480 where id='${s}'; select clinic_finance.move('${s}',-480); commit`);await move(s,30);assert.equal(await own(s),-20);
 await db.query("update clinic_finance.shifts set end_counted=470,note='x' where id=$1",[s]);assert.equal(await own(s),-30,'what arrived becomes the count, the book stays');
 // taken back and ended again: a new number
 await db.query('update clinic_finance.shifts set ended_at=null,end_counted=null where id=$1',[s]);assert.equal(await own(s),null);assert.equal(await val('select end_event_no from clinic_finance.shifts where id=$1',[s]),null);await end(s,50);assert.equal(await own(s),0);
 // a shift that ended before this file, and the main safe: as they were
 assert.equal(await own(oldShort),-110);s=await shift(3);await move(s,10);await end(s,0);assert.equal(await own(s),null);
 const t1=await fns();for(const x of t0)assert.equal(t1.find(y=>y.f===x.f).a,x.a,'grants kept '+x.f);assert(!/=X/.test(t1.find(x=>x.f.includes('shift_end_event')).a.replace(/postgres=X/g,'')));
 await file(rollback(M));assert.deepEqual(await fns(),t0,'the exact old text');assert.equal(await val("select count(*)::int from information_schema.columns where table_name='shifts' and column_name='end_event_no'"),0);await file(mig(M));
 console.log('PASS the difference of a shift goes by the order of the movements');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
