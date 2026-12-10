-- Live dry-run of 20261210990000_laser_pulse_quantity — ONE transaction ending in ROLLBACK (no booking, bill or message stays).
-- As a plain reception member of the live Sono workspace (role authenticated, their own JWT) after the body:
--   caps RPC lists the pulse codes; a laser pulse appointment can be set to 153 (trigger allows) and another service's cannot go to 100;
--   the booking wrapper refuses 10000 with the new message and accepts the 4-digit format (the inner command may then refuse for its
--   own reasons — reported, not failed); the anchors were found once each; plus how many pulse services / bookings exist.
-- Output: one table + «999 all checks». Ids / counts only.
begin;
set local statement_timeout = '120s';
create temp table lq_res(n serial, chk text, ok boolean, detail text) on commit drop;

-- >>> body >>>
set local lock_timeout = '5s';

create table clinic_reception.laser_qty_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.laser_qty_saved_defs enable row level security;
revoke all on clinic_reception.laser_qty_saved_defs from public, anon, authenticated;

-- the limit for one service: 9999 for a laser pulse service, 99 for everything else
create function clinic_reception.quantity_cap(p_service uuid) returns integer
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when exists (select 1 from clinic_reception.services s join clinic_reception.laser_pulse_services l on l.service_code = s.code
                            where s.id = p_service) then 9999 else 99 end
$$;
revoke all on function clinic_reception.quantity_cap(uuid) from public, anon, authenticated;

create function clinic_reception.appointment_quantity_cap() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.quantity > 99 and new.quantity > clinic_reception.quantity_cap(new.service_id) then
    raise exception 'العدد أكتر من 99 مسموح بس لخدمات نبضات الليزر (لحد 9999 نبضة)' using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function clinic_reception.appointment_quantity_cap() from public, anon, authenticated;
create trigger appointment_quantity_cap before insert or update of quantity, service_id on clinic_reception.appointments
  for each row execute function clinic_reception.appointment_quantity_cap();

alter table clinic_reception.appointments drop constraint appointments_quantity_range;
alter table clinic_reception.appointments add constraint appointments_quantity_range check (quantity between 1 and 9999);

do $$
declare r record; n int; d text; total int;
  ba text := 'if (p_payload->>''quantity'') !~ ''^\s*\d{1,2}\s*$'' or (p_payload->>''quantity'')::integer not between 1 and 99 then
      raise exception ''العدد لازم يكون رقم صحيح من 1 لـ 99'';';
  bb text := 'if (p_payload->>''quantity'') !~ ''^\s*\d{1,4}\s*$'' or (p_payload->>''quantity'')::integer not between 1 and 9999 then
      raise exception ''العدد لازم يكون رقم صحيح من 1 لـ 99 (ونبضات الليزر لحد 9999)'';';
  aa text := 'if has_q and ((p_payload->>''quantity'') !~ ''^\s*\d{1,2}\s*$'' or (p_payload->>''quantity'')::integer not between 1 and 99) then
    raise exception ''عدد الجلسات / المناطق لازم يكون رقم صحيح من 1 لـ 99'';';
  ab text := 'if has_q and ((p_payload->>''quantity'') !~ ''^\s*\d{1,4}\s*$'' or (p_payload->>''quantity'')::integer not between 1 and 9999) then
    raise exception ''عدد الجلسات / المناطق لازم يكون رقم صحيح من 1 لـ 99 (ونبضات الليزر لحد 9999)'';';
  pair text[];
begin
  foreach pair slice 1 in array array[[ba, bb, 'booking'], [aa, ab, 'arrival']] loop
    total := 0;
    for r in select p.oid from pg_proc p join pg_namespace s on s.oid = p.pronamespace
              where s.nspname in ('public', 'clinic_reception') and strpos(p.prosrc, pair[1]) > 0 loop
      d := pg_get_functiondef(r.oid);
      n := (length(d) - length(replace(d, pair[1], ''))) / length(pair[1]);
      total := total + n;
      insert into clinic_reception.laser_qty_saved_defs values (r.oid::regprocedure::text, d);
      execute replace(d, pair[1], pair[2]);
    end loop;
    if total <> 1 then raise exception '% quantity anchor found % times (expected 1)', pair[3], total; end if;
  end loop;
end $$;

