-- LIVE dry-run of 20261219230000_intermediate_always_target (rolled back entirely; nothing stays). Run as the DB owner through the ops bridge.
-- Every RPC runs as the real user (JWT claims + role authenticated); fixture writes (a fresh 0 shift when none is open) run under the FM's
-- claims. Proves on live data:
--   01 'options' carries the intermediate target (open / shift / last_ended_at);
--   02 a never-collected drawer's ZERO end-of-shift to the intermediate REGISTER is auto-accepted (no ledger line) and closes the shift by
--      itself, audit actor = the cashier;
--   03 maker ≠ checker: a cashier linked to the holder cannot hand a counted drawer to her register;
--   04 a counted drawer (100, from a 0 drawer — a rolled-back figure) to the register: routed to her open shift, or PARKED when she has none;
--      05 when parked, her next opened shift picks it up; 06 her «استلمت 100» accepts it and the giver's shift is submitted with its cash case;
--   07–08 the exact rollback (bodies, grants, columns).
do $g$ begin
  if to_regclass('clinic_finance.inter_target_saved') is not null then raise exception 'الملف ده متطبّق بالفعل'; end if;
  if to_regclass('clinic_finance.auto_review_actor_saved') is null then raise exception 'طبّق 20261219210000 (#1628) الأول'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create temp table _fp on commit drop as select coalesce(string_agg(p.proname || ':' || md5(pg_get_functiondef(p.oid)) || ':' || coalesce(array_to_string(array(select x::text from unnest(p.proacl) x order by 1), ' '), 'default'), ' | ' order by p.proname), '')
   || ' || ' || (select string_agg(column_name || ':' || is_nullable, ',' order by column_name) from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'peer_handovers')
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace
 where (s.nspname = 'public' and p.proname in ('clinic_finance_peer_handover', 'clinic_finance_intermediate_holder')) or (s.nspname = 'clinic_finance' and p.proname = 'peer_json');
create temp table _fx(k text primary key, v text) on commit drop;

create function pg_temp.as_user(p_uid uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true);
  execute 'set local role authenticated';
end $f$;
-- an open never-collected 0 collection shift (not the holder's, not p_skip), else a fresh one made here under the FM's claims
create function pg_temp.zero_shift(p_hold uuid, p_skip uuid, p_fm_uid uuid, p_fm uuid) returns uuid language plpgsql as $f$
declare sid uuid; reg uuid; who uuid;
begin
  select s.id into sid from clinic_finance.shifts s join clinic_finance.registers g on g.id = s.register_id
   where s.status = 'open' and s.ended_at is null and not coalesce(s.is_main, false) and g.treasury_kind = 'collection' and coalesce(s.opening_book, 0) = 0
     and s.cashier_id <> p_hold and s.cashier_id <> p_fm and s.id is distinct from p_skip
     and not exists (select 1 from clinic_finance.intermediate_registers ir where ir.register_id = g.id)
     and not exists (select 1 from clinic_finance.entries e where e.shift_id = s.id)
     and not exists (select 1 from clinic_finance.peer_handovers x where x.from_shift = s.id)
     and not exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id)
   order by s.opened_at limit 1;
  if sid is not null then return sid; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_fm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_fm_uid::text, true);
  for reg in select r.id from clinic_finance.registers r
              where r.treasury_kind = 'collection' and r.account_code is not null
                and not exists (select 1 from clinic_finance.intermediate_registers ir where ir.register_id = r.id)
                and not exists (select 1 from clinic_finance.shifts s where s.register_id = r.id and s.status = 'open' and s.ended_at is null)
              order by r.id loop
    select a.id into who from public.admins a
     where a.active and a.user_id is not null and a.id <> p_fm and a.id <> p_hold
       and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
       and not exists (select 1 from clinic_finance.shifts s where s.cashier_id = a.id and s.status = 'open' and s.ended_at is null)
     order by (a.id = (select assigned_to from clinic_finance.registers where id = reg)) desc, (a.role = 'reception') desc, a.id limit 1;
    exit when who is null;
    begin
      if (select assigned_to from clinic_finance.registers where id = reg) is distinct from who then
        update clinic_finance.registers set assigned_to = who where id = reg;   -- assigned_to only; account_code untouched
      end if;
      insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (reg, who, gen_random_uuid(), 0) returning id into sid;
      return sid;
    exception when others then sid := null;
    end;
  end loop;
  return null;
