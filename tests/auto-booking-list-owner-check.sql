-- READ-ONLY check for the «تشغيل اليوم» «حجوزات آلية» panel (owner 2026-12-10 «بترعش», cause (c) in PR #1366): does
-- public.clinic_reception_auto_booking(ws, 'list', {date}) error for the owner (workspace owner / super_admin) and for one plain
-- reception account on the live workspace(s)? One transaction ending in ROLLBACK; the 'list' action only reads.
-- Output: one row per (workspace, account): ok + number of bookings, or the error code + text.
begin;
create temp table ab_res(ws text, who text, status text, detail text);
do $p$
declare w record; p record; v jsonb; d date := (now() at time zone 'Africa/Cairo')::date;
begin
  if to_regprocedure('public.clinic_reception_auto_booking(uuid,text,jsonb)') is null then
    insert into ab_res values ('-', '-', 'missing', 'public.clinic_reception_auto_booking(uuid,text,jsonb) is not on this server'); return;
  end if;
  for w in select id, name, owner_id from clinic_reception.workspaces where mode = 'live' order by id loop
    for p in
      select 'owner (' || a.role || ')' label, a.user_id from public.admins a where a.id = w.owner_id and a.user_id is not null
      union all
      (select 'super_admin', a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null and a.id <> w.owner_id order by a.created_at limit 1)
      union all
      (select 'reception', a.user_id from public.admins a join clinic_reception.members m on m.admin_id = a.id and m.workspace_id = w.id
        where a.active and a.role = 'reception' and a.user_id is not null order by a.created_at limit 1)
    loop
      begin
        perform set_config('request.jwt.claim.sub', p.user_id::text, true);
        perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
        execute 'set local role authenticated';
        v := public.clinic_reception_auto_booking(w.id, 'list', jsonb_build_object('date', d));
        execute 'reset role';
        insert into ab_res values (w.name, p.label, 'ok', coalesce(jsonb_array_length(v->'bookings'), 0) || ' bookings today, can_manage=' || coalesce(v->>'can_manage', '?'));
      exception when others then
        execute 'reset role';
        insert into ab_res values (w.name, p.label, 'ERROR ' || sqlstate, left(sqlerrm, 200));
      end;
    end loop;
  end loop;
end $p$;
select * from ab_res order by status <> 'ok' desc, ws, who;
rollback;
