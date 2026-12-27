-- «كل الخزن حتى لو صفر تسلّم للخزنة الوسيطة» (owner's standing rule, relayed by main chat 10 on 2026-12-19). On 2026-12-19 the
-- intermediate holder ended her intermediate shift at 16:38 Cairo; from then on every reception cashier could hand over only to the main
-- treasury, and a zero drawer had nobody to give its 0 to. Proposal (main chat 10 accepted it to show the owner; applies only on his word):
--   1. The intermediate REGISTER is always a target. An END-of-shift hand-over may name the register (payload `to_register`) when
--      it has no open shift. The hand-over is stored pending with to_shift NULL ("parked") and attaches itself to the holder's next
--      opened shift on that register (trigger). She then sees it in «تسليمات في انتظارك» and presses «استلمت» exactly as today (blind
--      receipt unchanged). Money: nothing moves until «استلمت» — the 1119 lines are written at accept, as today. The giver's shift is
--      ended and waits for the receipt, as with any pending hand-over. When the shift IS open, `to_register` is simply routed to it.
--   2. ZERO is accepted automatically (any zero END-of-shift hand-over to the intermediate register, parked or not). The hand-over becomes
--      accepted with decided_by NULL and decision_note «استلام تلقائي — لا يوجد تحصيل»; no ledger line (a 0 hand-over moves no money).
--      The giver's shift is submitted at count 0; a count difference opens its cash case for review as today, otherwise the auto-review
--      (20261218150000 + 20261219210000) closes it. Nobody waits.
--   3. Maker ≠ checker: the holder herself — her own account or an account linked to her in clinic_finance.same_person_links (filled by
--      the super admin), or the same e-mail — may not hand a NON-zero drawer to her own intermediate register. It goes to the main.
--      Zero is allowed.
--   4. Read-only additions: 'options' gains `intermediate` {register_id, register, holder, open, shift_id, last_ended_at, self} and
--      public.clinic_finance_intermediate_holder gains `last_ended_at` (for the screen's «أُنهيت ورديتها اليوم — HH:MM»). The holder's
--      'inbox' gains `parked` (how many hand-overs wait for her next shift).
-- Changes: peer_handovers.to_shift becomes nullable, with columns to_register and auto_accepted and a check that one target is named;
-- public.clinic_finance_peer_handover is wrapped by rename (body untouched → clinic_finance.peer_handover_before_inter);
-- clinic_finance.peer_json and public.clinic_finance_intermediate_holder are patched in place (anchored; old bodies saved); and one
-- AFTER INSERT trigger is added on clinic_finance.shifts. Nothing removed.
-- Rollback: supabase/rollbacks/20261219230000_intermediate_always_target.rollback.sql (refused while a parked / auto-accepted row exists)
-- Live dry-run: tests/intermediate-always-target-live-rollback.sql
begin;
-- >>> body (copied verbatim into tests/intermediate-always-target-live-rollback.sql) >>>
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
commit;
