-- A platform's share that was counted together with the drawer comes back to its envelope (via the main chat, 2026-12-25; the owner approved the picture).
-- The share leaves the drawer's book when the shift is closed (Dr 1119 / Cr drawer, «في الطريق»). When its cash was not put aside before the count, the
-- count shows a surplus that is the platform's money, and that cash went on to the main safe with the rest.
-- New: clinic_finance_platform_repair(list | request | review). One person asks, another approves. On approval:
--   the open main safe:   Dr 1119 share / Cr main safe share             (the cash goes out of the safe, into the envelope)
--   the case's own shift: Dr drawer (share - shortage) + Dr 5227 shortage / Cr 1119 share
-- 1119 ends where it was and the envelope stays «في الطريق» until the person in charge presses «استلمت». The rest of the surplus keeps its own decision.
-- «shortage» exists only for an old difference that was already finished: an older shortage of the same drawer had eaten the surplus. The approver sees it.
-- Never the approver: the one who asked, the shift's cashier, the person in charge of the platform custody. Only the keeper of the open main safe or super_admin.
begin;
set local lock_timeout = '5s';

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

notify pgrst, 'reload schema';
commit;
