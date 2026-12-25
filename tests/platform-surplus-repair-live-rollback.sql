-- live dry-run of 20261224460000_platform_surplus_repair: everything is undone at the end. Invented people, branch, drawers and amounts only; no real person is signed in.
begin;
set local lock_timeout = '5s';
create temp table _r(n int, ok boolean, what text) on commit drop;
create temp table _before on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) h, (select array_agg(x::text order by x::text) from unnest(p.proacl) x) acl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance', 'public', 'ro_inner') and p.prokind = 'f';
create temp table _check0 on commit drop as select rule, id from clinic_finance.cash_check();

-- >>> body >>>
do $$ begin
  if to_regclass('clinic_finance.platform_repairs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.platform_handovers') is null or to_regprocedure('clinic_finance.case_todo(uuid)') is null
     or to_regprocedure('clinic_finance.case_settle_amount(uuid)') is null or to_regprocedure('clinic_finance.case_settle_book(uuid)') is null
     or to_regprocedure('clinic_finance.cash_limit(uuid)') is null or to_regclass('clinic_finance.cross_shift_settlements') is null
     or to_regprocedure('public.clinic_review_inbox()') is null then
    raise exception 'طبّق عهدة المنصات وقرار فروق الخزينة وتسويتها الأول'; end if;
end $$;

create table clinic_finance.platform_repairs(
  id uuid primary key default gen_random_uuid(),
  token uuid not null unique,
  case_id uuid not null references clinic_finance.cash_cases(id),
  amount numeric(14,2) not null check (amount > 0),
  shortage numeric(14,2) not null default 0 check (shortage >= 0 and shortage <= amount),
  handovers uuid[] not null check (cardinality(handovers) > 0),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  note text not null,
  requested_by uuid not null references public.admins(id),
  requested_at timestamptz not null default now(),
  reviewed_by uuid references public.admins(id),
  reviewed_at timestamptz,
  review_note text,
  main_shift uuid references clinic_finance.shifts(id),
  out_entry uuid references clinic_finance.entries(id),
  in_entry uuid references clinic_finance.entries(id),
  check (reviewed_by is null or reviewed_by <> requested_by));
create unique index platform_repairs_one_live on clinic_finance.platform_repairs(case_id) where status in ('pending', 'approved');
alter table clinic_finance.platform_repairs enable row level security;
revoke all on clinic_finance.platform_repairs from public, anon, authenticated;

