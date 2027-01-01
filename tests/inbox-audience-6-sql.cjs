// ci:fast
// 20261220040000 — wider audience of «للمراجعة النهاردة» (owner 2026-12-20): store staff, HR staff and direct managers get a NARROW inbox
// (only the inventory / HR rows their RPCs let them decide, no other group, HR money hidden unless salary_visible). PGlite over stand-ins shaped
// like the live chain (the base carries the live anchor «if not (fin_view or fin_review or desk or rx) then»; a middle wrapper adds a finance
// row for anyone visible, inventory / HR rows by their own gates): the live dry-run file runs here as written (every check true); the existing
// audience is unchanged; an employee, a storekeeper of an inactive store and a page manager see nothing; the anchor must be there exactly once;
// re-run refused; exact rollback (both functions byte for byte).
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261220040000_inbox_audience_6.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261220040000_inbox_audience_6.rollback.sql','utf8');
const L=fs.readFileSync('tests/inbox-audience-6-live-rollback.sql','utf8');
const body=M.split('-- >>> body >>>\n')[1].split('-- <<< body <<<')[0],rb=RB.split('-- >>> rollback >>>\n')[1].split('-- <<< rollback <<<')[0];
assert.ok(L.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
assert.ok(L.includes('-- >>> rollback >>>\n'+rb+'-- <<< rollback <<<'),'live rollback == rollback file');assert.ok(/rollback;\s*$/.test(L));
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');const CENTRAL='00000000-0000-4000-8000-000000000001',OLD=U(99);
// 1 super · 2 FM · 3 storekeeper (central) · 4 HR officer · 5 direct manager of E · 6 employee E · 7 page manager · 8 storekeeper of an inactive store
const ACT={1:['super_admin',false],2:['financial_manager',false],3:['page_manager',false],4:['page_manager',true],5:['page_manager',false],6:['page_manager',false],7:['page_manager',false],8:['page_manager',false]};
const STANDINS=(anchor)=>`create role authenticated;create role anon;create schema clinic_finance;create schema clinic_people;create schema clinic_reception;create schema auth;
  create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid unique,email text,name text,role text,active boolean default true,has_hr_access boolean default false);
  ${Object.entries(ACT).map(([n,[r,h]])=>`insert into auth.users(id) values('${U(900+ +n)}');insert into public.admins(id,user_id,name,role,has_hr_access) values('${U(n)}','${U(900+ +n)}','${r}${n}','${r}',${h});`).join('')}
  create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create function public.has_role(p text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=p)$$;
  create function public.is_supervisor() returns boolean language sql stable security definer as $$select public.has_role('system_supervisor')$$;
  create function public.is_super() returns boolean language sql stable security definer as $$select public.has_role('super_admin')$$;
  create function public.guard_people_price_grants() returns trigger language plpgsql security definer as $$begin
    if not public.is_super() then
      if tg_op='INSERT' then if new.has_hr_access then raise exception 'الصلاحيات للسوبر أدمن';end if;
      elsif new.has_hr_access is distinct from old.has_hr_access then raise exception 'الصلاحيات للسوبر أدمن';end if;
    end if;return new;end$$;
  create trigger guard_people_price_grants before insert or update on public.admins for each row execute function public.guard_people_price_grants();
  create function clinic_finance.allowed(p text) returns boolean language sql stable security definer as $$select public.has_role('super_admin') or public.has_role('financial_manager')$$;
  create table public.inventory_locations(id uuid primary key,active boolean default true,created_at timestamptz default now());
  insert into public.inventory_locations values('${CENTRAL}',true),('${U(88)}',false);
  create table public.inventory_location_staff(location_id uuid,admin_id uuid,responsibility text,primary key(location_id,admin_id,responsibility));
  insert into public.inventory_location_staff values('${CENTRAL}','${U(3)}','storekeeper'),('${U(88)}','${U(8)}','storekeeper'),('${CENTRAL}','${U(7)}','receiver');
  create table public.inventory_items(id uuid primary key default gen_random_uuid(),active boolean default true,created_at timestamptz default now());insert into public.inventory_items default values;
  create table public.inventory_requests(id uuid primary key default gen_random_uuid(),request_type text,status text,requester_id uuid,note text,staff_supply boolean default false,
    supply_location_id uuid,reviewer_id uuid,review_note text,reviewed_at timestamptz,created_at timestamptz default now());
  create table public.inventory_request_lines(request_id uuid,item_id uuid,quantity numeric);
  create function public.inventory_supply_can_manage(p uuid) returns boolean language sql stable security definer as $$
    select public.has_role('super_admin') or exists(select 1 from public.inventory_location_staff s join public.inventory_locations l on l.id=s.location_id and l.active
      where s.location_id=p and s.admin_id=public.my_admin_id() and s.responsibility in ('storekeeper','manager'))$$;
  create function public.inventory_supply_process(p_id uuid,p_action text,p_note text default '') returns void language plpgsql security definer as $$
  declare r public.inventory_requests;begin
    select * into r from public.inventory_requests where id=p_id and staff_supply;
    if not found or not public.inventory_supply_can_manage(r.supply_location_id) then raise exception 'غير مسموح بمعالجة الطلب';end if;
    if r.status<>'pending' or p_action<>'reject' or length(trim(p_note))<2 then raise exception 'refused';end if;
    update public.inventory_requests set status='rejected',reviewer_id=public.my_admin_id(),review_note=p_note,reviewed_at=now() where id=p_id;end$$;
  create sequence clinic_people.s;
  create table clinic_people.people(id uuid primary key default gen_random_uuid(),admin_id uuid unique,full_name text not null,manager_id uuid,status text not null default 'active',
    created_by uuid not null,created_at timestamptz default now());
  insert into clinic_people.people(id,admin_id,full_name,created_by) values('${U(55)}','${U(5)}','مدير','${U(1)}');
  insert into clinic_people.people(id,admin_id,full_name,manager_id,created_by) values('${U(56)}','${U(6)}','موظف','${U(55)}','${U(1)}');
  create table clinic_people.requests(id uuid primary key default gen_random_uuid(),person_id uuid not null,kind text not null,from_date date,to_date date,units numeric,note text,
    status text not null default 'pending',created_by uuid not null,created_at timestamptz default now(),reviewed_by uuid,review_note text);
  create table clinic_people.overtime_requests(id uuid primary key default gen_random_uuid(),person_id uuid not null,day date,minutes int,reason text,status text not null default 'pending',
    created_by uuid not null,created_at timestamptz default now(),reviewed_by uuid,review_note text);
  insert into clinic_people.overtime_requests(person_id,day,minutes,reason,created_by) values('${U(56)}','2099-02-01',30,'قديم','${U(2)}');
  create function clinic_people.manage() returns boolean language sql stable security definer as $$
    select exists(select 1 from public.admins where id=public.my_admin_id() and active and (has_hr_access or role in ('super_admin','general_manager')))$$;
  create function clinic_people.salary_visible() returns boolean language sql stable security definer as $$select public.has_role('super_admin') or public.has_role('financial_manager')$$;
  create function clinic_people.overtime_can_review(p_person uuid) returns boolean language sql stable security definer as $$
    select not exists(select 1 from clinic_people.people where id=p_person and admin_id=public.my_admin_id())
      and (clinic_people.manage() or exists(select 1 from clinic_people.people p join clinic_people.people m on m.id=p.manager_id
        where p.id=p_person and m.admin_id=public.my_admin_id() and m.status<>'ended'))$$;
  create function public.hr_overtime(p_action text,p_payload jsonb) returns jsonb language plpgsql security definer as $$declare r clinic_people.overtime_requests;begin
    select * into r from clinic_people.overtime_requests where id=(p_payload->>'id')::uuid;
    if not found or p_action<>'review' then raise exception 'الطلب غير موجود';end if;
    if not clinic_people.overtime_can_review(r.person_id) then raise exception 'الموافقة للمدير المباشر أو الموارد البشرية';end if;
    if (p_payload->>'approve')::boolean or length(trim(p_payload->>'note'))<3 then raise exception 'refused';end if;
    update clinic_people.overtime_requests set status='rejected',reviewed_by=public.my_admin_id(),review_note=p_payload->>'note' where id=r.id;return '{}';end$$;
  create function public.hr_command(p_action text,p_payload jsonb) returns jsonb language plpgsql security definer as $$declare r clinic_people.requests;begin
    if not clinic_people.manage() then raise exception 'المراجعة للموارد البشرية';end if;
    select * into r from clinic_people.requests where id=(p_payload->>'id')::uuid;
    if not found or r.status<>'pending' or r.created_by=public.my_admin_id() or p_action<>'request_review' then raise exception 'refused';end if;
    update clinic_people.requests set status=p_payload->>'decision',reviewed_by=public.my_admin_id(),review_note=p_payload->>'review_note' where id=r.id;return '{}';end$$;
  -- the base (live shape of its gate)
  create function clinic_reception.review_inbox_before_source_fix() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $f$
  declare
    me uuid := public.my_admin_id();
    fin_view boolean := false; fin_review boolean := false; desk boolean := false; rx boolean := false;
  begin
    if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجل الدخول' using errcode = '42501'; end if;
    fin_view := clinic_finance.allowed('view');
    fin_review := clinic_finance.allowed('review');
    ${anchor}
      return jsonb_build_object('visible', false, 'requests', '[]'::jsonb, 'shifts', '[]'::jsonb, 'handovers', '[]'::jsonb,
                                'open_shifts', '[]'::jsonb, 'counts', jsonb_build_object('total', 0));
    end if;
    return jsonb_build_object('visible', true, 'can_review', true, 'treasury', jsonb_build_object('balance', 1000), 'requests', '[]'::jsonb,
      'shifts', jsonb_build_array(jsonb_build_object('id', 's1')), 'handovers', '[]'::jsonb, 'open_shifts', '[]'::jsonb, 'counts', jsonb_build_object('requests', 0, 'total', 1));
  end $f$;
  create function clinic_finance.review_inbox_before_hr5b() returns jsonb language sql as $$select '{}'::jsonb$$;
  -- the chain above the base: a finance row for anyone visible, inventory / HR rows by their own gates
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $f$
  declare r jsonb := clinic_reception.review_inbox_before_source_fix(); me uuid := public.my_admin_id(); part jsonb := '[]'::jsonb; x jsonb; n int;
  begin
    if not coalesce((r->>'visible')::boolean, false) then return r; end if;
    part := part || jsonb_build_array(jsonb_build_object('source', 'fin_leak', 'id', 'f1', 'mine', false, 'amount', 9));
    select coalesce(jsonb_agg(jsonb_build_object('source', 'inv_supply', 'id', q.id, 'mine', q.requester_id = me, 'amount', null, 'rpc', 'inventory_supply_process', 'action', 'dispatch')), '[]')
      into x from public.inventory_requests q where q.staff_supply and q.status = 'pending' and public.inventory_supply_can_manage(q.supply_location_id);
    part := part || x;
    if clinic_people.manage() then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'hr_request', 'id', q.id, 'mine', q.created_by = me, 'amount', null, 'rpc', 'hr_command', 'action', 'request_review')), '[]')
        into x from clinic_people.requests q where q.status = 'pending';
      part := part || x || jsonb_build_array(jsonb_build_object('source', 'hr_pay_adjustment', 'id', 'p1', 'mine', false, 'amount', 500, 'rpc', 'hr_payroll_command', 'action', 'adjustment_review'),
        jsonb_build_object('source', 'hr_offboarding', 'id', 'o1', 'mine', false, 'amount', 7000, 'on_him', 100, 'to_him', 7100, 'rpc', 'hr_offboarding_command', 'action', 'approve'));
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('source', 'hr_overtime', 'id', q.id, 'mine', false, 'amount', null, 'rpc', 'hr_overtime', 'action', 'review')), '[]')
      into x from clinic_people.overtime_requests q where q.status = 'pending' and clinic_people.overtime_can_review(q.person_id);
    part := part || x;
    r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part);
    select count(*) into n from jsonb_array_elements(part) e where not coalesce((e->>'mine')::boolean, false);
    r := jsonb_set(r, '{counts,requests}', to_jsonb(n));
    return jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  end $f$;
  revoke all on function clinic_reception.review_inbox_before_source_fix() from public,anon,authenticated;
  revoke all on function public.clinic_review_inbox() from public,anon;grant execute on function public.clinic_review_inbox() to authenticated;
  grant execute on function public.hr_overtime(text,jsonb),public.hr_command(text,jsonb),public.inventory_supply_process(uuid,text,text) to authenticated;
  revoke all on schema clinic_finance from public,authenticated;revoke all on schema clinic_people from public,authenticated;revoke all on schema clinic_reception from public,authenticated;`;
const ANCHOR='if not (fin_view or fin_review or desk or rx) then';
async function fresh(anchor=ANCHOR){const db=new PGlite();await db.exec(STANDINS(anchor));return db;}
async function as(db,n){await db.exec(`set request.jwt.claim.sub='${U(900+n)}';set role authenticated`);
  try{return (await db.query('select public.clinic_review_inbox() v')).rows[0].v;}finally{await db.exec('reset role;reset request.jwt.claim.sub');}}
const defs=async db=>(await db.query(`select md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) a,md5(pg_get_functiondef('clinic_reception.review_inbox_before_source_fix()'::regprocedure)) b`)).rows[0];
(async()=>{
  // 1) the live dry-run file, as written
  {const db=await fresh();const res=await db.exec(L);const rows=res.find(r=>r.fields&&r.fields.some(f=>f.name==='chk')).rows;
   for(const r of rows)assert.equal(r.ok,true,'live check '+r.chk+' — '+r.detail);
   assert.ok(rows.length>=13,'all live checks ran ('+rows.length+')');
   console.log('live file in PGlite: '+rows.length+' checks ok');}
  // 2) the migration file itself, behaviour per actor, re-run refused, rollback exact
  {const db=await fresh();
   await db.exec(`insert into clinic_people.requests(person_id,kind,from_date,to_date,units,note,created_by) values('${U(56)}','training','2099-01-01','2099-01-01',1,'x','${U(2)}');
     insert into public.inventory_requests(request_type,status,requester_id,note,staff_supply,supply_location_id) values('issue','pending','${U(2)}','x',true,'${CENTRAL}'),('issue','pending','${U(2)}','x',true,'${U(88)}')`);
   const before={};for(const n of [1,2,3,4,5,6,7,8])before[n]=await as(db,n);const d0=await defs(db);
   await db.exec(M);
   for(const n of [1,2])assert.deepEqual(await as(db,n),before[n],'existing audience unchanged '+n);
   for(const n of [6,7,8]){const v=await as(db,n);assert.equal(v.visible,false,'nothing for '+n);}
   const sk=await as(db,3);assert.equal(sk.visible,true);assert.equal(sk.narrow,true);
   assert.deepEqual(sk.requests.map(e=>e.source),['inv_supply'],'storekeeper: his store only, no finance row');
   assert.equal(sk.treasury,undefined);assert.deepEqual(sk.shifts,[]);assert.equal(sk.counts.total,1);assert.equal(sk.counts.requests,1);
   const hr=await as(db,4);assert.deepEqual(hr.requests.map(e=>e.source).sort(),['hr_offboarding','hr_overtime','hr_pay_adjustment','hr_request']);
   for(const e of hr.requests){assert.equal(e.amount,null,'no money '+e.source);assert.ok(!('on_him' in e)&&!('to_him' in e));}
   assert.equal(hr.counts.total,4);
   const dm=await as(db,5);assert.deepEqual(dm.requests.map(e=>e.source),['hr_overtime'],'direct manager: his team overtime only');
   // the super admin still sees money on HR rows
   assert.equal((await as(db,1)).requests.find(e=>e.source==='hr_pay_adjustment').amount,500);
   await assert.rejects(db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
   await db.exec(RB);assert.deepEqual(await defs(db),d0,'rollback exact (both functions)');
   for(const n of [1,2,3,4,5,6,7,8])assert.deepEqual(await as(db,n),before[n],'after rollback '+n);
   console.log('migration + rollback: ok');}
  // 3) the anchor must be there exactly once
  {const db=await fresh('if not (fin_view or fin_review) then');await assert.rejects(db.exec(M),/نقطة الربط/);await db.exec('rollback');
   assert.equal((await db.query(`select to_regprocedure('clinic_finance.review_inbox_before_aud6()') x`)).rows[0].x,null,'nothing applied');console.log('anchor guard: ok');}
  console.log('inbox-audience-6-sql: PASS');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
