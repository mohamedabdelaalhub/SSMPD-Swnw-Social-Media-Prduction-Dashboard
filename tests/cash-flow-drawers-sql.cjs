// ci:fast
// 20261223210000 «التدفقات النقدية»: drawers and safes count as cash, a hand-over is not money in or out, and opening + activities = closing.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const M=n=>{const f=fs.readdirSync('supabase/migrations').find(x=>x.startsWith(n));return fs.readFileSync('supabase/migrations/'+f,'utf8');};
const cut=(t,a)=>{const i=t.indexOf(a);assert.ok(i>=0,a);const e=['\nend $$;\n','\n$$;\n'].map(s=>[t.indexOf(s,i),s.length]).filter(x=>x[0]>=0).sort((x,y)=>x[0]-y[0])[0];return t.slice(i,e[0]+e[1]);};
(async()=>{const db=new PGlite();
await db.exec(`create role authenticated;create role anon;create schema clinic_finance;create schema clinic_reception;
create function public.report_require(p text) returns void language sql as $$select$$;create function public.report_check_period(a date,b date) returns void language sql as $$select$$;
create table clinic_finance.accounts(code text primary key,name text,kind text);create table clinic_finance.account_config(code text primary key,parent_code text);
create table clinic_finance.cash_accounts(code text primary key);
create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),business_date date,source text,source_id uuid);
create table clinic_finance.lines(entry_id uuid,account text,debit numeric default 0,credit numeric default 0);
create table clinic_reception.workspaces(id uuid primary key,branch_id uuid,mode text);create table clinic_reception.journal(id uuid primary key default gen_random_uuid(),workspace_id uuid,finance_entry_id uuid);
create function public.report_workspaces(p uuid) returns table(workspace_id uuid) language sql as $$select id from clinic_reception.workspaces$$;
insert into clinic_finance.accounts values('1112','البنك','asset'),('1114','وسيط البطاقات','asset'),('1119','وسيط تسليم','asset'),('1301','درج','asset'),('1302','الخزينة الرئيسية','asset'),('1122','مديونيات','asset'),('1211','أجهزة','asset'),('2120','مستحقات','liability'),('2141','ضريبة','liability'),('3100','رأس المال','equity'),('4110','كشوف','income'),('5216','مصروفات','expense');
insert into clinic_finance.cash_accounts values('1301'),('1302');`);
const w4=M('20261119230000');for(const f of ['report_gl(','report_gl_health(','report_cash_flow('])await db.exec(cut(w4,'create function public.'+f));
const post=async(day,...ls)=>{assert.equal(ls.reduce((s,l)=>s+l[1],0),0,'balanced');const e=(await db.query('insert into clinic_finance.entries(business_date,source) values($1,$2) returning id',[day,'x'])).rows[0].id;for(const [a,v] of ls)await db.query('insert into clinic_finance.lines values($1,$2,$3,$4)',[e,a,Math.max(v,0),Math.max(-v,0)]);};
await post('2026-11-20',['1302',5000],['3100',-5000]);        // before the period
await post('2026-12-02',['1301',1000],['4110',-1000]);         // cash collected in a drawer
await post('2026-12-02',['1114',300],['4110',-300]);           // card
await post('2026-12-02',['1119',800],['1301',-800]);           // handed over …
await post('2026-12-03',['1302',800],['1119',-800]);           // … and received
await post('2026-12-04',['1119',200],['1301',-200]);           // still on its way at the end of the period
await post('2026-12-05',['2120',1000],['1302',-900],['2141',-100]); // payout with tax withheld: lines on both sides
await post('2026-12-06',['1301',400],['1122',600],['4110',-1000]);  // visit shared with an insurer
await post('2026-12-07',['1211',1500],['1302',-1500]);         // equipment
await post('2026-12-08',['1112',700],['1302',-700]);           // deposit
await post('2026-12-09',['5216',50],['2120',-50]);             // no cash at all
const def=async()=>(await db.query("select pg_get_functiondef('public.report_cash_flow(date,date,uuid)'::regprocedure) d")).rows[0].d;
const run=async()=>(await db.query("select public.report_cash_flow('2026-12-01','2026-12-31') r")).rows[0].r,T=r=>r.totals,row=(r,a)=>r.rows.find(x=>x.account===a),flows=t=>+(t.operating+t.investing+t.financing).toFixed(2);
const before=await def(),old=await run();
// the fault, on the old body: the drawers are missing and the hand-over is an inflow and an outflow
assert.equal(T(old).opening,0);assert.ok(row(old,'1301').inflow>0,'a hand-over read as money in');assert.ok(row(old,'1302').outflow>0,'and its receipt as money out');assert.equal(row(old,'5216'),undefined);
const sql=M('20261223210000');await db.exec(sql);await assert.rejects(()=>db.exec(sql),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
const r=await run(),t=T(r);
assert.deepEqual([t.opening,t.closing,t.net],[5000,4300,-700]);assert.equal(+(t.opening+flows(t)).toFixed(2),t.closing,'opening + activities = closing');
assert.deepEqual([t.operating,t.investing,t.financing],[800,-1500,0]);
for(const a of ['1301','1302','1119','1112','1114'])assert.equal(row(r,a),undefined,a+' is cash, never a counter-account');
assert.equal(row(r,'2120').outflow,900);assert.equal(row(r,'2141'),undefined);assert.equal(row(r,'4110').inflow,1700);
assert.equal(r.rows.reduce((s,x)=>s+x.net,0),t.net);
assert.deepEqual(Object.fromEntries(r.by_account.map(x=>[x.account,x.closing])),{'1112':700,'1114':300,'1119':200,'1301':400,'1302':2700});
const acl=(await db.query("select has_function_privilege('anon','public.report_cash_flow(date,date,uuid)','execute') a,has_function_privilege('authenticated','public.report_cash_flow(date,date,uuid)','execute') b")).rows[0];assert.deepEqual(acl,{a:false,b:true});
await db.exec(M('20261223210000')&&fs.readFileSync('supabase/rollbacks/20261223210000_cash_flow_drawers.rollback.sql','utf8'));assert.equal(await def(),before,'exact rollback');assert.deepEqual(await run(),old);
// the live file carries exactly this body
const L=fs.readFileSync('tests/cash-flow-drawers-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body 20261223210000 >>>\n')[1].split('\n-- <<< body 20261223210000')[0],sql.split('\nbegin;\n')[1].split('\ncommit;')[0]);assert.match(L.trim(),/rollback;$/);
// and it runs end to end here, leaving nothing behind
await db.exec(`create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,role text,active boolean);create table public.admin_extra_roles(admin_id uuid,role text);insert into public.admins(user_id,role,active) values(gen_random_uuid(),'super_admin',true),(gen_random_uuid(),'reception',true);
create or replace function public.report_require(p text) returns void language plpgsql security definer as $$begin if not exists(select 1 from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid and role='super_admin') then raise exception 'ليس لديك صلاحية لهذا التقرير';end if;end$$;
revoke all on function public.report_cash_flow(date,date,uuid) from public;grant execute on function public.report_cash_flow(date,date,uuid) to authenticated;
update clinic_finance.entries set business_date=(now() at time zone 'Africa/Cairo')::date-5 where business_date>='2026-12-01';`);
const notes=[];await db.exec(L,{onNotice:n=>notes.push(n.message)});for(const i of [1,2,3,4])assert.ok(notes.some(n=>n.startsWith('PASS '+i)),'live check '+i+': '+notes.join(' | '));assert.equal(await def(),before);
await db.close();console.log('PASS cash flow: drawers and safes are cash, hand-overs are internal, activities reach the closing balance, exact rollback');
})().catch(e=>{console.error(e);process.exit(1);});