-- what an approved repair took back is not a surplus any more: it can only lower the amount to settle, never raise it
alter function clinic_finance.case_settle_amount(uuid) rename to case_settle_amount_before_repair;
revoke all on function clinic_finance.case_settle_amount_before_repair(uuid) from public, anon, authenticated;
create function clinic_finance.case_settle_amount(p_case uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when a.v > 0 and q.back is not null then least(a.v, greatest(0, q.difference - q.back)) else a.v end
    from (select clinic_finance.case_settle_amount_before_repair(p_case) v) a
    left join (select c.difference, sum(x.amount) back from clinic_finance.cash_cases c join clinic_finance.platform_repairs x on x.case_id = c.id and x.status = 'approved'
                where c.id = p_case group by c.difference) q on true
$$;
revoke all on function clinic_finance.case_settle_amount(uuid) from public, anon, authenticated;

-- the plan of ONE case. share = envelopes that left the drawer on this very shift, still on their way, in no other repair. shortage = the part of the
-- drawer's surplus an older shortage has already eaten: nothing is left of it in the drawer's book, so it is an expense. why = the reason it is refused
create function clinic_finance.platform_repair_plan(p_case uuid, p_repair uuid default null, out share numeric, out shortage numeric, out remainder numeric, out handovers uuid[], out why text)
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c clinic_finance.cash_cases%rowtype; s clinic_finance.shifts%rowtype; rk text; net numeric; own numeric; others numeric := 0;
begin
  share := 0; shortage := 0; remainder := 0; handovers := '{}';
  select * into c from clinic_finance.cash_cases where id = p_case;
  if not found then why := 'ملف الفرق غير موجود'; return; end if;
  select * into s from clinic_finance.shifts where id = c.shift_id;
  select r.treasury_kind into rk from clinic_finance.registers r where r.id = s.register_id;
  select coalesce(sum(h.total), 0), coalesce(array_agg(h.id order by h.created_at, h.id), '{}') into share, handovers
    from clinic_finance.platform_handovers h where h.from_shift = s.id and h.status = 'in_transit'
     and not exists (select 1 from clinic_finance.platform_repairs x where x.status in ('pending', 'approved') and x.id is distinct from p_repair and h.id = any (x.handovers));
  if share = 0 then why := 'مفيش ظرف منصات في الطريق من الوردية دي'; return; end if;
  net := c.difference - coalesce((select sum(z.amount) from clinic_finance.cross_shift_settlements z where z.case_id = c.id), 0)
       - coalesce((select sum(x.amount) from clinic_finance.platform_repairs x where x.case_id = c.id and x.status = 'approved'), 0);
  remainder := net - share;
  if rk is distinct from 'collection' then why := 'التصليح ده لأدراج التحصيل بس';
  elsif s.status = 'open' then why := 'الوردية لسه مفتوحة';
  elsif c.carried_duplicate then why := 'الفرق ده مكرر من وردية قبلها';
  elsif c.settle_status in ('pending', 'approved') then why := 'الفرق ده عليه تسوية بالفعل';
  elsif net < share then why := 'الزيادة أقل من فلوس المنصات، يعني الظرف ما اتعدّش كله مع الدرج'; end if;
  if why is not null then return; end if;
  own := coalesce(clinic_finance.case_settle_amount(c.id), 0);
  if clinic_finance.case_todo(c.id) is null then
    -- a finished case has no claim on what is left in the drawer's book before the cases that still wait
    select coalesce(sum(clinic_finance.case_settle_amount(k.id)), 0) into others from clinic_finance.cash_cases k join clinic_finance.shifts ks on ks.id = k.shift_id
     where ks.register_id = s.register_id and k.id <> c.id and k.difference > 0 and clinic_finance.case_todo(k.id) is not null;
    own := least(own, greatest(0, -clinic_finance.case_settle_book(s.register_id) - others));
  end if;
  shortage := greatest(0, share - own);
end $$;
revoke all on function clinic_finance.platform_repair_plan(uuid, uuid) from public, anon, authenticated;

-- why THIS person may not approve it. The approver takes the cash out of the safe: the one who keeps the open main safe, or the owner.
-- Never the one who asked, the shift's own cashier, or the person in charge of the platform custody (the cash is on its way to them)
create function clinic_finance.platform_repair_block(p_case uuid, p_asker uuid, p_me uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select case
    when h.holder_id is null or not coalesce(ha.active, false) then 'حدّد مسؤول شغّال لعهدة المنصات الأول، من «عهدة المنصات» ← «الإعداد»'
    when p_me = p_asker then 'الموافقة لازم من شخص غير اللي طلب'
    when p_me = s.cashier_id then 'الموافقة لازم من شخص غير كاشير الوردية'
    when p_me = h.holder_id then 'الفلوس رايحة لعهدتك، فلازم حد تاني يوافق'
    when m.id is null then 'افتحوا وردية الخزينة الرئيسية الأول، الفلوس هتطلع منها'
    when m.cashier_id <> p_me and not public.has_role('super_admin') then 'الموافقة للي ماسك الخزينة الرئيسية أو لصاحب المركز'
    end
    from clinic_finance.cash_cases c join clinic_finance.shifts s on s.id = c.shift_id join clinic_finance.registers r on r.id = s.register_id
    left join clinic_finance.platform_custody h on h.active left join public.admins ha on ha.id = h.holder_id
    left join lateral (select x.id, x.cashier_id from clinic_finance.shifts x join clinic_finance.registers g on g.id = x.register_id and g.treasury_kind = 'main'
                        where x.register_id = r.parent_register_id and x.status = 'open' and x.ended_at is null order by x.opened_at desc limit 1) m on true
   where c.id = p_case
$$;
revoke all on function clinic_finance.platform_repair_block(uuid, uuid, uuid) from public, anon, authenticated;

-- while a repair waits for its second person, the same surplus is not settled and not reopened
create function clinic_finance.platform_repair_case_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if ((new.settle_status is not distinct from 'pending' and old.settle_status is distinct from 'pending') or (old.status = 'decided' and new.status is distinct from 'decided'))
     and exists (select 1 from clinic_finance.platform_repairs x where x.case_id = new.id and x.status = 'pending') then
    raise exception 'رجوع فلوس المنصات من الفرق ده مستني موافقة شخص تاني. كمّلوه الأول' using hint = 'case_settled'; end if;
  return new;
end $$;
revoke all on function clinic_finance.platform_repair_case_guard() from public, anon, authenticated;
create trigger platform_repair_case_guard before update on clinic_finance.cash_cases for each row execute function clinic_finance.platform_repair_case_guard();

-- an envelope whose cash is still inside the main safe cannot be received
create function clinic_finance.platform_repair_receive_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'received' and old.status <> 'received' and exists (select 1 from clinic_finance.platform_repairs x where x.status = 'pending' and new.id = any (x.handovers)) then
    raise exception 'فلوس الظرف ده لسه في الخزينة الرئيسية، ورجوعها مستني موافقة. استلمه بعدها'; end if;
  return new;
end $$;
revoke all on function clinic_finance.platform_repair_receive_guard() from public, anon, authenticated;
create trigger platform_repair_receive_guard before update on clinic_finance.platform_handovers for each row execute function clinic_finance.platform_repair_receive_guard();

create function public.clinic_finance_platform_repair(p_action text, p jsonb default '{}', p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_finance.require_access(case when p_action = 'list' then 'view' else 'review' end); x clinic_finance.platform_repairs%rowtype; c clinic_finance.cash_cases%rowtype;
  s clinic_finance.shifts%rowtype; r clinic_finance.registers%rowtype; q record; m clinic_finance.shifts%rowtype; txt text; e1 uuid; e2 uuid; ok boolean; cid uuid;
begin
  p := coalesce(p, '{}'::jsonb); txt := btrim(coalesce(p->>'note', ''));
  if p_action = 'list' then
    if not clinic_finance.allowed('review') then return '[]'::jsonb; end if;
    return coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'share', coalesce(w.amount, z.share), 'shortage', coalesce(w.shortage, z.shortage),
             'remainder', case when w.id is null then z.remainder end, 'finished', clinic_finance.case_todo(k.id) is null, 'difference', k.difference,
             'cashier', (select a.name from public.admins a where a.id = ks.cashier_id), 'mine', ks.cashier_id = me,
             'repair', w.id, 'status', w.status, 'asked_by', (select a.name from public.admins a where a.id = w.requested_by),
             'reviewed_by', (select a.name from public.admins a where a.id = w.reviewed_by)) order by ks.opened_at)
      from clinic_finance.cash_cases k join clinic_finance.shifts ks on ks.id = k.shift_id
      left join clinic_finance.platform_repairs w on w.case_id = k.id and w.status in ('pending', 'approved')
      cross join lateral clinic_finance.platform_repair_plan(k.id) z
     where k.difference > 0 and clinic_finance.branch_visible(ks.branch_id) and (w.id is not null or z.why is null)), '[]'::jsonb);
  end if;
  if p_action not in ('request', 'review') then raise exception 'إجراء غير معروف'; end if;
  if length(txt) < 3 and not (p_action = 'review' and coalesce(p->>'approve', '') = 'true') then raise exception 'اكتب السبب (3 حروف على الأقل)' using hint = 'reason'; end if;
  if p_action = 'request' then
    if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
    select * into x from clinic_finance.platform_repairs where token = p_token;
    if found then
      if x.requested_by <> me or x.case_id is distinct from nullif(p->>'id', '')::uuid then raise exception 'مفتاح مكرر لبيانات مختلفة'; end if;
      return jsonb_build_object('id', x.id, 'case_id', x.case_id, 'amount', x.amount, 'shortage', x.shortage, 'status', x.status);
    end if;
    cid := nullif(p->>'id', '')::uuid;
  else
    select * into x from clinic_finance.platform_repairs where id = nullif(p->>'id', '')::uuid;
    if not found then raise exception 'الطلب غير موجود'; end if;
    if coalesce(p->>'approve', '') not in ('true', 'false') then raise exception 'حدد القرار'; end if;
    ok := (p->>'approve')::boolean; cid := x.case_id;
  end if;
  -- the envelopes first, then the day lock: the same order as «استلمت»
  perform 1 from clinic_finance.platform_handovers h where h.from_shift = (select k.shift_id from clinic_finance.cash_cases k where k.id = cid) order by h.id for update;
  perform clinic_finance.lock_day();
  select * into c from clinic_finance.cash_cases where id = cid for update;
  if not found then raise exception 'ملف الفرق غير موجود'; end if;
  select * into s from clinic_finance.shifts where id = c.shift_id;
  select * into r from clinic_finance.registers where id = s.register_id;
  if not clinic_finance.branch_visible(s.branch_id) then raise exception 'ملف الفرق غير موجود'; end if;
  if s.cashier_id = me then raise exception 'فرق ورديتك لازم حد تاني يتصرف فيه' using errcode = '42501'; end if;

  if p_action = 'request' then
    if exists (select 1 from clinic_finance.platform_repairs w where w.case_id = c.id and w.status = 'pending') then raise exception 'الطلب ده متقدّم قبل كده ومستني موافقة' using hint = 'case_settled'; end if;
    if not exists (select 1 from clinic_finance.platform_custody h join public.admins a on a.id = h.holder_id and a.active where h.active) then
      raise exception 'حدّد مسؤول شغّال لعهدة المنصات الأول، من «عهدة المنصات» ← «الإعداد»'; end if;
    select * into q from clinic_finance.platform_repair_plan(c.id);
    if q.why is not null then raise exception '%', q.why using hint = 'case_settled'; end if;
    insert into clinic_finance.platform_repairs(token, case_id, amount, shortage, handovers, note, requested_by) values (p_token, c.id, q.share, q.shortage, q.handovers, left(txt, 1000), me) returning * into x;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cash_case_platform_request', c.id,
      jsonb_build_object('repair', x.id, 'amount', x.amount, 'shortage', x.shortage, 'handovers', to_jsonb(x.handovers), 'note', x.note));
    return jsonb_build_object('id', x.id, 'case_id', c.id, 'amount', x.amount, 'shortage', x.shortage, 'status', x.status);
  end if;

  select * into x from clinic_finance.platform_repairs where id = x.id for update;
  if x.status <> 'pending' then
    if x.reviewed_by = me and (x.status = 'approved') = ok then return jsonb_build_object('id', x.id, 'case_id', c.id, 'status', x.status, 'amount', x.amount, 'shortage', x.shortage); end if;
    raise exception 'الطلب ده اتقرر قبل كده' using hint = 'case_settled'; end if;
  if x.requested_by = me then raise exception 'الموافقة لازم من شخص غير اللي طلب' using errcode = '42501'; end if;
  if not ok then
    update clinic_finance.platform_repairs set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = left(txt, 1000) where id = x.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cash_case_platform_rejected', c.id, jsonb_build_object('repair', x.id, 'note', left(txt, 1000)));
    return jsonb_build_object('id', x.id, 'case_id', c.id, 'status', 'rejected');
  end if;
  txt := clinic_finance.platform_repair_block(c.id, x.requested_by, me);
  if txt is not null then raise exception '%', txt using errcode = '42501'; end if;
  select * into q from clinic_finance.platform_repair_plan(c.id, x.id);
  if q.why is not null then raise exception '%. ارفض الطلب', q.why; end if;
  -- what the approver read is what is posted
  if q.share <> x.amount or q.handovers <> x.handovers or q.shortage is distinct from nullif(p->>'shortage', '')::numeric then
    raise exception 'الأرقام اتغيّرت من وقت ما فتحت الطلب. اقفله وافتحه تاني' using hint = 'stale'; end if;
  select y.* into m from clinic_finance.shifts y where y.register_id = r.parent_register_id and y.status = 'open' and y.ended_at is null order by y.opened_at desc limit 1;
  if clinic_finance.cash_limit(m.id) < x.amount then raise exception 'المتاح في الخزينة الرئيسية أقل من المبلغ'; end if;
  -- 1) out of the main safe, on its open shift; 2) back to the drawer the envelope left, on the case's own shift. 1119 ends where it was
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
    values ('platform_share_return', x.id, 'رجوع فلوس المنصات لظرفها — ' || r.name, m.id, me) returning id into e1;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e1, '1119', x.amount, 0), (e1, '1111', 0, x.amount);
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
    values ('cash_case_settlement', x.id, 'فلوس منصات اتعدّت مع الدرج — ' || r.name || case when q.shortage > 0 then ' (كانت مغطّية عجز قديم)' else '' end, s.id, me) returning id into e2;
  if x.amount > q.shortage then insert into clinic_finance.lines(entry_id, account, debit, credit) values (e2, '1111', x.amount - q.shortage, 0); end if;
  if q.shortage > 0 then insert into clinic_finance.lines(entry_id, account, debit, credit) values (e2, '5227', q.shortage, 0); end if;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e2, '1119', 0, x.amount);
  update clinic_finance.platform_repairs set status = 'approved', shortage = q.shortage, reviewed_by = me, reviewed_at = now(), review_note = nullif(left(btrim(coalesce(p->>'note', '')), 1000), ''),
    main_shift = m.id, out_entry = e1, in_entry = e2 where id = x.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cash_case_platform_approved', c.id,
    jsonb_build_object('repair', x.id, 'amount', x.amount, 'shortage', q.shortage, 'main_shift', m.id, 'entries', jsonb_build_array(e1, e2), 'note', left(btrim(p->>'note'), 1000)));
  return jsonb_build_object('id', x.id, 'case_id', c.id, 'status', 'approved', 'amount', x.amount, 'shortage', q.shortage, 'left', clinic_finance.case_settle_amount(c.id));
