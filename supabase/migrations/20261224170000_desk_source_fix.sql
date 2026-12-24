-- «مصدر الحجز غلط»: reception corrects it in the same shift with a written reason, no approval (owner's rule of 2026-12-24, relayed by the
-- main chat: staff correct their own mistakes in the same shift; the finance manager reviews afterwards).
-- Same RPC as «تصحيح المصدر»: public.clinic_reception_source_fix(workspace, action, payload).
--   request       → a reception-only login was always refused (20261206700000). Now, for a visit opened inside MY open reception shift:
--                     the doctor's fee stays the same → corrected at once → {status:'approved', direct:true}
--                     the fee would change, up or down → the ordinary request, approved by somebody else → {status:'pending', old_fee, new_fee}
--                   (owner, 2026-12-24: «الأرقام لما تختلف نحتاج نراجعها»). Any other visit → the same refusal as before («في غلطة»). Other roles: unchanged.
--   direct_check  → {direct} for one appointment: may I correct it or ask for it myself?
--   direct_review → «راجعت» by the finance manager, never by the person who corrected it.
-- The correction itself is the existing one, not a copy: source + attribution, and at the approval the fee by journal entries (20261206560000).
-- Unchanged refusals: a hand-typed referral fee on a move to a platform · older than 30 days (owner only) · a pending request on the visit.
-- No receipt, invoice, price or drawer changes.
-- How: the insert gate writes direct = true and the decision runs in the same transaction; when it moved a fee, that part is undone and the row
-- stays an ordinary pending request (direct = false, fee_before / fee_after). A direct row is never left pending.
-- The two changed bodies are saved in clinic_reception.source_direct_saved_defs; the public RPC and the inbox are wrapped by rename.
-- Rollback: supabase/rollbacks/20261224170000_desk_source_fix.rollback.sql — Live dry-run: tests/desk-source-fix-live-rollback.sql
begin;
set local lock_timeout = '5s';
-- >>> body >>>
do $$
declare f text;
begin
  if to_regclass('clinic_reception.source_direct_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach f in array array['public.clinic_reception_source_fix(uuid,text,jsonb)', 'clinic_reception.source_fix_before_case_doctor(uuid,text,jsonb)',
      'clinic_reception.source_fix_gate()', 'clinic_reception.reception_only()', 'public.clinic_review_inbox()'] loop
    if to_regprocedure(f) is null then raise exception 'ناقص: % — طبّق الملفات الأقدم الأول', f; end if;
  end loop;
  if to_regprocedure('ro_inner.clinic_reception_source_fix(uuid,text,jsonb)') is not null then raise exception 'جسم «تصحيح المصدر» في ro_inner — راجع الملف'; end if;
end $$;

create table clinic_reception.source_direct_saved_defs (sig text primary key, def text not null, new_def text not null);
alter table clinic_reception.source_direct_saved_defs enable row level security;
revoke all on clinic_reception.source_direct_saved_defs from public, anon, authenticated;
alter table clinic_reception.source_fixes add column direct boolean not null default false, add column reviewed_by uuid references public.admins(id),
  add column reviewed_at timestamptz, add column review_note text, add column fee_before numeric(14,2), add column fee_after numeric(14,2),
  add constraint source_fixes_direct_reviewer check (not direct or reviewed_by is distinct from requested_by);
create index source_fixes_direct_open on clinic_reception.source_fixes(decided_at) where direct and reviewed_at is null;

