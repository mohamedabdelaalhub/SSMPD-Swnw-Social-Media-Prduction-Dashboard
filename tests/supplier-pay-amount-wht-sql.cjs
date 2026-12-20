// ci:fast
// 20261220050000 — «طلب سداد مورد»: one amount on account (allocated oldest first: opening balance, then invoices by date; the last one
// partial; above everything open → refused), withholding tax «الخصم من المنبع» (1% supplies / 3% services on a base ≤ the paid amount,
// tax number required and saved, cheque refused, split per line by largest remainder: 2 dp and total = sum of lines), the approval posts
// cash/bank = amount − withholding and Dr 2111 / Cr 2141 for the withholding, the notice number WHT-YYYY-NNNNNN is issued at approval
// only (sequential), notice / notices answers, the hand-picked request unchanged, token repeat, the live dry-run file runs here as written,
// the anchor guard, re-run refused, rollback exact and refused once a withholding exists. PGlite: the REAL previous
// clinic_finance_supplier_pay body (20261217020000) over stand-ins shaped like the live tables.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261220050000_supplier_pay_amount_wht.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261220050000_supplier_pay_amount_wht.rollback.sql','utf8');
const L=fs.readFileSync('tests/supplier-pay-amount-wht-live-rollback.sql','utf8');
const body=M.split('-- >>> body >>>\n')[1].split('-- <<< body <<<')[0],rb=RB.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
assert.ok(L.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
assert.ok(L.includes('-- >>> rollback >>>\n'+rb+'-- <<< rollback <<<'),'live rollback == rollback file');assert.ok(/rollback;\s*$/.test(L));
// the real previous bodies
const OPEN=fs.readFileSync('supabase/migrations/20261217020000_supplier_pay_opening.sql','utf8');
const cut=(src,start,endMark)=>{const i=src.indexOf(start);assert.ok(i>=0,start);const j=src.indexOf(endMark,i);return src.slice(i,j+endMark.length);};
const PAY=cut(OPEN,'create or replace function public.clinic_finance_supplier_pay','end $$;');
const OPF=['create function clinic_finance.supplier_opening_of','create function clinic_finance.supplier_opening_reserved','create function clinic_finance.supplier_opening_open'].map(s=>cut(OPEN,s,'$$;\n')).join('\n');
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
const ANCHOR=`perform clinic_finance.post('supplier_payment',r.id,'سداد مورد — '||r.reference,r.shift_id,'2111',case when r.method='cash' then '1111' when r.method='cheque' then '2113' else '1112' end,r.amount);`;
const STANDINS=(anchor)=>`create role authenticated;create role anon;create schema clinic_finance;create schema auth;
  create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid unique,email text,name text,role text,active boolean default true);
  insert into auth.users(id) values('${U(901)}'),('${U(902)}'),('${U(903)}');
  insert into public.admins(id,user_id,name,role) values('${U(1)}','${U(901)}','su','super_admin'),('${U(2)}','${U(902)}','fm','financial_manager'),('${U(3)}','${U(903)}','pm','page_manager');
  create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role in ('super_admin','general_manager','financial_manager'))$$;
  create function clinic_finance.require_access(p text) returns uuid language plpgsql stable security definer as $$begin
    if not clinic_finance.allowed(p) then raise exception 'غير مسموح' using errcode='42501';end if;return public.my_admin_id();end$$;
  create function clinic_finance.lock_day() returns void language sql as $$select$$;
  create table clinic_finance.accounts(code text primary key,name text,kind text);insert into clinic_finance.accounts values('2111','مستحقات الموردين','liability'),('2141','ضرائب مستقطعة مستحقة','liability'),('1112','البنك','asset'),('1111','الخزنة','asset'),('2113','شيكات تحت الصرف','liability');
  create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),source text,source_id uuid,description text,shift_id uuid,created_by uuid,created_at timestamptz default now());
  create table clinic_finance.lines(entry_id uuid,account text references clinic_finance.accounts(code),debit numeric(14,2),credit numeric(14,2));
  create function clinic_finance.post(p_source text,p_source_id uuid,p_description text,p_shift uuid,p_debit text,p_credit text,p_amount numeric) returns uuid language plpgsql security definer as $$declare v uuid;begin
    if public.my_admin_id() is null or p_amount is null or p_amount<=0 or p_amount<>round(p_amount,2) then raise exception 'المبلغ أو المستخدم غير صالح';end if;
    insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values(p_source,p_source_id,p_description,p_shift,public.my_admin_id()) returning id into v;
    insert into clinic_finance.lines values(v,p_debit,p_amount,0),(v,p_credit,0,p_amount);return v;end$$;
  create table clinic_finance.audit(actor uuid,action text,entity_id uuid,detail jsonb,at timestamptz default now());
  create table public.inventory_suppliers(id uuid primary key default gen_random_uuid(),name text not null unique,phone text not null default '',notes text not null default '',active boolean not null default true,created_by uuid,created_at timestamptz default now());
  create table clinic_finance.supplier_events(id uuid primary key default gen_random_uuid(),supplier_id uuid not null,movement_id uuid,amount numeric(14,2),description text,created_at timestamptz default now());
  create table clinic_finance.supplier_receipts(id uuid primary key default gen_random_uuid(),supplier_id uuid not null,reference text,invoice_date date,total numeric(14,2),created_at timestamptz default now());
  create table clinic_finance.supplier_actions(id uuid primary key default gen_random_uuid(),kind text not null,supplier_id uuid,amount numeric(14,2) not null default 0,method text check(method in ('cash','bank','instapay','cheque')),
    shift_id uuid,reference text not null,note text not null,payload jsonb not null,created_by uuid not null,token uuid not null,created_at timestamptz not null default now(),
    status text not null default 'pending',reviewed_by uuid,reviewed_at timestamptz,review_note text,unique(created_by,token));
  create table clinic_finance.supplier_payment_invoices(id uuid primary key default gen_random_uuid(),action_id uuid references clinic_finance.supplier_actions(id),event_id uuid,receipt_id uuid,opening_id uuid,
    amount numeric(14,2) not null check(amount>0),created_by uuid not null,created_at timestamptz default now(),check(num_nonnulls(action_id,event_id)=1),check(num_nonnulls(receipt_id,opening_id)=1));
  create table clinic_finance.supplier_cheques(action_id uuid primary key,cheque_no text,bank_name text,due_date date,payee text,status text default 'open',settled_at timestamptz,settled_by uuid,settle_note text);
  create function clinic_finance.supplier_balance(p_id uuid) returns numeric language sql stable as $$select coalesce((select sum(amount) from clinic_finance.supplier_events where supplier_id=p_id),0)
    +coalesce((select sum(case when kind='supplier_refund' then amount else -amount end) from clinic_finance.supplier_actions where supplier_id=p_id and status='approved' and kind in ('supplier_payment','supplier_refund')),0)$$;
  create function clinic_finance.supplier_invoice_rows() returns table(id uuid,no text,supplier_id uuid,supplier text,reference text,invoice_date date,received_at timestamptz,order_id uuid,pr_no text,
    total numeric,returns numeric,pending_returns numeric,remaining numeric,has_doc boolean,document_url text,received_by text,paid numeric,reserved numeric) language sql stable security definer as $$
    with pay as (select a.receipt_id rid,sum(a.amount) filter (where a.event_id is not null or (x.status='approved' and coalesce(c.status,'open')<>'bounced')) paid,sum(a.amount) filter (where x.status='pending') reserved
      from clinic_finance.supplier_payment_invoices a left join clinic_finance.supplier_actions x on x.id=a.action_id left join clinic_finance.supplier_cheques c on c.action_id=a.action_id where a.receipt_id is not null group by a.receipt_id)
    select r.id,'GRN-'||left(r.id::text,4),r.supplier_id,s.name,r.reference,r.invoice_date,r.created_at,null::uuid,null::text,r.total,0::numeric,0::numeric,r.total-coalesce(pay.paid,0),false,'',null::text,coalesce(pay.paid,0),coalesce(pay.reserved,0)
      from clinic_finance.supplier_receipts r join public.inventory_suppliers s on s.id=r.supplier_id left join pay on pay.rid=r.id$$;
  create function clinic_finance.supplier_invoice_open(p_receipt uuid) returns numeric language sql stable security definer as $$select i.remaining-i.reserved from clinic_finance.supplier_invoice_rows() i where i.id=p_receipt$$;
  create function clinic_finance.supplier_action_rows() returns table(id uuid,kind text,no text,supplier_id uuid,status text) language sql stable security definer as $$
    select a.id,a.kind,'SP-2026-'||lpad((row_number() over (order by a.created_at,a.id))::text,6,'0'),a.supplier_id,a.status from clinic_finance.supplier_actions a$$;
  ${OPF}
  -- the supplier command chain: wrapper → pre_opening (holds the approval posting line)
  create function clinic_finance.supplier_command_pre_opening(p_action text,p_payload jsonb,p_token uuid) returns uuid language plpgsql security definer set search_path=pg_catalog,public as $f$
  declare me uuid;r clinic_finance.supplier_actions%rowtype;approval boolean;v uuid;k text:=p_payload->>'kind';begin
    if p_action='request' then me:=clinic_finance.require_access('create');
      if k='supplier_payment' and coalesce(current_setting('clinic_finance.supplier_pay',true),'')<>'on' then raise exception 'سداد المورد بقى من «طلب سداد مورد» — لازم تختار الفواتير';end if;
      insert into clinic_finance.supplier_actions(kind,supplier_id,amount,method,shift_id,reference,note,payload,created_by,token)
        values(k,(p_payload->>'supplier_id')::uuid,(p_payload->>'amount')::numeric,p_payload->>'method',nullif(p_payload->>'shift_id','')::uuid,coalesce(p_payload->>'reference',''),coalesce(p_payload->>'note',''),p_payload,me,p_token) returning id into v;
      return v;
    elsif p_action='review' then me:=clinic_finance.require_access('review');select * into r from clinic_finance.supplier_actions where id=(p_payload->>'id')::uuid for update;approval:=(p_payload->>'approve')::boolean;
      if r.status<>'pending' or r.created_by=me then raise exception 'الطلب غير متاح أو لا يمكنك اعتماد طلبك';end if;
      if approval then
        ${anchor}
      end if;
      update clinic_finance.supplier_actions set status=case when approval then 'approved' else 'rejected' end,reviewed_by=me,reviewed_at=now(),review_note=p_payload->>'note' where id=r.id;return r.id;
    end if;raise exception 'إجراء غير معروف';end$f$;
  create function public.clinic_finance_supplier_command(p_action text,p_payload jsonb,p_token uuid) returns uuid language plpgsql security definer set search_path=pg_catalog,public as $f$
  begin return clinic_finance.supplier_command_pre_opening(p_action,p_payload,p_token);end$f$;
  ${PAY}
  revoke all on function public.clinic_finance_supplier_pay(text,jsonb) from public,anon;grant execute on function public.clinic_finance_supplier_pay(text,jsonb) to authenticated;
  grant execute on function public.clinic_finance_supplier_command(text,jsonb,uuid) to authenticated;
  revoke all on schema clinic_finance from public,authenticated;`;
async function fresh(anchor=ANCHOR){const db=new PGlite();await db.exec(STANDINS(anchor));return db;}
async function as(db,n,action,p){await db.exec(`set request.jwt.claim.sub='${U(900+n)}';set role authenticated`);
  try{return (await db.query('select public.clinic_finance_supplier_pay($1,$2::jsonb) v',[action,JSON.stringify(p)])).rows[0].v;}
  finally{await db.exec('reset role;reset request.jwt.claim.sub');}}
async function review(db,n,id,approve=true){await db.exec(`set request.jwt.claim.sub='${U(900+n)}';set role authenticated`);
  try{await db.query(`select public.clinic_finance_supplier_command('review',$1::jsonb,gen_random_uuid())`,[JSON.stringify({id,approve,note:'اعتماد'})]);}finally{await db.exec('reset role;reset request.jwt.claim.sub');}}
const tok=()=>require('crypto').randomUUID();
const q1=async(db,sql,a)=>(await db.query(sql,a||[])).rows[0];
(async()=>{
  // 1) the live dry-run file, as written
  {const db=await fresh();const res=await db.exec(L);const rows=res.find(r=>r.fields&&r.fields.some(f=>f.name==='chk')).rows;
   for(const r of rows)assert.equal(r.ok,true,'live check '+r.chk+' — '+r.detail);assert.ok(rows.length>=11,'all live checks ran ('+rows.length+')');
   console.log('live file in PGlite: '+rows.length+' checks ok');}
  // 2) behaviour
  const db=await fresh();const S=U(70),OP=U(71),IA=U(72),IB=U(73);
  await db.exec(`insert into public.inventory_suppliers(id,name) values('${S}','مورد');
    insert into clinic_finance.supplier_actions(id,kind,supplier_id,amount,reference,note,payload,created_by,token,status) values('${OP}','supplier_opening','${S}',1000,'OB','x','{"direction":"payable","as_of":"2026-01-01"}','${U(2)}',gen_random_uuid(),'approved');
    insert into clinic_finance.supplier_events(supplier_id,amount,description) values('${S}',1000,'رصيد افتتاحي'),('${S}',1200,'فواتير');
    insert into clinic_finance.supplier_receipts(id,supplier_id,reference,invoice_date,total) values('${IB}','${S}','INV-B','2026-03-01',500),('${IA}','${S}','INV-A','2026-02-01',700)`);
  const p0={pay:await q1(db,`select md5(pg_get_functiondef('public.clinic_finance_supplier_pay(text,jsonb)'::regprocedure)) a,md5(pg_get_functiondef('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)'::regprocedure)) b`)};
  await db.exec(M);
  // allocation oldest first
  let a=await as(db,2,'allocate',{supplier_id:S,amount:1500});
  assert.equal(Number(a.open_total),2200);assert.deepEqual(a.lines.map(l=>[l.reference.slice(0,5),Number(l.take),Number(l.after)]),[['رصيد ا',1000,0],['INV-A',500,200]].map(x=>[x[0].slice(0,5),x[1],x[2]]),'opening first, then the older invoice, the last partial');
  assert.equal((await as(db,2,'allocate',{supplier_id:S,amount:2300})).over,true);
  await assert.rejects(as(db,2,'request',{supplier_id:S,mode:'amount',amount:2200.01,method:'bank',reference:'T1',note:'سداد',token:tok()}),/أكبر من الباقي كله/);await db.exec('rollback').catch(()=>{});
  // withholding refusals
  for(const [w,re] of [[{kind:'supplies',tax_no:'123456789'},/الشيك/],[{kind:'other',tax_no:'123456789'},/نوع التعامل/],[{kind:'supplies',tax_no:'12345678'},/الرقم الضريبي/],[{kind:'supplies',base:1600,tax_no:'123456789'},/بيتحسب عليه/]]){
    const method=re.source==='الشيك'?'cheque':'bank';
    await assert.rejects(as(db,2,'request',{supplier_id:S,mode:'amount',amount:1500,method,reference:'T1',note:'سداد',token:tok(),wht:w,cheque:{no:'111',bank:'بنك',due_date:'2099-01-01',payee:'مورد'}}),re);}
  // the request: 1500, services 3% on 1234.57 → 37.04, lines pro-rata, sum = total
  const r=await as(db,2,'request',{supplier_id:S,mode:'amount',amount:1500,method:'bank',reference:'T1',note:'سداد',token:'11111111-1111-4111-8111-111111111111',wht:{kind:'services',base:1234.57,tax_no:'123-456 789'}});
  assert.equal(Number(r.wht),37.04);assert.equal(Number(r.net),1462.96);
  const ls=(await db.query(`select coalesce(opening_id,receipt_id) t,paid,base,amount from clinic_finance.supplier_wht_lines where action_id=$1 order by paid desc`,[r.id])).rows;
  assert.deepEqual(ls.map(x=>[x.t,Number(x.paid)]),[[OP,1000],[IA,500]]);
  assert.equal(ls.reduce((s,x)=>s+Math.round(Number(x.amount)*100),0),3704,'withholding lines add up');
  assert.equal(ls.reduce((s,x)=>s+Math.round(Number(x.base)*100),0),123457,'base lines add up');
  for(const x of ls)assert.equal(Number(x.amount)*100%1,0,'2 dp');
  assert.equal((await q1(db,`select tax_registration_no t from public.inventory_suppliers where id=$1`,[S])).t,'123-456-789');
  assert.equal((await q1(db,`select notice_no n from clinic_finance.supplier_wht where action_id=$1`,[r.id])).n,null,'no notice before approval');
  await assert.rejects(as(db,2,'notice',{id:r.id}),/بعد اعتماد/);
  // repeat token → same request, no second row
  const rr=await as(db,2,'request',{supplier_id:S,mode:'amount',amount:1500,method:'bank',reference:'T1',note:'سداد',token:'11111111-1111-4111-8111-111111111111',wht:{kind:'services',base:1234.57,tax_no:'123456789'}});
  assert.equal(rr.id,r.id);assert.equal(rr.repeat,true);assert.equal(Number((await q1(db,`select count(*) n from clinic_finance.supplier_wht`)).n),1);
  // the maker cannot approve; the other person approves
  await assert.rejects(review(db,2,r.id),/لا يمكنك/);await db.exec('rollback').catch(()=>{});
  const bal0=Number((await q1(db,`select clinic_finance.supplier_balance($1) b`,[S])).b);
  await review(db,1,r.id);
  const ent=(await db.query(`select e.source,l.account,l.debit,l.credit from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source_id=$1 order by e.source,l.account`,[r.id])).rows.map(x=>[x.source,x.account,Number(x.debit),Number(x.credit)]);
  assert.deepEqual(ent,[['supplier_payment','1112',0,1462.96],['supplier_payment','2111',1462.96,0],['supplier_wht','2111',37.04,0],['supplier_wht','2141',0,37.04]]);
  assert.equal(bal0-Number((await q1(db,`select clinic_finance.supplier_balance($1) b`,[S])).b),1500,'supplier balance drops by the full amount');
  const yr=new Date().toLocaleDateString('en-CA',{timeZone:'Africa/Cairo'}).slice(0,4);
  const n1=await as(db,2,'notice',{id:r.id});assert.equal(n1.notice_no,'WHT-'+yr+'-000001');assert.equal(n1.payer.tax_no,'758-688-423');assert.equal(n1.supplier.tax_no,'123-456-789');
  assert.equal(Number(n1.amount),37.04);assert.equal(n1.lines.length,2);assert.ok(n1.request_no);assert.ok(n1.quarter>=1&&n1.quarter<=4);
  // what is left is 700 (INV-A 200 + INV-B 500); a second one, supplies 1%, rejected → no notice; a third approved → 000002
  const r2=await as(db,2,'request',{supplier_id:S,mode:'amount',amount:300,method:'cash',reference:'T2',note:'سداد',token:tok(),wht:{kind:'supplies',tax_no:'123456789'}});
  assert.equal(Number(r2.wht),3);await review(db,1,r2.id,false);
  assert.equal((await q1(db,`select notice_no n from clinic_finance.supplier_wht where action_id=$1`,[r2.id])).n,null,'rejected → no notice');
  const r3=await as(db,2,'request',{supplier_id:S,mode:'amount',amount:700,method:'bank',reference:'T3',note:'سداد',token:tok(),wht:{kind:'supplies',base:100.5,tax_no:'123456789'}});
  assert.equal(Number(r3.wht),1.01);await review(db,1,r3.id);
  assert.equal((await as(db,2,'notice',{id:r3.id})).notice_no,'WHT-'+yr+'-000002');
  assert.deepEqual((await as(db,2,'notices',{supplier_id:S})).notices.map(x=>x.notice_no).sort(),['WHT-'+yr+'-000001','WHT-'+yr+'-000002']);
  const ctx=await as(db,2,'context',{supplier_id:S});assert.equal(ctx.suppliers.find(s=>s.id===S).tax_no,'123-456-789');assert.equal(Number(ctx.open_total),0);assert.equal(ctx.notices.length,2);
  // hand-picked path unchanged (no withholding)
  await db.exec(`insert into clinic_finance.supplier_receipts(id,supplier_id,reference,invoice_date,total) values('${U(74)}','${S}','INV-C','2026-04-01',90)`);
  const r4=await as(db,2,'request',{supplier_id:S,method:'bank',reference:'T4',note:'سداد',token:tok(),invoices:[{id:U(74),amount:40}]});
  assert.equal(Number(r4.amount),40);assert.equal(r4.wht,undefined,'old answer shape');
  // page manager refused
  await assert.rejects(as(db,3,'allocate',{supplier_id:S,amount:1}),/غير مسموح/);
  // re-run refused; rollback refused while withholding exists
  await assert.rejects(db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  await assert.rejects(db.exec(RB),/فيه خصم من المنبع/);await db.exec('rollback');
  console.log('behaviour: ok');
  // 3) exact rollback (no withholding yet)
  {const d2=await fresh();const before=await q1(d2,`select md5(pg_get_functiondef('public.clinic_finance_supplier_pay(text,jsonb)'::regprocedure)) a,md5(pg_get_functiondef('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)'::regprocedure)) b`);
   await d2.exec(M);await d2.exec(RB);
   assert.deepEqual(await q1(d2,`select md5(pg_get_functiondef('public.clinic_finance_supplier_pay(text,jsonb)'::regprocedure)) a,md5(pg_get_functiondef('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)'::regprocedure)) b`),before);
   assert.equal((await q1(d2,`select count(*) n from information_schema.columns where table_name='inventory_suppliers' and column_name='tax_registration_no'`)).n,0);console.log('rollback exact: ok');}
  // 4) the anchor must be there exactly once
  {const d3=await fresh(ANCHOR.replace('r.amount);','r.amount );'));await assert.rejects(d3.exec(M),/نقطة الربط/);await d3.exec('rollback');
   assert.equal((await q1(d3,`select to_regclass('clinic_finance.supplier_wht') x`)).x,null);console.log('anchor guard: ok');}
  console.log('supplier-pay-amount-wht-sql: PASS');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