end $$;
revoke all on function public.clinic_finance_platform_repair(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_platform_repair(text, jsonb, uuid) to authenticated;

-- the inbox: a case that holds platform money says so; a waiting repair takes the place of its «قرّر» row; a settlement after a repair shows what is left
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_platform_repair;
revoke all on function clinic_finance.review_inbox_before_platform_repair() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- platform_repair wrapper
declare r jsonb := clinic_finance.review_inbox_before_platform_repair(); me uuid := public.my_admin_id(); z jsonb; y jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null or not coalesce(clinic_finance.allowed('review'), false) then return r; end if;
  begin
    -- a waiting repair whose case row is taken off the list leaves the counters too
    select count(*) into n from jsonb_array_elements(coalesce(r->'requests', '[]'::jsonb)) e where e->>'source' = 'cash_case' and not coalesce((e->>'mine')::boolean, false)
       and exists (select 1 from clinic_finance.platform_repairs x where x.status = 'pending' and x.case_id::text = e->>'id');
    select jsonb_agg(case
             when e->>'source' = 'cash_case' and q.share > 0 and q.why is null then e || jsonb_build_object('platform', jsonb_build_object('share', q.share, 'shortage', q.shortage, 'remainder', q.remainder))
             when e->>'source' = 'cash_case_settle' and b.back then e || jsonb_build_object('amount', clinic_finance.case_settle_amount((e->>'id')::uuid)) else e end order by o)
      into z from jsonb_array_elements(coalesce(r->'requests', '[]'::jsonb)) with ordinality t(e, o)
      left join lateral (select p.* from clinic_finance.platform_repair_plan(case when e->>'source' = 'cash_case' then (e->>'id')::uuid end) p where e->>'source' = 'cash_case' and (e->>'difference')::numeric > 0) q on true
      left join lateral (select exists (select 1 from clinic_finance.platform_repairs x where x.status = 'approved' and x.case_id::text = e->>'id') back) b on true
     where not (e->>'source' = 'cash_case' and exists (select 1 from clinic_finance.platform_repairs x where x.status = 'pending' and x.case_id::text = e->>'id'));
    select coalesce(jsonb_agg(jsonb_build_object('source', 'platform_repair', 'kind', 'platform_repair', 'id', x.id, 'case_id', c.id, 'amount', x.amount, 'difference', c.difference,
             'shortage', q.shortage, 'remainder', q.remainder, 'finished', clinic_finance.case_todo(c.id) is null, 'register', g.name,
             'cashier', (select a.name from public.admins a where a.id = s.cashier_id), 'by', (select a.name from public.admins a where a.id = x.requested_by),
             'reason', x.note, 'at', x.requested_at, 'mine', x.requested_by = me or s.cashier_id = me, 'approve_blocked', coalesce(q.why, clinic_finance.platform_repair_block(c.id, x.requested_by, me)),
             'note_required', true, 'rpc', 'clinic_finance_platform_repair', 'action', 'review') order by x.requested_at), '[]'::jsonb)
      into y from clinic_finance.platform_repairs x join clinic_finance.cash_cases c on c.id = x.case_id join clinic_finance.shifts s on s.id = c.shift_id
      join clinic_finance.registers g on g.id = s.register_id cross join lateral clinic_finance.platform_repair_plan(c.id, x.id) q
     where x.status = 'pending' and clinic_finance.branch_visible(s.branch_id);
    n := (select count(*) from jsonb_array_elements(y) e where not (e->>'mine')::boolean) - n;
    r := jsonb_set(r, '{requests}', coalesce(z, '[]'::jsonb) || y);
    r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
    r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  exception when others then null;
  end;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

create temp table _w(k text primary key, id uuid not null default gen_random_uuid(), u uuid not null default gen_random_uuid()) on commit drop;
insert into _w(k) values ('cashier'), ('cashier2'), ('asker'), ('keeper'), ('holder'), ('owner'), ('other');
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'psr-' || left(u::text, 8) || '@invalid.test', now(), now() from _w;
insert into public.admins(id, user_id, email, name, role, active) select id, u, 'psr-' || left(u::text, 8) || '@invalid.test', 'تجربة ' || k || ' (rollback)',
  case when k = 'owner' then 'super_admin' when k like 'cashier%' then 'reception' else 'financial_manager' end, true from _w;
insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update) select id, 'accounting', true, true, true from _w where k in ('asker', 'keeper', 'holder', 'other');
create function pg_temp.w(p text) returns uuid language sql as $f$ select id from _w where k = p $f$;
create function pg_temp.call(p_who text, p_action text, p jsonb, p_token uuid default null) returns jsonb language plpgsql as $f$
declare s text; v jsonb; m text; hh text; home text := current_user; begin
  select u::text into s from _w where k = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', s, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', s, true), set_config('role', 'authenticated', true);
  begin
    if p_action = 'inbox' then v := public.clinic_review_inbox();
    elsif p_action = 'decide' then v := to_jsonb(public.clinic_finance_case_decide((p->>'id')::uuid, 'center', p->>'note', null, p_token));
    elsif p_action = 'settle_review' then v := public.clinic_finance_case_settle('review', p, p_token);
    elsif p_action = 'receive' then v := public.clinic_finance_platform_custody('receive', p, p_token);
    else v := public.clinic_finance_platform_repair(p_action, p, p_token); end if;
  exception when others then get stacked diagnostics m = message_text, hh = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', hh); end;
  perform set_config('role', home, true), set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create function pg_temp.bal(p_account text) returns numeric language sql as $f$ select coalesce(sum(debit - credit), 0) from clinic_finance.lines where account = p_account $f$;
