-- Finance branch separation / PR A — treasury, shifts, handover, custody, counts, badges (owner 2026-12-10: «وحتي الحسابات فيها خلط
-- برضه، عايز فصل تام بين الفروع وموظفي فرع مايشوفوش تفاصيل الفرع التاني» … «مش عايز اي لخبطة او عك في الفصل، عايز الفصل يبقي آمن تماما»).
-- READ paths only — no write path changes. Every finance read below now keeps only the rows of the branches the signed-in person may see
-- AND, when a branch is picked in the top bar, only that branch:
--   clinic_finance.visible_branches(): null = everything (no signed-in person = cron / service; or super_admin / financial_manager on
--     «كل الفروع»); [picked branch] when one is picked (active_branch_id already limits the pick to the person's branches and gives a
--     one-branch person his branch); else my_branch_ids().
--   clinic_finance.in_branches(branch, vis): vis null → true; a row with no branch counts as the DEFAULT branch (Sono) — all old data is
--     Sono, so Sono people lose nothing and another branch never sees it.
--   clinic_finance.branch_scope_json(v): the final snapshot. foreign = the ids of every registers / shifts / requests / invoices /
--     payments / entries / treasury_transfers / recurring_expenses row OUTSIDE the visible branches (branch_foreign_ids, once per call).
--     None (everybody today) → returned untouched. Else every top-level list, every top-level object that is a foreign row (→ null)
--     and every list ONE level inside a top-level object (e.g. the booking snapshot embedded as «advance_data».registers — the first
--     live dry-run showed a Zamzam main there for SA on Sono) drop the elements whose branch_id is invisible or whose register_id /
--     shift_id / … / id is a foreign row (json_hidden). Set-based (json_list_scope), no per-element query, no full-text scan; a list with
--     nothing hidden is returned as is (byte-identical). Elements that are not branch rows (accounts, settings, staff…) are kept.
--     The live dry-run proves no foreign id appears ANYWHERE in the outputs (full-text check).
-- Patched (exact anchors, each count checked, previous bodies saved for the rollback):
--   public.clinic_finance_snapshot (the final JSON goes through branch_scope_json → treasury, shifts, handover, requests, registers,
--     transfers, drawers and the client-side tab badges), clinic_finance.snapshot_base (the paginated lists filter IN the query, so a page
--     is never short: registers, shifts, invoices, payments, requests, trial balance, entries, my active shifts),
--   public.clinic_finance_open_drawers («خزن التحصيل المفتوحة» + my main shift), public.clinic_finance_main_custody (status: the custody
--     log, «taken from me» and my collection register), public.clinic_finance_shift_movements (the shifts it reads), public.clinic_finance_count_check
--     (attempts list), public.clinic_finance_count_repeat (a reviewer on another branch's shift is refused like any stranger),
--   public.clinic_finance_overview (cash on hand, collections, waiting requests, shifts to review, handovers, cash cases, expenses,
--     overdue insurance — the numbers and badges of «نظرة عامة» / «النهارده» / the role landing).
-- Not here: doctor balances / dues (claude/doctor-balance-per-branch), the main-treasury lookups (#1332, already on write_branch_id),
-- vouchers / statements / expenses / suppliers / payroll / month-end / tax (PR B), the reception workspace screens (Reception chat).
-- Rollback: supabase/rollbacks/20261210150000_finance_branch_scope_a.rollback.sql — live dry-run: tests/finance-branch-scope-a-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.branch_scope_a_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.active_branch_id()') is null or to_regprocedure('public.my_branch_ids()') is null
     or to_regprocedure('public.sees_all_branches()') is null or to_regprocedure('public.default_branch_id()') is null
     or to_regprocedure('public.my_admin_id()') is null
  then raise exception 'مكونات الفروع مش موجودة'; end if;
end $$;

create table clinic_finance.branch_scope_a_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.branch_scope_a_saved_defs enable row level security;
revoke all on clinic_finance.branch_scope_a_saved_defs from public, anon, authenticated;

create function clinic_finance.visible_branches() returns uuid[]
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when public.my_admin_id() is null then null
              when public.active_branch_id() is not null then array[public.active_branch_id()]
              when public.sees_all_branches() then null
              else public.my_branch_ids() end $$;

create function clinic_finance.in_branches(p_branch uuid, p_vis uuid[]) returns boolean
language sql stable as $$
  select p_vis is null or coalesce(p_branch, public.default_branch_id()) = any(p_vis) $$;

create function clinic_finance.branch_visible(p_branch uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.in_branches(p_branch, clinic_finance.visible_branches()) $$;

create function clinic_finance.try_uuid(p text) returns uuid
language sql immutable as $$
  select case when p ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then p::uuid end $$;

-- the ids of every branch-table row OUTSIDE the visible branches, as a jsonb set {id: true}; '{}' when there is none (everybody today).
-- Small for a Sono person (only the other branches' rows); built ONCE per call.
create function clinic_finance.branch_foreign_ids(vis uuid[]) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_object_agg(t.id::text, true), '{}'::jsonb) from (
    select id from clinic_finance.registers where not (branch_id = any(vis))
    union all select id from clinic_finance.shifts where not (branch_id = any(vis))
    union all select id from clinic_finance.requests where not (branch_id = any(vis))
    union all select id from clinic_finance.invoices where not (branch_id = any(vis))
    union all select id from clinic_finance.payments where not (branch_id = any(vis))
    union all select id from clinic_finance.entries where not (branch_id = any(vis))
    union all select id from clinic_finance.treasury_transfers where not (branch_id = any(vis))
    union all select id from clinic_finance.recurring_expenses where not (branch_id = any(vis))) t $$;

-- is this JSON element a row of an invisible branch? its own branch_id decides when it has one; else any of its id keys pointing to a
-- foreign row (register_id / shift_id / from_shift / … / id) hides it. Anything else (accounts, settings, staff, people…) is kept.
create function clinic_finance.json_hidden(e jsonb, vis uuid[], f jsonb) returns boolean
language sql immutable as $$
  select case when jsonb_typeof(e) is distinct from 'object' then false
              when clinic_finance.try_uuid(e->>'branch_id') is not null then not (clinic_finance.try_uuid(e->>'branch_id') = any(vis))
              else coalesce(f ?| array_remove(array[e->>'register_id', e->>'to_register', e->>'shift_id', e->>'from_shift', e->>'to_shift',
                     e->>'closed_shift', e->>'new_shift', e->>'finance_shift_id', e->>'invoice_id', e->>'payment_id', e->>'entry_id',
                     e->>'request_id', e->>'entity_id', e->>'source_id', e->>'id'], null), false) end $$;

-- one list without the hidden elements; the SAME value when nothing is hidden (byte-identical)
create function clinic_finance.json_list_scope(a jsonb, vis uuid[], f jsonb) returns jsonb
language sql immutable as $$
  select case when not exists (select 1 from jsonb_array_elements(a) e where clinic_finance.json_hidden(e, vis, f)) then a
              else (select coalesce(jsonb_agg(e order by o), '[]'::jsonb) from jsonb_array_elements(a) with ordinality t(e, o)
                     where not clinic_finance.json_hidden(e, vis, f)) end $$;

-- the snapshot filter: nobody to hide (no person / sees all / no row outside the visible branches) → untouched. Else every top-level
-- list, every top-level object that is a foreign row (→ null) and every list one level inside a top-level object (the embedded booking
-- snapshot «advance_data».registers / shifts, «financial_reports»…) lose the foreign rows. Set-based, no per-element query.
create function clinic_finance.branch_scope_json(v jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare vis uuid[] := clinic_finance.visible_branches(); f jsonb; k text; x jsonb; k2 text; x2 jsonb; nx jsonb;
begin
  if vis is null or jsonb_typeof(v) is distinct from 'object' then return v; end if;
  f := clinic_finance.branch_foreign_ids(vis);
  if f = '{}'::jsonb then return v; end if;
  for k, x in select key, value from jsonb_each(v) where jsonb_typeof(value) in ('array', 'object') loop
    if jsonb_typeof(x) = 'array' then
      nx := clinic_finance.json_list_scope(x, vis, f);
    elsif clinic_finance.json_hidden(x, vis, f) then
      nx := 'null'::jsonb;
    else
      nx := x;
      for k2, x2 in select key, value from jsonb_each(x) where jsonb_typeof(value) in ('array', 'object') loop
        if jsonb_typeof(x2) = 'array' then nx := jsonb_set(nx, array[k2], clinic_finance.json_list_scope(x2, vis, f));
        elsif clinic_finance.json_hidden(x2, vis, f) then nx := jsonb_set(nx, array[k2], 'null'::jsonb); end if;
      end loop;
    end if;
    if nx is distinct from x then v := jsonb_set(v, array[k], nx); end if;
  end loop;
  return v;
end $$;

revoke all on function clinic_finance.visible_branches(), clinic_finance.in_branches(uuid, uuid[]), clinic_finance.branch_visible(uuid),
  clinic_finance.try_uuid(text), clinic_finance.branch_foreign_ids(uuid[]), clinic_finance.json_hidden(jsonb, uuid[], jsonb),
  clinic_finance.json_list_scope(jsonb, uuid[], jsonb), clinic_finance.branch_scope_json(jsonb) from public, anon, authenticated;

do $$
declare
  p record; d text; n int; done text[] := '{}';
  sb text := 'clinic_finance.snapshot_base(date,date,integer)';
  ov text := 'public.clinic_finance_overview()';
begin
  for p in
    select * from (values
      ('public.clinic_finance_snapshot(date,date,integer)',
        'declare v jsonb := clinic_finance.snapshot_pre_blind_switch(p_from, p_to, p_offset);',
        'declare v jsonb := clinic_finance.branch_scope_json(clinic_finance.snapshot_pre_blind_switch(p_from, p_to, p_offset));', 1),
      (sb, 'reviewer boolean:=clinic_finance.allowed(''review'');v jsonb;',
           'reviewer boolean:=clinic_finance.allowed(''review'');v jsonb;bv uuid[]:=clinic_finance.visible_branches();', 1),
      (sb, 'from clinic_finance.registers r),', 'from clinic_finance.registers r where clinic_finance.in_branches(r.branch_id,bv)),', 1),
      (sb, 'where (reviewer or s.cashier_id=me) and', 'where (reviewer or s.cashier_id=me) and clinic_finance.in_branches(s.branch_id,bv) and', 1),
      (sb, 'where (reviewer or i.created_by=me) and', 'where (reviewer or i.created_by=me) and clinic_finance.in_branches(i.branch_id,bv) and', 1),
      (sb, 'where (reviewer or p.created_by=me) and', 'where (reviewer or p.created_by=me) and clinic_finance.in_branches(p.branch_id,bv) and', 1),
      (sb, 'where (reviewer or r.created_by=me) and', 'where (reviewer or r.created_by=me) and clinic_finance.in_branches(r.branch_id,bv) and', 1),
      (sb, 'left join clinic_finance.entries e on e.id=l.entry_id group by', 'left join clinic_finance.entries e on e.id=l.entry_id and clinic_finance.in_branches(e.branch_id,bv) group by', 1),
      (sb, 'from clinic_finance.entries e where e.business_date between p_from and p_to order by', 'from clinic_finance.entries e where e.business_date between p_from and p_to and clinic_finance.in_branches(e.branch_id,bv) order by', 1),
      (sb, 'where s.cashier_id=me and s.status=''open''),', 'where s.cashier_id=me and s.status=''open'' and clinic_finance.in_branches(s.branch_id,bv)),', 1),
      ('public.clinic_finance_open_drawers()',
        'where x.status = ''open'' and x.is_main and x.cashier_id = me',
        'where x.status = ''open'' and x.is_main and x.cashier_id = me and clinic_finance.branch_visible(r.branch_id)', 1),
      ('public.clinic_finance_open_drawers()',
        'where x.status = ''open'' and not x.is_main',
        'where x.status = ''open'' and not x.is_main and clinic_finance.branch_visible(x.branch_id)', 1),
      ('public.clinic_finance_main_custody(text,jsonb,uuid)',
        'from clinic_finance.main_custody_log l order by l.created_at desc limit 30',
        'from clinic_finance.main_custody_log l where clinic_finance.branch_visible((select g.branch_id from clinic_finance.registers g where g.id = l.register_id)) order by l.created_at desc limit 30', 1),
      ('public.clinic_finance_main_custody(text,jsonb,uuid)',
        'from clinic_finance.main_custody_log l where l.from_admin = me and l.seen_at is null',
        'from clinic_finance.main_custody_log l where l.from_admin = me and l.seen_at is null and clinic_finance.branch_visible((select g.branch_id from clinic_finance.registers g where g.id = l.register_id))', 1),
      ('public.clinic_finance_main_custody(text,jsonb,uuid)',
        'where g.treasury_kind = ''collection'' and g.assigned_to = me',
        'where g.treasury_kind = ''collection'' and g.assigned_to = me and clinic_finance.branch_visible(g.branch_id)', 1),
      ('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)',
        'where (manager or fs.cashier_id=me)',
        'where (manager or fs.cashier_id=me) and clinic_finance.branch_visible(fs.branch_id)', 1),
      ('public.clinic_finance_count_check(text,jsonb)',
        'where c.id in (select value::uuid from jsonb_array_elements_text(coalesce(p_payload->''case_ids'', ''[]''::jsonb)))',
        'where c.id in (select value::uuid from jsonb_array_elements_text(coalesce(p_payload->''case_ids'', ''[]''::jsonb))) and clinic_finance.branch_visible((select x.branch_id from clinic_finance.shifts x where x.id = c.shift_id))', 1),
      ('public.clinic_finance_count_repeat(uuid,jsonb)',
        'if s.cashier_id <> me and not clinic_finance.allowed(''review'') then',
        'if s.cashier_id <> me and (not clinic_finance.allowed(''review'') or not clinic_finance.branch_visible(s.branch_id)) then', 1),
      (ov, E'  reviewer boolean := clinic_finance.allowed(''review'');\n',
           E'  reviewer boolean := clinic_finance.allowed(''review'');\n  bv uuid[] := clinic_finance.visible_branches();\n', 1),
      (ov, 'r.account_code is not null', 'r.account_code is not null and clinic_finance.in_branches(r.branch_id, bv)', 2),
      (ov, 'where l.account in (select code from codes) and e.business_date <= today)',
           'where l.account in (select code from codes) and e.business_date <= today and clinic_finance.in_branches(e.branch_id, bv))', 1),
      (ov, 'where p.created_at >= since', 'where p.created_at >= since and clinic_finance.in_branches(fs.branch_id, bv)', 1),
      (ov, 'where fp.created_at >= since', 'where fp.created_at >= since and clinic_finance.in_branches(fp.branch_id, bv)', 1),
      (ov, 'where a.status = ''received'' and a.created_at >= since', 'where a.status = ''received'' and a.created_at >= since and clinic_finance.in_branches(fs.branch_id, bv)', 1),
      (ov, 'where r.created_at >= since', 'where r.created_at >= since and clinic_finance.in_branches(fs.branch_id, bv)', 1),
      (ov, 'and coalesce(x.reviewed_at, x.created_at) >= since', 'and coalesce(x.reviewed_at, x.created_at) >= since and clinic_finance.in_branches(null, bv)', 1),
      (ov, 'and coalesce(j.created_at, q.created_at) >= since', 'and coalesce(j.created_at, q.created_at) >= since and clinic_finance.in_branches(null, bv)', 1),
      (ov, 'from clinic_finance.requests r where r.status = ''pending''', 'from clinic_finance.requests r where r.status = ''pending'' and clinic_finance.in_branches(r.branch_id, bv)', 1),
      (ov, 'from clinic_finance.doctor_payouts p where p.status = ''pending''',
           'from clinic_finance.doctor_payouts p where p.status = ''pending'' and clinic_finance.in_branches((select x.branch_id from clinic_finance.shifts x where x.id = p.shift_id), bv)', 1),
      (ov, 'where b.kind = ''salary_payment'' and b.status = ''pending''', 'where b.kind = ''salary_payment'' and b.status = ''pending'' and clinic_finance.in_branches(null, bv)', 1),
      (ov, 'where s.kind = ''supplier_payment'' and s.status = ''pending''',
           'where s.kind = ''supplier_payment'' and s.status = ''pending'' and clinic_finance.in_branches((select x.branch_id from clinic_finance.shifts x where x.id = s.shift_id), bv)', 1),
      (ov, 'where a.kind = ''expense'' and e.business_date between', 'where a.kind = ''expense'' and clinic_finance.in_branches(e.branch_id, bv) and e.business_date between', 1),
      (ov, 'from clinic_finance.shifts where status = ''submitted'';', 'from clinic_finance.shifts where status = ''submitted'' and clinic_finance.in_branches(branch_id, bv);', 1),
      (ov, 'from clinic_finance.treasury_transfers where status = ''pending'';', 'from clinic_finance.treasury_transfers where status = ''pending'' and clinic_finance.in_branches(branch_id, bv);', 1),
      (ov, 'from clinic_finance.cash_cases where status <> ''decided'';',
           'from clinic_finance.cash_cases cc where cc.status <> ''decided'' and clinic_finance.in_branches((select x.branch_id from clinic_finance.shifts x where x.id = cc.shift_id), bv);', 1),
      (ov, 'where t.due > 0 and t.due_date < today;', 'where t.due > 0 and t.due_date < today and clinic_finance.in_branches(null, bv);', 1)
    ) as t(fn, a, b, expected)
  loop
    if to_regprocedure(p.fn) is null then raise exception 'الدالة % مش موجودة', p.fn; end if;
    d := pg_get_functiondef(p.fn::regprocedure);
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> p.expected then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل %) — راجع', p.fn, n, p.expected; end if;
    if not (p.fn = any(done)) then
      insert into clinic_finance.branch_scope_a_saved_defs(name, def) values (p.fn, d);
      done := done || p.fn;
    end if;
    execute replace(d, p.a, p.b);
  end loop;
  if cardinality(done) <> 8 then raise exception 'عدد الدوال المعدلة % بدل 8', cardinality(done); end if;
end $$;
notify pgrst, 'reload schema';

commit;
