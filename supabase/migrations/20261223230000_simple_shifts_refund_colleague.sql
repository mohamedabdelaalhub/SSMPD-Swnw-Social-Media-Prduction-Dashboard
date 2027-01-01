-- «هدفعها من درجي» — simple shifts, step 10 (owner 2026-12-23 «ماشي»): a colleague in the SAME branch with an OPEN drawer may take a waiting
-- cash refund onto that drawer and pay it once it is approved. The approval is still somebody else's.
-- Which refunds: «إلغاء واسترداد» of a performed service, settled in cash (clinic_reception.cancel_refunds, 'waiting_approval'). It is the only
-- waiting patient refund a reception drawer may pay (clinic_finance.cash_line_guard); before this, once the asker's shift closed it could
-- only be refused and asked for again.
-- Rules, all on the server:
--   * only while simple shifts are ON; the taker is not the asker, may collect and book there, has an open drawer (hand_in_drawer) in the
--     branch of the asker's shift, with enough cash in it;
--   * one payer per request, for good (primary key). Taking moves no money and writes no entry: only the shift that will pay changes, so the
--     asker's drawer is never charged;
--   * the payer can neither approve nor refuse it, whatever their role (trigger, so every approval path is covered). The asker still can't.
-- If the payer's shift closes before the answer: the approval refuses as today, and the request is refused and asked for again.
-- Patches (anchors counted, old bodies in clinic_reception.refund_take_saved_defs): clinic_reception_cancel_refund gets action 'take',
-- cancel_refund_json says who pays / whether I may take it, and the review inbox shows the approver who pays.
-- Rollback: supabase/rollbacks/20261223230000_simple_shifts_refund_colleague.rollback.sql — live dry-run: tests/simple-shifts-refund-colleague-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.refund_takes') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.hand_in_drawer(uuid)') is null or to_regprocedure('clinic_finance.simple_shifts_on()') is null then
    raise exception 'طبّق ملف «سلّمت الفلوس» (20261223120000) الأول'; end if;
  if to_regclass('clinic_reception.cancel_refunds') is null then raise exception 'طبّق «إلغاء واسترداد» (20261222110000) الأول'; end if;
end $$;