create function pg_temp.post(p_source text, p_shift uuid, p_by uuid, p_at timestamptz, p_debit text, p_credit text, p_amount numeric, p_id uuid default gen_random_uuid()) returns void language plpgsql as $f$
declare e uuid; begin
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by, created_at) values (p_source, p_id, 'تجربة (rollback)', p_shift, p_by, p_at) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, p_debit, p_amount, 0), (e, p_credit, 0, p_amount);
end $f$;

do $t$
declare br uuid := gen_random_uuid(); m uuid := gen_random_uuid(); d uuid[] := array[gen_random_uuid(), gen_random_uuid()]; cu uuid := gen_random_uuid(); sm uuid := gen_random_uuid();
  a text[] := '{}'; code text; i int; s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); s0 uuid := gen_random_uuid(); c1 uuid; c2 uuid; h1 uuid; h2 uuid; hr uuid;
  t0 timestamptz := now() - interval '3 hours'; v jsonb; x jsonb; y jsonb; r1 uuid; r2 uuid; b0 numeric; b1 numeric; k1 uuid := gen_random_uuid(); tok uuid := gen_random_uuid(); n0 int; e0 bigint; cu0 int;
begin
  insert into public.inventory_branches(id, name) values (br, 'PSR ' || br);
  insert into public.admin_active_branch(admin_id, branch_id) select id, br from _w on conflict (admin_id) do update set branch_id = excluded.branch_id;
  for i in 1..4 loop
    code := 'PSR' || i || left(replace(gen_random_uuid()::text, '-', ''), 6); a := a || code;
    insert into clinic_finance.accounts(code, name, kind) values (code, 'PSR dry-run (rollback) ' || i, 'asset');
    insert into clinic_finance.account_config(code, is_system, is_postable) values (code, false, true);
  end loop;
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, branch_id) values (m, 'PSR main ' || m, 0, pg_temp.w('owner'), 'main', a[1], br);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id) values
    (d[1], 'PSR drawer 1 ' || m, 0, pg_temp.w('owner'), 'collection', a[2], pg_temp.w('cashier'), m, br), (d[2], 'PSR drawer 2 ' || m, 0, pg_temp.w('owner'), 'collection', a[3], pg_temp.w('cashier2'), m, br),
    (cu, 'PSR custody ' || m, 0, pg_temp.w('owner'), 'collection', a[4], pg_temp.w('holder'), m, br);
  -- a live custody keeps its own register: the invented person takes it over the way «الإعداد» does (both rules on it stay on), and it all goes with the rollback
  perform set_config('ssmpd.platform_custody_setup', 'on', true);
  update clinic_finance.registers set assigned_to = pg_temp.w('holder') where id in (select c.register_id from clinic_finance.platform_custody c where c.active);
  update clinic_finance.platform_custody set holder_id = pg_temp.w('holder') where active; get diagnostics cu0 = row_count;
  perform set_config('ssmpd.platform_custody_setup', '', true);
  if cu0 = 0 then insert into clinic_finance.platform_custody(register_id, holder_id, start_date, active) values (cu, pg_temp.w('holder'), current_date - 1, true); end if;

  -- drawer 1: 400 collected, the 100 share left the book, 401.25 counted: +101.25, all of it handed to the main safe
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opened_at, status, opening_book, branch_id) values (s1, d[1], pg_temp.w('cashier'), gen_random_uuid(), t0, 'open', 0, br);
  perform pg_temp.post('manual', s1, pg_temp.w('owner'), t0, a[2], '4119', 400);
  insert into clinic_finance.platform_handovers(register_id, from_shift, total, created_by, created_at) values (d[1], s1, 100, pg_temp.w('cashier'), t0) returning id into h1;
  perform pg_temp.post('platform_share_out', s1, pg_temp.w('cashier'), t0, '1119', a[2], 100, h1);
  update clinic_finance.shifts set status = 'reviewed', closed_at = t0 + interval '1 hour', counted = 401.25 where id = s1;
  insert into clinic_finance.cash_cases(shift_id, difference, updated_by) values (s1, 101.25, pg_temp.w('cashier')) returning id into c1;
  -- drawer 2: an old shortage of 60, then a finished +90 that holds a 50 share; the book of the drawer keeps only 20 of surplus (10 of it left by nobody's case)
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opened_at, status, opening_book, branch_id) values (s2, d[2], pg_temp.w('cashier2'), gen_random_uuid(), t0, 'open', 0, br);
  perform pg_temp.post('manual', s2, pg_temp.w('owner'), t0, a[3], '4119', 250);
  insert into clinic_finance.platform_handovers(register_id, from_shift, total, created_by, created_at) values (d[2], s2, 50, pg_temp.w('cashier2'), t0) returning id into h2;
  perform pg_temp.post('platform_share_out', s2, pg_temp.w('cashier2'), t0, '1119', a[3], 50, h2);
  update clinic_finance.shifts set status = 'reviewed', closed_at = t0 + interval '1 hour', counted = 290 where id = s2;
  insert into clinic_finance.cash_cases(shift_id, difference, status, decision, decision_note, updated_by) values (s2, 90, 'decided', 'correct_records', 'تجربة', pg_temp.w('other')) returning id into c2;
  -- the main safe: open with its keeper; the two drawers' cash is in it
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from _w where k = 'keeper'), 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', (select u::text from _w where k = 'keeper'), true);
  insert into clinic_finance.shifts(id, register_id, cashier_id, token, opened_at, status, opening_book, is_main, branch_id) values (sm, m, pg_temp.w('keeper'), gen_random_uuid(), t0, 'open', 0, true, br);
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  perform pg_temp.post('treasury_transfer_out', s1, pg_temp.w('owner'), t0 + interval '1 hour', '1119', a[2], 401.25, k1);
  perform pg_temp.post('treasury_transfer_in', sm, pg_temp.w('owner'), t0 + interval '1 hour', a[1], '1119', 401.25, k1);
  perform pg_temp.post('treasury_transfer_out', s2, pg_temp.w('owner'), t0 + interval '1 hour', '1119', a[3], 220, tok);
  perform pg_temp.post('treasury_transfer_in', sm, pg_temp.w('owner'), t0 + interval '1 hour', a[1], '1119', 220, tok);
  insert into _r values (1, (select difference from clinic_finance.cash_cases where id = c1) = 101.25 and clinic_finance.case_settle_amount(c1) = 101.25 and clinic_finance.case_settle_book(d[1]) = -101.25
    and clinic_finance.case_settle_book(d[2]) = -20 and clinic_finance.cash_limit(sm) = 621.25,
    'the starting figures: ' || concat_ws(' / ', clinic_finance.case_settle_amount(c1), clinic_finance.case_settle_book(d[1]), clinic_finance.case_settle_book(d[2]), clinic_finance.cash_limit(sm)));

  v := pg_temp.call('asker', 'list', '{}'); x := (select z from jsonb_array_elements(v) z where z->>'id' = c1::text); y := (select z from jsonb_array_elements(v) z where z->>'id' = c2::text);
  insert into _r values (2, (x->>'share')::numeric = 100 and (x->>'shortage')::numeric = 0 and (x->>'remainder')::numeric = 1.25 and not (x->>'finished')::boolean
    and (y->>'share')::numeric = 50 and (y->>'shortage')::numeric = 30 and (y->>'finished')::boolean, 'the list: 100 of 101.25 leaves 1.25; the finished one shows a shortage of 30: ' || coalesce(v->>'error', left(v::text, 400)));
  v := pg_temp.call('asker', 'inbox', '{}'); n0 := (v#>>'{counts,requests}')::int;
  insert into _r values (3, (select (z#>>'{platform,share}')::numeric = 100 and (z#>>'{platform,remainder}')::numeric = 1.25 from jsonb_array_elements(v->'requests') z where z->>'source' = 'cash_case' and z->>'id' = c1::text), 'the inbox row of the difference says how much of it is platform money');
  insert into _r values (4, (pg_temp.call('cashier', 'request', jsonb_build_object('id', c1, 'note', 'تجربة'), gen_random_uuid())) ? 'error', 'a receptionist cannot ask');

  e0 := (select count(*) from clinic_finance.entries); tok := gen_random_uuid(); b0 := pg_temp.bal('1119');
  v := pg_temp.call('asker', 'request', jsonb_build_object('id', c1, 'note', 'الظرف اتعد مع الدرج'), tok); r1 := (v->>'id')::uuid; x := pg_temp.call('asker', 'request', jsonb_build_object('id', c1, 'note', 'الظرف اتعد مع الدرج'), tok);
  insert into _r values (5, v->>'status' = 'pending' and x->>'id' = v->>'id' and (pg_temp.call('other', 'request', jsonb_build_object('id', c1, 'note', 'تاني'), gen_random_uuid())) ? 'error'
    and (select count(*) from clinic_finance.entries) = e0, 'asked once: the same press again is the same request, a second request is refused, nothing is posted yet: ' || coalesce(v->>'error', ''));
  x := pg_temp.call('other', 'decide', jsonb_build_object('id', c1, 'note', 'تجربة'), gen_random_uuid());
  insert into _r values (6, x->>'error' like '%رجوع فلوس المنصات%' and (select settle_status from clinic_finance.cash_cases where id = c1) is null, 'the same surplus cannot become income while it waits: ' || coalesce(x->>'error', ''));
  v := pg_temp.call('keeper', 'inbox', '{}'); x := (select z from jsonb_array_elements(v->'requests') z where z->>'source' = 'platform_repair' and z->>'id' = r1::text);
  insert into _r values (7, (x->>'amount')::numeric = 100 and x->>'approve_blocked' is null and not (x->>'mine')::boolean and (v#>>'{counts,requests}')::int = n0
    and not exists (select 1 from jsonb_array_elements(v->'requests') z where z->>'source' = 'cash_case' and z->>'id' = c1::text), 'the keeper of the safe gets it in place of the difference row, the counter does not move: ' || concat_ws(' / ', x->>'approve_blocked', n0, v#>>'{counts,requests}'));
  v := pg_temp.call('holder', 'inbox', '{}'); x := (select z from jsonb_array_elements(v->'requests') z where z->>'source' = 'platform_repair' and z->>'id' = r1::text);
  insert into _r values (8, x->>'approve_blocked' like '%لعهدتك%', 'the person in charge of the custody sees it with no approve button: ' || coalesce(x->>'approve_blocked', '-'));

  x := jsonb_build_object('id', r1, 'approve', true, 'note', 'الفلوس طلعت', 'shortage', 0);
  v := pg_temp.call('holder', 'review', x); insert into _r values (9, v->>'error' like '%لعهدتك%', 'the person in charge of the custody cannot approve: ' || coalesce(v->>'error', 'APPROVED'));
  update clinic_finance.shifts set cashier_id = pg_temp.w('holder') where id = sm;
  v := pg_temp.call('holder', 'review', x); insert into _r values (10, v->>'error' like '%لعهدتك%', 'not even while keeping the open main safe: ' || coalesce(v->>'error', 'APPROVED'));
  update clinic_finance.shifts set cashier_id = pg_temp.w('keeper') where id = sm;
  v := pg_temp.call('asker', 'review', x); y := pg_temp.call('other', 'review', x);
  insert into _r values (11, v ? 'error' and y->>'error' like '%الخزينة الرئيسية%', 'not the one who asked, not another accountant who does not keep the safe: ' || concat_ws(' / ', v->>'error', y->>'error'));
  y := pg_temp.call('keeper', 'review', x || '{"shortage": 5}');
  insert into _r values (12, y->>'hint' = 'stale' and (select count(*) from clinic_finance.entries) = e0, 'other figures than the ones on the screen: refused, nothing posted');
  begin update clinic_finance.platform_handovers set status = 'received' where id = h1; insert into _r values (13, false, 'the envelope was received while its cash is in the safe');
  exception when others then insert into _r values (13, sqlerrm like '%لسه في الخزينة%', 'the envelope cannot be received before the approval: ' || sqlerrm); end;

  v := pg_temp.call('keeper', 'review', x); y := pg_temp.call('keeper', 'review', x);
  insert into _r values (14, v->>'status' = 'approved' and y->>'status' = 'approved' and (select count(*) from clinic_finance.entries) = e0 + 2, 'the keeper approves; a second press posts nothing more: ' || coalesce(v->>'error', ''));
  insert into _r values (15, clinic_finance.cash_limit(sm) = 521.25 and pg_temp.bal(a[1]) = 521.25 and pg_temp.bal('1119') = b0 and clinic_finance.case_settle_book(d[1]) = -1.25
    and (select status from clinic_finance.platform_handovers where id = h1) = 'in_transit', '100 out of the main safe, 1119 where it was, the drawer keeps 1.25, the envelope still on its way: ' || concat_ws(' / ', clinic_finance.cash_limit(sm), pg_temp.bal('1119') - b0, clinic_finance.case_settle_book(d[1])));
  insert into _r values (16, clinic_finance.case_settle_amount(c1) = 1.25 and clinic_finance.case_todo(c1) = 'decide' and (select z.state = 'decide' and z.amount_left = 1.25 from clinic_finance.case_state(c1) z), 'the difference still waits for a decision, of 1.25 only');
  v := pg_temp.call('other', 'inbox', '{}');
  insert into _r values (17, (select not z ? 'platform' from jsonb_array_elements(v->'requests') z where z->>'source' = 'cash_case' and z->>'id' = c1::text), 'its row is back, with no platform money in it');
  insert into _r values (18, (pg_temp.call('asker', 'request', jsonb_build_object('id', c1, 'note', 'تاني'), gen_random_uuid())) ? 'error', 'it cannot be asked again');

  -- the finished one: refused first, then asked again and approved by the owner with its shortage
  v := pg_temp.call('holder', 'request', jsonb_build_object('id', c2, 'note', 'ظرف قديم'), gen_random_uuid()); r2 := (v->>'id')::uuid;
  y := pg_temp.call('keeper', 'review', jsonb_build_object('id', r2, 'approve', false, 'note', 'مش واضح'));
  insert into _r values (19, y->>'status' = 'rejected' and (select count(*) from clinic_finance.entries) = e0 + 2, 'the person in charge may ask; a refusal posts nothing: ' || concat_ws(' / ', v->>'error', y->>'error'));
  v := pg_temp.call('holder', 'request', jsonb_build_object('id', c2, 'note', 'ظرف قديم'), gen_random_uuid()); r2 := (v->>'id')::uuid; b1 := pg_temp.bal('5227');
  update clinic_finance.shifts set ended_at = now() where id = sm;
  y := pg_temp.call('owner', 'review', jsonb_build_object('id', r2, 'approve', true, 'note', 'تمام', 'shortage', 30));
  insert into _r values (20, y->>'error' like '%افتحوا وردية%', 'with the main safe closed nobody approves: ' || coalesce(y->>'error', 'APPROVED'));
  update clinic_finance.shifts set ended_at = null where id = sm;
  y := pg_temp.call('owner', 'review', jsonb_build_object('id', r2, 'approve', true, 'shortage', 30));
  insert into _r values (21, y->>'status' = 'approved' and pg_temp.bal('5227') - b1 = 30 and clinic_finance.case_settle_book(d[2]) = 0 and pg_temp.bal('1119') = b0 and pg_temp.bal(a[1]) = 471.25,
    'the owner approves: 50 out of the safe, 20 back to the drawer, 30 as a shortage expense: ' || concat_ws(' / ', y->>'error', pg_temp.bal('5227') - b1, clinic_finance.case_settle_book(d[2]), pg_temp.bal(a[1])));
  insert into _r values (22, (select count(*) from clinic_finance.audit where entity_id in (c1, c2) and action like 'cash_case_platform_%') = 6, 'every step is in the audit');
  insert into _r values (23, (select count(*) from (select l.entry_id from clinic_finance.lines l join clinic_finance.platform_repairs p on l.entry_id in (p.out_entry, p.in_entry) group by 1 having sum(l.debit) <> sum(l.credit)) z) = 0, 'every entry balances');
  v := pg_temp.call('asker', 'decide', jsonb_build_object('id', c1, 'note', 'تجربة'), gen_random_uuid()); b1 := pg_temp.bal('4119');
  x := (select z from jsonb_array_elements(pg_temp.call('other', 'inbox', '{}')->'requests') z where z->>'source' = 'cash_case_settle' and z->>'id' = c1::text);
  y := pg_temp.call('other', 'settle_review', jsonb_build_object('id', c1, 'approve', true, 'note', 'تمام'), gen_random_uuid());
  insert into _r values (28, (x->>'amount')::numeric = 1.25 and not y ? 'error' and pg_temp.bal('4119') - b1 = -1.25 and clinic_finance.case_settle_book(d[1]) = 0,
    'the rest is decided as usual: the second person reads 1.25 and 1.25 becomes income: ' || concat_ws(' / ', v->>'error', x->>'amount', y->>'error', pg_temp.bal('4119') - b1, clinic_finance.case_settle_book(d[1])));
  update clinic_finance.platform_handovers set status = 'received' where id in (h1, h2);
  insert into _r values (24, true, 'after the approval the envelope can be received');
exception when others then insert into _r values (99, false, 'stopped: ' || sqlerrm);
end $t$;
insert into _r select 25, count(*) = 0, 'the nightly check has no new row: ' || coalesce(string_agg(z.rule, ', '), 'none') from clinic_finance.cash_check() z
  where not exists (select 1 from _check0 o where o.rule = z.rule and o.id = z.id);
insert into _r select 26, not has_table_privilege('authenticated', 'clinic_finance.platform_repairs', 'select') and not has_function_privilege('anon', 'public.clinic_finance_platform_repair(text,jsonb,uuid)', 'execute'), 'the table is closed, the function is for signed-in people only';
delete from clinic_finance.platform_repairs;

-- >>> rollback >>>
do $$ begin
  if to_regclass('clinic_finance.platform_repairs') is null then raise exception 'مش متطبّق'; end if;
  -- an approved repair is in the books and lowers what its case may settle: it cannot be forgotten
  if exists (select 1 from clinic_finance.platform_repairs where status = 'approved') then raise exception 'فيه رجوع فلوس منصات متسجّل في الدفتر. الرجوع عن الملف ده ممنوع'; end if;
end $$;
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_platform_repair() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function public.clinic_finance_platform_repair(text, jsonb, uuid);
drop trigger platform_repair_receive_guard on clinic_finance.platform_handovers;
drop function clinic_finance.platform_repair_receive_guard();
drop trigger platform_repair_case_guard on clinic_finance.cash_cases;
drop function clinic_finance.platform_repair_case_guard();
drop function clinic_finance.platform_repair_block(uuid, uuid, uuid);
drop function clinic_finance.platform_repair_plan(uuid, uuid);
drop function clinic_finance.case_settle_amount(uuid);
alter function clinic_finance.case_settle_amount_before_repair(uuid) rename to case_settle_amount;
drop table clinic_finance.platform_repairs;
-- <<< rollback <<<
insert into _r select 27, not exists (
    (select sig, h, acl from _before except select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance', 'public', 'ro_inner') and p.prokind = 'f')
    union all
    (select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_finance', 'public', 'ro_inner') and p.prokind = 'f' except select sig, h, acl from _before)),
  'the rollback restores every function and grant exactly';
select n, case when ok then 'PASS' else 'FAIL' end result, what from _r order by n;
rollback;