end $f$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.inter_target_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_peer_handover(text,jsonb,uuid)') is null or to_regclass('clinic_finance.intermediate_registers') is null
     or to_regprocedure('public.clinic_finance_intermediate_holder()') is null or to_regprocedure('clinic_finance.peer_json(clinic_finance.peer_handovers)') is null
     or to_regprocedure('clinic_finance.shift_available(uuid)') is null or to_regclass('clinic_finance.auto_review_actor_saved') is null then
    raise exception 'طبّق الخزينة الوسيطة والعدّ على كل تسليم (20261218160000) وإصلاح منفّذ المراجعة التلقائية (20261219210000) الأول'; end if;
end $$;

create table clinic_finance.inter_target_saved(name text primary key, def text not null);
alter table clinic_finance.inter_target_saved enable row level security;
revoke all on clinic_finance.inter_target_saved from public, anon, authenticated;
insert into clinic_finance.inter_target_saved values
  ('peer_json', pg_get_functiondef('clinic_finance.peer_json(clinic_finance.peer_handovers)'::regprocedure)),
  ('intermediate_holder', pg_get_functiondef('public.clinic_finance_intermediate_holder()'::regprocedure));

create table clinic_finance.same_person_links(admin_a uuid not null references public.admins(id), admin_b uuid not null references public.admins(id),
  created_at timestamptz not null default now(), primary key (admin_a, admin_b), check (admin_a <> admin_b));
alter table clinic_finance.same_person_links enable row level security;
revoke all on clinic_finance.same_person_links from public, anon, authenticated;

alter table clinic_finance.peer_handovers alter column to_shift drop not null,
  add column to_register uuid references clinic_finance.registers(id),
  add column auto_accepted boolean not null default false,
  add constraint peer_handovers_target_named check (to_shift is not null or to_register is not null);
create index peer_handovers_parked on clinic_finance.peer_handovers(to_register) where to_shift is null and status = 'pending';

-- the active intermediate register (the first, as clinic_finance_intermediate_holder reads it)
create function clinic_finance.inter_target() returns table(register_id uuid, register text, holder uuid, holder_name text, shift_id uuid, last_ended_at timestamptz)
language sql stable security definer set search_path = pg_catalog, public as $$
  select r.id, r.name, r.assigned_to, a.name,
         (select s.id from clinic_finance.shifts s where s.register_id = r.id and s.status = 'open' and s.ended_at is null and not s.is_main order by s.opened_at desc limit 1),
         (select max(s.ended_at) from clinic_finance.shifts s where s.register_id = r.id and not s.is_main)
    from clinic_finance.intermediate_registers i join clinic_finance.registers r on r.id = i.register_id
    left join public.admins a on a.id = r.assigned_to
   where i.active order by i.created_at limit 1 $$;
revoke all on function clinic_finance.inter_target() from public, anon, authenticated;

create function clinic_finance.same_person(p_a uuid, p_b uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select p_a is not null and p_b is not null and (p_a = p_b
      or exists (select 1 from clinic_finance.same_person_links l where (l.admin_a = p_a and l.admin_b = p_b) or (l.admin_a = p_b and l.admin_b = p_a))
      or exists (select 1 from public.admins x join public.admins y on y.id = p_b
                  where x.id = p_a and nullif(lower(trim(x.email)), '') = nullif(lower(trim(y.email)), ''))) $$;
revoke all on function clinic_finance.same_person(uuid, uuid) from public, anon, authenticated;

-- peer_json: a parked hand-over names the register (and its holder) instead of a shift
do $$
declare d text; n int;
  a constant text := $a$'to_register', (select r.name from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = h.to_shift))$a$;
  b constant text := $b$'to_register', coalesce((select r.name from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = h.to_shift),
                       (select r.name from clinic_finance.registers r where r.id = h.to_register)),
    'parked', h.to_shift is null and h.status = 'pending')
    || case when h.to_shift is null then jsonb_build_object('to_name', (select coalesce(nullif(trim(a.name), ''), 'موظف') from clinic_finance.registers r join public.admins a on a.id = r.assigned_to where r.id = h.to_register)) else '{}'::jsonb end$b$;
