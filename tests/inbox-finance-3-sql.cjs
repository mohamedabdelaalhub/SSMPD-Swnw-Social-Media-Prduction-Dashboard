// ci:fast
// 20261219390000 finance batch 3 (pricing) — «للمراجعة النهاردة» lists pending price lists, custom packages, exceptional discounts / doctor
// waivers on a line and permanent waiver terms, each with its EXISTING RPC and the SAME visibility as that RPC. PGlite over stand-ins shaped
// like the live tables (real roles: claims + role authenticated, no USAGE on the private schemas): visibility per role (FM / GM / accountant
// / page / supervisor / super / doctor), mine (maker; never on a price list — one approver by design), approve_blocked (draft import
// batches, overlapping center list, line executed), live workspaces only, workspace access for packages, confirm_ref_required for a
// super-admin waiver, the live dry-run file runs here as written (every check true), re-run refused, exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261219390000_inbox_finance_3.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261219390000_inbox_finance_3.rollback.sql','utf8');
const L=fs.readFileSync('tests/inbox-finance-3-live-rollback.sql','utf8');
const body=M.split('-- >>> body >>>\n')[1].split('-- <<< body <<<')[0],rb=RB.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
assert.ok(L.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
assert.ok(L.includes('-- >>> rollback >>>\n'+rb+'-- <<< rollback <<<'),'live rollback == rollback file');assert.ok(/rollback;\s*$/.test(L));
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
const ROLES={1:'financial_manager',2:'general_manager',3:'accountant',4:'page_manager',5:'system_supervisor',6:'super_admin',8:'doctor'};
async function fresh(){const db=new PGlite();
 await db.exec(`create role authenticated;create role anon;create schema clinic_finance;create schema clinic_reception;create schema clinic_prices;create schema auth;
  create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean default true);
  ${Object.entries(ROLES).map(([n,r])=>`insert into public.admins(id,user_id,name,role) values('${U(n)}','${U(900+ +n)}','${r}','${r}');`).join('')}
  create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create function public.has_role(p text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=p)$$;
  create function public.is_supervisor() returns boolean language sql stable security definer as $$select public.has_role('system_supervisor')$$;
  create function public.can_approve_contracts() returns boolean language sql stable security definer as $$select public.has_role('super_admin') or public.has_role('financial_manager')$$;
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $$begin
    if public.my_admin_id() is null then return jsonb_build_object('visible',false);end if;
    return jsonb_build_object('visible',true,'requests',jsonb_build_array(jsonb_build_object('source','fin_request','id','x','mine',false)),'counts',jsonb_build_object('requests',1,'total',3));end$$;
  revoke all on function public.clinic_review_inbox() from public,anon;grant execute on function public.clinic_review_inbox() to authenticated;
  create table public.contracting_entities(id uuid primary key,name text);insert into public.contracting_entities values('${U(31)}','شركة تجريبية');
  create table public.contracting_entity_contracts(id uuid primary key,entity_id uuid);insert into public.contracting_entity_contracts values('${U(32)}','${U(31)}');
  create table clinic_prices.lists(id uuid primary key default gen_random_uuid(),name text,version int,contract_id uuid,mode text,fallback text,valid_from date,valid_to date,notes text default '',status text default 'draft',created_by uuid,created_at timestamptz default now(),list_kind text default 'center',deleted_at timestamptz,check(list_kind<>'offer' or mode='fixed'));
  create table clinic_prices.items(id uuid primary key default gen_random_uuid(),list_id uuid);
  create table clinic_prices.batches(id uuid primary key default gen_random_uuid(),list_id uuid,status text);
  create table clinic_prices.audit(id serial,actor_id uuid,action text,list_id uuid,created_at timestamptz default now());
  create table clinic_reception.workspaces(id uuid primary key,mode text);insert into clinic_reception.workspaces values('${U(11)}','live'),('${U(12)}','trial'),('${U(13)}','live');
  create table clinic_reception.patients(id uuid primary key,workspace_id uuid,file_no text);insert into clinic_reception.patients values('${U(21)}','${U(11)}','F-12');
  create table clinic_reception.providers(id uuid primary key,workspace_id uuid,name text,doctor_key text,active boolean default true,admin_id uuid);
  insert into clinic_reception.providers values('${U(22)}','${U(11)}','د. تجريبي','dr1',true,'${U(8)}');
  create table clinic_reception.services(id uuid primary key,workspace_id uuid,code text,name text,price numeric,active boolean default true);insert into clinic_reception.services values('${U(23)}','${U(11)}','S1','ليزر',500,true);
  create table clinic_reception.visits(id uuid primary key,patient_id uuid);insert into clinic_reception.visits values('${U(24)}','${U(21)}');
  create table clinic_reception.orders(id uuid primary key,workspace_id uuid,visit_id uuid,service_id uuid,snapshot jsonb default '{}',status text default 'ordered',created_at timestamptz default now());
  insert into clinic_reception.orders(id,workspace_id,visit_id,service_id) values('${U(25)}','${U(11)}','${U(24)}','${U(23)}'),('${U(26)}','${U(11)}','${U(24)}','${U(23)}'),('${U(27)}','${U(12)}','${U(24)}','${U(23)}'),('${U(28)}','${U(11)}','${U(24)}','${U(23)}');
  create function clinic_reception.access(w uuid,a text) returns uuid language plpgsql security definer as $$begin
    if w='${U(13)}' then raise exception 'denied';end if;return public.my_admin_id();end$$;
  create function clinic_reception.custom_package_approver() returns boolean language sql stable security definer as $$select public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager')$$;
  create function clinic_reception.line_relief_can_approve(p numeric) returns boolean language sql stable security definer as $$select public.has_role('super_admin') or (p<=50 and (public.has_role('general_manager') or public.has_role('financial_manager')))$$;
  create function clinic_reception.line_relief_is_doctor(p uuid) returns boolean language sql stable security definer as $$select exists(select 1 from clinic_reception.providers where id=p and admin_id=public.my_admin_id())$$;
  create function clinic_reception.line_relief_finance(d boolean) returns boolean language sql stable security definer as $$select public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager')$$;
  create function clinic_reception.line_relief_block(o uuid) returns text language sql stable as $$select case when o='${U(26)}' then 'الخدمة اتنفذت — ارفض الطلب' end$$;
  create function clinic_reception.line_relief_waiver_block(o uuid) returns text language sql stable as $$select null::text$$;
  create table clinic_reception.custom_package_requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,provider_id uuid,service_id uuid,visits int,price_per_visit numeric,list_price numeric,validity_days int default 120,first_percent numeric,upfront_discount numeric default 0,note text default '',status text default 'pending',requested_by uuid,requested_at timestamptz default now(),token uuid);
  create table clinic_reception.line_reliefs(id uuid primary key default gen_random_uuid(),workspace_id uuid,order_id uuid,kind text,percent numeric,amount numeric,gross numeric,provider_id uuid,band text,reason text,status text default 'pending',created_by uuid,created_at timestamptz default now(),token uuid);
  create table clinic_finance.doctor_contracts(id uuid primary key,doctor_key text,doctor_name text,status text,created_at timestamptz default now());insert into clinic_finance.doctor_contracts values('${U(41)}','dr1','د. من العقد','active');
  create table clinic_finance.doctor_fee_waiver_terms(id uuid primary key default gen_random_uuid(),contract_id uuid,doctor_key text,service_code text,valid_from date,reason text,status text default 'pending',created_by uuid,created_at timestamptz default now(),token uuid);
  -- stand-ins for the three decide RPCs (live file): same argument names; maker ≠ checker where the live one has it; note rules
  create function public.price_lists_command(p_action text,p_payload jsonb) returns uuid language plpgsql security definer as $f$begin
    if not public.can_approve_contracts() then raise exception 'denied';end if;if length(coalesce(p_payload->>'review_note',''))<3 then raise exception 'note';end if;
    if p_payload->>'decision'='active' and not exists(select 1 from clinic_prices.items where list_id=(p_payload->>'id')::uuid) then raise exception 'أضف سعر خدمة واحدًا على الأقل';end if;
    update clinic_prices.lists set status=p_payload->>'decision' where id=(p_payload->>'id')::uuid and status='pending';if not found then raise exception 'gone';end if;return null;end$f$;
  create function public.clinic_reception_custom_package(p_workspace uuid,p_action text,p_payload jsonb) returns jsonb language plpgsql security definer as $f$declare r record;begin
    perform clinic_reception.access(p_workspace,'view');if not clinic_reception.custom_package_approver() then raise exception 'denied';end if;
    select * into r from clinic_reception.custom_package_requests where id=(p_payload->>'id')::uuid and workspace_id=p_workspace and status='pending';if not found then raise exception 'gone';end if;
    if r.requested_by=public.my_admin_id() then raise exception 'maker';end if;if not (p_payload->>'approve')::boolean and length(coalesce(p_payload->>'note',''))<3 then raise exception 'note';end if;
    update clinic_reception.custom_package_requests set status=case when (p_payload->>'approve')::boolean then 'approved' else 'rejected' end where id=r.id;return '{}';end$f$;
  create function public.clinic_reception_line_relief(p_workspace uuid,p_action text,p_payload jsonb default '{}',p_token uuid default null) returns jsonb language plpgsql security definer as $f$declare r record;begin
    if p_action='decide' then
      select * into r from clinic_reception.line_reliefs where id=(p_payload->>'id')::uuid and workspace_id=p_workspace and status='pending';if not found then raise exception 'gone';end if;
      if r.created_by=public.my_admin_id() then raise exception 'maker';end if;
      update clinic_reception.line_reliefs set status=case when (p_payload->>'approve')::boolean then 'approved' else 'rejected' end where id=r.id;
    elsif p_action='term_decide' then
      if not exists(select 1 from clinic_reception.workspaces where id=p_workspace and mode='live') then raise exception 'live only';end if;
      select * into r from clinic_finance.doctor_fee_waiver_terms where id=(p_payload->>'id')::uuid and status='pending';if not found then raise exception 'gone';end if;
      if r.created_by=public.my_admin_id() then raise exception 'maker';end if;
      update clinic_finance.doctor_fee_waiver_terms set status=case when (p_payload->>'approve')::boolean then 'active' else 'rejected' end where id=r.id;
    end if;return '{}';end$f$;
  revoke all on function public.price_lists_command(text,jsonb),public.clinic_reception_custom_package(uuid,text,jsonb),public.clinic_reception_line_relief(uuid,text,jsonb,uuid) from public;
  grant execute on function public.price_lists_command(text,jsonb),public.clinic_reception_custom_package(uuid,text,jsonb),public.clinic_reception_line_relief(uuid,text,jsonb,uuid) to authenticated;
  revoke all on schema clinic_finance from public, authenticated;revoke all on schema clinic_reception from public, authenticated;revoke all on schema clinic_prices from public, authenticated;
  -- rows (maker = the accountant ${U(3)} unless said otherwise)
  insert into clinic_prices.lists(id,name,version,mode,fallback,valid_from,valid_to,status,created_by,list_kind) values
    ('${U(101)}','عروض رأس السنة',1,'fixed','base','2026-12-19','2027-01-15','pending','${U(1)}','offer'),
    ('${U(102)}','لائحة 2027',1,'fixed','base','2027-01-01','2027-12-31','pending','${U(3)}','center'),
    ('${U(103)}','لائحة 2026',1,'fixed','base','2026-01-01','2027-03-31','active','${U(3)}','center'),
    ('${U(104)}','لائحة محذوفة',1,'fixed','base','2027-01-01','2027-12-31','pending','${U(3)}','offer'),('${U(105)}','مسودة',1,'fixed','base','2027-01-01','2027-12-31','draft','${U(3)}','offer');
  update clinic_prices.lists set deleted_at=now() where id='${U(104)}';
  insert into clinic_prices.lists(id,name,version,contract_id,mode,fallback,valid_from,valid_to,status,created_by,list_kind) values('${U(106)}','لائحة جهة',2,'${U(32)}','fixed','base','2027-01-01','2027-12-31','pending','${U(3)}','center');
  insert into clinic_prices.batches(list_id,status) values('${U(106)}','draft');insert into clinic_prices.items(list_id) select '${U(101)}' from generate_series(1,3);
  insert into clinic_prices.audit(actor_id,action,list_id,created_at) values('${U(3)}','submit','${U(102)}','2026-12-18 10:00+02');
  insert into clinic_reception.custom_package_requests(id,workspace_id,patient_id,provider_id,service_id,visits,price_per_visit,list_price,upfront_discount,requested_by) values
    ('${U(111)}','${U(11)}','${U(21)}','${U(22)}','${U(23)}',6,400,500,10,'${U(3)}'),('${U(112)}','${U(12)}','${U(21)}','${U(22)}','${U(23)}',2,400,500,0,'${U(3)}'),
    ('${U(113)}','${U(13)}','${U(21)}','${U(22)}','${U(23)}',2,400,500,0,'${U(3)}'),('${U(114)}','${U(11)}','${U(21)}','${U(22)}','${U(23)}',2,500,500,0,'${U(1)}');
  insert into clinic_reception.line_reliefs(id,workspace_id,order_id,kind,percent,amount,gross,provider_id,band,reason,created_by) values
    ('${U(121)}','${U(11)}','${U(25)}','discount',30,150,500,null,'manager','خصم استثنائي','${U(3)}'),('${U(122)}','${U(11)}','${U(26)}','discount',70,350,500,null,'owner','خصم كبير','${U(3)}'),
    ('${U(123)}','${U(11)}','${U(25)}','waiver',20,100,500,'${U(22)}',null,'تنازل الطبيب','${U(3)}'),('${U(124)}','${U(12)}','${U(27)}','discount',10,50,500,null,'manager','تجريبي','${U(3)}');
  insert into clinic_finance.doctor_fee_waiver_terms(id,contract_id,doctor_key,service_code,valid_from,reason,created_by) values('${U(131)}','${U(41)}','dr1','S1','2027-01-01','تنازل دائم','${U(3)}'),('${U(132)}','${U(41)}','dr9','ZZ','2027-01-01','آخر','${U(1)}');`);
 return db;}
async function as(db,n){await db.exec(`select set_config('request.jwt.claim.sub','${U(900+n)}',false)`);await db.exec('set role authenticated');
 const r=(await db.query('select public.clinic_review_inbox() v')).rows[0].v;await db.exec('reset role');return r;}
const by=(v,s)=>(v.requests||[]).filter(e=>e.source===s),find=(v,id)=>(v.requests||[]).find(e=>e.id===id);
const SRC=['price_list','custom_package','line_relief','waiver_term'];
(async()=>{
 {const db=await fresh();const res=await db.exec(L);const rows=res.find(r=>r.fields&&r.fields.some(f=>f.name==='chk')).rows;
  for(const r of rows)assert.equal(r.ok,true,'live check '+r.chk+' '+r.detail);assert.ok(rows.find(r=>r.chk==='999 all checks'));
  for(const c of ['00','01','02','03','04','05','06','07','08','09','10'])assert.ok(rows.some(r=>r.chk.startsWith(c+' ')),'live check '+c+' present');
  assert.match(rows.find(r=>r.chk.startsWith('10 ')).detail,/price_list rejected.*decided 4/);
  assert.equal((await db.query("select to_regprocedure('clinic_finance.review_inbox_before_fin3()') x")).rows[0].x,null,'live file keeps nothing');await db.close();}
 const db=await fresh();const before=(await db.query("select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m")).rows[0].m;
 const old=await as(db,6);
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // super admin: everything (price lists: pending, not deleted; packages: live + openable workspace; reliefs: live only; terms)
 const sa=await as(db,6);
 assert.deepEqual(by(sa,'price_list').map(e=>e.id).sort(),[U(101),U(102),U(106)]);assert.deepEqual(by(sa,'custom_package').map(e=>e.id).sort(),[U(111),U(114)]);
 assert.deepEqual(by(sa,'line_relief').map(e=>e.id).sort(),[U(121),U(122),U(123)]);assert.equal(by(sa,'waiver_term').length,2);
 const p1=find(sa,U(101));assert.equal(p1.kind,'offer');assert.equal(+p1.items,3);assert.equal(p1.mine,false,'one approver');assert.equal(p1.approve_blocked,null);assert.equal(p1.rpc,'price_lists_command');assert.equal(p1.action,'review');
 assert.match(find(sa,U(102)).approve_blocked,/تتداخل مع لائحة مركز معتمدة/);assert.match(String(find(sa,U(102)).at),/2026-12-18/,'submitted at');
 const p6=find(sa,U(106));assert.match(p6.approve_blocked,/دفعات استيراد/);assert.equal(p6.entity,'شركة تجريبية');assert.equal(p6.contract,true);
 const c1=find(sa,U(111));assert.equal(+c1.amount,2160,'6 × 400 × 0.9');assert.equal(+c1.off_percent,20);assert.equal(c1.workspace_id,U(11));assert.equal(c1.service,'ليزر');assert.equal(c1.file_no,'F-12');assert.equal(c1.rpc,'clinic_reception_custom_package');
 const l1=find(sa,U(121));assert.equal(l1.approve_blocked,null);assert.equal(l1.action,'decide');assert.equal(l1.service,'ليزر');assert.equal(l1.confirm_ref_required,false);
 assert.match(find(sa,U(122)).approve_blocked,/اتنفذت/);assert.equal(find(sa,U(123)).confirm_ref_required,true,'super approving for the doctor');assert.equal(find(sa,U(123)).doctor,'د. تجريبي');
 const t1=find(sa,U(131));assert.equal(t1.workspace_id,U(11),'live workspace');assert.equal(t1.doctor,'د. تجريبي');assert.equal(t1.service,'ليزر');assert.equal(t1.action,'term_decide');
 assert.equal(find(sa,U(132)).doctor,'د. من العقد');assert.equal(find(sa,U(132)).service,'ZZ');
 const added=sa.requests.length-old.requests.length;assert.equal(added,10);assert.equal(sa.counts.requests,old.counts.requests+10,'super: none mine');
 // FM: lists (one approver — own list not mine), packages (own = mine), discounts ≤ 50% only, no waivers (not the doctor), terms (own = mine)
 const fm=await as(db,1);assert.equal(by(fm,'price_list').length,3);assert.equal(find(fm,U(101)).mine,false);
 assert.equal(find(fm,U(114)).mine,true);assert.deepEqual(by(fm,'line_relief').map(e=>e.id),[U(121)]);assert.equal(find(fm,U(132)).mine,true);
 assert.equal(fm.counts.requests,1+3+1+1+1,'FM count without own rows');
 // GM: no price lists (super / FM only), packages, discount ≤ 50%, terms
 const gm=await as(db,2);assert.equal(by(gm,'price_list').length,0);assert.equal(by(gm,'custom_package').length,2);assert.equal(by(gm,'line_relief').length,1);assert.equal(by(gm,'waiver_term').length,2);
 // the doctor himself: his waiver, no confirm reference needed
 const dr=await as(db,8);assert.deepEqual(by(dr,'line_relief').map(e=>e.id),[U(123)]);assert.equal(find(dr,U(123)).confirm_ref_required,false);
 assert.equal(by(dr,'price_list').length+by(dr,'custom_package').length+by(dr,'waiver_term').length,0);
 // accountant / page / supervisor: nothing
 for(const n of [3,4,5]){const v=await as(db,n);assert.equal(v.requests.filter(e=>SRC.includes(e.source)).length,0,ROLES[n]+' sees none');}
 // a missing helper leaves the rest
 await db.exec('drop function clinic_reception.line_relief_block(uuid)');const sa2=await as(db,6);assert.equal(find(sa2,U(122)).approve_blocked,null,'helper missing → no block, no crash');assert.equal(by(sa2,'price_list').length,3);
 await db.exec('drop table clinic_prices.batches');assert.equal(by(await as(db,6),'price_list').length,0,'a broken part drops itself only');assert.equal(by(await as(db,6),'waiver_term').length,2);
 await db.exec(RB);
 assert.equal((await db.query("select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) m")).rows[0].m,before,'rollback exact');
 assert.equal((await db.query("select has_function_privilege('authenticated','public.clinic_review_inbox()','execute') a")).rows[0].a,true);
 assert.equal((await db.query("select to_regprocedure('clinic_finance.inbox3_relief_block(uuid,boolean)') x")).rows[0].x,null);
 await db.close();
 console.log('PASS inbox finance 3 SQL: live file all true on stand-ins, four pricing sources per RPC gate (FM / GM / accountant / page / supervisor / super / doctor), one-approver lists, mine, blocks, live workspaces, package access, confirm_ref, re-run refused, exact rollback.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
