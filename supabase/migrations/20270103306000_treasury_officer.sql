-- «مسئول الخزنة» (treasury officer) — owner 2026-12-18: «الاختيار ب المرشّح», and his go of 2027-01-01. An employee who follows the financial manager and looks at the closed collection
-- drawers and the arrival returns every day. NOBODY gets the role here: the owner names the person later, from «المستخدمون والصلاحيات».
-- An EXTRA role key 'treasury_officer' (public.admin_extra_roles only — never a base role; the base role stays accountant). It opens ONLY:
--   (a) the review of a COLLECTION shift that is not hers: public.clinic_finance_review_shift (wrapper by rename). The shift is 'submitted',
--       its register is a 'collection' drawer (not the main treasury, not an intermediate register, not a platform custody), its cashier
--       is not her, and (where branches exist) it is in
--       a branch she may see. Everything else about the review is the old body's rule (note ≥ 3 characters, audit row);
--   (b) «راجعت» on an arrival void that is not hers + the per-cashier read: the gate of public.clinic_finance_arrival_void_review
--       (20261218473000) also lets 'reviewed' / 'cashiers' through for her. 'approve' / 'reject' stay FM / GM / super admin (unchanged);
--   (c) the matching «للمراجعة اليوم» rows (public.clinic_review_inbox wrapper): submitted collection shifts not hers (with the same
--       «استلام» RPC) and done arrival voids not reviewed and not hers.
-- clinic_finance.allowed('review') is NOT widened: the predicate clinic_finance.treasury_officer() is used only at these three places.
-- Stays FM / GM / super admin: her own shift, the intermediate drawer's and the main treasury's shifts, every money approval (doctor
-- payouts, voids over the threshold, cash-case settlements, deposit confirmations, vouchers), handover acceptance into the main treasury.
-- There is no «راجعت» step on peer handovers in the system (the receiver confirms with «استلمت»; a difference becomes a cash case,
-- settled by the FM), so nothing is added there.
-- Ordered after 20261218473000_arrival_void (it patches that RPC's gate). Nothing removed.
-- Rollback: supabase/rollbacks/20270103306000_treasury_officer.rollback.sql (also removes the key from anyone who has it).
-- Live dry-run (rolled back): tests/treasury-officer-live-rollback.sql   PGlite: tests/treasury-officer-sql.cjs
begin;
-- >>> body (copied verbatim into tests/treasury-officer-live-rollback.sql) >>>
set local lock_timeout = '5s';

do $$
declare d text; n int;
  g constant text := $g$if not (mgr or coalesce(clinic_finance.allowed('review'), false)) then raise exception 'المراجعة للحسابات فقط' using errcode = '42501'; end if;$g$;
begin
  if to_regprocedure('clinic_finance.treasury_officer()') is not null then raise exception 'سبق تطبيق هذا الملف'; end if;
  if to_regprocedure('public.clinic_finance_review_shift(uuid,text)') is null or to_regprocedure('public.clinic_review_inbox()') is null
     or to_regprocedure('public.clinic_finance_arrival_void_review(text,jsonb,uuid)') is null
     or to_regprocedure('clinic_finance.shift_cash(uuid)') is null or to_regprocedure('clinic_finance.lock_day()') is null
     or to_regclass('clinic_finance.intermediate_registers') is null or to_regclass('public.admin_extra_roles') is null then
    raise exception 'طبّق أولًا «رد فلوس الوصول» (20261218473000) والخزينة الوسيطة'; end if;
  -- section 3 repeats the rules of this function for the officer: refused when it is not the text reviewed (main, 1/1/2027)
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'public.clinic_finance_review_shift(uuid,text)'::regprocedure) <> 'aeb153de864352ede10be16681a9f9ba' then raise exception 'تغيّر نص clinic_finance_review_shift عن النسخة المراجَعة'; end if;
  d := pg_get_functiondef('public.clinic_finance_arrival_void_review(text,jsonb,uuid)'::regprocedure);
  n := (length(d) - length(replace(d, g, ''))) / length(g);
  if n <> 1 then raise exception 'تغيّرت نقطة الربط في clinic_finance_arrival_void_review (% مرة، md5 %)', n, md5(d); end if;
end $$;

create table clinic_finance.treasury_officer_saved(name text primary key, def text not null);
revoke all on clinic_finance.treasury_officer_saved from public, anon, authenticated;
insert into clinic_finance.treasury_officer_saved values
  ('arrival_void_review', pg_get_functiondef('public.clinic_finance_arrival_void_review(text,jsonb,uuid)'::regprocedure)),
  ('extra_roles_check', (select pg_get_constraintdef(oid) from pg_constraint
                          where conrelid = 'public.admin_extra_roles'::regclass and conname = 'admin_extra_roles_role_check'));

