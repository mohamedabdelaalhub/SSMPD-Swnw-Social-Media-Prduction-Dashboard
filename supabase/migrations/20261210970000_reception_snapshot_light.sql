-- «canceling statement due to statement timeout» on «خدمات العيادات الخارجية» (owner report 2026-12-10, user «زينة»).
-- Live read-only measurements (main chat, 2026-12-10): public.clinic_reception_snapshot = 6.9 MB / ~3 s idle, real PostgREST calls up
-- to 7.9 s (8 s ceiling). The 25 wrapper layers each copy that jsonb, so its size drives the time. 74% of it is two things:
--   * services[].pricing_evidence = 3.05 MB (1,399 active services × ~2.2 KB of nested price-list evidence). The screens read only
--     pricing_evidence.source ('offer' → no desk discount); the server rules read the services TABLE, never the snapshot.
--   * outbox = 2.03 MB: every message ever written (2,533 rows), not the current period.
-- Change — additive, NO timeout raised, nothing removed (owner 2026-12-10 «تحميل المزيد»):
--   1) clinic_reception.workspace_snapshot: each service keeps every column; pricing_evidence keeps its plain values (source, ids,
--      names, numbers) and drops only its nested objects/arrays (clinic_reception.snapshot_light_service).
--   2) clinic_reception.controls_snapshot: outbox = every message about an appointment in the period + every message created from
--      14 days before the period start + every draft whose appointment is not older than that; new key outbox_older = how many others
--      exist (live 2026-12-10: 2,533 → 1,828 kept + 705 older with drafts always kept, so old drafts of past appointments now page too).
--   3) public.clinic_reception_outbox_more(ws, from, to, offset, limit): the older messages page by page, same access check as the
--      snapshot (clinic_reception.access(ws,'view')) — the «تحميل رسائل أقدم» button in «المتابعة».
-- In-place text patch (each anchor exactly once, old bodies saved for the exact rollback), the same method as 20261122240000.
-- Rollback: supabase/rollbacks/20261210970000_reception_snapshot_light.rollback.sql — live dry-run: tests/reception-snapshot-light-live-rollback.sql
begin;
set local lock_timeout = '5s';

create table clinic_reception.snapshot_light_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.snapshot_light_saved_defs enable row level security;
revoke all on clinic_reception.snapshot_light_saved_defs from public, anon, authenticated;

-- a service row as the snapshot sends it: every column, pricing_evidence without its nested objects / arrays
create function clinic_reception.snapshot_light_service(p jsonb) returns jsonb
language sql immutable set search_path = pg_catalog, public as $$
  select case when jsonb_typeof(p->'pricing_evidence') = 'object'
    then p || jsonb_build_object('pricing_evidence', coalesce((select jsonb_object_agg(k.key, k.value) from jsonb_each(p->'pricing_evidence') k
                                                              where jsonb_typeof(k.value) not in ('object', 'array')), '{}'::jsonb))
    else p end
$$;
revoke all on function clinic_reception.snapshot_light_service(jsonb) from public, anon, authenticated;

-- which outbox rows the snapshot carries: every message about an appointment in the period, every message created from 14 days
-- before the period start, and every draft (still needs «اعتماد المسودة») whose appointment is not older than that. The rest —
-- history and drafts for appointments long past — is «older» (the «تحميل رسائل أقدم» pages; a paged draft keeps its button).
create function clinic_reception.outbox_in_snapshot(p_workspace uuid, p_status text, p_created timestamptz, p_appointment uuid, p_from date, p_to date)
returns boolean language sql stable set search_path = pg_catalog, public as $$
  select p_created >= ((coalesce(p_from, date '2000-01-01') - 14)::timestamp at time zone 'Africa/Cairo')
      or exists (select 1 from clinic_reception.appointments a where a.id = p_appointment and a.workspace_id = p_workspace
                  and ((a.starts_at at time zone 'Africa/Cairo')::date between p_from and p_to
                       or (p_status = 'draft' and a.starts_at >= ((coalesce(p_from, date '2000-01-01') - 14)::timestamp at time zone 'Africa/Cairo'))))
