// ci:fast
// 20261224030000: 600 shifts and 9,600 entries. The cash of every shift is the same before and after, far less is read, and the reason why
// reviewed shifts must stay in the comparison: a settlement posted after the review moves their cash.
const assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');const {PGlite}=require('@electric-sql/pglite');
const R=path.join(__dirname,'..'),rd=p=>fs.readFileSync(path.join(R,p),'utf8'),N='20261224030000_shift_and_allocation_indexes';
const part=(s,k)=>s.match(new RegExp('-- >>> '+k+' >>>\\n([\\s\\S]*?)-- <<< '+k+' <<<'))[0];
(async()=>{const db=new PGlite();try{
 const M=rd('supabase/migrations/'+N+'.sql'),B=rd('supabase/rollbacks/'+N+'.rollback.sql'),L=rd('tests/shift-indexes-live-rollback.sql');
 assert.ok(L.includes(part(M,'body'))&&L.includes(part(B,'rollback')),'the live file carries the exact migration and rollback');
 await db.exec(`create role anon;create role authenticated;create schema clinic_finance;create schema clinic_reception;
  create table clinic_finance.shifts(id uuid primary key default gen_random_uuid(),n int,opening_book numeric not null default 0,status text not null default 'reviewed',counted numeric);
  create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),source text,source_id uuid default gen_random_uuid(),shift_id uuid references clinic_finance.shifts(id),pad text default repeat('x',200),unique(source,source_id));
  create table clinic_finance.lines(id uuid primary key default gen_random_uuid(),entry_id uuid not null references clinic_finance.entries(id),account text not null,debit numeric not null default 0,credit numeric not null default 0);
  create index fin_lines_entry on clinic_finance.lines(entry_id);
  create table clinic_reception.workspaces(id uuid primary key default gen_random_uuid(),mode text);insert into clinic_reception.workspaces(mode) values('live');
  create table clinic_reception.shifts(id uuid primary key default gen_random_uuid(),finance_shift_id uuid,expected numeric,difference numeric);
  create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(),workspace_id uuid,invoice_id uuid not null,payment_id uuid,source text,amount numeric(14,2) not null);`);
 // the real body of shift_cash
 await db.exec(rd('supabase/migrations/20261017003349_clinic_cash_control.sql').match(/create or replace function clinic_finance\.shift_cash\([\s\S]*?\$\$[\s\S]*?\$\$;/)[0]);
 // the mirror's own question about the shifts, as in 20261223240000
 const q=rd('supabase/migrations/20261223240000_snapshot_read_no_wait.sql').match(/return exists \((select 1 from clinic_reception\.shifts m[\s\S]*?)\);\nend/)[1].replace('m.workspace_id = p_workspace and ','');
 await db.exec(`create function clinic_reception.native_links_differ(uuid) returns boolean language sql stable as $f$select exists(${q})$f$;
  insert into clinic_finance.shifts(n,counted) select g,g from generate_series(1,600) g;
  insert into clinic_finance.entries(source,shift_id) select 'e'||k,s.id from generate_series(1,16) k,clinic_finance.shifts s;
  insert into clinic_finance.entries(source) select 'none' from generate_series(1,400);
  insert into clinic_finance.lines(entry_id,account,debit,credit) select e.id,'1111',(row_number() over())%7,0 from clinic_finance.entries e union all select e.id,'4111',0,1 from clinic_finance.entries e;
  insert into clinic_reception.shifts(finance_shift_id,expected,difference) select s.id,clinic_finance.shift_cash(s.id),s.counted-clinic_finance.shift_cash(s.id) from clinic_finance.shifts s;
  insert into clinic_reception.allocations(invoice_id,amount) select gen_random_uuid(),1 from generate_series(1,4000);analyze;`);
 const cash=async()=>(await db.query("select md5(string_agg(id::text||clinic_finance.shift_cash(id),',' order by id)) m from clinic_finance.shifts")).rows[0].m;
 const read=async sql=>{const p=(await db.query('explain (analyze,buffers,format json) '+sql)).rows[0]['QUERY PLAN'][0].Plan;return p['Shared Hit Blocks']+p['Shared Read Blocks'];};
 const one="select clinic_finance.shift_cash((select id from clinic_finance.shifts where n=300))",inv="select sum(amount) from clinic_reception.allocations where invoice_id=(select invoice_id from clinic_reception.allocations limit 1)";
 const differ=async()=>(await db.query('select clinic_reception.native_links_differ(id) v from clinic_reception.workspaces')).rows[0].v;
 const idx=async()=>JSON.stringify((await db.query("select indexdef from pg_indexes where schemaname like 'clinic%' order by 1")).rows);
 const i0=await idx(),c0=await cash(),r0=await read(one),p0=await read(inv);assert.equal(await differ(),false);
 // the live dry-run itself, on this data
 const out=(await db.exec(L.replace(/\nrollback;\s*$/,'\n'))).pop().rows;await db.exec('rollback');assert.equal(out.length,5);for(const o of out)assert.equal(o.ok,true,o.step+' — '+o.detail);
 assert.equal(await idx(),i0,'the dry-run leaves nothing');
 await db.exec(M);assert.equal(await cash(),c0,'the cash of all 600 shifts is the same');assert.equal(await differ(),false);
 const r1=await read(one),p1=await read(inv);assert.ok(r1*4<r0,'one shift reads far less: '+r0+' → '+r1);assert.ok(p1*4<p0,'one invoice reads far less: '+p0+' → '+p1);
 await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 // a settlement on a shift that was reviewed long ago: the comparison must still see it
 await db.exec("with e as (insert into clinic_finance.entries(source,shift_id) select 'cash_case_settlement',id from clinic_finance.shifts where n=5 returning id) insert into clinic_finance.lines(entry_id,account,debit) select id,'1111',50 from e");
 assert.equal((await db.query('select status from clinic_finance.shifts where n=5')).rows[0].status,'reviewed');assert.equal(await differ(),true,'a reviewed shift can still change');
 const c2=await cash();await db.exec(B);assert.equal(await idx(),i0,'exact rollback');assert.equal(await cash(),c2);
 console.log(`PASS shift and allocation indexes: 600 shifts unchanged; one shift reads ${r0} → ${r1} blocks, one invoice ${p0} → ${p1}; reviewed shifts still move; exact rollback`);
}finally{await db.close();}process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