begin
  d := pg_get_functiondef('clinic_finance.peer_json(clinic_finance.peer_handovers)'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في peer_json اتغيّرت (% مرة، md5 %)', n, md5(d); end if;
  execute replace(d, a, b);
end $$;
revoke all on function clinic_finance.peer_json(clinic_finance.peer_handovers) from public, anon, authenticated;

-- intermediate_holder: + last_ended_at (read-only)
do $$
declare d text; n int;
  a constant text := $a$'open', exists (select 1 from clinic_finance.shifts s where s.register_id = r.id and s.status = 'open' and s.ended_at is null and not s.is_main))$a$;
  b constant text := $b$'open', exists (select 1 from clinic_finance.shifts s where s.register_id = r.id and s.status = 'open' and s.ended_at is null and not s.is_main),
                   'last_ended_at', (select max(s.ended_at) from clinic_finance.shifts s where s.register_id = r.id and not s.is_main),
                   'always_target', true)$b$;
begin
  d := pg_get_functiondef('public.clinic_finance_intermediate_holder()'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في clinic_finance_intermediate_holder اتغيّرت (% مرة، md5 %)', n, md5(d); end if;
  execute replace(d, a, b);
end $$;
revoke all on function public.clinic_finance_intermediate_holder() from public, anon;
grant execute on function public.clinic_finance_intermediate_holder() to authenticated;

-- a parked hand-over attaches itself to the holder's next opened shift on that register
create function clinic_finance.inter_attach_parked() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'open' and new.ended_at is null and not coalesce(new.is_main, false)
     and exists (select 1 from clinic_finance.intermediate_registers i where i.register_id = new.register_id and i.active) then
    update clinic_finance.peer_handovers set to_shift = new.id where to_register = new.register_id and to_shift is null and status = 'pending';
  end if;
  return null;
end $$;
revoke all on function clinic_finance.inter_attach_parked() from public, anon, authenticated;
create trigger zz_inter_attach_parked after insert on clinic_finance.shifts for each row execute function clinic_finance.inter_attach_parked();

-- the automatic receipt of a ZERO end-of-shift hand-over to the intermediate register (no money moves)
create function clinic_finance.inter_auto_accept(p_id uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare h clinic_finance.peer_handovers%rowtype; s clinic_finance.shifts%rowtype; me uuid := public.my_admin_id();
begin
  select * into h from clinic_finance.peer_handovers where id = p_id for update;
  if not found or h.status <> 'pending' or not h.end_of_shift or h.amount <> 0 then return; end if;
  if not exists (select 1 from clinic_finance.intermediate_registers i
                  where i.active and i.register_id = coalesce(h.to_register, (select x.register_id from clinic_finance.shifts x where x.id = h.to_shift))) then return; end if;
  update clinic_finance.peer_handovers set status = 'accepted', decided_by = null, decided_at = now(), auto_accepted = true,
         decision_note = 'استلام تلقائي — لا يوجد تحصيل' where id = h.id;
  select * into s from clinic_finance.shifts where id = h.from_shift for update;
  update clinic_finance.shifts set status = 'submitted', closed_at = now(), counted = 0, denominations = '{"1":0}',
         close_event_no = (select coalesce(max(event_no), 0) from clinic_finance.entries) where id = s.id;
  if coalesce(s.end_counted, 0) <> coalesce(s.end_expected, 0) then
    insert into clinic_finance.cash_cases(shift_id, difference) values (s.id, coalesce(s.end_counted, 0) - coalesce(s.end_expected, 0)) on conflict (shift_id) do nothing; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (coalesce(me, s.cashier_id), 'peer_handover_auto_accept', h.id,
    jsonb_build_object('from_shift', h.from_shift, 'to_register', h.to_register, 'to_shift', h.to_shift));
end $$;
revoke all on function clinic_finance.inter_auto_accept(uuid) from public, anon, authenticated;

-- a parked END-of-shift hand-over (the intermediate has no open shift) — the same checks as the base request
create function clinic_finance.inter_park(p_payload jsonb, p_token uuid, p_reg uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); s clinic_finance.shifts%rowtype; h clinic_finance.peer_handovers%rowtype; j record; total numeric := 0; msg text;
begin
  select * into h from clinic_finance.peer_handovers where created_by = me and token = p_token;
  if found then return h.id; end if;
  if not coalesce((p_payload->>'end_shift')::boolean, false) then
    raise exception 'الخزينة الوسيطة غير مفتوحة الآن — التسليم لها وهي مقفولة يكون بإنهاء الوردية فقط'; end if;
  select * into s from clinic_finance.shifts where id = nullif(p_payload->>'from_shift', '')::uuid for update;
  if not found or s.cashier_id <> me or s.status <> 'open' or s.is_main or s.ended_at is not null then raise exception 'اختار ورديتك المفتوحة'; end if;
  if s.register_id = p_reg then raise exception 'دي الخزينة الوسيطة نفسها — سلّمها للخزينة الرئيسية'; end if;
  if exists (select 1 from clinic_finance.treasury_transfers where from_shift = s.id and status = 'pending') then raise exception 'فيه تسليم للخزينة الرئيسية معلّق على ورديتك'; end if;
  if exists (select 1 from clinic_finance.peer_handovers where from_shift = s.id and status = 'pending') then raise exception 'فيه تسليم معلّق؛ استنى الاستلام أو الغيه الأول'; end if;
  if to_regprocedure('clinic_finance.has_pending_shift(uuid)') is not null and clinic_finance.has_pending_shift(s.id) then raise exception 'راجع طلبات الوردية المعلقة أولًا'; end if;
  if jsonb_typeof(p_payload->'counts') is distinct from 'object' or p_payload->'counts' = '{}'::jsonb then raise exception 'أدخل جرد الفئات النقدية'; end if;
  for j in select key, value from jsonb_each_text(p_payload->'counts') loop
    if j.key not in ('200','100','50','20','10','5','1','0.5','0.25') or j.value is null or j.value !~ '^[0-9]{1,7}$' then raise exception 'فئات أو أعداد غير صالحة'; end if;
    total := total + j.key::numeric * j.value::numeric;
  end loop;
  msg := left(trim(coalesce(p_payload->>'note', '')), 500);
  if total = 0 and length(msg) < 5 then raise exception 'الدرج فاضي؟ اكتب السبب في الملاحظة (5 حروف على الأقل)'; end if;
  if to_regprocedure('clinic_finance.platform_share_out(uuid)') is not null then perform clinic_finance.platform_share_out(s.id); end if;
  update clinic_finance.shifts set ended_at = now(), end_counted = total, end_expected = clinic_finance.shift_cash(s.id), end_counts = p_payload->'counts',
         note = coalesce(nullif(msg, ''), note) where id = s.id;
  insert into clinic_finance.peer_handovers(from_shift, to_shift, to_register, amount, end_of_shift, note, created_by, token, counts)
  values (s.id, null, p_reg, total, true, msg, me, p_token, p_payload->'counts') returning * into h;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'peer_handover_request', h.id, clinic_finance.peer_json(h));
  return h.id;
end $$;
revoke all on function clinic_finance.inter_park(jsonb, uuid, uuid) from public, anon, authenticated;

alter function public.clinic_finance_peer_handover(text, jsonb, uuid) rename to peer_handover_before_inter;
alter function public.peer_handover_before_inter(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.peer_handover_before_inter(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_peer_handover(p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); it record; v jsonb; tgt boolean := false; hid uuid; total numeric := 0; j record; amt numeric;
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);
  select * into it from clinic_finance.inter_target();
  if p_action = 'request' and it.register_id is not null then
    if nullif(p_payload->>'to_register', '') is not null then
      if (p_payload->>'to_register')::uuid <> it.register_id then raise exception 'الخزينة دي مش الخزينة الوسيطة'; end if;
      tgt := true;
    elsif it.shift_id is not null and nullif(p_payload->>'to_shift', '')::uuid = it.shift_id then
      tgt := true;
    end if;
    if tgt then
      -- the amount the hand-over will carry (end of shift: the count; mid-shift: the typed amount or the count)
      if jsonb_typeof(p_payload->'counts') = 'object' then
        for j in select key, value from jsonb_each_text(p_payload->'counts') loop
          if j.value ~ '^[0-9]{1,7}$' and j.key ~ '^[0-9.]+$' then total := total + j.key::numeric * j.value::numeric; end if;
        end loop;
      end if;
      amt := case when coalesce((p_payload->>'end_shift')::boolean, false) or p_payload ? 'counts' then total else coalesce(nullif(p_payload->>'amount', '')::numeric, 0) end;
      if amt > 0 and clinic_finance.same_person(me, it.holder) then
        raise exception 'لا يمكنك تسليم درجك لخزينتك الوسيطة — سلّمه للخزينة الرئيسية' using errcode = '42501'; end if;
      if it.shift_id is not null then
        v := clinic_finance.peer_handover_before_inter('request', (p_payload - 'to_register') || jsonb_build_object('to_shift', it.shift_id), p_token);
        hid := coalesce(nullif(v->>'id', '')::uuid, (select x.id from clinic_finance.peer_handovers x where x.created_by = me and x.token = p_token));
      else
        hid := clinic_finance.inter_park(p_payload, p_token, it.register_id);
      end if;
      perform clinic_finance.inter_auto_accept(hid);
      v := (select clinic_finance.peer_json(x) from clinic_finance.peer_handovers x where x.id = hid);
      if to_regprocedure('clinic_finance.blind_mask(jsonb)') is not null then v := clinic_finance.blind_mask(v); end if;
      return v;
    end if;
  end if;
  v := clinic_finance.peer_handover_before_inter(p_action, p_payload, p_token);
  if jsonb_typeof(v) is distinct from 'object' or it.register_id is null then return v; end if;
  if p_action = 'options' and v->'shift' is not null and v->'shift' <> 'null'::jsonb then
    v := v || jsonb_build_object('intermediate', jsonb_build_object('register_id', it.register_id, 'register', it.register, 'holder', it.holder_name,
           'open', it.shift_id is not null, 'shift_id', it.shift_id, 'last_ended_at', it.last_ended_at, 'always_target', true,
           'self', clinic_finance.same_person(me, it.holder)
                   or exists (select 1 from clinic_finance.shifts s where s.id = nullif(v->'shift'->>'id', '')::uuid and s.register_id = it.register_id)));
  elsif p_action = 'inbox' and clinic_finance.same_person(me, it.holder) then
    v := v || jsonb_build_object('parked', (select count(*) from clinic_finance.peer_handovers x where x.to_register = it.register_id and x.to_shift is null and x.status = 'pending'));
  end if;
  return v;
end $$;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;
-- system-supervisor write wall (#1605): the new tables get the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<

do $t$
declare it record; fm_uid uuid; fm uuid; huid uuid; z1 uuid; z2 uuid; g1 uuid; g2 uuid; u1 uuid; u2 uuid; o jsonb; h jsonb; hid uuid; err text;
  st text; rby uuid; act uuid; hs record; nl int; opened uuid; C0 jsonb; C100 jsonb;
begin
  C0 := jsonb_build_object('200', 0, '100', 0, '50', 0, '20', 0, '10', 0, '5', 0, '1', 0, '0.5', 0, '0.25', 0);
  C100 := C0 || jsonb_build_object('100', 1);
  select * into it from clinic_finance.inter_target();
  select ad.user_id, ad.id into fm_uid, fm from public.admins ad where ad.active and ad.user_id is not null
     and ad.role in ('financial_manager', 'super_admin') order by (ad.role = 'financial_manager') desc, ad.id limit 1;
  select a.user_id into huid from public.admins a where a.id = it.holder;
  z1 := pg_temp.zero_shift(it.holder, null, fm_uid, fm);
  z2 := pg_temp.zero_shift(it.holder, z1, fm_uid, fm);
  select s.cashier_id, a.user_id into g1, u1 from clinic_finance.shifts s join public.admins a on a.id = s.cashier_id where s.id = z1;
  select s.cashier_id, a.user_id into g2, u2 from clinic_finance.shifts s join public.admins a on a.id = s.cashier_id where s.id = z2;
  insert into _r(step, ok, detail) values ('00 fixture', it.register_id is not null and huid is not null and z1 is not null and z2 is not null,
    'intermediate ' || coalesce(it.register_id::text, '-') || ' «' || coalesce(it.register, '-') || '» holder ' || coalesce(it.holder::text, '-') || ' · her shift '
    || coalesce(it.shift_id::text, 'NONE (last ended ' || coalesce(to_char(it.last_ended_at at time zone 'Africa/Cairo', 'DD/MM HH24:MI'), '-') || ')') || ' · zero shifts ' || coalesce(z1::text, '-') || ', ' || coalesce(z2::text, '-'));
  if it.register_id is null or huid is null or z1 is null or z2 is null then return; end if;
  -- 01 options
  perform pg_temp.as_user(u1); o := public.clinic_finance_peer_handover('options', '{}'::jsonb, null); execute 'reset role';
  insert into _r(step, ok, detail) values ('01 options carry the intermediate target', (o->'intermediate'->>'register_id')::uuid = it.register_id
    and (o->'intermediate'->>'open')::boolean = (it.shift_id is not null) and not (o->'intermediate'->>'self')::boolean, coalesce((o->'intermediate')::text, 'missing'));
  -- 02 zero → the register, auto-accepted
  begin
    perform pg_temp.as_user(u1);
    h := public.clinic_finance_peer_handover('request', jsonb_build_object('from_shift', z1, 'to_register', it.register_id, 'end_shift', true, 'counts', C0, 'note', 'لا يوجد تحصيل اليوم'), gen_random_uuid());
    execute 'reset role';
  exception when others then get stacked diagnostics err = message_text; execute 'reset role';
  end;
  hid := nullif(h->>'id', '')::uuid;
  select x.status, x.auto_accepted, x.to_shift, x.decided_by into hs from clinic_finance.peer_handovers x where x.id = hid;
  select s.status, s.reviewed_by into st, rby from clinic_finance.shifts s where s.id = z1;
  select a.actor into act from clinic_finance.audit a where a.entity_id = z1 and a.action = 'shift_reviewed' order by a.id desc limit 1;
  select count(*) into nl from clinic_finance.entries e where e.source_id = hid;
  insert into _r(step, ok, detail) values ('02 zero → the register: auto-accepted, no ledger line, the drawer closes by itself (actor = the cashier)',
    err is null and hs.status = 'accepted' and hs.auto_accepted and hs.decided_by is null and nl = 0 and st = 'reviewed' and act = g1,
    coalesce('ERROR: ' || err, 'handover ' || hs.status || ' auto ' || hs.auto_accepted || ' to_shift ' || coalesce(hs.to_shift::text, 'parked') || ' · lines ' || nl
      || ' · shift ' || st || ' · reviewed_by ' || coalesce(rby::text, 'null') || ' · audit actor ' || coalesce(act::text, 'none')));
  -- 03 maker ≠ checker (a temporary link between the second cashier and the holder)
  insert into clinic_finance.same_person_links(admin_a, admin_b) values (g2, it.holder);
  err := null;
  begin
    perform pg_temp.as_user(u2);
    perform public.clinic_finance_peer_handover('request', jsonb_build_object('from_shift', z2, 'to_register', it.register_id, 'end_shift', true, 'counts', C100, 'note', ''), gen_random_uuid());
    execute 'reset role';
  exception when others then get stacked diagnostics err = message_text; execute 'reset role';
  end;
  delete from clinic_finance.same_person_links where admin_a = g2 and admin_b = it.holder;
  insert into _r(step, ok, detail) values ('03 maker ≠ checker: a counted drawer of a person linked to the holder is refused', err ~ 'خزينتك الوسيطة', coalesce(err, 'NOT refused'));
  -- 04 a counted drawer (100) → the register
  err := null; h := null;
  begin
    perform pg_temp.as_user(u2);
    h := public.clinic_finance_peer_handover('request', jsonb_build_object('from_shift', z2, 'to_register', it.register_id, 'end_shift', true, 'counts', C100, 'note', ''), gen_random_uuid());
    execute 'reset role';
  exception when others then get stacked diagnostics err = message_text; execute 'reset role';
  end;
  hid := nullif(h->>'id', '')::uuid;
  select x.status, x.to_shift, x.to_register, x.amount into hs from clinic_finance.peer_handovers x where x.id = hid;
  insert into _r(step, ok, detail) values ('04 counted drawer → the register: pending, ' || case when it.shift_id is null then 'PARKED (no open shift)' else 'routed to her open shift' end,
    err is null and hs.status = 'pending' and hs.amount = 100 and hs.to_shift is not distinct from it.shift_id and (select ended_at is not null from clinic_finance.shifts where id = z2),
    coalesce('ERROR: ' || err, 'handover ' || hs.status || ' amount ' || hs.amount || ' to_shift ' || coalesce(hs.to_shift::text, 'parked') || ' to_register ' || coalesce(hs.to_register::text, '-')));
  if err is not null then return; end if;
  -- 05 parked → her next shift picks it up
  if it.shift_id is null then
    err := null;
    begin
      perform pg_temp.as_user(huid);
      opened := public.clinic_booking_shift('open', jsonb_build_object('register_id', it.register_id), gen_random_uuid());
      execute 'reset role';
    exception when others then get stacked diagnostics err = message_text; execute 'reset role';
    end;
    insert into _r(step, ok, detail) values ('05 she opens her intermediate shift → the parked hand-over attaches', err is null and (select to_shift from clinic_finance.peer_handovers where id = hid) = opened,
      coalesce('ERROR: ' || err, 'opened ' || opened));
  else
    insert into _r(step, ok, detail) values ('05 she opens her intermediate shift → the parked hand-over attaches', true, 'SKIPPED: her shift is open (nothing parked)');
  end if;
  -- 06 «استلمت 100»
  err := null;
  begin
    perform pg_temp.as_user(huid);
    perform public.clinic_finance_peer_handover('accept', jsonb_build_object('id', hid, 'counted', 100), gen_random_uuid());
    execute 'reset role';
  exception when others then get stacked diagnostics err = message_text; execute 'reset role';
  end;
  select s.status into st from clinic_finance.shifts s where s.id = z2;
  insert into _r(step, ok, detail) values ('06 her «استلمت 100»: accepted, the giver''s shift is submitted with its case', err is null
    and (select status from clinic_finance.peer_handovers where id = hid) = 'accepted' and st in ('submitted', 'reviewed'),
    coalesce('ERROR: ' || err, 'handover ' || (select status from clinic_finance.peer_handovers where id = hid) || ' · giver shift ' || st
      || ' · case ' || coalesce((select difference::text from clinic_finance.cash_cases where shift_id = z2), 'none')));
  -- the rows this test made must go before the rollback can run (the rollback refuses while they exist)
  insert into _fx values ('h1', (select x.id::text from clinic_finance.peer_handovers x where x.from_shift = z1 order by x.created_at desc limit 1)), ('h2', hid::text);
end $t$;
delete from clinic_finance.peer_handovers where id in (select v::uuid from _fx where v is not null);

-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
declare d text;
begin
  if to_regclass('clinic_finance.inter_target_saved') is null then raise exception 'الملف 20261219230000 مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.peer_handovers where to_shift is null or auto_accepted) then
    raise exception 'فيه تسليمات للخزينة الوسيطة مركونة أو مستلمة تلقائيًا؛ مينفعش ترجع قبل ما تتحل'; end if;
  select def into d from clinic_finance.inter_target_saved where name = 'peer_json'; execute d;
  select def into d from clinic_finance.inter_target_saved where name = 'intermediate_holder'; execute d;
end $$;
revoke all on function clinic_finance.peer_json(clinic_finance.peer_handovers) from public, anon, authenticated;
revoke all on function public.clinic_finance_intermediate_holder() from public, anon;
grant execute on function public.clinic_finance_intermediate_holder() to authenticated;
drop function public.clinic_finance_peer_handover(text, jsonb, uuid);
alter function clinic_finance.peer_handover_before_inter(text, jsonb, uuid) set schema public;
alter function public.peer_handover_before_inter(text, jsonb, uuid) rename to clinic_finance_peer_handover;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;
drop trigger zz_inter_attach_parked on clinic_finance.shifts;
drop function clinic_finance.inter_attach_parked();
drop function clinic_finance.inter_park(jsonb, uuid, uuid);
drop function clinic_finance.inter_auto_accept(uuid);
drop function clinic_finance.same_person(uuid, uuid);
drop function clinic_finance.inter_target();
drop index clinic_finance.peer_handovers_parked;
alter table clinic_finance.peer_handovers drop constraint peer_handovers_target_named, drop column auto_accepted, drop column to_register,
  alter column to_shift set not null;
drop table clinic_finance.same_person_links;
drop table clinic_finance.inter_target_saved;
notify pgrst, 'reload schema';
-- <<< rollback <<<

insert into _r(step, ok, detail) select '07 rollback: bodies, grants and columns exact', f.fp = n.fp, case when f.fp = n.fp then 'same' else 'DIFFERS' end
  from (select * from _fp) f(fp), (select coalesce(string_agg(p.proname || ':' || md5(pg_get_functiondef(p.oid)) || ':' || coalesce(array_to_string(array(select x::text from unnest(p.proacl) x order by 1), ' '), 'default'), ' | ' order by p.proname), '')
   || ' || ' || (select string_agg(column_name || ':' || is_nullable, ',' order by column_name) from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'peer_handovers')
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace
 where (s.nspname = 'public' and p.proname in ('clinic_finance_peer_handover', 'clinic_finance_intermediate_holder')) or (s.nspname = 'clinic_finance' and p.proname = 'peer_json')) n(fp);
insert into _r(step, ok, detail) select '08 rollback: saved table gone', to_regclass('clinic_finance.inter_target_saved') is null, 'gone';
select step, ok, detail from _r order by n;
rollback;