-- 1. the key (extra roles only; rebuilt from the LIVE list + treasury_officer, so no live key is dropped)
do $$
declare d text; vals text[];
begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'public.admin_extra_roles'::regclass and conname = 'admin_extra_roles_role_check';
  if d is null then raise exception 'admin_extra_roles_role_check غير موجود'; end if;
  if d ~ '''\{[^}]*\}''' then vals := string_to_array(substring(d from '''\{([^}]*)\}'''), ',');
  else select array_agg(distinct m[1] order by m[1]) into vals from regexp_matches(d, '''([a-z_]+)''', 'g') m; end if;
  if not 'page_manager' = any(vals) then raise exception 'تعريف admin_extra_roles_role_check غير متوقع: %', d; end if;
  vals := array(select distinct x from unnest(vals || array['treasury_officer']) x order by 1);
  execute 'alter table public.admin_extra_roles drop constraint admin_extra_roles_role_check';
  execute format('alter table public.admin_extra_roles add constraint admin_extra_roles_role_check check (role = any (%L::text[]))', vals);
end $$;

-- 2. the predicate (used ONLY by the three places below)
create function clinic_finance.treasury_officer() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null
     and exists (select 1 from public.admins a where a.id = public.my_admin_id() and a.active)
     and exists (select 1 from public.admin_extra_roles e where e.admin_id = public.my_admin_id() and e.role = 'treasury_officer')
$$;
revoke all on function clinic_finance.treasury_officer() from public, anon, authenticated;

