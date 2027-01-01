-- Laboratory and radiology, part 3 of 6: the reports that are out, and to whom each one was handed. A draft, OFF like the whole module.
-- A report = an approved result, nothing is written twice. The hand-over is written once and never changed; it remembers the VERSION, so a corrected report whose old version
--   was already handed over is shown as such. Sending by WhatsApp and showing in the patient's portal are not connected here, and no screen says they are.
-- Rollback: supabase/rollbacks/20261230315000_lab_rad_reports.rollback.sql · PGlite: tests/lab-rad-reports-sql.cjs · Live dry-run (all parts): tests/lab-rad-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('lab_rad.results') is null then raise exception 'طبّق الجزء الثاني أولًا'; end if;
  if to_regclass('lab_rad.deliveries') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;
create table lab_rad.deliveries (
  id bigint generated always as identity primary key, branch_id uuid not null, order_id uuid not null, version integer not null check (version > 0),
  given_to text not null check (given_to in ('patient', 'relative', 'doctor')), name text not null check (length(btrim(name)) between 2 and 120),
  given_by uuid not null references public.admins(id), given_at timestamptz not null default now(), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create index deliveries_order on lab_rad.deliveries(order_id);
alter table lab_rad.deliveries enable row level security;
revoke all on lab_rad.deliveries from public, anon, authenticated;
create trigger frozen before update or delete on lab_rad.deliveries for each row execute function lab_rad.frozen();

create function lab_rad.deliveries_json(p_order uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('version', version, 'given_to', given_to, 'name', name, 'by', lab_rad.who(given_by), 'at', given_at) order by id desc), '[]') from lab_rad.deliveries where order_id = p_order $$;
-- without a search: approved in the last seven days; with one: this patient's reports, any date
create function lab_rad.reports_view(p_branch uuid, p_q text) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with l as (select o, (select r from lab_rad.results r where r.order_id = o.id and r.state = 'approved' order by r.version desc limit 1) r
      from lab_rad.orders o join lab_rad.tests t on t.id = o.test_id join public.patients p on p.id = o.patient_id and p.branch_id = p_branch
     where o.branch_id = p_branch and t.kind = 'lab' and (length(btrim(coalesce(p_q, ''))) < 2 or position(lower(btrim(p_q)) in lower(p.full_name || ' ' || p.patient_code)) > 0)),
  k as (select o, r from l where (r).id is not null and (length(btrim(coalesce(p_q, ''))) >= 2 or (r).approved_at > now() - interval '7 days') order by (r).approved_at desc limit 200)
  select lab_rad.base(p_branch) || jsonb_build_object('today', (select count(*) from lab_rad.results where branch_id = p_branch and approved_at >= lab_rad.day_start()),
    'orders', (select coalesce(jsonb_agg(lab_rad.order_json(o) || jsonb_build_object('is_test', (o).is_test, 'sample', lab_rad.sample_json((o).id), 'deliveries', lab_rad.deliveries_json((o).id), 'fixing', (o).status = 'entered',
      'approved', (select jsonb_agg(lab_rad.result_json(z) order by z.version desc) from lab_rad.results z where z.order_id = (k.o).id and z.state = 'approved')) order by (r).approved_at desc), '[]') from k)) $$;
create function public.lab_rad_reports(p_branch uuid, p_q text default '') returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform lab_rad.access(p_branch, 'view', 'lab_on'); return lab_rad.reports_view(p_branch, p_q); end $$;
create function lab_rad.deliver(p_branch uuid, me uuid, p jsonb, p_version integer) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_version is null then raise exception 'التقرير غير معتمد'; end if;
  if p->>'version' is distinct from p_version::text then raise exception 'صدرت نسخة أحدث من التقرير. افتحه مرة أخرى'; end if;
  if coalesce(p->>'given_to', '') not in ('patient', 'relative', 'doctor') then raise exception 'اختر المستلم'; end if;
  if length(btrim(coalesce(p->>'name', ''))) < 2 then raise exception 'اكتب اسم المستلم'; end if;
  insert into lab_rad.deliveries(branch_id, order_id, version, given_to, name, given_by) values (p_branch, (p->>'id')::uuid, p_version, p->>'given_to', left(btrim(p->>'name'), 120), me);
  perform lab_rad.log(p_branch, me, 'report_given', p->>'id', null, jsonb_build_object('name', p->>'name', 'version', p_version));
end $$;
create function public.lab_rad_report_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := lab_rad.access(p_branch, 'result', 'lab_on');
begin
  if p_action = 'give' then
    if exists (select 1 from lab_rad.orders where id = nullif(p->>'id', '')::uuid and branch_id = p_branch and status = 'entered') then raise exception 'التقرير قيد التصحيح. انتظر النسخة الجديدة'; end if;
    perform lab_rad.deliver(p_branch, me, p, (select max(r.version) from lab_rad.results r where r.order_id = nullif(p->>'id', '')::uuid and r.branch_id = p_branch and r.state = 'approved'));
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.reports_view(p_branch, p->>'q');
end $$;

revoke all on all functions in schema lab_rad from public, anon, authenticated;
-- grant-decision: lab_rad.deliveries_json
-- grant-decision: lab_rad.reports_view
-- grant-decision: lab_rad.deliver
revoke all on function public.lab_rad_reports(uuid, text), public.lab_rad_report_act(uuid, text, jsonb) from public, anon;
grant execute on function public.lab_rad_reports(uuid, text), public.lab_rad_report_act(uuid, text, jsonb) to authenticated;
-- grant-decision: public.lab_rad_reports
-- grant-decision: public.lab_rad_report_act

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
