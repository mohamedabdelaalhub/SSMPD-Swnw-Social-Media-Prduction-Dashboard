// ci:fast
// 20261219370000 finance batch 2a — «للمراجعة النهاردة» lists pending supplier discounts, drawer-float refills, platform audits, partner
// moves, employee debts, debt reschedules and inter-branch moves, each with its EXISTING RPC and the SAME visibility as that RPC.
// PGlite over stand-ins shaped like the live tables (real roles: claims + role authenticated, no USAGE on clinic_finance): visibility per role
// (FM / GM / accountant / page_manager / system supervisor), mine (maker) not counted, approve_blocked reasons, hidden branch, a missing
// table leaves the rest working, the live dry-run file runs here as written (every check true), re-run refused, exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261219370000_inbox_finance_2a.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261219370000_inbox_finance_2a.rollback.sql','utf8');
const L=fs.readFileSync('tests/inbox-finance-2a-live-rollback.sql','utf8');
const body=M.split('-- >>> body >>>\n')[1].split('-- <<< body <<<')[0],rb=RB.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
assert.ok(L.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
assert.ok(L.includes('-- >>> rollback >>>\n'+rb+'-- <<< rollback <<<'),'live rollback == rollback file');
assert.ok(/rollback;\s*$/.test(L));
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
const ROLES={1:'financial_manager',2:'general_manager',3:'accountant',4:'page_manager',5:'system_supervisor',6:'super_admin'};
async function fresh(){const db=new PGlite();
 await db.exec(`create role authenticated;create role anon;create schema clinic_finance;create schema clinic_reception;create schema auth;
  create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean default true);
  ${Object.entries(ROLES).map(([n,r])=>`insert into public.admins(id,user_id,name,role) values('${U(n)}','${U(900+ +n)}','${r}','${r}');`).join('')}
  create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create function public.has_role(p text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=p)$$;
  create function public.is_supervisor() returns boolean language sql stable security definer as $$select public.has_role('system_supervisor')$$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable security definer as $$select case when public.has_role('system_supervisor') then true
    when p='review' then exists(select 1 from public.admins where id=public.my_admin_id() and role in ('super_admin','general_manager','financial_manager'))
    else exists(select 1 from public.admins where id=public.my_admin_id() and role in ('super_admin','general_manager','financial_manager','accountant')) end$$;
  create function clinic_finance.float_refill_approver() returns boolean language sql stable security definer as $$select clinic_finance.allowed('review') or (public.has_role('accountant') and clinic_finance.allowed('view'))$$;
  create table public.inventory_branches(id uuid primary key,name text);insert into public.inventory_branches values('${U(41)}','الفرع الأول'),('${U(42)}','الفرع الثاني'),('${U(43)}','فرع مخفي');
  create function public.can_see_branch(b uuid) returns boolean language sql stable security definer as $$select b<>'${U(43)}'$$;
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $$begin
    if public.my_admin_id() is null then return jsonb_build_object('visible',false);end if;
    return jsonb_build_object('visible',true,'requests',jsonb_build_array(jsonb_build_object('source','fin_request','id','x','mine',false)),'counts',jsonb_build_object('requests',1,'total',3));end$$;
  revoke all on function public.clinic_review_inbox() from public,anon;grant execute on function public.clinic_review_inbox() to authenticated;
  create table public.inventory_suppliers(id uuid primary key,name text);insert into public.inventory_suppliers values('${U(51)}','مورد الأدوية');
  create table clinic_finance.supplier_month_discounts(id uuid primary key default gen_random_uuid(),supplier_id uuid,month date,basis numeric,percent numeric,amount numeric,document_url text default '',note text default '',status text default 'pending',created_by uuid,created_at timestamptz default now());
  create table clinic_finance.registers(id uuid primary key,name text);insert into clinic_finance.registers values('${U(21)}','الخزينة الرئيسية');
  create table clinic_finance.shifts(id uuid primary key,register_id uuid,status text,ended_at timestamptz);
  insert into clinic_finance.shifts values('${U(31)}','${U(21)}','open',null),('${U(32)}','${U(21)}','reviewed','2026-12-18');
  create table clinic_finance.drawer_floats(id uuid primary key,name text,target numeric,active boolean default true,created_at timestamptz default now());
  insert into clinic_finance.drawer_floats values('${U(61)}','عهدة درج الاستقبال',1000,true,'2026-12-01');
  create table clinic_finance.float_moves(id uuid primary key default gen_random_uuid(),float_id uuid,kind text,amount numeric,reason text default '',source text,source_shift_id uuid,credit_account text,status text,created_by uuid,created_at timestamptz default now());
  create function clinic_finance.float_balance(f uuid) returns numeric language sql stable as $$select 200::numeric$$;
  create table clinic_finance.month_end_parties(key text primary key,name text);insert into clinic_finance.month_end_parties values('vezeeta','فيزيتا');
  create table clinic_finance.platform_audits(id uuid primary key default gen_random_uuid(),party text,from_month date,to_month date,ours numeric,theirs numeric,theirs_ref text,cases int default 0,agreed numeric,reason text,status text default 'pending',created_by uuid,created_at timestamptz default now());
  create table clinic_finance.partners(id uuid primary key,name text);insert into clinic_finance.partners values('${U(71)}','الشريك أ');
  create table clinic_finance.partner_moves(id uuid primary key default gen_random_uuid(),partner_id uuid,kind text,amount numeric,method text,shift_id uuid,reason text,reference text,status text default 'pending',created_by uuid,created_at timestamptz default now());
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),visit_id uuid,kind text);
  create table clinic_finance.employee_debts(id uuid primary key default gen_random_uuid(),kind text,invoice_id uuid,visit_id uuid,person_name text,amount numeric,months int,first_month date,reason text,status text default 'pending',requested_by uuid,requested_at timestamptz default now());
  create table clinic_finance.employee_debt_changes(id uuid primary key default gen_random_uuid(),debt_id uuid,kind text,before_schedule jsonb,after_schedule jsonb,reason text,status text default 'pending',requested_by uuid,requested_at timestamptz default now());
  create function clinic_finance.employee_debt_open_schedule(d uuid) returns jsonb language sql stable as $$select '[{"m":"2027-01","a":200}]'::jsonb$$;
  create table clinic_finance.interbranch_moves(id uuid primary key default gen_random_uuid(),from_branch uuid,to_branch uuid,amount numeric,from_account text,to_account text,reason text,evidence text,status text default 'pending',requested_by uuid,requested_at timestamptz default now());
  revoke all on schema clinic_finance from public, authenticated;revoke all on schema clinic_reception from public, authenticated;
  -- rows (maker = the accountant ${U(3)} unless said otherwise)
  insert into clinic_finance.supplier_month_discounts(id,supplier_id,month,basis,percent,amount,created_by) values('${U(101)}','${U(51)}','2026-11-01',15000,3,450,'${U(3)}'),('${U(102)}','${U(51)}','2026-10-01',1000,null,50,'${U(1)}');
  insert into clinic_finance.supplier_month_discounts(id,supplier_id,month,basis,amount,status,created_by) values('${U(103)}','${U(51)}','2026-09-01',1000,10,'approved','${U(3)}');
  insert into clinic_finance.float_moves(id,float_id,kind,amount,source,source_shift_id,status,created_by) values
    ('${U(111)}','${U(61)}','refill',800,'main','${U(31)}','pending','${U(3)}'),('${U(112)}','${U(61)}','refill',300,'main','${U(31)}','pending','${U(3)}'),
    ('${U(113)}','${U(61)}','refill',800,'shift','${U(32)}','pending','${U(3)}'),('${U(114)}','${U(61)}','refill',800,'account',null,'pending','${U(3)}'),('${U(115)}','${U(61)}','spend',50,null,null,'posted','${U(3)}');
  update clinic_finance.float_moves set credit_account='1112' where id='${U(114)}';
  insert into clinic_finance.platform_audits(id,party,from_month,to_month,ours,theirs,theirs_ref,agreed,reason,created_by) values('${U(121)}','vezeeta','2026-11-01','2026-11-01',1300,1200,'كشف 11',1200,'فرق حالات','${U(3)}');
  insert into clinic_finance.partner_moves(id,partner_id,kind,amount,method,shift_id,reason,created_by) values('${U(131)}','${U(71)}','withdrawal',5000,'bank',null,'سحب','${U(3)}'),('${U(132)}','${U(71)}','deposit',700,'cash','${U(32)}','إيداع','${U(3)}');
  insert into clinic_reception.invoices(visit_id,kind) values('${U(91)}','service');
  insert into clinic_finance.employee_debts(id,kind,invoice_id,visit_id,person_name,amount,months,first_month,reason,requested_by) values
    ('${U(141)}','service','${U(92)}',null,'موظف تجريبي',600,3,'2027-01-01','خدمة','${U(3)}'),('${U(142)}','service',null,'${U(93)}','موظف آخر',300,1,'2027-01-01','قبل التنفيذ','${U(3)}'),
    ('${U(143)}','service',null,'${U(91)}','موظف ثالث',200,1,'2027-01-01','بعد التنفيذ','${U(1)}');
  insert into clinic_finance.employee_debts(id,kind,person_name,amount,months,first_month,reason,status,requested_by) values('${U(144)}','service','قديم',100,1,'2026-12-01','x','approved','${U(3)}');
  insert into clinic_finance.employee_debt_changes(id,debt_id,kind,before_schedule,after_schedule,reason,requested_by) values
    ('${U(151)}','${U(144)}','postpone','[{"m":"2027-01","a":200}]','[{"m":"2027-02","a":200}]','تأجيل','${U(3)}'),('${U(152)}','${U(144)}','resplit','[{"m":"2026-12","a":100}]','[]','تقسيم','${U(3)}');
  insert into clinic_finance.interbranch_moves(id,from_branch,to_branch,amount,from_account,to_account,reason,evidence,requested_by) values
    ('${U(161)}','${U(41)}','${U(42)}',2000,'1112','1112','تحويل','إيصال 7','${U(3)}'),('${U(162)}','${U(41)}','${U(43)}',100,'1112','1112','مخفي','x','${U(3)}');`);
 // stand-ins the live file's seeded part needs (columns it writes + the four decide RPCs, maker ≠ checker, blocked visit refused)
 await db.exec(`alter table clinic_finance.supplier_month_discounts add column invoices jsonb, add column token uuid;
  alter table clinic_finance.float_moves add column token uuid;alter table clinic_finance.partner_moves add column token uuid;
  alter table clinic_finance.partners add column active boolean default true, add column created_at timestamptz default now();
  alter table clinic_finance.employee_debts add column workspace_id uuid, add column patient_id uuid, add column person_id uuid, add column relation text, add column token uuid;
  create table clinic_reception.visits(id uuid primary key,workspace_id uuid,patient_id uuid,opened_at timestamptz default now());insert into clinic_reception.visits values('${U(95)}','${U(96)}','${U(97)}');
  create schema clinic_people;create table clinic_people.people(id uuid primary key);insert into clinic_people.people values('${U(98)}');
  create function public.clinic_finance_supplier_discount(a text,p jsonb) returns jsonb language plpgsql security definer as $f$declare d record;begin
    if not clinic_finance.allowed('review') then raise exception 'denied';end if;
    select * into d from clinic_finance.supplier_month_discounts where id=(p->>'id')::uuid and status='pending';if not found then raise exception 'gone';end if;
    if d.created_by=public.my_admin_id() then raise exception 'maker';end if;
    if not (p->>'approve')::boolean and length(coalesce(p->>'note',''))<3 then raise exception 'note';end if;
    update clinic_finance.supplier_month_discounts set status=case when (p->>'approve')::boolean then 'approved' else 'rejected' end where id=d.id;return '{}';end$f$;
  create function public.clinic_finance_drawer_float(a text,p jsonb,t uuid) returns jsonb language plpgsql security definer as $f$declare m record;begin
    if not clinic_finance.float_refill_approver() then raise exception 'denied';end if;
    select * into m from clinic_finance.float_moves where id=(p->>'id')::uuid and kind='refill' and status='pending';if not found then raise exception 'gone';end if;
    if m.created_by=public.my_admin_id() then raise exception 'maker';end if;
    if (p->>'approve')::boolean and m.amount<>(select target from clinic_finance.drawer_floats where id=m.float_id)-clinic_finance.float_balance(m.float_id) then raise exception 'balance changed';end if;
    update clinic_finance.float_moves set status=case when (p->>'approve')::boolean then 'approved' else 'rejected' end where id=m.id;return '{}';end$f$;
  create function public.clinic_finance_partner(a text,p jsonb) returns jsonb language plpgsql security definer as $f$declare m record;begin
    if not (public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin')) then raise exception 'denied';end if;
    select * into m from clinic_finance.partner_moves where id=(p->>'id')::uuid and status='pending';if not found then raise exception 'gone';end if;
    if m.created_by=public.my_admin_id() then raise exception 'maker';end if;
    update clinic_finance.partner_moves set status=case when (p->>'ok')::boolean then 'approved' else 'rejected' end where id=m.id;return '{}';end$f$;
  create function public.clinic_finance_employee_debt(a text,p jsonb) returns jsonb language plpgsql security definer as $f$declare x record;begin
    if not (public.has_role('financial_manager') or public.has_role('super_admin')) then raise exception 'denied';end if;
    select * into x from clinic_finance.employee_debts where id=(p->>'id')::uuid and status='pending';if not found then raise exception 'gone';end if;
    if x.requested_by=public.my_admin_id() then raise exception 'maker';end if;
    if (p->>'ok')::boolean and x.invoice_id is null and not exists(select 1 from clinic_reception.invoices i where i.visit_id=x.visit_id and i.kind='service') then raise exception 'الزيارة لسه ما اتنفذتش';end if;
    update clinic_finance.employee_debts set status=case when (p->>'ok')::boolean then 'approved' else 'rejected' end where id=x.id;return '{}';end$f$;
  revoke all on function public.clinic_finance_supplier_discount(text,jsonb),public.clinic_finance_drawer_float(text,jsonb,uuid),public.clinic_finance_partner(text,jsonb),public.clinic_finance_employee_debt(text,jsonb) from public;
  grant execute on function public.clinic_finance_supplier_discount(text,jsonb),public.clinic_finance_drawer_float(text,jsonb,uuid),public.clinic_finance_partner(text,jsonb),public.clinic_finance_employee_debt(text,jsonb) to authenticated;
  revoke all on schema clinic_people from public, authenticated;`);
 return db;}
async function as(db,n){await db.exec(`select set_config('request.jwt.claim.sub','${U(900+n)}',false)`);await db.exec('set role authenticated');
 const r=(await db.query('select public.clinic_review_inbox() v')).rows[0].v;await db.exec('reset role');return r;}
const by=(v,s)=>(v.requests||[]).filter(e=>e.source===s),find=(v,id)=>(v.requests||[]).find(e=>e.id===id);
const SRC=['supplier_discount','float_refill','platform_audit','partner_move','employee_debt','debt_change','interbranch'];
(async()=>{
 // the live dry-run file, as written, on stand-ins
 {const db=await fresh();const res=await db.exec(L);const rows=res.find(r=>r.fields&&r.fields.some(f=>f.name==='chk')).rows;
  for(const r of rows)assert.equal(r.ok,true,'live check '+r.chk+' '+r.detail);assert.ok(rows.find(r=>r.chk==='999 all checks'));for(const c of ['05','06','07','08','09','10'])assert.ok(rows.some(r=>r.chk.startsWith(c+' ')),'live check '+c+' present');
  assert.equal((await db.query("select to_regprocedure('clinic_finance.review_inbox_before_fin2a()') x")).rows[0].x,null,'live file keeps nothing');await db.close();}
 const db=await fresh();const before=(await db.query("select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m")).rows[0].m;
 const old=await as(db,1);
 await db.exec(M);
 await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // FM: all seven
 const fm=await as(db,1);
 assert.equal(by(fm,'supplier_discount').length,2);assert.equal(by(fm,'float_refill').length,4,'refills only, not the spend');assert.equal(by(fm,'platform_audit').length,1);
 assert.equal(by(fm,'partner_move').length,2);assert.equal(by(fm,'employee_debt').length,3,'pending only');assert.equal(by(fm,'debt_change').length,2);
 assert.equal(by(fm,'interbranch').length,1,'hidden branch left out');
 const sd=find(fm,U(101));assert.equal(sd.supplier,'مورد الأدوية');assert.equal(+sd.amount,450);assert.equal(sd.rpc,'clinic_finance_supplier_discount');assert.equal(sd.action,'review');assert.equal(sd.mine,false);
 assert.equal(find(fm,U(102)).mine,true,'FM own discount = mine');
 assert.equal(find(fm,U(111)).approve_blocked,null,'800 = 1000 − 200 and main shift open');
 assert.match(find(fm,U(112)).approve_blocked,/رصيد العهدة اتغيّر/);assert.match(find(fm,U(113)).approve_blocked,/اتقفلت/);assert.equal(find(fm,U(114)).approve_blocked,null,'account source: no shift');
 assert.equal(find(fm,U(114)).account,'1112');assert.equal(find(fm,U(111)).float,'عهدة درج الاستقبال');assert.equal(find(fm,U(111)).register,'الخزينة الرئيسية');
 assert.equal(find(fm,U(121)).party,'فيزيتا');assert.equal(+find(fm,U(121)).amount,1200);assert.equal(find(fm,U(121)).action,'audit_review');
 assert.equal(find(fm,U(131)).approve_blocked,null);assert.match(find(fm,U(132)).approve_blocked,/وردية الخزينة الرئيسية اتقفلت/);
 assert.equal(find(fm,U(141)).approve_blocked,null);assert.match(find(fm,U(142)).approve_blocked,/ما اتنفذتش/);assert.equal(find(fm,U(143)).approve_blocked,null);assert.equal(find(fm,U(143)).mine,true);
 assert.equal(find(fm,U(151)).approve_blocked,null);assert.match(find(fm,U(152)).approve_blocked,/جدول الأقساط اتغيّر/);assert.equal(find(fm,U(151)).employee,'قديم');
 const ib=find(fm,U(161));assert.equal(ib.from,'الفرع الأول');assert.equal(ib.to,'الفرع الثاني');assert.equal(ib.rpc,'clinic_finance_interbranch');
 const added=fm.requests.length-old.requests.length,mineN=fm.requests.filter(e=>SRC.includes(e.source)&&e.mine).length;
 assert.equal(added,15);assert.equal(mineN,2);assert.equal(fm.counts.requests,old.counts.requests+added-mineN,'count = not-mine new rows');assert.equal(fm.counts.total,old.counts.total+added-mineN);
 // GM: no employee debt / debt change (FM / super only)
 const gm=await as(db,2);for(const s of ['supplier_discount','float_refill','platform_audit','partner_move','interbranch'])assert.ok(by(gm,s).length>0,'GM '+s);
 assert.equal(by(gm,'employee_debt').length+by(gm,'debt_change').length,0,'GM: no employee debt');
 // accountant: the float refill only (and it is his own → mine, not counted)
 const ac=await as(db,3);assert.deepEqual([...new Set(ac.requests.filter(e=>SRC.includes(e.source)).map(e=>e.source))],['float_refill']);
 assert.ok(by(ac,'float_refill').every(e=>e.mine));assert.equal(ac.counts.requests,1,'own rows not counted');
 // page manager / system supervisor: nothing new
 for(const n of [4,5]){const v=await as(db,n);assert.equal(v.requests.filter(e=>SRC.includes(e.source)).length,0,ROLES[n]+' sees none');}
 // super admin: everything
 const sa=await as(db,6);assert.equal(sa.requests.filter(e=>SRC.includes(e.source)).length,15);
 // a missing table leaves the rest
 await db.exec('drop table clinic_finance.platform_audits');const fm2=await as(db,1);assert.equal(by(fm2,'platform_audit').length,0);assert.equal(by(fm2,'partner_move').length,2);
 // exact rollback
 await db.exec(RB);
 assert.equal((await db.query("select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m")).rows[0].m,before,'rollback exact');
 assert.equal((await db.query("select has_function_privilege('authenticated','public.clinic_review_inbox()','execute') a, has_function_privilege('anon','public.clinic_review_inbox()','execute') b")).rows[0].a,true);
 assert.equal((await db.query("select to_regprocedure('clinic_finance.review_inbox_before_fin2a()') x")).rows[0].x,null);
 await db.close();
 console.log('PASS inbox finance 2a SQL: live file all true on stand-ins, seven sources per RPC gate (FM / GM / accountant / page / supervisor / super), mine not counted, approve_blocked reasons, hidden branch, missing table, re-run refused, exact rollback.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