create function clinic_reception.source_direct_ok(p_appointment uuid, p_actor uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select p_actor is not null and exists (select 1 from clinic_reception.visits v join clinic_reception.shifts s on s.workspace_id = v.workspace_id
    where v.appointment_id = p_appointment and s.cashier_id = p_actor and s.status = 'open' and v.opened_at >= s.opened_at)
$$;
revoke all on function clinic_reception.source_direct_ok(uuid, uuid) from public, anon, authenticated;

do $patch$
declare g record; old text; d text; i int; n int;
begin
  for g in select * from (values
    ('clinic_reception.source_fix_gate()', array[
      $a$  if clinic_reception.reception_only() then$a$,
      $b$  new.direct := clinic_reception.reception_only() and clinic_reception.source_direct_ok(new.appointment_id, new.requested_by);
  if clinic_reception.reception_only() and not new.direct then$b$]),
    ('clinic_reception.source_fix_before_case_doctor(uuid,text,jsonb)', array[
      $a$      if not clinic_finance.allowed('review') then raise$a$, $b$      if not fx.direct and not clinic_finance.allowed('review') then raise$b$,
      $a$      if fx.requested_by = me then raise$a$, $b$      if not fx.direct and fx.requested_by = me then raise$b$,
      $a$'source_fix_' || case p_action when 'approve' then 'approved'$a$, $b$'source_fix_' || case p_action when 'approve' then case when fx.direct then 'direct' else 'approved' end$b$])) v(sig, p) loop
    old := pg_get_functiondef(g.sig::regprocedure); d := old;
    for i in 1 .. array_length(g.p, 1) / 2 loop
      n := (length(d) - length(replace(d, g.p[2 * i - 1], ''))) / length(g.p[2 * i - 1]);
      if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, g.sig, n; end if;
      d := replace(d, g.p[2 * i - 1], g.p[2 * i]);
    end loop;
    execute d;
    insert into clinic_reception.source_direct_saved_defs(sig, def, new_def) values (g.sig, old, pg_get_functiondef(g.sig::regprocedure));
  end loop;
end $patch$;

alter function public.clinic_reception_source_fix(uuid, text, jsonb) rename to source_fix_before_direct;
alter function public.source_fix_before_direct(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.source_fix_before_direct(uuid, text, jsonb) from public, anon, authenticated;
create function public.clinic_reception_source_fix(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- source_direct wrapper
declare me uuid := public.my_admin_id(); p jsonb := coalesce(p_payload, '{}'::jsonb); ws uuid := p_workspace; r jsonb; q jsonb; fee jsonb; fx clinic_reception.source_fixes%rowtype;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if p_action = 'direct_check' then
    if ws is null then select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1; end if;
    perform clinic_reception.access(ws, 'book');
    return jsonb_build_object('direct', clinic_reception.reception_only() and exists (select 1 from clinic_reception.appointments a
      where a.id = nullif(p->>'appointment_id', '')::uuid and a.workspace_id = ws) and clinic_reception.source_direct_ok(nullif(p->>'appointment_id', '')::uuid, me));
  elsif p_action = 'direct_review' then
    if not (public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin') or coalesce(clinic_finance.allowed('review'), false)) then
      raise exception 'المراجعة للمدير المالي أو الإدارة بس' using errcode = '42501'; end if;
    select * into fx from clinic_reception.source_fixes x where x.id = nullif(p->>'id', '')::uuid and x.direct and x.status = 'approved' for update;
    if not found then raise exception 'التصحيح ده مش موجود'; end if;
    if fx.requested_by = me then raise exception 'اللي عمل التصحيح ما يراجعوش' using errcode = '42501'; end if;
    if fx.reviewed_at is null then
      update clinic_reception.source_fixes x set reviewed_by = me, reviewed_at = now(), review_note = left(nullif(btrim(coalesce(p->>'note', '')), ''), 300) where x.id = fx.id;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (fx.workspace_id, me, 'source_fix_direct_reviewed', fx.appointment_id, jsonb_build_object('request', fx.id));
    end if;
    return jsonb_build_object('id', fx.id, 'reviewed', true);
  end if;
  r := clinic_reception.source_fix_before_direct(p_workspace, p_action, p);
  if p_action is distinct from 'request' then return r; end if;
  select * into fx from clinic_reception.source_fixes x where x.id = nullif(r->>'id', '')::uuid;
  if not found or not fx.direct then return r; end if;
  if length(btrim(coalesce(p->>'reason', ''))) < 5 then raise exception 'اكتب إيه الغلطة اللي بتصلّحها' using hint = 'reason'; end if;
  begin
    q := clinic_reception.source_fix_before_direct(fx.workspace_id, 'approve', jsonb_build_object('id', fx.id));
    if q->>'status' is distinct from 'approved' then raise exception 'التصحيح ما اتسجلش — كلّم الحسابات'; end if;
    -- a fee that would move is not corrected here: everything above is undone (this block only) and the row waits for an approval
    select jsonb_build_object('old_fee', sum(z.old_fee), 'new_fee', sum(z.new_fee)) into fee from clinic_reception.source_fix_fees z where z.fix_id = fx.id having count(*) > 0;
    if fee is not null then raise exception 'fee' using errcode = 'SDFEE'; end if;
  exception when sqlstate 'SDFEE' then
    update clinic_reception.source_fixes x set direct = false, fee_before = (fee->>'old_fee')::numeric, fee_after = (fee->>'new_fee')::numeric where x.id = fx.id;
    return r || fee || jsonb_build_object('status', 'pending', 'direct', false);
  end;
  update clinic_reception.source_fixes x set decided_by = null where x.id = fx.id;   -- nobody is named as an approver
  return q || jsonb_build_object('direct', true);
end $$;
revoke all on function public.clinic_reception_source_fix(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_source_fix(uuid, text, jsonb) to authenticated;

alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_source_direct;
revoke all on function clinic_finance.review_inbox_before_source_direct() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- source_direct wrapper
declare r jsonb := clinic_finance.review_inbox_before_source_direct(); me uuid := public.my_admin_id(); y jsonb; n int; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin
    if not (public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin') or coalesce(clinic_finance.allowed('review'), false)) then return r; end if;
    if exists (select 1 from jsonb_array_elements(coalesce(r->'requests', '[]'::jsonb)) e where e->>'source' = 'source_fix') then
      select jsonb_set(r, '{requests}', jsonb_agg(case when x.fee_before is null then e else e || jsonb_build_object('old_fee', x.fee_before, 'new_fee', x.fee_after) end order by o)) into r
        from jsonb_array_elements(r->'requests') with ordinality q(e, o)
        left join clinic_reception.source_fixes x on e->>'source' = 'source_fix' and x.id::text = e->>'id';
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('source', 'source_fix_direct', 'kind', 'source_fix_direct', 'workspace_id', x.workspace_id, 'id', x.id, 'status', 'done',
             'amount', 0, 'from', x.old_source, 'to', x.new_source, 'from_label', clinic_reception.source_fix_label(x.old_source), 'to_label', clinic_reception.source_fix_label(x.new_source),
             'reason', x.reason, 'at', x.decided_at, 'visit_id', x.visit_id, 'visit_no', v.visit_no,
             'by', coalesce(nullif(trim(a.name), ''), 'الاستقبال'), 'mine', x.requested_by = me, 'late', (x.decided_at at time zone 'Africa/Cairo')::date < today,
             'actions', '["reviewed"]'::jsonb, 'note_required', false, 'rpc', 'clinic_reception_source_fix', 'action', 'direct_review') order by x.decided_at), '[]'::jsonb)
      into y from clinic_reception.source_fixes x join public.admins a on a.id = x.requested_by left join clinic_reception.visits v on v.id = x.visit_id
     where x.direct and x.status = 'approved' and x.reviewed_at is null;
    if jsonb_array_length(y) = 0 then return r; end if;
    select count(*) into n from jsonb_array_elements(y) e where not (e->>'mine')::boolean;
    r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || y);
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