$$;
revoke all on function clinic_reception.outbox_in_snapshot(uuid, text, timestamptz, uuid, date, date) from public, anon, authenticated;

do $$
declare d text; n int;
  sa text := '''services'',(select coalesce(jsonb_agg(to_jsonb(x)),''[]'') from clinic_reception.services x where workspace_id=p_workspace and active)';
  sb text := '''services'',(select coalesce(jsonb_agg(clinic_reception.snapshot_light_service(to_jsonb(x))),''[]'') from clinic_reception.services x where workspace_id=p_workspace and active)';
  oa text := '''outbox'',(select coalesce(jsonb_agg(to_jsonb(x)),''[]'') from clinic_reception.outbox x where workspace_id=p_workspace),';
  ob text := '''outbox'',(select coalesce(jsonb_agg(to_jsonb(x)),''[]'') from clinic_reception.outbox x where workspace_id=p_workspace and clinic_reception.outbox_in_snapshot(p_workspace,x.status,x.created_at,x.appointment_id,p_from,p_to)),'
          || '''outbox_older'',(select count(*) from clinic_reception.outbox x where workspace_id=p_workspace and not clinic_reception.outbox_in_snapshot(p_workspace,x.status,x.created_at,x.appointment_id,p_from,p_to)),';
begin
  d := pg_get_functiondef('clinic_reception.workspace_snapshot(uuid,date,date)'::regprocedure);
  n := (length(d) - length(replace(d, sa, ''))) / length(sa);
  if n <> 1 then raise exception 'workspace_snapshot services anchor found % times (expected 1)', n; end if;
  insert into clinic_reception.snapshot_light_saved_defs values ('clinic_reception.workspace_snapshot(uuid,date,date)', d);
  execute replace(d, sa, sb);

  d := pg_get_functiondef('clinic_reception.controls_snapshot(uuid,date,date)'::regprocedure);
  n := (length(d) - length(replace(d, oa, ''))) / length(oa);
  if n <> 1 then raise exception 'controls_snapshot outbox anchor found % times (expected 1)', n; end if;
  insert into clinic_reception.snapshot_light_saved_defs values ('clinic_reception.controls_snapshot(uuid,date,date)', d);
  execute replace(d, oa, ob);
end $$;

-- «تحميل رسائل أقدم»: the messages the snapshot left out (clinic_reception.outbox_in_snapshot false), newest first
create function public.clinic_reception_outbox_more(p_workspace uuid, p_from date, p_to date, p_offset integer default 0, p_limit integer default 200)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view'); lim int := least(greatest(coalesce(p_limit, 200), 1), 500);
  off int := greatest(coalesce(p_offset, 0), 0); total bigint; rows jsonb;
begin
  select count(*) into total from clinic_reception.outbox x
   where x.workspace_id = p_workspace and not clinic_reception.outbox_in_snapshot(p_workspace, x.status, x.created_at, x.appointment_id, p_from, p_to);
  select coalesce(jsonb_agg(to_jsonb(q) order by q.created_at desc, q.id), '[]'::jsonb) into rows from (
    select x.* from clinic_reception.outbox x
     where x.workspace_id = p_workspace and not clinic_reception.outbox_in_snapshot(p_workspace, x.status, x.created_at, x.appointment_id, p_from, p_to)
     order by x.created_at desc, x.id offset off limit lim) q;
  return jsonb_build_object('rows', rows, 'total', total, 'remaining', greatest(total - off - jsonb_array_length(rows), 0));
end $$;
revoke all on function public.clinic_reception_outbox_more(uuid, date, date, integer, integer) from public, anon;
grant execute on function public.clinic_reception_outbox_more(uuid, date, date, integer, integer) to authenticated;

notify pgrst, 'reload schema';
commit;