-- a shift she may review: submitted, on a 'collection' register that is not an intermediate drawer and not a platform custody, not hers,
-- in a branch she may see
create function clinic_finance.treasury_officer_shift_ok(p_shift uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare ok boolean; reg uuid;
begin
  select s.status = 'submitted' and s.cashier_id is distinct from public.my_admin_id() and r.treasury_kind = 'collection'
         and not coalesce(s.is_main, false)
         and not exists (select 1 from clinic_finance.intermediate_registers ir where ir.register_id = r.id), r.id
    into ok, reg
    from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = p_shift;
  if not coalesce(ok, false) then return false; end if;
  if to_regclass('clinic_finance.platform_custody') is not null then
    execute 'select not exists (select 1 from clinic_finance.platform_custody where register_id = $1)' into ok using reg;
    if not coalesce(ok, false) then return false; end if;
  end if;
  if to_regprocedure('clinic_finance.in_branches(uuid,uuid[])') is not null and to_regprocedure('clinic_finance.visible_branches()') is not null
     and exists (select 1 from pg_attribute where attrelid = 'clinic_finance.shifts'::regclass and attname = 'branch_id' and not attisdropped) then
    execute 'select clinic_finance.in_branches(s.branch_id, clinic_finance.visible_branches()) from clinic_finance.shifts s where s.id = $1'
      into ok using p_shift;
  end if;
  return coalesce(ok, false);
end $$;
revoke all on function clinic_finance.treasury_officer_shift_ok(uuid) from public, anon, authenticated;

-- 3. (a) shift review: wrapper by rename; FM / GM / super admin keep the old body untouched
alter function public.clinic_finance_review_shift(uuid, text) set schema clinic_finance;
alter function clinic_finance.clinic_finance_review_shift(uuid, text) rename to review_shift_before_officer;
revoke all on function clinic_finance.review_shift_before_officer(uuid, text) from public, anon, authenticated;

create function public.clinic_finance_review_shift(p_shift uuid, p_note text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
-- treasury_officer wrapper
declare me uuid := public.my_admin_id(); s clinic_finance.shifts%rowtype;
begin
  if clinic_finance.allowed('review') or not clinic_finance.treasury_officer() then
    return clinic_finance.review_shift_before_officer(p_shift, p_note);
  end if;
  perform clinic_finance.lock_day();
  select * into s from clinic_finance.shifts where id = p_shift for update;
  if found and s.status = 'reviewed' and s.reviewed_by = me and s.review_note = trim(p_note) then return p_shift; end if;
  if not found or s.status <> 'submitted' then raise exception 'الوردية غير جاهزة للمراجعة'; end if;
  if s.cashier_id = me then raise exception 'لا يمكن مراجعة ورديتك بنفسك'; end if;
  if not clinic_finance.treasury_officer_shift_ok(p_shift) then
    raise exception 'مراجعة هذه الوردية للمدير المالي (ليست خزنة تحصيل في فرعك)' using errcode = '42501'; end if;
  if length(trim(coalesce(p_note, ''))) < 3 then raise exception 'سجل نتيجة المراجعة حتى عند وجود فرق'; end if;
  update clinic_finance.shifts set status = 'reviewed', review_note = trim(p_note), reviewed_by = me, reviewed_at = now() where id = p_shift;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  values (me, 'shift_reviewed', p_shift, jsonb_build_object('difference', s.counted - clinic_finance.shift_cash(p_shift), 'note', trim(p_note),
                                                            'by', 'treasury_officer'));
  return p_shift;
end $$;
revoke all on function public.clinic_finance_review_shift(uuid, text) from public, anon;
grant execute on function public.clinic_finance_review_shift(uuid, text) to authenticated;

-- 4. (b) «راجعت» on an arrival void + the per-cashier read (approve / reject keep their own `if not mgr` check)
do $$ begin
  execute replace(pg_get_functiondef('public.clinic_finance_arrival_void_review(text,jsonb,uuid)'::regprocedure),
    $g$if not (mgr or coalesce(clinic_finance.allowed('review'), false)) then raise exception 'المراجعة للحسابات فقط' using errcode = '42501'; end if;$g$,
    $h$if not (mgr or coalesce(clinic_finance.allowed('review'), false) or (p_action in ('reviewed', 'cashiers') and clinic_finance.treasury_officer())) then raise exception 'المراجعة للحسابات فقط' using errcode = '42501'; end if;$h$);
end $$;

-- 5. (c) «للمراجعة اليوم» rows for her (wrapper by rename; read only)
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_officer;
revoke all on function clinic_finance.review_inbox_before_officer() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- treasury_officer wrapper
declare r jsonb := clinic_finance.review_inbox_before_officer(); me uuid := public.my_admin_id(); sh jsonb := '[]'::jsonb; av jsonb := '[]'::jsonb;
  ids text[]; n_sh int; n_av int;
begin
  if me is null or not coalesce((r->>'visible')::boolean, false) or clinic_finance.allowed('review') or not clinic_finance.treasury_officer() then
    return r; end if;
  begin
    ids := array(select e->>'id' from jsonb_array_elements(coalesce(r->'shifts', '[]'::jsonb)) e);
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', s.id, 'register', rg.name, 'cashier', coalesce(nullif(trim(a.name), ''), a.email), 'closed_at', s.closed_at,
             'counted', s.counted, 'expected', round(clinic_finance.shift_cash(s.id), 2),
             'difference', round(coalesce(s.counted, 0) - clinic_finance.shift_cash(s.id), 2), 'mine', false,
             'rpc', 'clinic_finance_review_shift', 'action', null, 'target_id', s.id, 'workspace_id', null,
             'by_treasury_officer', true) order by s.closed_at), '[]'::jsonb)
      into sh
      from clinic_finance.shifts s join clinic_finance.registers rg on rg.id = s.register_id
      left join public.admins a on a.id = s.cashier_id
     where s.status = 'submitted' and not (s.id::text = any(ids)) and clinic_finance.treasury_officer_shift_ok(s.id);
  exception when others then sh := '[]'::jsonb;
  end;
  begin
    ids := array(select e->>'id' from jsonb_array_elements(coalesce(r->'requests', '[]'::jsonb)) e where e->>'source' = 'arrival_void');
    select coalesce(jsonb_agg(jsonb_build_object('source', 'arrival_void', 'kind', 'arrival_void', 'id', av_.id, 'status', av_.status,
             'amount', av_.amount, 'reason_code', av_.reason_code, 'reason', av_.reason_text, 'at', av_.created_at,
             'visit_id', av_.visit_id, 'shift_id', av_.shift_id, 'cashier_id', av_.cashier_id,
             'by', (select a.name from public.admins a where a.id = av_.cashier_id), 'doctor_saw', false,
             'late', (av_.created_at at time zone 'Africa/Cairo')::date < (now() at time zone 'Africa/Cairo')::date,
             'cashier_today', (select jsonb_build_object('count', count(*), 'amount', coalesce(sum(t.amount), 0))
                                 from clinic_reception.arrival_voids t where t.cashier_id = av_.cashier_id and t.status = 'done'
                                  and (t.created_at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date),
             'mine', false, 'actions', '["reviewed"]'::jsonb, 'approve_blocked', null, 'note_required', false,
             'rpc', 'clinic_finance_arrival_void_review', 'action', 'reviewed') order by av_.created_at), '[]'::jsonb)
      into av
      from clinic_reception.arrival_voids av_ join clinic_reception.workspaces w_ on w_.id = av_.workspace_id and w_.mode = 'live' and clinic_finance.in_branches(w_.branch_id, clinic_finance.visible_branches())
     where av_.status = 'done' and av_.reviewed_at is null and av_.cashier_id <> me and not (av_.id::text = any(ids));
  exception when others then av := '[]'::jsonb;
  end;
  n_sh := jsonb_array_length(sh); n_av := jsonb_array_length(av);
  if n_sh + n_av = 0 then return r; end if;
  r := jsonb_set(r, '{shifts}', coalesce(r->'shifts', '[]'::jsonb) || sh);
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || av);
  r := jsonb_set(r, '{can_review}', 'true'::jsonb);
  r := jsonb_set(r, '{counts,shifts}', to_jsonb(coalesce((r#>>'{counts,shifts}')::int, 0) + n_sh));
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n_av));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n_sh + n_av));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- system-supervisor write wall (#1605): the new tables get the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