-- the limits the booking / arrival windows show (pulse codes are not sensitive; same access as reading the workspace)
create function public.clinic_reception_quantity_caps(p_workspace uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view');
begin
  return jsonb_build_object('max', 99, 'pulse_max', 9999,
    'pulse_codes', coalesce((select jsonb_agg(service_code order by service_code) from clinic_reception.laser_pulse_services), '[]'::jsonb));
end $$;
revoke all on function public.clinic_reception_quantity_caps(uuid) from public, anon;
grant execute on function public.clinic_reception_quantity_caps(uuid) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $t$
declare ws uuid; rec_uid uuid; caps jsonb; err text; pulse_ap uuid; other_ap uuid; pulse_svc uuid; other_svc uuid; old_q int; r jsonb;
  n_pulse int; n_defs int;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select count(*) into n_defs from clinic_reception.laser_qty_saved_defs;
  insert into lq_res(chk, ok, detail) values ('01 both wrappers patched (anchor once each)', n_defs = 2, n_defs || ' saved bodies: ' || (select string_agg(sig, ' | ') from clinic_reception.laser_qty_saved_defs));
  select count(*) into n_pulse from clinic_reception.services s join clinic_reception.laser_pulse_services l on l.service_code = s.code where s.workspace_id = ws and s.active;
  insert into lq_res(chk, ok, detail) values ('02 active laser pulse services in Sono', n_pulse > 0, n_pulse::text);
  select s.id into pulse_svc from clinic_reception.services s join clinic_reception.laser_pulse_services l on l.service_code = s.code where s.workspace_id = ws and s.active order by s.code limit 1;
  select s.id into other_svc from clinic_reception.services s where s.workspace_id = ws and s.active and not exists (select 1 from clinic_reception.laser_pulse_services l where l.service_code = s.code) order by s.code limit 1;
  select xr_a.user_id into rec_uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.admin_id = xr_a.id and m.workspace_id = ws)
   order by xr_a.created_at limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin
    perform set_config('role', 'authenticated', true);
    caps := public.clinic_reception_quantity_caps(ws);
    perform set_config('role', 'postgres', true);
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
  insert into lq_res(chk, ok, detail) values ('03 caps RPC as reception', err is null and (caps->>'pulse_max')::int = 9999 and jsonb_array_length(caps->'pulse_codes') >= 1,
    coalesce(err, 'max ' || (caps->>'max') || ', pulse_max ' || (caps->>'pulse_max') || ', codes ' || jsonb_array_length(caps->'pulse_codes')));
  -- wrapper: 10000 refused with the new text (as reception, through the real public command)
  err := null;
  begin
    perform set_config('role', 'authenticated', true);
    r := public.clinic_reception_command(ws, 'reschedule', jsonb_build_object('id', gen_random_uuid(), 'quantity', '10000'), gen_random_uuid());
    perform set_config('role', 'postgres', true);
  exception when others then err := sqlerrm; perform set_config('role', 'postgres', true); end;
  insert into lq_res(chk, ok, detail) values ('04 booking wrapper refuses 10000 (new message)', err like '%ونبضات الليزر لحد 9999%', coalesce(left(err, 160), 'no error'));
  err := null;
  begin
    perform set_config('role', 'authenticated', true);
    r := public.clinic_reception_command(ws, 'reschedule', jsonb_build_object('id', gen_random_uuid(), 'quantity', '153'), gen_random_uuid());
    perform set_config('role', 'postgres', true);
  exception when others then err := sqlerrm; perform set_config('role', 'postgres', true); end;
  insert into lq_res(chk, ok, detail) values ('05 booking wrapper passes 153 to the inner command (a later refusal is the inner rule, e.g. unknown booking)',
    coalesce(err, '') not like '%لازم يكون رقم صحيح%', coalesce(left(err, 160), 'no error'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  -- the per-service rule on a real appointment row (as postgres, rolled back)
  select a.id, a.quantity into pulse_ap, old_q from clinic_reception.appointments a where a.workspace_id = ws order by a.starts_at desc limit 1;
  err := null;
  begin update clinic_reception.appointments set service_id = pulse_svc, quantity = 153 where id = pulse_ap; exception when others then err := sqlerrm; end;
  insert into lq_res(chk, ok, detail) values ('06 appointment of a pulse service takes 153', err is null, coalesce(left(err, 160), 'ok'));
  err := null;
  begin update clinic_reception.appointments set service_id = other_svc, quantity = 100 where id = pulse_ap; exception when others then err := sqlerrm; end;
  insert into lq_res(chk, ok, detail) values ('07 another service still refuses 100', err like '%نبضات الليزر%', coalesce(left(err, 160), 'no error'));
  err := null;
  begin update clinic_reception.appointments set service_id = other_svc, quantity = 99 where id = pulse_ap; exception when others then err := sqlerrm; end;
  insert into lq_res(chk, ok, detail) values ('08 another service still takes 99', err is null, coalesce(left(err, 160), 'ok'));
  insert into lq_res(chk, ok, detail) values ('09 anon cannot call the caps RPC', not has_function_privilege('anon', 'public.clinic_reception_quantity_caps(uuid)', 'execute'), '');
  insert into lq_res(chk, ok, detail) values ('10 no live booking above 99 before this run', (select count(*) from clinic_reception.appointments where quantity > 99 and id <> pulse_ap) = 0, '');
end $t$;
select chk, ok, detail from lq_res order by chk;
select '999 all checks' chk, bool_and(ok) ok, count(*) n from lq_res;
rollback;
