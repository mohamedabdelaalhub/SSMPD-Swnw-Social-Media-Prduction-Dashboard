// ci:fast
// 20261214230000 (owner 2026-12-14): «اعتماد صرف».
//   cashier spends (shift expense / drawer float / pharmacy purchase from the drawer) OVER the threshold (default 1000, super-admin setting)
//   wait for another person with the review right before anything is posted; ≤ threshold unchanged. The main treasury and spends made by a
//   financial manager / accountant: no amount limit, but EVERY spend waits (threshold 0). The approval makes the SAME posting; the existing
//   review RPC / inbox route it; a trigger refuses any other decision path; exact rollback of the 4 patched bodies + the 2 wraps.
// Harness from intermediate-open-shift-expense-sql.cjs (real 20261120230000 + 20261126010000 + 20261213930000 bodies); the float and pharmacy
// functions are stand-ins carrying the exact anchor lines of 20261206350000 / 20261202130000 (the live dry-run runs the real ones).
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),{randomUUID}=require('crypto');
(async()=>{const db=new PGlite(),id=()=>randomUUID(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const [U1,A1,U2,A2,U3,A3,U4,A4,U5,A5,U6,A6]=Array.from({length:12},id);
 const [RM,RR,RI,R5,R6,S1,SI,SM,S5,S6,FL,IT,SUP]=Array.from({length:13},id);
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 const tr=fs.readFileSync('supabase/migrations/20261018205000_accountant_chart_treasury.sql','utf8');
 const guard=tr.slice(tr.indexOf('create function clinic_finance.cash_line_guard()'),tr.indexOf('create trigger treasury_cash_line'))
  .replace("and e.source<>'treasury_transfer_out'","and e.source<>'treasury_transfer_out' and e.source<>'pharmacy_purchase'");   // stands in for pharmacy_drawer_ok (20261202130000)
 const code=(c,re)=>e=>{assert.equal(e.code,c,e.message);if(re)assert.match(e.message,re);return true;};
 try{await db.exec(`create role authenticated;create role anon;create schema auth;create schema clinic_finance;create schema clinic_reception;create schema storage;
  create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create table admins(id uuid primary key,user_id uuid,name text,reviewer boolean default false,sup boolean default false,role text default 'reception');
  create function my_admin_id() returns uuid language sql stable security definer as $$select id from admins where user_id=auth.uid()$$;
  create function is_super() returns boolean language sql stable security definer as $$select coalesce((select sup from admins where id=my_admin_id()),false)$$;
  create function has_role(r text) returns boolean language sql stable security definer as $$select exists(select 1 from admins where id=my_admin_id() and role=r)$$;
  create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
  create table storage.objects(id uuid default gen_random_uuid(),bucket_id text,name text);alter table storage.objects enable row level security;
  create function storage.foldername(n text) returns text[] language sql as $$select string_to_array(n,'/')$$;
  create function clinic_finance.allowed(a text) returns boolean language sql stable security definer as $$select my_admin_id() is not null and (a<>'review' or (select reviewer from admins where id=my_admin_id()))$$;
  create function clinic_finance.lock_day() returns void language sql as $$select$$;
  create table clinic_finance.audit(id bigserial,actor uuid,action text,entity_id uuid,detail jsonb);
  create table clinic_finance.account_config(code text primary key,active boolean default true,archived boolean default false,is_postable boolean default true);
  create table clinic_finance.cash_accounts(code text primary key);insert into clinic_finance.cash_accounts values('1111'),('1191'),('1192'),('1195'),('1196');
  create function clinic_finance.is_cash_account(c text) returns boolean language sql stable as $$select exists(select 1 from clinic_finance.cash_accounts where code=c)$$;
  create table clinic_finance.registers(id uuid primary key,name text,treasury_kind text,account_code text);
  create table clinic_finance.shifts(id uuid primary key,register_id uuid,cashier_id uuid,status text default 'open',opened_at timestamptz default now(),opening_book numeric default 0,ended_at timestamptz,is_main boolean not null default false);
  create table clinic_finance.requests(id uuid primary key default gen_random_uuid(),kind text not null,shift_id uuid,payment_id uuid,invoice_id uuid,amount numeric(14,2) not null check(amount>0),reason text not null check(length(trim(reason)) between 3 and 1000),evidence text not null check(length(trim(evidence)) between 2 and 200),payload jsonb not null,created_by uuid not null,token uuid not null,created_at timestamptz not null default now(),status text not null default 'pending' check(status in ('pending','approved','rejected')),reviewed_by uuid,reviewed_at timestamptz,review_note text,unique(created_by,token));
  create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),source text,source_id uuid,description text,shift_id uuid,created_by uuid);
  create table clinic_finance.lines(id uuid primary key default gen_random_uuid(),entry_id uuid,account text,debit numeric default 0,credit numeric default 0);
  create function clinic_finance.register_direction(p_shift uuid,p_direction text) returns void language plpgsql as $$begin end$$;
  create function clinic_finance.post(p_source text,p_source_id uuid,p_description text,p_shift uuid,p_debit text,p_credit text,p_amount numeric) returns uuid language plpgsql security definer as $$declare v_id uuid;begin
   if p_shift is not null then
   if p_credit='1111' and p_source<>'deposit' and not (p_source='doctor_payment' and false) then perform clinic_finance.register_direction(p_shift,'pay');end if;end if;
   insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values(p_source,p_source_id,p_description,p_shift,my_admin_id()) returning id into v_id;
   insert into clinic_finance.lines(entry_id,account,debit,credit) values(v_id,p_debit,p_amount,0),(v_id,p_credit,0,p_amount);return v_id;end $$;
  create function clinic_finance.shift_cash(p uuid) returns numeric language sql stable as $$select s.opening_book+coalesce((select sum(l.debit-l.credit) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.shift_id=s.id and clinic_finance.is_cash_account(l.account)),0) from clinic_finance.shifts s where s.id=p$$;
  create function clinic_finance.cash_limit(p uuid) returns numeric language sql stable as $$select clinic_finance.shift_cash(p)$$;
  -- the generic review (shape of review_request_base: an 'expense' request posts 5216 / 1111 with source 'expense')
  create function public.clinic_finance_review_request(p_id uuid,p_approve boolean,p_note text) returns uuid language plpgsql security definer as $$declare r clinic_finance.requests%rowtype;begin
   if not clinic_finance.allowed('review') then raise exception 'review only' using errcode='42501';end if;
   select * into r from clinic_finance.requests where id=p_id for update;if r.created_by=my_admin_id() then raise exception 'لا يمكن اعتماد أو رفض طلبك بنفسك';end if;
   if p_approve is null or length(trim(coalesce(p_note,'')))<3 then raise exception 'أدخل نتيجة المراجعة وسبب القرار';end if;
   if p_approve then perform clinic_finance.post(r.kind,r.id,r.reason,r.shift_id,'5216','1111',r.amount);end if;
   update clinic_finance.requests set status=case when p_approve then 'approved' else 'rejected' end,reviewed_by=my_admin_id(),reviewed_at=now(),review_note=trim(p_note) where id=r.id;return r.id;end $$;
  -- the drawer float (20261206350000 shape around the anchors)
  create table clinic_finance.drawer_floats(id uuid primary key,name text,account_code text,target numeric,per_spend_max numeric,active boolean default true,created_at timestamptz default now());
  create table clinic_finance.float_moves(id uuid primary key default gen_random_uuid(),float_id uuid,kind text,amount numeric,item text,item_label text,account text,reason text not null default '',receipt_path text,shift_id uuid,status text,post_review text,reviewed_by uuid,reviewed_at timestamptz,review_note text,entry_id uuid,created_by uuid not null,created_at timestamptz default now(),token uuid not null,unique(created_by,token));
  create function clinic_finance.float_balance(p_float uuid) returns numeric language sql stable as $$select coalesce(sum(l.debit-l.credit),0) from clinic_finance.lines l join clinic_finance.drawer_floats f on f.account_code=l.account where f.id=p_float$$;
  create function public.clinic_finance_drawer_float(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
  language plpgsql security definer set search_path = pg_catalog, public as $$
  declare me uuid := public.my_admin_id(); f clinic_finance.drawer_floats%rowtype; m clinic_finance.float_moves%rowtype; sh uuid; it jsonb;
    amt numeric; why text; ev text; bal numeric; v uuid; e uuid;
  begin
    select * into f from clinic_finance.drawer_floats where active order by created_at limit 1;
    select s.id into sh from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.cashier_id = me and s.status = 'open' and r.treasury_kind = 'collection' limit 1;
    if p_action = 'status' then
      return jsonb_build_object('balance', clinic_finance.float_balance(f.id),
        'shift', case when sh is null then null else (select jsonb_build_object('shift_id', s.id, 'cash', clinic_finance.shift_cash(s.id),
            'spent', clinic_finance.shift_expense_spent(s.id))
          from clinic_finance.shifts s where s.id = sh) end,
        'items', clinic_finance.shift_expense_items(),
        'can_spend', sh is not null);
    elsif p_action = 'spend' then
      select * into m from clinic_finance.float_moves where created_by = me and token = p_token;
      if found then return jsonb_build_object('id', m.id, 'amount', m.amount, 'duplicate', true); end if;
      if sh is null then raise exception 'افتح ورديتك الأول — الصرف من العهدة باسم ورديتك' using errcode = '42501'; end if;
      select x into it from jsonb_array_elements(clinic_finance.shift_expense_items()) x where x->>'key' = p->>'item';
      amt := round(coalesce(nullif(p->>'amount', '')::numeric, 0), 2); why := btrim(coalesce(p->>'reason', ''));
      if amt > f.per_spend_max then raise exception 'المبلغ أكبر من حد الصرف من العهدة (% جنيه) — اطلبه من الحسابات', f.per_spend_max using hint = 'over_max'; end if;
      if clinic_finance.shift_cash(sh) >= amt then raise exception 'كاش ورديتك يكفي — اصرف من «مصروفات الوردية»' using hint = 'use_shift'; end if;
      bal := clinic_finance.float_balance(f.id);
      if amt > bal then raise exception 'الباقي في العهدة (% جنيه) أقل من المبلغ — اطلب تعويض', bal using hint = 'over_float'; end if;
      ev := nullif(btrim(coalesce(p->>'receipt_path', '')), '');
      insert into clinic_finance.float_moves(float_id, kind, amount, item, item_label, account, reason, receipt_path, shift_id, status, post_review, created_by, token)
        values (f.id, 'spend', amt, it->>'key', it->>'label', it->>'account', left(why, 500), ev, sh, 'posted', 'pending', me, p_token) returning id into v;
      e := clinic_finance.post('float_spend', v, 'صرف من عهدة الدرج — ' || (it->>'label'), null, it->>'account', f.account_code, amt);
      update clinic_finance.float_moves set entry_id = e where id = v;
      return jsonb_build_object('id', v, 'amount', amt, 'balance', bal - amt);
    end if;
    raise exception 'إجراء غير معروف';
  end $$;
  -- the urgent pharmacy purchase (20261202130000 shape around the anchors)
  create table public.inventory_items(id uuid primary key,name text);
  create table public.inventory_suppliers(id uuid primary key,name text unique);
  create table clinic_finance.supplier_events(id uuid primary key default gen_random_uuid(),supplier_id uuid,movement_id uuid,amount numeric,description text);
  create table clinic_reception.pharmacy_purchases(id uuid primary key,created_by uuid not null,inventory_item_id uuid,total numeric,pharmacy text,paid_from text,finance_shift_id uuid,supplier_id uuid,
    movement_id uuid default gen_random_uuid(),receipt text default 'no-receipt',note text,status text,approval_reason text,entry_id uuid,response jsonb,reviewed_by uuid,reviewed_at timestamptz,review_note text,
    check ((paid_from = 'drawer') = (finance_shift_id is not null)),check ((paid_from = 'supplier') = (supplier_id is not null)));
  create function public.clinic_reception_pharmacy_buy(p_workspace uuid, p_payload jsonb, p_token uuid) returns jsonb
  language plpgsql security definer set search_path = pg_catalog, public as $$
  declare p jsonb := coalesce(p_payload, '{}'::jsonb); me uuid := public.my_admin_id(); inv public.inventory_items%rowtype; tot numeric; pharm text; paid text;
    ev text := 'no-receipt'; lim numeric := 500; shid uuid; sup uuid; pid uuid := gen_random_uuid(); e uuid; st text; areason text; out jsonb;
  begin
    select * into inv from public.inventory_items where id = (p->>'item_id')::uuid;
    tot := round((p->>'quantity')::numeric * (p->>'unit_cost')::numeric, 2); pharm := p->>'pharmacy'; paid := p->>'paid_from';
    if paid = 'drawer' then
      select s.id into shid from clinic_finance.shifts s where s.cashier_id = me and s.status = 'open' and s.ended_at is null and not s.is_main order by s.opened_at desc limit 1;
      if tot > clinic_finance.cash_limit(shid) then raise exception 'النقدية اللي في درجك (% جنيه) أقل من المبلغ', clinic_finance.cash_limit(shid); end if;
    elsif paid = 'supplier' then select id into sup from public.inventory_suppliers where name = 'صيدليات خارجية';
    end if;
    areason := concat_ws(' · ', case when tot > coalesce(lim, 500) then 'فوق ' || to_char(coalesce(lim, 500), 'FM999999990') || ' ج' end,
                                case when ev = 'no-receipt' then 'من غير فاتورة' end);
    st := case when areason <> '' then 'needs_approval' else 'posted' end;
    insert into clinic_reception.pharmacy_purchases(id, created_by, inventory_item_id, total, pharmacy, paid_from, finance_shift_id, supplier_id, status, approval_reason)
      values (pid, me, inv.id, tot, pharm, paid, case when paid = 'drawer' then shid end, sup, st, nullif(areason, ''));
    if paid = 'drawer' then
      e := clinic_finance.post('pharmacy_purchase', pid, 'شراء عاجل من صيدلية — ' || inv.name || ' — ' || pharm, shid, '1131', '1111', tot);
    else
      e := clinic_finance.post('pharmacy_purchase', pid, 'شراء عاجل من صيدلية (للمورد «صيدليات خارجية») — ' || inv.name || ' — ' || pharm, null, '1131', '2111', tot);
    end if;
    out := jsonb_build_object('purchase_id', pid, 'status', st, 'total', tot, 'paid_from', paid, 'approval_reason', nullif(areason, ''));
    update clinic_reception.pharmacy_purchases set entry_id = e, response = out where id = pid;
    return out;
  end $$;
  create function public.clinic_reception_pharmacy_review(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
  language plpgsql security definer set search_path = pg_catalog, public as $$
  declare p jsonb := coalesce(p_payload, '{}'::jsonb); me uuid := public.my_admin_id(); fin boolean := coalesce(clinic_finance.allowed('review'), false);
    see_cost boolean := true; r clinic_reception.pharmacy_purchases%rowtype;
  begin
    if p_action = 'list' then
      return jsonb_build_object('can_cost', see_cost, 'purchases', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'status', x.status,
          'receipt', x.receipt, 'note', x.note, 'paid_from', x.paid_from)) from clinic_reception.pharmacy_purchases x), '[]'::jsonb));
    elsif p_action in ('approve', 'reject') then
      select * into r from clinic_reception.pharmacy_purchases where id = nullif(p->>'id', '')::uuid for update;
      if not found then raise exception 'الشراء مش موجود'; end if;
      if r.created_by = me then raise exception 'مينفعش تراجع شراء سجّلته بنفسك' using errcode = '42501'; end if;
      if r.status not in ('posted', 'needs_approval') then raise exception 'الشراء ده اتراجع قبل كده'; end if;
      if p_action = 'reject' and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update clinic_reception.pharmacy_purchases set status = case when p_action = 'approve' then 'approved' else 'rejected' end,
        reviewed_by = me, reviewed_at = now(), review_note = nullif(btrim(coalesce(p->>'note', '')), '') where id = r.id;
      return jsonb_build_object('id', r.id, 'status', case when p_action = 'approve' then 'approved' else 'rejected' end);
    end if;
    raise exception 'إجراء غير معروف';
  end $$;
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $$begin
   return jsonb_build_object('visible',true,'requests',coalesce((select jsonb_agg(jsonb_build_object('source','fin_request','id',q.id,'kind',q.kind,'amount',q.amount,'mine',q.created_by=my_admin_id()) order by q.created_at) from clinic_finance.requests q where q.status='pending' and clinic_finance.allowed('review')),'[]'::jsonb)
     ||coalesce((select jsonb_agg(jsonb_build_object('source','pharmacy','id',x.id,'kind','pharmacy','amount',x.total)) from clinic_reception.pharmacy_purchases x where x.status='needs_approval'),'[]'::jsonb));end $$;`);
  await db.exec(guard+';create trigger treasury_cash_line before insert on clinic_finance.lines for each row execute function clinic_finance.cash_line_guard();');
  await q(`insert into admins(id,user_id,name,reviewer,sup,role) values($1,$2,'كاشير',false,false,'reception'),($3,$4,'المدير المالي',true,false,'financial_manager'),
   ($5,$6,'مريم',false,false,'reception'),($7,$8,'المالك',true,true,'super_admin'),($9,$10,'استقبال',false,false,'reception'),($11,$12,'محاسب',false,false,'accountant')`,[A1,U1,A2,U2,A3,U3,A4,U4,A5,U5,A6,U6]);
  await q(`insert into clinic_finance.registers values($1,'الخزينة الرئيسية','main','1111'),($2,'خزينة الاستقبال','collection','1191'),($3,'خزينة مريم','collection','1192'),
   ($4,'درج تاني','collection','1195'),($5,'درج المحاسب','collection','1196')`,[RM,RR,RI,R5,R6]);
  await q("insert into clinic_finance.shifts(id,register_id,cashier_id,opening_book) values($1,$2,$3,0),($4,$5,$6,0),($7,$8,$9,0),($10,$11,$12,0)",[S1,RR,A1,SI,RI,A3,S5,R5,A5,S6,R6,A6]);
  await q("insert into clinic_finance.shifts(id,register_id,cashier_id,opening_book,is_main) values($1,$2,$3,0,true)",[SM,RM,A2]);
  const as=u=>db.exec(`select set_config('request.jwt.claim.sub','${u}',false)`),nobody=()=>db.exec("select set_config('request.jwt.claim.sub','',false)");
  await db.exec(mig('20261120230000_'));await db.exec(mig('20261126010000'));
  await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key, active boolean not null default true);
   create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
    select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;`);
  await q("insert into clinic_finance.intermediate_registers values($1,true)",[RI]);
  await db.exec(mig('20261213930000'));
  await q("update clinic_finance.registers set shift_expense_allowance=5000, shift_expense_max=2000 where id in ($1,$2,$3)",[RR,R5,R6]);
  await q("insert into clinic_finance.drawer_floats(id,name,account_code,target,per_spend_max) values($1,'عهدة درج الاستقبال','01020812',3000,300)",[FL]);
  await q("insert into public.inventory_items values($1,'أمبول تجربة')",[IT]);await q("insert into public.inventory_suppliers values($1,'صيدليات خارجية')",[SUP]);
  await as(U1);await q("select clinic_finance.post('payment',gen_random_uuid(),'تحصيل',$1,'1111','4110',20000)",[S1]);
  await as(U3);await q("select clinic_finance.post('payment',gen_random_uuid(),'استلام',$1,'1111','4110',5000)",[SI]);
  await as(U2);await q("select clinic_finance.post('payment',gen_random_uuid(),'رصيد',$1,'1111','3199',50000)",[SM]);
  await as(U6);await q("select clinic_finance.post('payment',gen_random_uuid(),'تحصيل',$1,'1111','4110',3000)",[S6]);
  await q("select clinic_finance.post('fixture',gen_random_uuid(),'تمويل العهدة',null,'01020812','1112',3000)");
  const def=s=>one(`select pg_get_functiondef('${s}'::regprocedure) d`).then(x=>x.d);
  const SIGS=['public.clinic_finance_shift_expense(text,jsonb)','public.clinic_finance_drawer_float(text,jsonb,uuid)','public.clinic_reception_pharmacy_buy(uuid,jsonb,uuid)',
   'public.clinic_reception_pharmacy_review(uuid,text,jsonb)','public.clinic_finance_review_request(uuid,boolean,text)','public.clinic_review_inbox()'];
  const before={};for(const s of SIGS)before[s]=await def(s);
  const call=(a,p)=>one("select clinic_finance_shift_expense($1,$2) r",[a,p]).then(x=>x.r);
  const sa=(a,p)=>one("select clinic_finance_spend_approval($1,$2) r",[a,p]).then(x=>x.r);
  const gen=(i,ok,n)=>one("select clinic_finance_review_request($1,$2,$3) r",[i,ok,n]).then(x=>x.r);
  const flt=(a,p,t)=>one("select clinic_finance_drawer_float($1,$2,$3) r",[a,p||{},t||randomUUID()]).then(x=>x.r);
  const buy=p=>one("select clinic_reception_pharmacy_buy(null,$1,gen_random_uuid()) r",[{item_id:IT,quantity:1,pharmacy:'صيدلية تجربة',paid_from:'drawer',...p}]).then(x=>x.r);
  const prv=(a,p)=>one("select clinic_reception_pharmacy_review(null,$1,$2) r",[a,p]).then(x=>x.r);
  const rec=u=>u+'/r.jpg';await q("insert into storage.objects(bucket_id,name) select 'shift-expense-receipts',u||'/r.jpg' from unnest($1::text[]) u",[[U1,U2,U3,U5,U6]]);
  const spendR=x=>call('spend',{shift_id:S1,item:'hospitality',amount:'100',reason:'ضيافة للمرضى',receipt_path:rec(U1),token:randomUUID(),...x});
  const spendI=x=>call('spend',{shift_id:SI,item:'cleaning',amount:'100',reason:'مصروف خزينة مريم',receipt_path:rec(U3),token:randomUUID(),...x});
  const spendM=x=>call('spend',{shift_id:SM,item:'electricity',amount:'100',reason:'كهربا من الرئيسية',receipt_path:rec(U2),token:randomUUID(),...x});
  const entries=rid=>q("select e.source,e.description,e.shift_id,e.created_by,l.account,l.debit,l.credit from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source_id=$1 order by l.debit desc",[rid]).then(r=>r.rows);
  // before: 1500 leaves the drawer at once (no approval); the FM spends from the main treasury at once
  await as(U1);let r0=await spendR({amount:'1500'});assert.equal((await entries(r0.id)).length,2,'before: posted at once');

  // the migration body == the live dry-run body; re-apply refused
  const MIG=mig('20261214230000');
  {const L=fs.readFileSync('tests/spend-approval-over-1000-live-rollback.sql','utf8');const lb=L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
   assert.equal(lb,MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(L,/\nrollback;\s*$/);
   const n=(L.match(/insert into sa_res\(chk, ok, detail\) (?:values \(|select )'/g)||[]).length-1,m=/count\(\*\) = (\d+), count\(\*\) filter/.exec(L);
   assert(m&&+m[1]===n,'999 expects exactly the '+n+' checks the live dry-run defines');}
  await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const thr=+(await one("select clinic_finance.spend_approval_threshold() t")).t;assert.equal(thr,1000,'default threshold 1000');

  // ---- 1. cashier shift expense: ≤ threshold unchanged, > threshold pending
  await as(U1);let st=await call('status',{});assert.equal(+st.approval_threshold,thr);assert.equal(+st.pending_total,0);assert.equal(st.open_limits,false);
  const cash0=+(await one("select clinic_finance.shift_cash($1) c",[S1])).c;
  const d1=await spendR({amount:String(thr)});const e1=await entries(d1.id);
  assert.equal(e1.length,2);assert.equal(e1[0].source,'shift_expense');assert.equal(d1.pending,undefined);
  const tok=randomUUID();const p1=await spendR({amount:String(thr+0.01),token:tok});assert.equal(p1.pending,true);assert.equal(+p1.threshold,thr);
  assert.equal((await entries(p1.id)).length,0,'nothing posted before approval');
  assert.equal(+(await one("select clinic_finance.shift_cash($1) c",[S1])).c,cash0-thr,'cash untouched by the pending spend');
  let rq=await one("select * from clinic_finance.requests where id=$1",[p1.id]);assert.equal(rq.status,'pending');assert.equal(rq.post_review,null);
  assert.equal((await spendR({amount:String(thr+0.01),token:tok})).pending,true,'duplicate token says pending');
  st=await call('status',{});assert.equal(+st.pending_total,thr+0.01);assert.equal(st.expenses.find(x=>x.id===p1.id).status,'pending');
  const p2=await spendR({amount:'1400'});assert.equal(p2.pending,true);
  await assert.rejects(()=>spendR({amount:'200'}),/الباقي من مصروفات الوردية \(99\.99/,'pending reserved in the allowance');
  await q("update clinic_finance.registers set shift_expense_allowance=20000 where id=$1",[RR]);
  // maker ≠ checker; review right only; post-review not on a pending row
  await assert.rejects(()=>sa('approve',{id:p1.id}),code('42501',/للمدير المالي أو الإدارة/));
  await q("update admins set reviewer=true where id=$1",[A1]);await assert.rejects(()=>sa('approve',{id:p1.id}),code('42501',/طلبته بنفسك/));
  await assert.rejects(()=>gen(p1.id,true,'موافق تمام'),code('42501',/طلبته بنفسك/));await q("update admins set reviewer=false where id=$1",[A1]);
  await as(U5);await assert.rejects(()=>sa('approve',{id:p1.id}),code('42501'));
  await as(U2);await assert.rejects(()=>call('review',{id:p1.id,ok:true}),/لسه مستني اعتماد الصرف/);
  let ib=(await one("select clinic_review_inbox() r")).r;let it=ib.requests.find(x=>x.id===p1.id);
  assert.equal(it.spend_approval,true);assert.equal(it.register,'خزينة الاستقبال');assert.equal(it.cashier,'كاشير');assert.equal(it.receipt,rec(U1));assert.equal(+it.threshold,thr);
  await as(U5);assert.equal((await one("select clinic_review_inbox() r")).r.requests.filter(x=>x.source==='fin_request').length,0);
  await as(U2);const ap=await sa('approve',{id:p1.id});assert.equal(ap.status,'approved');
  const e2=await entries(p1.id);
  assert.deepEqual(e2.map(x=>[x.source,x.account,+x.debit,+x.credit,x.shift_id]),e1.map(x=>[x.source,x.account,+x.debit?thr+0.01:0,+x.credit?thr+0.01:0,x.shift_id]),'same posting as a direct spend');
  assert.equal(e2[0].description,e1[0].description);assert.equal(e2[0].created_by,A2);
  rq=await one("select * from clinic_finance.requests where id=$1",[p1.id]);assert.equal(rq.reviewed_by,A2);assert.equal(rq.post_review,'ok');
  assert.equal((await sa('approve',{id:p1.id})).duplicate,true);await as(U4);await assert.rejects(()=>sa('reject',{id:p1.id,note:'متأخر'}),/سبق اتخاذ قرار/);
  assert.equal(await gen(p2.id,true,'موافق — الإيصال واضح'),p2.id);assert.deepEqual((await entries(p2.id)).map(x=>x.source),['shift_expense','shift_expense']);
  assert.equal((await one("select count(*)::int n from clinic_finance.entries where source='expense'")).n,0);
  const other=(await one("insert into clinic_finance.requests(kind,shift_id,amount,reason,evidence,payload,created_by,token) values('expense',null,50,'طلب عادي','ref','{}',$1,gen_random_uuid()) returning id",[A1])).id;
  await gen(other,true,'موافق عادي');assert.equal((await entries(other))[0].source,'expense','other requests: unchanged body');
  await as(U1);const p3=await spendR({amount:'1100'});const p4=await spendR({amount:'1050'});
  await as(U2);await assert.rejects(()=>sa('reject',{id:p3.id}),/اكتب سبب الرفض/);await gen(p3.id,false,'الإيصال مش واضح');
  rq=await one("select * from clinic_finance.requests where id=$1",[p3.id]);assert.equal(rq.status,'rejected');assert.equal((await entries(p3.id)).length,0);
  await assert.rejects(()=>sa('cancel',{id:p4.id}),code('42501',/لصاحبه/));
  await as(U1);assert.equal((await sa('cancel',{id:p4.id})).status,'cancelled');await assert.rejects(()=>sa('cancel',{id:p4.id}),/اتاخد فيه قرار/);
  const p5=await spendR({amount:'1001'});await nobody();
  await assert.rejects(()=>q("update clinic_finance.requests set status='approved' where id=$1",[p5.id]),code('42501',/اعتماد الصرف/),'guard trigger');
  await as(U1);await q("select clinic_finance.post('treasury_transfer_out',gen_random_uuid(),'تسليم',$1,'1119','1111',$2)",[S1,+(await one("select clinic_finance.shift_cash($1) c",[S1])).c-500]);
  await as(U2);await assert.rejects(()=>sa('approve',{id:p5.id}),/النقدية اللي في الوردية \(500/);
  await q("update clinic_finance.shifts set status='closed' where id=$1",[S1]);await assert.rejects(()=>sa('approve',{id:p5.id}),/الوردية اتقفلت/);
  await q("update clinic_finance.shifts set status='open' where id=$1",[S1]);await as(U1);await sa('cancel',{id:p5.id});
  await q("select clinic_finance.post('payment',gen_random_uuid(),'تحصيل',$1,'1111','4110',20000)",[S1]);
  // the intermediate register: no max / allowance, still waits above the threshold
  await as(U3);const i1=await spendI({amount:'2500'});assert.equal(i1.pending,true);
  const i0=await spendI({amount:'900'});assert.equal((await entries(i0.id)).length,2,'≤ threshold direct on the intermediate register');
  await as(U2);await sa('approve',{id:i1.id});assert.deepEqual((await entries(i1.id)).map(x=>[x.account,+x.debit,+x.credit]),[['5216',2500,0],['1192',0,2500]]);

  // ---- 2. main treasury + FM / accountant: no amount limit, EVERY spend waits (threshold 0)
  await as(U2);st=await call('status',{});assert.equal(+st.approval_threshold,0,'main treasury: every spend');assert.equal(st.open_limits,true,'main: no per-spend max / allowance');
  const m1=await spendM({amount:'50'});assert.equal(m1.pending,true,'even 50 waits');const m2=await spendM({amount:'7000'});assert.equal(m2.pending,true,'no amount limit on the main');
  await assert.rejects(()=>sa('approve',{id:m1.id}),code('42501',/طلبته بنفسك/),'the FM cannot approve his own');
  await as(U4);await sa('approve',{id:m2.id});assert.deepEqual((await entries(m2.id)).map(x=>[x.account,+x.debit,+x.credit,x.shift_id]),[['5219',7000,0,SM],['1111',0,7000,SM]]);
  await gen(m1.id,false,'مش محتاجينه');
  await as(U6);st=await call('status',{});assert.equal(+st.approval_threshold,0,'accountant: every spend');
  const ac=await call('spend',{shift_id:S6,item:'stationery',amount:'20',reason:'ورق طباعة',receipt_path:rec(U6),token:randomUUID()});assert.equal(ac.pending,true);
  await as(U6);await assert.rejects(()=>sa('approve',{id:ac.id}),code('42501'),'an accountant has no review right');
  await as(U2);await sa('approve',{id:ac.id});assert.equal((await entries(ac.id)).length,2);
  assert.equal(+(await sa('settings',{})).my_threshold,0);await as(U1);assert.equal(+(await sa('settings',{})).my_threshold,thr);

  // ---- 3. the drawer float: above the threshold → approval (not refused); ≤ threshold unchanged
  await as(U5);st=await flt('status');assert.equal(+st.shift.approval_threshold,thr);
  const f0=await flt('spend',{item:'cleaning',amount:200,reason:'مناديل',receipt_path:rec(U5)});assert.equal((await entries(f0.id)).length,2,'small float spend direct');
  await assert.rejects(()=>flt('spend',{item:'cleaning',amount:500,reason:'مناديل',receipt_path:rec(U5)}),/حد الصرف من العهدة \(300/,'between max and threshold: as before');
  const ftok=randomUUID();const fp=await flt('spend',{item:'maintenance',amount:1500,reason:'صيانة تكييف',receipt_path:rec(U5)},ftok);assert.equal(fp.pending,true,'1500 from the float waits, not refused');
  assert.equal((await flt('spend',{item:'maintenance',amount:1500,reason:'صيانة تكييف',receipt_path:rec(U5)},ftok)).duplicate,true);
  assert.equal(+(await one("select clinic_finance.float_balance($1) b",[FL])).b,2800,'float untouched while pending');
  st=await flt('status');assert.equal(st.pending_spends.length,1);
  await assert.rejects(()=>flt('spend',{item:'maintenance',amount:5000,reason:'كبير',receipt_path:rec(U5)}),/الباقي في العهدة/,'balance still checked');
  await as(U2);ib=(await one("select clinic_review_inbox() r")).r;it=ib.requests.find(x=>x.id===fp.id);assert.equal(it.spend_source,'float_spend');assert.equal(it.register,'عهدة درج الاستقبال');
  await as(U4);await gen(fp.id,true,'موافق على الصيانة');
  const mv=await one("select * from clinic_finance.float_moves where token=$1",[ftok]);assert.equal(mv.status,'posted');assert.equal(mv.post_review,'ok');assert.equal(mv.created_by,A5);
  assert.deepEqual((await entries(mv.id)).map(x=>[x.source,x.account,+x.debit,+x.credit]),[['float_spend','5224',1500,0],['float_spend','01020812',0,1500]],'same float posting');
  assert.equal(+(await one("select clinic_finance.float_balance($1) b",[FL])).b,1300);

  // ---- 4. the pharmacy purchase from the drawer
  await as(U1);const b0=await buy({unit_cost:600});assert.equal(b0.money_pending,false);assert.equal((await entries(b0.purchase_id)).length,2,'≤ threshold: posted at once');
  const b1=await buy({unit_cost:1500});assert.equal(b1.money_pending,true);assert.equal(b1.status,'needs_approval');assert.match(b1.approval_reason,/اعتماد صرف/);
  assert.equal((await entries(b1.purchase_id)).length,0,'drawer money waits');
  await as(U2);ib=(await one("select clinic_review_inbox() r")).r;assert.equal(ib.requests.find(x=>x.id===b1.purchase_id).money_pending,true);
  assert.equal((await prv('list',{})).can_spend_approve,true);
  await as(U5);await assert.rejects(()=>prv('approve',{id:b1.purchase_id}),code('42501',/اعتماد الصرف للمدير المالي/),'a stock manager / reception cannot release drawer money');
  await as(U1);await assert.rejects(()=>prv('approve',{id:b1.purchase_id}),code('42501',/سجّلته بنفسك/));
  await as(U2);await prv('approve',{id:b1.purchase_id});
  assert.deepEqual((await entries(b1.purchase_id)).map(x=>[x.source,x.account,+x.debit,+x.credit,x.shift_id]),[['pharmacy_purchase','1131',1500,0,S1],['pharmacy_purchase','1191',0,1500,S1]],'same drawer posting');
  assert.equal((await entries(b1.purchase_id))[0].description,'شراء عاجل من صيدلية — أمبول تجربة — صيدلية تجربة');
  await as(U1);const b2=await buy({unit_cost:1200});await as(U2);await prv('reject',{id:b2.purchase_id,note:'اشتروا من غير ما يستنوا'});
  const pr2=await one("select * from clinic_reception.pharmacy_purchases where id=$1",[b2.purchase_id]);assert.equal(pr2.paid_from,'supplier');assert.equal(pr2.finance_shift_id,null);assert.equal(pr2.status,'rejected');
  assert.deepEqual((await entries(b2.purchase_id)).map(x=>[x.account,+x.debit,+x.credit]),[['1131',1200,0],['2111',0,1200]],'rejected → owed to «صيدليات خارجية»');
  assert.equal((await one("select count(*)::int n from clinic_finance.supplier_events where amount=1200")).n,1);
  await as(U1);const b3=await buy({unit_cost:1300,paid_from:'supplier'});assert.equal(b3.money_pending,false,'«الخزنة الرئيسية» path unchanged');

  // ---- the setting: super admin only
  await as(U2);let ls=await call('list',{});assert.equal(+ls.approval_threshold,thr);assert.equal(ls.can_set_threshold,false);
  await assert.rejects(()=>sa('set_threshold',{threshold:1500}),code('42501',/السوبر أدمن/));
  await as(U4);assert.equal((await call('list',{})).can_set_threshold,true);await assert.rejects(()=>sa('set_threshold',{threshold:0}),/أكبر من صفر/);
  assert.equal(+(await sa('set_threshold',{threshold:1500})).threshold,1500);
  await as(U3);assert.equal((await spendI({amount:'1200'})).pending,undefined,'the setting moves the line');
  await as(U4);await sa('set_threshold',{threshold:1000});

  // ---- rollback: refused while something waits; then the exact bodies come back
  await as(U1);const p6=await spendR({amount:'1300'});await nobody();
  const RB=fs.readFileSync('supabase/rollbacks/20261214230000_spend_approval_over_1000.rollback.sql','utf8');
  await assert.rejects(()=>db.exec(RB),/لسه مستنية/);await db.exec('rollback');
  await as(U1);await sa('cancel',{id:p6.id});const b4=await buy({unit_cost:1100});await nobody();
  await assert.rejects(()=>db.exec(RB),/لسه مستنية/,'a money-pending pharmacy purchase blocks it too');await db.exec('rollback');
  await as(U2);await prv('approve',{id:b4.purchase_id});await nobody();
  await db.exec(RB);
  for(const s of SIGS)assert.equal(await def(s),before[s],'exact body back: '+s);
  for(const o of ['clinic_finance.spend_approval_settings','clinic_finance.spend_approval_saved_defs'])assert.equal((await one("select to_regclass($1) r",[o])).r,null);
  for(const f of ['public.clinic_finance_spend_approval(text,jsonb)','clinic_finance.spend_approval_threshold()','clinic_finance.spend_threshold_for(uuid)','clinic_finance.spend_open_limits(uuid)',
   'clinic_finance.shift_expense_pending(uuid)','clinic_finance.spend_approval_guard()','clinic_finance.review_request_before_spend_approval(uuid,boolean,text)','clinic_finance.review_inbox_before_spend_approval()'])
   assert.equal((await one("select to_regprocedure($1) r",[f])).r,null,f);
  assert.equal((await one("select count(*)::int n from pg_trigger where tgname='zz_spend_approval_guard'")).n,0);
  await db.exec(MIG);
  console.log('PASS spend approval: cashier >1000 pending (shift expense / intermediate / float / pharmacy drawer), main treasury + FM / accountant every spend (threshold 0, no limit), maker≠checker + review right, same postings, existing review RPC + inbox routed, reject / cancel / pharmacy reject → «صيدليات خارجية», guard trigger, re-checks, super-admin threshold, exact rollback');
 }finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
