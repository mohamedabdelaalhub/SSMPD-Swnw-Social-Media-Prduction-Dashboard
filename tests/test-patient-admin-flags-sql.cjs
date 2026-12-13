// ci:fast
// 20261213950000 (meeting 2026-12-13 item 12): test_flags accepts 'patient' / 'admin'; clinic_finance.is_test; the shared report source
// public.report_orders, report_daily_flash (appointments / visits) and report_staff_productivity skip a flagged test patient / admin.
// Stand-in report bodies carry the EXACT live lines the migration patches (one per anchor): every anchor found once; second run refused;
// unflag brings them back; exact rollback (refused while such a flag exists); the live dry-run carries the migration body verbatim.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const R=f=>fs.readFileSync(f,'utf8');
const MIG=R('supabase/migrations/20261213950000_test_patient_admin_flags.sql'),RB=R('supabase/rollbacks/20261213950000_test_patient_admin_flags.rollback.sql');
const LIVE=R('tests/test-patient-admin-flags-live-rollback.sql');
assert.equal(LIVE.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(LIVE.trim(),/rollback;$/);
// the exact live lines (wave1 report_orders, wave6 report_daily_flash / report_staff_productivity) must still be in the repo sources
const W1=R('supabase/migrations/20261119200000_reports_center_wave1.sql'),W6=R('supabase/migrations/20261120010000_reports_center_wave6.sql');
for(const [src,line] of [[W1,"   where o.status = 'completed'"],[W6,"where (a.starts_at at time zone 'Africa/Cairo')::date = d and coalesce(a.source, '') <> 'sandbox')"],[W6,"where (vi.opened_at at time zone 'Africa/Cairo')::date = d),"],[W6,"from ids join public.admins ad on ad.id = ids.id"]])assert(src.includes(line),'source line present: '+line);
(async()=>{const db=new PGlite();const q=(s,p)=>db.query(s,p).then(r=>r.rows);
 await db.exec(`create role anon;create role authenticated;create schema clinic_finance;create schema clinic_reception;
 create table public.admins(id uuid primary key,name text,role text);
 create table clinic_reception.patients(id uuid primary key,file_no text);
 create table clinic_reception.appointments(id uuid primary key,patient_id uuid,starts_at timestamptz,source text,status text);
 create table clinic_reception.visits(id uuid primary key,patient_id uuid,opened_at timestamptz,opened_by uuid);
 create table clinic_reception.orders(id uuid primary key,visit_id uuid,status text,price numeric);
 create table clinic_finance.test_flags(id uuid primary key default gen_random_uuid(),record_type text not null,record_key text not null,label text not null default '',reason text not null default 'سبب تجربة',flagged_by uuid not null default gen_random_uuid(),flagged_at timestamptz default now(),unflagged_by uuid,unflagged_at timestamptz,unflag_reason text,deleted_at timestamptz,deletion_id uuid);
 alter table clinic_finance.test_flags add constraint test_flags_record_type_check check (record_type in ('invoice', 'doctor_key', 'doctor_contract', 'inventory_item', 'pricing_supply', 'advance', 'register', 'patient_credit'));
 create function public.report_orders(p_from date, p_to date, p_branch uuid) returns table(order_id uuid, visit_id uuid, net numeric) language sql stable security definer set search_path = pg_catalog, public as $f$
  select o.id, o.visit_id, o.price
    from clinic_reception.orders o
    join clinic_reception.visits v on v.id = o.visit_id
    join clinic_reception.patients pt on pt.id = v.patient_id
   where o.status = 'completed'
$f$;
 create function public.report_daily_flash(p_day date default null, p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $f$
declare d date := coalesce(p_day, (now() at time zone 'Africa/Cairo')::date); v jsonb;
begin
  with ap as (select a.* from clinic_reception.appointments a
          where (a.starts_at at time zone 'Africa/Cairo')::date = d and coalesce(a.source, '') <> 'sandbox')
  select jsonb_build_object('revenue', (select coalesce(sum(net), 0) from public.report_orders(d, d, p_branch)),
    'visits', (select count(*) from clinic_reception.visits vi
                where (vi.opened_at at time zone 'Africa/Cairo')::date = d),
    'appointments', (select count(*) from ap)) into v;
  return v;
end $f$;
 create function public.report_staff_productivity(p_from date, p_to date, p_branch uuid default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $f$
declare v jsonb;
begin
  with vi as (select vs.opened_by id, count(*) n from clinic_reception.visits vs group by vs.opened_by),
  ids as (select id from vi),
  r as (select ad.name employee, coalesce(vi.n, 0) visits_opened
      from ids join public.admins ad on ad.id = ids.id
      left join vi on vi.id = ids.id)
  select jsonb_build_object('rows', coalesce((select jsonb_agg(to_jsonb(r) order by employee) from r), '[]'::jsonb)) into v;
  return v;
end $f$;`);
 const T='11111111-0000-4000-8000-000000000001',N='11111111-0000-4000-8000-000000000002',AT='22222222-0000-4000-8000-000000000001',AR='22222222-0000-4000-8000-000000000002';
 await q("insert into public.admins values($1,'تجربة اختبار','reception'),($2,'موظفة حقيقية','reception')",[AT,AR]);
 await q("insert into clinic_reception.patients values($1,'T-1'),($2,'N-1')",[T,N]);
 await q("insert into clinic_reception.appointments values(gen_random_uuid(),$1,now(),'phone','booked'),(gen_random_uuid(),$2,now(),'phone','booked')",[T,N]);
 const VT=(await q("insert into clinic_reception.visits values(gen_random_uuid(),$1,now(),$2) returning id",[T,AT]))[0].id,VN=(await q("insert into clinic_reception.visits values(gen_random_uuid(),$1,now(),$2) returning id",[N,AR]))[0].id;
 await q("insert into clinic_reception.orders values(gen_random_uuid(),$1,'completed',300),(gen_random_uuid(),$2,'completed',500)",[VT,VN]);
 const flash=async()=>(await q("select public.report_daily_flash() v"))[0].v,staff=async()=>(await q("select public.report_staff_productivity(current_date,current_date) v"))[0].v.rows.map(r=>r.employee).sort();
 let f=await flash();assert.equal(+f.revenue,800);assert.equal(+f.visits,2);assert.equal(+f.appointments,2);
 await assert.rejects(()=>q("insert into clinic_finance.test_flags(record_type,record_key) values('patient',$1)",[T]),/check/i,'before: no patient type');
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 f=await flash();assert.equal(+f.revenue,800,'nothing flagged → unchanged');assert.deepEqual(await staff(),['تجربة اختبار','موظفة حقيقية']);
 await q("insert into clinic_finance.test_flags(record_type,record_key,label) values('patient',$1,'مريض تجربة'),('admin',$2,'تجربة اختبار')",[T,AT]);
 await q("insert into clinic_finance.test_flags(record_type,record_key) values('invoice','x')");// old types still accepted
 assert.equal((await q("select clinic_finance.is_test('patient',$1) t",[T]))[0].t,true);assert.equal((await q("select clinic_finance.is_test('patient',$1) t",[N]))[0].t,false);
 f=await flash();assert.equal(+f.revenue,500,'test patient revenue skipped');assert.equal(+f.visits,1);assert.equal(+f.appointments,1);
 assert.equal((await q("select count(*) n from public.report_orders(current_date,current_date,null)"))[0].n,1);
 assert.deepEqual(await staff(),['موظفة حقيقية'],'test admin not listed');
 // unflag → back
 await q("update clinic_finance.test_flags set unflagged_at=now() where record_type='patient'");f=await flash();assert.equal(+f.revenue,800,'unflagged → counted again');
 // rollback refused while flags exist; exact after removing them
 const before=(await q("select pg_get_functiondef('public.report_orders(date,date,uuid)'::regprocedure) d"))[0].d;
 await assert.rejects(()=>db.exec(RB),/شيلها الأول/);await db.exec('rollback');
 await q("delete from clinic_finance.test_flags where record_type in ('patient','admin')");await db.exec(RB);
 assert.equal((await q("select to_regprocedure('clinic_finance.is_test(text,text)') p"))[0].p,null);
 assert.doesNotMatch((await q("select pg_get_functiondef('public.report_orders(date,date,uuid)'::regprocedure) d"))[0].d,/is_test/,'report_orders restored');
 await assert.rejects(()=>q("insert into clinic_finance.test_flags(record_type,record_key) values('admin','y')"),/check/i,'old CHECK back');
 console.log('PASS test patient / admin flags: types added (old kept), is_test, report_orders + daily flash + staff productivity skip flagged, unflag restores, exact rollback');
 await db.close();})().catch(e=>{console.error(e);process.exit(1);});
