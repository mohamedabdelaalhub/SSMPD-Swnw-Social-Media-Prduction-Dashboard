-- «بداية جديدة للخزنة» — cut-over (asked by the main chat 2026-12-24 after the owner's level task; the cut-over itself and its day still wait for the owner's word).
-- Stacked on 20261224190000 (owner safe level). One day, every place that holds cash is counted at the same moment; the books become what was counted, and the
-- whole old difference sits on ONE balance-sheet line «فترة ما قبل التشغيل، تتراجع مع ماسا» (1198): neither expense nor income, until the owner clears it in parts.
-- New: public.clinic_finance_cut_over(action, payload, token) — super_admin only
--   'status'   the places to count (main safe, accounts' drawer, reception drawers, platform custody), the cash on its way, the leftovers that have no place,
--              the settled differences that can move to the line, and the line itself
--   'preview'  {register_id, places:[{shift_id, book, counted}], transit:[{id, counted}], cases:[ids]} → what the line will be. Nothing is written.
--   'apply'    the same + reason + shown_line (the number the owner saw). Once per branch. Anything missing, extra or moved in between: refused, nothing written.
--   'clear'    {register_id, to, amount, note, paper, date} — a part of the line gets its real name: a bank, an expense, a partner, a shortage (5227), or 'safe' (cash that
--              was found); an income surplus (4119) when the line is in credit. Never above what is left. shown_line again.
-- What is posted at the cut-over:
--   * each counted place:  counted above its book  Dr cash / Cr 1198,  below it  Dr 1198 / Cr cash, on that place's own shift
--   * leftovers of shifts that ended long ago, and an 1119 balance with no hand-over behind it: to 1198, so every book is only what was counted
--   * each settled difference that was chosen: a shortage Dr 1198 / Cr 5227, a surplus Dr 4119 / Cr 1198 (no cash moves; recorded in safe_level_moves)
-- Cash on its way is confirmed at its own amount; if the envelope holds something else it is received first, with its real count.
-- Differences of shifts that ended before the cut-over have nothing left to settle: it is all on the line. A hand-over still on its way keeps its own rule.
-- Changed, each saved exactly as it was in clinic_finance.cut_over_saved_defs:
--   * cash_line_guard, ended_shift_entry_guard, intermediate_reserve_line: the cut-over's own entries («cut_over_place», «cut_over_rest») record what was counted, they are not
--     a payment, so they are not checked against the cash that is free to pay. Every payment, approval and hand-over is checked as before.
--   * stamp_business_date: a part of an old difference keeps the date the owner wrote. cash_limit: the cut-over's count is the last count of its place.
--   * case_settle_amount (wrapped): a difference from before the cut-over has nothing left to settle.
-- After the cut-over the levelling tool (20261224190000) is refused in that branch: it would post an old difference to shortage or income again. Only this function posts to 1198.
-- Rollback: supabase/rollbacks/20261224280000_safe_cut_over.rollback.sql — live dry-run: tests/safe-cut-over-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.cut_overs') is not null or to_regprocedure('public.clinic_finance_cut_over(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_owner_safe_level(text,jsonb,uuid)') is null then raise exception 'طبّق تظبيط الخزينة (20261224190000) الأول'; end if;
  if to_regprocedure('clinic_finance.carries_cash(uuid)') is null or to_regprocedure('clinic_finance.shift_handover_diff(uuid)') is null
     or to_regprocedure('clinic_finance.case_settle_amount(uuid)') is null then raise exception 'مكونات الخزينة وفروقها غير موجودة'; end if;
  if exists (select 1 from clinic_finance.accounts where code = '1198') then raise exception 'كود 1198 مستخدم لحساب تاني'; end if;
end $$;

insert into clinic_finance.accounts(code, name, kind) values ('1198', 'فترة ما قبل التشغيل، تتراجع مع ماسا', 'asset');
insert into clinic_finance.account_config(code, is_system) values ('1198', true);

create table clinic_finance.cut_overs(
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null unique,
  level_id uuid not null references clinic_finance.safe_levels(id),
  places jsonb not null,          -- what was counted, place by place, with the book before it
  transit jsonb not null,
  leftovers jsonb not null,
  live_shifts uuid[] not null,    -- shifts that were still open or on their way: their later differences are new ones
  line_after numeric(14,2) not null,
  reason text not null,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  token uuid not null,
  unique (created_by, token));
create table clinic_finance.cut_over_clears(
  id uuid primary key,
  branch_id uuid not null,
  entry_id uuid not null references clinic_finance.entries(id),
  account text not null,
  amount numeric(14,2) not null check (amount > 0),
  line_after numeric(14,2) not null,
  business_date date not null,
  note text not null,
  paper text not null,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  token uuid not null,
  unique (created_by, token));
-- what each cash place held at that moment: from then on this is its last count
create table clinic_finance.cut_over_counts(
  cut_over_id uuid not null references clinic_finance.cut_overs(id),
  register_id uuid not null references clinic_finance.registers(id),
  counted numeric(14,2) not null,
  event_no bigint not null,
  counted_at timestamptz not null default now(),
  primary key (cut_over_id, register_id));
create table clinic_finance.cut_over_saved_defs(sig text primary key, def text not null, new_md5 text);
alter table clinic_finance.cut_over_counts enable row level security;
alter table clinic_finance.cut_over_saved_defs enable row level security;
revoke all on clinic_finance.cut_over_counts from public, anon, authenticated;
revoke all on clinic_finance.cut_over_saved_defs from public, anon, authenticated;
alter table clinic_finance.cut_overs enable row level security;
alter table clinic_finance.cut_over_clears enable row level security;
revoke all on clinic_finance.cut_overs from public, anon, authenticated;
revoke all on clinic_finance.cut_over_clears from public, anon, authenticated;

-- only the cut-over writes on its line
create function clinic_finance.cut_over_line_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if not exists (select 1 from clinic_finance.entries e where e.id = new.entry_id and e.source in ('cut_over_place', 'cut_over_rest', 'cut_over_case', 'cut_over_clear')) then
    raise exception 'سطر «فترة ما قبل التشغيل» بيتحرك من شاشته بس، وبكلمة صاحب المركز'; end if;
  return new;
end $$;
revoke all on function clinic_finance.cut_over_line_guard() from public, anon, authenticated;
create trigger cut_over_line_guard before insert on clinic_finance.lines for each row when (new.account = '1198') execute function clinic_finance.cut_over_line_guard();

create function clinic_finance.cut_over_line(p_branch uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where l.account = '1198' and e.branch_id = p_branch $$;
revoke all on function clinic_finance.cut_over_line(uuid) from public, anon, authenticated;

-- a difference of a shift that was over before its branch's cut-over
create function clinic_finance.before_cut_over(p_case uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.cash_cases k join clinic_finance.shifts s on s.id = k.shift_id join clinic_finance.registers r on r.id = s.register_id
    join clinic_finance.cut_overs c on c.branch_id = r.branch_id where k.id = p_case and s.opened_at <= c.created_at and s.id <> all (c.live_shifts)) $$;
revoke all on function clinic_finance.before_cut_over(uuid) from public, anon, authenticated;

alter function clinic_finance.case_settle_amount(uuid) rename to case_settle_amount_before_cut_over;
create function clinic_finance.case_settle_amount(p_case uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when clinic_finance.before_cut_over(p_case) then 0 else clinic_finance.case_settle_amount_before_cut_over(p_case) end $$;
revoke all on function clinic_finance.case_settle_amount(uuid) from public, anon, authenticated;

do $$ declare r record; def text; n int; begin
  for r in select * from (values
    ('clinic_finance.cash_line_guard()', true, $a$e.source<>'cash_case_settlement'$a$, $b$e.source not in ('cash_case_settlement','cut_over_place','cut_over_rest')$b$),
    ('clinic_finance.ended_shift_entry_guard()', true, $a$'treasury_transfer_out','treasury_binding','cash_case_settlement'$a$, $b$'treasury_transfer_out','treasury_binding','cash_case_settlement','cut_over_place','cut_over_rest'$b$),
    ('clinic_finance.intermediate_reserve_line()', false, $a$e.source in ('treasury_transfer_out', 'cash_case_settlement')$a$, $b$e.source in ('treasury_transfer_out', 'cash_case_settlement', 'cut_over_place', 'cut_over_rest')$b$),
    ('clinic_finance.stamp_business_date()', false, $a$  new.business_date := (clinic_finance.business_date_pick('finance',$a$, $b$  if new.source in ('safe_level_named', 'cut_over_clear') and new.business_date is not null then return new; end if;   -- the date the owner wrote
  new.business_date := (clinic_finance.business_date_pick('finance',$b$),
    ('clinic_finance.cash_limit(uuid)', false, $a$last_count as(select s.counted,s.close_event_no from clinic_finance.shifts s where s.register_id=(select register_id from reg) and s.closed_at is not null order by s.closed_at desc,s.id desc limit 1)$a$,
      $b$last_count as(select z.counted,z.close_event_no from ((select s.counted,s.close_event_no,s.closed_at at,0 k from clinic_finance.shifts s where s.register_id=(select register_id from reg) and s.closed_at is not null order by s.closed_at desc,s.id desc limit 1) union all select c.counted,c.event_no,c.counted_at,1 from clinic_finance.cut_over_counts c where c.register_id=(select register_id from reg)) z order by z.at desc,z.k desc limit 1)$b$),
    ('clinic_finance.cash_limit_counted(uuid)', false, $a$last_count as(select s.counted,s.close_event_no from clinic_finance.shifts s where s.register_id=(select register_id from reg) and s.closed_at is not null order by s.closed_at desc,s.id desc limit 1)$a$,
      $b$last_count as(select z.counted,z.close_event_no from ((select s.counted,s.close_event_no,s.closed_at at,0 k from clinic_finance.shifts s where s.register_id=(select register_id from reg) and s.closed_at is not null order by s.closed_at desc,s.id desc limit 1) union all select c.counted,c.event_no,c.counted_at,1 from clinic_finance.cut_over_counts c where c.register_id=(select register_id from reg)) z order by z.at desc,z.k desc limit 1)$b$)
  ) v(sig, must, a, b) loop
    if to_regprocedure(r.sig) is null then
      if r.must then raise exception 'الدالة % مش موجودة', r.sig; end if;
      continue; end if;
    def := pg_get_functiondef(r.sig::regprocedure);
    -- after «رقم واحد لفلوس الدرج» (20261224300000) the last count is read in cash_limit_counted: the change goes there. Applied before it, that file carries it along
    if r.sig like '%.cash_limit(%' and position('shift_available(p_shift)' in def) > 0 then continue; end if;
    n := (length(def) - length(replace(def, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'الدالة % اتغيرت (نقطة الربط % مرة، md5 %) — راجع الملف قبل التطبيق', r.sig, n, md5(def); end if;
    insert into clinic_finance.cut_over_saved_defs(sig, def) values (r.sig, def);
    execute replace(def, r.a, r.b);
    update clinic_finance.cut_over_saved_defs set new_md5 = md5(pg_get_functiondef(r.sig::regprocedure)) where sig = r.sig;
  end loop;
end $$;

-- the levelling tool belongs to the time before the cut-over (the cut-over writes its own level first, then its row)
create function clinic_finance.level_after_cut_over() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from clinic_finance.cut_overs c join clinic_finance.registers r on r.branch_id = c.branch_id where r.id = new.register_id) then
    raise exception 'البداية الجديدة للخزنة اتعملت — الفرق القديم بيتسمّى من سطر «فترة ما قبل التشغيل»، والجديد من عدّ الخزنة' using hint = 'cut_over_done'; end if;
  return new;
end $$;
revoke all on function clinic_finance.level_after_cut_over() from public, anon, authenticated;
create trigger level_after_cut_over before insert on clinic_finance.safe_levels for each row execute function clinic_finance.level_after_cut_over();

-- where a part of the old difference may go: what the levelling tool allows, and every account of the partners / the owners' equity, whatever its code
create function clinic_finance.cut_over_account_ok(p_code text) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  with recursive up(code, n) as (select p_code, 0 union all select c.parent_code, up.n + 1 from up join clinic_finance.account_config c on c.code = up.code where c.parent_code is not null and up.n < 12)
  select coalesce(clinic_finance.safe_level_account_ok(p_code), false)
    or (exists (select 1 from clinic_finance.accounts a where a.code = p_code and a.kind in ('equity', 'liability') and not clinic_finance.is_cash_account(a.code)
          and (a.kind = 'equity' or exists (select 1 from up join clinic_finance.accounts x on x.code = up.code where x.name ~ '(شريك|الشركاء)')))
      and not exists (select 1 from clinic_finance.account_config c where c.code = p_code and (not c.is_postable or not c.active or c.archived)))
$$;
revoke all on function clinic_finance.cut_over_account_ok(text) from public, anon, authenticated;

-- everything of one branch that holds cash, as it is now
create function clinic_finance.cut_over_state(p_main uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare br uuid; places jsonb := '[]'; transit jsonb; rest jsonb := '[]'; hand jsonb := '[]'; plat jsonb := '[]'; held_back numeric; g record; s record; away uuid[]; held numeric; extra numeric; pin uuid; found_place boolean; bal numeric; carry boolean;
begin
  select branch_id into strict br from clinic_finance.registers where id = p_main;
  if to_regclass('clinic_finance.hand_ins') is not null then
    execute $q$ select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'kind', 'hand_in', 'shift_id', h.shift_id, 'place', r.name, 'amount', h.sent_amount, 'at', h.sent_at)), '[]')
      from clinic_finance.hand_ins h join clinic_finance.shifts s on s.id = h.shift_id join clinic_finance.registers r on r.id = s.register_id where h.status = 'waiting' and r.branch_id = $1 $q$ into hand using br;
  end if;
  select hand || coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'kind', t.kind, 'shift_id', t.from_shift, 'place', r.name, 'amount', t.amount, 'at', t.created_at) order by t.created_at), '[]') into transit
    from (select id, 'to_main' kind, from_shift, amount, created_at from clinic_finance.treasury_transfers where status = 'pending'
          union all select id, 'to_colleague', from_shift, amount, created_at from clinic_finance.peer_handovers where status = 'pending') t
    join clinic_finance.shifts x on x.id = t.from_shift join clinic_finance.registers r on r.id = x.register_id where r.branch_id = br;
  select coalesce(array_agg((x->>'shift_id')::uuid), '{}') into away from jsonb_array_elements(transit) x;
  -- the platforms' share on its way: it left its drawer's book already, so its shift is counted like any other
  if to_regclass('clinic_finance.platform_handovers') is not null then
    execute $q$ select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'kind', 'platform', 'from_shift', h.from_shift, 'place', r.name, 'amount', h.total, 'at', h.created_at) order by h.created_at), '[]')
      from clinic_finance.platform_handovers h join clinic_finance.shifts s on s.id = h.from_shift join clinic_finance.registers r on r.id = s.register_id where h.status = 'in_transit' and h.out_entry is not null and r.branch_id = $1 $q$ into plat using br;
    transit := transit || plat;
  end if;

  for g in select r.id, r.name, r.treasury_kind from clinic_finance.registers r where r.branch_id = br and r.treasury_kind <> 'unconfigured' order by (r.treasury_kind = 'main') desc, r.name, r.id loop
    carry := clinic_finance.carries_cash(g.id); held := 0; extra := 0; pin := null; found_place := false;
    for s in select x.id, x.status, x.ended_at, clinic_finance.shift_cash(x.id) cash, clinic_finance.shift_available(x.id) book from clinic_finance.shifts x
              where x.register_id = g.id and x.status = 'open' order by x.opened_at loop
      if s.ended_at is not null and s.id = any(away) then held := held + s.cash; continue; end if;   -- ended and on its way: its own hand-over closes it
      held_back := null;   -- payment requests that wait on this place: they do not stop the cut-over, their approval is checked against the counted cash
      if to_regprocedure('clinic_finance.intermediate_pending(uuid,uuid)') is not null then execute 'select clinic_finance.intermediate_pending($1, null)' into held_back using s.id; end if;
      places := places || jsonb_build_object('register_id', g.id, 'shift_id', s.id, 'place', g.name, 'main', g.treasury_kind = 'main', 'open', s.ended_at is null, 'book', s.book, 'waiting_payments', coalesce(held_back, 0));
      found_place := true; held := held + s.cash; extra := extra - clinic_finance.shift_handover_diff(s.id);
    end loop;
    bal := clinic_finance.treasury_balance(g.id);
    if carry then
      -- it carries one running book: the open shift already holds everything
      if found_place then extra := bal - held;
      elsif bal <> 0 then
        select x.id into pin from clinic_finance.shifts x where x.register_id = g.id order by x.opened_at desc, x.id desc limit 1;
        places := places || jsonb_build_object('register_id', g.id, 'shift_id', pin, 'place', g.name, 'main', g.treasury_kind = 'main', 'open', false, 'book', bal);
      end if;
      if extra <> 0 then rest := rest || jsonb_build_object('register_id', g.id, 'place', g.name, 'shift_id', null, 'amount', extra); end if;
    else
      -- what ended shifts left on this drawer's book, plus an open drawer's old hand-over difference: no cash stands behind either
      select extra + coalesce(sum(clinic_finance.shift_cash(x.id)), 0) into extra from clinic_finance.shifts x where x.register_id = g.id and x.status <> 'open' and x.id <> all (away);
      if extra <> 0 then
        select x.id into pin from clinic_finance.shifts x where x.register_id = g.id and x.status <> 'open' and x.id <> all (away) order by x.opened_at desc, x.id desc limit 1;
        rest := rest || jsonb_build_object('register_id', g.id, 'place', g.name, 'shift_id', pin, 'amount', extra);
      end if;
    end if;
  end loop;
  select coalesce(sum(l.debit - l.credit), 0) - coalesce((select sum((x->>'amount')::numeric) from jsonb_array_elements(hand || plat) x), 0) into extra
    from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where l.account = '1119' and e.branch_id = br;
  return jsonb_build_object('branch_id', br, 'places', places, 'transit', transit, 'leftovers', rest, 'on_the_way_without_hand_over', extra, 'line', clinic_finance.cut_over_line(br),
    'live', to_jsonb(away || array(select (x->>'shift_id')::uuid from jsonb_array_elements(places) x where x->>'open' = 'true' or exists
      (select 1 from clinic_finance.shifts z where z.id = (x->>'shift_id')::uuid and z.status = 'open'))));
end $$;
revoke all on function clinic_finance.cut_over_state(uuid) from public, anon, authenticated;

create function public.clinic_finance_cut_over(p_action text, p_payload jsonb default '{}', p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); p jsonb := coalesce(p_payload, '{}'); safe clinic_finance.registers%rowtype; st jsonb; old clinic_finance.cut_overs%rowtype; prev clinic_finance.cut_over_clears%rowtype;
  money constant text := '^[0-9]{1,11}(\.[0-9]{1,2})?$'; signed constant text := '^-?[0-9]{1,11}(\.[0-9]{1,2})?$'; today date := (now() at time zone 'Africa/Cairo')::date;
  ids uuid[]; one record; line_now numeric; line_new numeric; d numeric; v_book numeric; v_real numeric; why text; paper_no text; ent uuid; main_ent uuid; lev uuid; cut uuid; mv uuid; main_shift uuid; main_book numeric; main_real numeric;
  amt numeric; dest text; day date; n int := 0; sid uuid; in_debit boolean;
begin
  if me is null or not public.has_role('super_admin') then raise exception 'البداية الجديدة للخزنة لصاحب المركز بس' using errcode = '42501'; end if;
  if p_action is null or p_action not in ('status', 'preview', 'apply', 'clear') then raise exception 'إجراء غير معروف'; end if;
  select * into safe from clinic_finance.registers r where r.treasury_kind = 'main' and clinic_finance.branch_visible(r.branch_id) and (r.id::text = p->>'register_id' or (p_action = 'status' and p->>'register_id' is null))
    order by r.created_at limit 1;
  if safe.id is null then raise exception 'الخزينة الرئيسية مش موجودة' using errcode = '42501'; end if;

  if p_action in ('apply', 'clear') then
    if p_token is null then raise exception 'ناقص مفتاح العملية'; end if;
    perform clinic_finance.lock_day();
  end if;
  select * into old from clinic_finance.cut_overs c where c.branch_id = safe.branch_id;

  if p_action = 'clear' then
    select * into prev from clinic_finance.cut_over_clears c where c.created_by = me and c.token = p_token;
    if found then
      if prev.branch_id <> safe.branch_id or prev.amount::text is distinct from (case when p->>'amount' ~ money then round((p->>'amount')::numeric, 2)::text end) or prev.account is distinct from p->>'to' then
        raise exception 'مفتاح العملية مستخدم في سطر تاني'; end if;
      return jsonb_build_object('id', prev.id, 'line', prev.line_after, 'replayed', true);
    end if;
    if old.id is null then raise exception 'البداية الجديدة لسه ما اتعملتش'; end if;
    line_now := clinic_finance.cut_over_line(safe.branch_id); in_debit := line_now > 0;
    if line_now = 0 then raise exception 'السطر خلص، مفيش حاجة باقية تتسمّى'; end if;
    if coalesce(p->>'shown_line', '') !~ signed or (p->>'shown_line')::numeric <> line_now then raise exception 'السطر اتغيّر بعد ما الرقم ظهرلك — راجع الرقم الجديد' using hint = 'moved'; end if;
    if coalesce(p->>'amount', '') !~ money or (p->>'amount')::numeric <= 0 then raise exception 'اكتب المبلغ' using hint = 'amount'; end if;
    amt := round((p->>'amount')::numeric, 2); dest := coalesce(p->>'to', ''); why := btrim(coalesce(p->>'note', '')); paper_no := btrim(coalesce(p->>'paper', ''));
    if amt > abs(line_now) then raise exception 'المبلغ أكبر من اللي باقي في السطر' using hint = 'amount'; end if;
    if length(why) not between 5 and 500 then raise exception 'اكتب السبب (5 حروف على الأقل)' using hint = 'note'; end if;
    if length(paper_no) not between 2 and 200 then raise exception 'اكتب رقم الورقة أو المستند' using hint = 'paper'; end if;
    if not (clinic_finance.cut_over_account_ok(dest) or (in_debit and dest in ('5227', 'safe')) or (not in_debit and dest = '4119')) then
      raise exception 'اختار الفلوس راحت فين: البنك، أو بند مصروف، أو حساب شريك، أو عجز، أو رجعت الخزنة' using hint = 'to'; end if;
    if dest = 'safe' then
      day := today;
      select s.id into sid from clinic_finance.shifts s where s.register_id = safe.id and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;
      if sid is null then raise exception 'افتح وردية الخزينة الرئيسية الأول' using hint = 'safe_closed'; end if;
    else
      if coalesce(p->>'date', '') !~ '^20[0-9]{2}-[0-9]{2}-[0-9]{2}$' then raise exception 'اختار التاريخ' using hint = 'date'; end if;
      day := (p->>'date')::date;
      if day > today or day <= coalesce((select max(z.closed_through) from clinic_finance.periods z), '0001-01-01'::date) then raise exception 'التاريخ لازم يكون لحد النهاردة وفي فترة مش مقفولة' using hint = 'date'; end if;
      -- the line starts at the cut-over: an earlier date would show it negative before it existed
      if day < (old.created_at at time zone 'Africa/Cairo')::date then raise exception 'التاريخ لازم يكون من يوم البداية الجديدة' using hint = 'date'; end if;
    end if;
    mv := gen_random_uuid(); line_new := case when in_debit then line_now - amt else line_now + amt end;
    insert into clinic_finance.entries(source, source_id, description, shift_id, business_date, branch_id, created_by)
      values ('cut_over_clear', mv, 'من فترة ما قبل التشغيل — ' || why, sid, day, safe.branch_id, me) returning id into ent;
    dest := case when dest = 'safe' then '1111' else dest end;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (ent, case when in_debit then dest else '1198' end, amt, 0), (ent, case when in_debit then '1198' else dest end, 0, amt);
    insert into clinic_finance.cut_over_clears(id, branch_id, entry_id, account, amount, line_after, business_date, note, paper, created_by, token)
      values (mv, safe.branch_id, ent, p->>'to', amt, line_new, day, why, paper_no, me, p_token);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'cut_over_cleared', mv, jsonb_build_object('to', p->>'to', 'amount', amt, 'line_before', line_now, 'line_after', line_new, 'note', why, 'paper', paper_no));
    return jsonb_build_object('id', mv, 'line', line_new);
  end if;

  if p_action = 'apply' and old.id is not null then
    if old.created_by = me and old.token = p_token then return jsonb_build_object('id', old.id, 'line', old.line_after, 'replayed', true); end if;
  end if;
  if p_action = 'status' then
    return clinic_finance.cut_over_state(safe.id) - 'live' || jsonb_build_object('register_id', safe.id,
      'done', case when old.id is not null then jsonb_build_object('at', old.created_at, 'places', old.places, 'transit', old.transit, 'leftovers', old.leftovers, 'line', old.line_after, 'reason', old.reason) end,
      'cases', case when old.id is null then coalesce((select jsonb_agg(jsonb_build_object('id', c.case_id, 'amount', c.open_amount, 'kind', c.kind, 'place', c.place, 'at', c.happened_at, 'note', c.note) order by c.happened_at desc)
        from clinic_finance.safe_level_cases(safe.id) c), '[]') else '[]'::jsonb end,
      'clears', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'to', x.account, 'amount', x.amount, 'line_after', x.line_after, 'date', x.business_date, 'note', x.note, 'paper', x.paper, 'at', x.created_at) order by x.created_at desc)
        from clinic_finance.cut_over_clears x where x.branch_id = safe.branch_id), '[]'));
  end if;

  if old.id is not null then raise exception 'البداية الجديدة اتعملت قبل كده' using hint = 'done'; end if;
  if jsonb_typeof(coalesce(p->'places', 'null')) <> 'array' or jsonb_typeof(coalesce(p->'transit', '[]')) <> 'array' or jsonb_typeof(coalesce(p->'cases', '[]')) <> 'array' then raise exception 'قايمة الأماكن مش صحيحة'; end if;
  if p_action = 'apply' then
    perform 1 from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where r.branch_id = safe.branch_id and s.status = 'open' order by s.id for update of s; end if;
  st := clinic_finance.cut_over_state(safe.id);
  select (x->>'shift_id')::uuid, (x->>'book')::numeric into main_shift, main_book from jsonb_array_elements(st->'places') x where x->>'main' = 'true' and x->>'open' = 'true';
  if main_shift is null then raise exception 'افتح وردية الخزينة الرئيسية الأول' using hint = 'safe_closed'; end if;
  -- every place once, none missing, none unknown
  if exists (select 1 from jsonb_array_elements(p->'places') x where coalesce(x->>'counted', '') !~ money) then raise exception 'اكتب المعدود في كل مكان (اكتب 0 لو فاضي)' using hint = 'counted'; end if;
  if (select count(*) from jsonb_array_elements(p->'places')) <> jsonb_array_length(st->'places')
     or exists (select 1 from jsonb_array_elements(st->'places') a where (select count(*) from jsonb_array_elements(p->'places') x where x->>'shift_id' = a->>'shift_id') <> 1) then
    raise exception 'لازم كل الأماكن تتعد في نفس الوقت — راجع القايمة' using hint = 'places'; end if;
  if exists (select 1 from jsonb_array_elements(st->'places') a join jsonb_array_elements(p->'places') x on x->>'shift_id' = a->>'shift_id'
      where coalesce(x->>'book', '') !~ signed or (x->>'book')::numeric <> (a->>'book')::numeric) then raise exception 'فيه حركة حصلت بعد ما الأرقام ظهرتلك — راجع الأرقام الجديدة' using hint = 'moved'; end if;
  if (select count(*) from jsonb_array_elements(coalesce(p->'transit', '[]'))) <> jsonb_array_length(st->'transit')
     or exists (select 1 from jsonb_array_elements(st->'transit') a where (select count(*) from jsonb_array_elements(coalesce(p->'transit', '[]')) x where x->>'id' = a->>'id') <> 1) then
    raise exception 'فيه فلوس في الطريق لازم تتعد مع الباقي — راجع القايمة' using hint = 'transit'; end if;
  if exists (select 1 from jsonb_array_elements(st->'transit') a join jsonb_array_elements(coalesce(p->'transit', '[]')) x on x->>'id' = a->>'id'
      where coalesce(x->>'counted', '') !~ money or (x->>'counted')::numeric <> (a->>'amount')::numeric) then
    raise exception 'الفلوس اللي في الطريق مش زي المكتوب — استلموها الأول بالعدّ الفعلي، وبعدين ابدأ' using hint = 'transit'; end if;
  if exists (select 1 from jsonb_array_elements(st->'leftovers') x where x->>'shift_id' is null) then raise exception 'رصيد مكان من الأماكن مش راكب على وردياته — لازم يتراجع الأول' using hint = 'safe_book'; end if;
  if exists (select 1 from jsonb_array_elements(coalesce(p->'cases', '[]')) x where jsonb_typeof(x) <> 'string') then raise exception 'قايمة الفروق مش صحيحة'; end if;
  select coalesce(array_agg(distinct t.v::uuid), '{}') into ids from jsonb_array_elements_text(coalesce(p->'cases', '[]')) t(v);
  if p_action = 'apply' then perform 1 from clinic_finance.cash_cases k where k.id = any(ids) order by k.id for update; end if;
  if (select count(*) from clinic_finance.safe_level_cases(safe.id) c where c.case_id = any(ids)) <> cardinality(ids) then raise exception 'فيه فرق في القايمة مش ممكن يتنقل' using hint = 'cases'; end if;

  line_now := (st->>'line')::numeric;
  line_new := line_now + coalesce((select sum((a->>'book')::numeric - (x->>'counted')::numeric) from jsonb_array_elements(st->'places') a join jsonb_array_elements(p->'places') x on x->>'shift_id' = a->>'shift_id'), 0)
    + coalesce((select sum((x->>'amount')::numeric) from jsonb_array_elements(st->'leftovers') x), 0) + (st->>'on_the_way_without_hand_over')::numeric
    + coalesce((select sum(case when c.kind = 'shortage_expense' then c.open_amount else -c.open_amount end) from clinic_finance.safe_level_cases(safe.id) c where c.case_id = any(ids)), 0);
  if p_action = 'preview' then
    return jsonb_build_object('line_before', line_now, 'line', line_new, 'places', (select jsonb_agg(a || jsonb_build_object('counted', (x->>'counted')::numeric, 'difference', (x->>'counted')::numeric - (a->>'book')::numeric))
      from jsonb_array_elements(st->'places') a join jsonb_array_elements(p->'places') x on x->>'shift_id' = a->>'shift_id'), 'transit', st->'transit', 'leftovers', st->'leftovers', 'on_the_way_without_hand_over', st->'on_the_way_without_hand_over');
  end if;

  why := btrim(coalesce(p->>'reason', ''));
  if length(why) not between 5 and 500 then raise exception 'اكتب السبب (5 حروف على الأقل)' using hint = 'reason'; end if;
  if coalesce(p->>'shown_line', '') !~ signed or (p->>'shown_line')::numeric <> line_new then raise exception 'فيه حركة حصلت بعد ما الرقم ظهرلك — راجع الرقم الجديد' using hint = 'moved'; end if;
  lev := gen_random_uuid(); cut := gen_random_uuid();
  select round((x->>'counted')::numeric, 2) into main_real from jsonb_array_elements(p->'places') x where x->>'shift_id' = main_shift::text;
  insert into clinic_finance.safe_levels(id, register_id, shift_id, book_before, brought_back, counted, difference, reason, created_by, token)
    values (lev, safe.id, main_shift, main_book, 0, main_real, main_real - main_book, why, me, p_token);
  -- 1) the places, each on its own shift; 2) the leftovers with no place
  for one in
    select 'cut_over_place' src, (a->>'shift_id')::uuid shift_id, a->>'place' place, (x->>'counted')::numeric - (a->>'book')::numeric v from jsonb_array_elements(st->'places') a join jsonb_array_elements(p->'places') x on x->>'shift_id' = a->>'shift_id'
    union all select 'cut_over_rest', (x->>'shift_id')::uuid, x->>'place', -(x->>'amount')::numeric from jsonb_array_elements(st->'leftovers') x loop
    continue when one.v = 0;
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
      values (one.src, gen_random_uuid(), case when one.src = 'cut_over_place' then 'بداية جديدة بالرقم المعدود — ' else 'باقي قديم على الدفتر من غير فلوس — ' end || one.place, one.shift_id, me) returning id into ent;
    insert into clinic_finance.lines(entry_id, account, debit, credit)
      values (ent, case when one.v > 0 then '1111' else '1198' end, abs(one.v), 0), (ent, case when one.v > 0 then '1198' else '1111' end, 0, abs(one.v));
    if one.shift_id = main_shift then main_ent := ent; end if;
    n := n + 1;
  end loop;
  d := (st->>'on_the_way_without_hand_over')::numeric;
  if d <> 0 then
    insert into clinic_finance.entries(source, source_id, description, branch_id, created_by) values ('cut_over_rest', gen_random_uuid(), 'فلوس في الطريق من غير تسليم وراها', safe.branch_id, me) returning id into ent;
    insert into clinic_finance.lines(entry_id, account, debit, credit) values (ent, case when d > 0 then '1198' else '1119' end, abs(d), 0), (ent, case when d > 0 then '1119' else '1198' end, 0, abs(d));
    n := n + 1;
  end if;
  update clinic_finance.safe_levels set entry_id = main_ent where id = lev;
  -- 3) the differences that were settled as an expense or an income
  for one in select c.case_id, c.kind, c.place, c.open_amount v from clinic_finance.safe_level_cases(safe.id) c where c.case_id = any(ids) order by c.case_id loop
    mv := gen_random_uuid();
    insert into clinic_finance.entries(source, source_id, description, branch_id, created_by)
      values ('cut_over_case', mv, case when one.kind = 'shortage_expense' then 'عجز قديم اتنقل من المصروفات — ' else 'زيادة قديمة اتنقلت من الإيرادات — ' end || one.place, safe.branch_id, me) returning id into ent;
    insert into clinic_finance.lines(entry_id, account, debit, credit)
      values (ent, case when one.kind = 'shortage_expense' then '1198' else '4119' end, one.v, 0), (ent, case when one.kind = 'shortage_expense' then '5227' else '1198' end, 0, one.v);
    insert into clinic_finance.safe_level_moves(id, case_id, level_id, entry_id, account, amount, business_date, note) values (mv, one.case_id, lev, ent, '1198', one.v, today, 'بداية جديدة');
    n := n + 1;
  end loop;
  insert into clinic_finance.cut_overs(id, branch_id, level_id, places, transit, leftovers, live_shifts, line_after, reason, created_by, token)
    values (cut, safe.branch_id, lev, (select jsonb_agg(a || jsonb_build_object('counted', (x->>'counted')::numeric)) from jsonb_array_elements(st->'places') a join jsonb_array_elements(p->'places') x on x->>'shift_id' = a->>'shift_id'),
      st->'transit', st->'leftovers' || case when d <> 0 then jsonb_build_array(jsonb_build_object('place', '1119', 'amount', d)) else '[]'::jsonb end,
      array(select x::uuid from jsonb_array_elements_text(st->'live') x), line_new, why, me, p_token);
  insert into clinic_finance.cut_over_counts(cut_over_id, register_id, counted, event_no)
    select cut, (a->>'register_id')::uuid, sum((x->>'counted')::numeric), (select max(e.event_no) from clinic_finance.entries e)
      from jsonb_array_elements(st->'places') a join jsonb_array_elements(p->'places') x on x->>'shift_id' = a->>'shift_id' group by 2;
  -- the books must now be exactly what was counted, or nothing happens
  st := clinic_finance.cut_over_state(safe.id);
  if (st->>'line')::numeric <> line_new or jsonb_array_length(st->'leftovers') <> 0 or (st->>'on_the_way_without_hand_over')::numeric <> 0
     or exists (select 1 from jsonb_array_elements(p->'places') x join clinic_finance.shifts z on z.id::text = x->>'shift_id'
          where round((x->>'counted')::numeric, 2) <> case when z.status = 'open' then clinic_finance.shift_available(z.id) else clinic_finance.treasury_balance(z.register_id) end) then
    raise exception 'الأرقام ما ركبتش على المعدود — مفيش حاجة اتسجلت'; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'safe_cut_over', cut, jsonb_build_object('places', p->'places', 'transit', p->'transit', 'cases', to_jsonb(ids), 'line_before', line_now, 'line_after', line_new, 'reason', why));
  return jsonb_build_object('id', cut, 'line', line_new, 'posted', n);
end $$;
revoke all on function public.clinic_finance_cut_over(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_cut_over(text, jsonb, uuid) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