create table clinic_reception.refund_takes (
  refund_id uuid primary key references clinic_reception.cancel_refunds(id),
  payer_id uuid not null references public.admins(id),
  asker_id uuid not null references public.admins(id),
  from_shift uuid not null references clinic_reception.shifts(id),
  to_shift uuid not null references clinic_reception.shifts(id),
  taken_at timestamptz not null default clock_timestamp(),
  check (payer_id <> asker_id), check (from_shift <> to_shift)
);
alter table clinic_reception.refund_takes enable row level security;
revoke all on clinic_reception.refund_takes from public, anon, authenticated;
create table clinic_reception.refund_take_saved_defs (sig text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.refund_take_saved_defs enable row level security;
revoke all on clinic_reception.refund_take_saved_defs from public, anon, authenticated;

-- the person's open drawer in the branch of the shift that asked (reception shift ids); null when there is none
create function clinic_reception.refund_take_shift(p_from uuid, p_admin uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select s.id from clinic_reception.shifts a join clinic_finance.shifts af on af.id = a.finance_shift_id
    join clinic_reception.shifts s on s.workspace_id = a.workspace_id and s.cashier_id = p_admin and s.status = 'open' and s.id <> a.id
    join clinic_finance.shifts f on f.id = s.finance_shift_id and f.cashier_id = p_admin and f.status = 'open' and f.ended_at is null and f.branch_id = af.branch_id
   where a.id = p_from and clinic_finance.hand_in_drawer(f.register_id) order by s.opened_at desc limit 1
$$;
revoke all on function clinic_reception.refund_take_shift(uuid, uuid) from public, anon, authenticated;

-- what the visit card needs: who pays, and whether the button shows for me
create function clinic_reception.refund_take_json(x clinic_reception.cancel_refunds) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when not x.performed or x.settle <> 'cash' then '{}'::jsonb
    when t.refund_id is not null then jsonb_build_object('payer', clinic_finance.hand_in_name(t.payer_id), 'payer_me', t.payer_id = public.my_admin_id())
    when x.status = 'waiting_approval' and x.created_by is distinct from public.my_admin_id() and clinic_finance.simple_shifts_on()
         and clinic_reception.refund_take_shift(x.shift_id, public.my_admin_id()) is not null then '{"can_take": true}'::jsonb
    else '{}'::jsonb end
  from (select 1) o left join clinic_reception.refund_takes t on t.refund_id = x.id
$$;
revoke all on function clinic_reception.refund_take_json(clinic_reception.cancel_refunds) from public, anon, authenticated;

create function clinic_reception.refund_take(p_workspace uuid, p_me uuid, p_id uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x clinic_reception.cancel_refunds%rowtype; t clinic_reception.refund_takes%rowtype; to_ uuid;
begin
  perform clinic_reception.sync_native_links(p_workspace);
  select * into x from clinic_reception.cancel_refunds where id = p_id and workspace_id = p_workspace for update;
  if not found or not x.performed or x.settle <> 'cash' then raise exception 'الطلب ده مش رد كاش مستني' using hint = 'not_waiting'; end if;
  select * into t from clinic_reception.refund_takes where refund_id = x.id;
  if found then
    if t.payer_id = p_me then return clinic_reception.cancel_refund_json(x) || '{"replayed": true}'; end if;
    raise exception '% هيدفعها من درجه خلاص', clinic_finance.hand_in_name(t.payer_id) using hint = 'taken'; end if;
  if x.status <> 'waiting_approval' or x.decided_by is not null
     or not exists (select 1 from clinic_reception.requests r where r.id = x.request_id and r.status = 'pending') then
    raise exception 'الطلب اترد عليه خلاص' using hint = 'not_waiting'; end if;
  if not clinic_finance.simple_shifts_on() then raise exception 'الورديات البسيطة مقفولة' using hint = 'off'; end if;
  if x.created_by = p_me then raise exception 'ده طلبك إنت، وهيتدفع من ورديتك' using hint = 'own'; end if;
  to_ := clinic_reception.refund_take_shift(x.shift_id, p_me);
  if to_ is null then raise exception 'لازم يكون درجك مفتوح في نفس الفرع' using hint = 'no_drawer'; end if;
  perform 1 from clinic_reception.shifts where id = to_ and status = 'open' for update;
  if not found then raise exception 'لازم يكون درجك مفتوح في نفس الفرع' using hint = 'no_drawer'; end if;
  if x.amount > clinic_finance.cash_limit((select finance_shift_id from clinic_reception.shifts where id = to_)) then
    raise exception 'الكاش اللي في درجك مش مكفّي' using hint = 'cash'; end if;
  insert into clinic_reception.refund_takes(refund_id, payer_id, asker_id, from_shift, to_shift) values (x.id, p_me, x.created_by, x.shift_id, to_);
  update clinic_reception.cancel_refunds set shift_id = to_ where id = x.id returning * into x;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  values (x.workspace_id, p_me, 'cancel_refund_taken', x.visit_id, (select jsonb_build_object('cancel_refund', x.id, 'amount', x.amount, 'asker', q.asker_id, 'from_shift', q.from_shift, 'to_shift', q.to_shift)
            from clinic_reception.refund_takes q where q.refund_id = x.id));
  begin
    insert into public.task_notifications(recipient_id, task_id, kind, message)
    values (x.created_by, null, 'review', 'رد فلوس ' || trim(to_char(x.amount, 'FM999999990.00')) || ' ج.م اللي طلبته: ' || clinic_finance.hand_in_name(p_me) || ' هيدفعه من درجه. ما تدفعوش إنت.');
  exception when others then null; end;
  return clinic_reception.cancel_refund_json(x);
end $$;
revoke all on function clinic_reception.refund_take(uuid, uuid, uuid) from public, anon, authenticated;

-- the payer never decides it, whatever screen or function the decision comes from
create function clinic_reception.refund_take_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare payer uuid;
begin
  if old.status <> 'waiting_approval' or old.decided_by is not null then return new; end if;
  select payer_id into payer from clinic_reception.refund_takes where refund_id = new.id;
  if payer is not null and (payer = new.decided_by or payer = public.my_admin_id()) then
    raise exception 'الفلوس دي هتتدفع من درجك، فلازم حد تاني يرد على الطلب' using errcode = '42501', hint = 'payer'; end if;
  return new;
end $$;
revoke all on function clinic_reception.refund_take_guard() from public, anon, authenticated;
create trigger refund_take_guard before update of status, decided_by on clinic_reception.cancel_refunds for each row execute function clinic_reception.refund_take_guard();

-- the payer hears the answer: amount only, never a patient name. A failure never stops the money
create function clinic_reception.refund_take_told() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = old.status or new.status not in ('done', 'rejected') then return null; end if;
  begin
    insert into public.task_notifications(recipient_id, task_id, kind, message)
    select t.payer_id, null, 'review', case when new.status = 'done' then 'اتوافق على رد ' || trim(to_char(new.amount, 'FM999999990.00')) || ' ج.م. ادفعها للمريض دلوقتي من درجك.'
             else 'اترفض رد ' || trim(to_char(new.amount, 'FM999999990.00')) || ' ج.م. ما تدفعش حاجة.' end
      from clinic_reception.refund_takes t where t.refund_id = new.id;
  exception when others then null; end;
  return null;
end $$;
revoke all on function clinic_reception.refund_take_told() from public, anon, authenticated;
create trigger refund_take_told after update of status on clinic_reception.cancel_refunds for each row execute function clinic_reception.refund_take_told();

create function clinic_reception.refund_take_inbox(p_refund uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select jsonb_build_object('refund_payer', clinic_finance.hand_in_name(t.payer_id), 'refund_payer_me', t.payer_id = public.my_admin_id())
                     from clinic_reception.refund_takes t where t.refund_id = p_refund), '{}'::jsonb)
$$;
revoke all on function clinic_reception.refund_take_inbox(uuid) from public, anon, authenticated;

do $$
declare x record; d text; n int;
begin
  for x in select * from (values
    ('clinic_reception.cancel_refund_json(clinic_reception.cancel_refunds)',
     $a$from clinic_reception.orders o where o.id = any(x.order_ids)))$a$,
     $b$from clinic_reception.orders o where o.id = any(x.order_ids))) || clinic_reception.refund_take_json(x)$b$),
    ('public.clinic_reception_cancel_refund(uuid,text,jsonb,uuid)',
     $a$  if p_action in ('context', 'submit') then
$a$,
     $b$  if p_action = 'take' then return clinic_reception.refund_take(p_workspace, me, nullif(p->>'id', '')::uuid); end if;
  if p_action in ('context', 'submit') then
$b$),
    -- the wrapper of 20261222110000, whatever later wrappers renamed it to
    ((select case when count(*) = 1 then min(q.oid::regprocedure::text) end from pg_proc q where q.proname like '%review_inbox%' and q.prosrc like '%-- cancel_refund wrapper%'),
     $a$else e || jsonb_build_object('refund_settle', c.settle,$a$,
     $b$else e || clinic_reception.refund_take_inbox(c.id) || jsonb_build_object('refund_settle', c.settle,$b$)) v(sig, a, b)
  loop
    if x.sig is null or to_regprocedure(x.sig) is null then raise exception 'مش موجودة: %', coalesce(x.sig, 'قايمة المراجعة بتاعة «إلغاء واسترداد»'); end if;
    d := pg_get_functiondef(x.sig::regprocedure); n := (length(d) - length(replace(d, x.a, ''))) / length(x.a);
    if n <> 1 then raise exception 'نقطة الربط في % اتغيّرت (% مرة، md5 %)', x.sig, n, md5(d); end if;
    insert into clinic_reception.refund_take_saved_defs(sig, def) values (x.sig, d);
    execute replace(d, x.a, x.b);
  end loop;
end $$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
