-- 20261219390000 — «للمراجعة النهاردة» (orange button), finance batch 3 (pricing). Owner standing rule 2026-12-19 (typed in the main chat,
-- relayed by Main 10): «الاورنج انا عايز اي طلب يتعمل يوصل للي المفروض يعتمده في الزرار الاورنج». Four more requests that wait for an approver
-- are added to the «requests» group, each decided by its EXISTING RPC (no new write path), visible only to the people that RPC lets decide:
--   price_list     — clinic_prices.lists pending (not deleted)            → price_lists_command('review', {id, decision active|rejected, review_note});
--                    public.can_approve_contracts() (super / FM) — single approver by design (20261123080000), so never «mine»
--   custom_package — clinic_reception.custom_package_requests pending, live workspaces the caller can open
--                    → clinic_reception_custom_package(ws, 'review', {id, approve, note}); custom_package_approver() (super / GM / FM)
--   line_relief    — clinic_reception.line_reliefs pending, live workspaces → clinic_reception_line_relief(ws, 'decide', {id, approve, note,
--                    confirm_ref}); discount: line_relief_can_approve(percent); waiver: the doctor himself or the super admin (who must give
--                    the doctor's confirmation reference, 5+ characters — confirm_ref_required)
--   waiver_term    — clinic_finance.doctor_fee_waiver_terms pending → clinic_reception_line_relief(live ws, 'term_decide', {id, approve, note});
--                    line_relief_finance(true) (super / GM / FM)
-- mine = the maker (maker ≠ checker in custom_package / line_relief / waiver_term) → no buttons, not counted. approve_blocked = the RPC would
-- refuse approval (import batches still in draft, an overlapping active center list, a line executed / cancelled / discounted) → only «رفض».
-- Each part sits in its own begin … exception block. Wrapper by rename (old body → clinic_finance.review_inbox_before_fin3, still called
-- first) + one read-only helper (clinic_finance.inbox3_relief_block). Read-only; no data touched.
-- Rollback: supabase/rollbacks/20261219390000_inbox_finance_3.rollback.sql — Live dry-run: tests/inbox-finance-3-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.review_inbox_before_fin3()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null then raise exception 'طبّق «للمراجعة النهاردة» الأول'; end if;
end $$;
-- >>> body >>>
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_fin3;
revoke all on function clinic_finance.review_inbox_before_fin3() from public, anon, authenticated;

-- the reception's own «why approval would be refused» for one line, never raising (a helper missing on a database → null)
create function clinic_finance.inbox3_relief_block(p_order uuid, p_waiver boolean) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare t text;
begin
  begin
    if p_waiver then execute 'select clinic_reception.line_relief_waiver_block($1)' into t using p_order;
    else execute 'select clinic_reception.line_relief_block($1)' into t using p_order; end if;
  exception when others then t := null; end;
  return t;
end $$;
revoke all on function clinic_finance.inbox3_relief_block(uuid, boolean) from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_finance_3 wrapper
declare r jsonb := clinic_finance.review_inbox_before_fin3(); me uuid := public.my_admin_id();
  sup boolean := false; ok boolean; part jsonb := '[]'::jsonb; x jsonb; n int; live uuid; wsx uuid; acc uuid[] := '{}';
  super boolean := public.has_role('super_admin');
  today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin execute 'select public.is_supervisor()' into sup; exception when others then sup := false; end;
  if coalesce(sup, false) then return r; end if;
  select w.id into live from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  -- price lists (single approver)
  begin
    ok := false; execute 'select public.can_approve_contracts()' into ok;
    if coalesce(ok, false) then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'price_list', 'kind', l.list_kind, 'id', l.id,
               'amount', null, 'name', l.name, 'version', l.version, 'entity', ce.name, 'contract', l.contract_id is not null,
               'valid_from', l.valid_from, 'valid_to', l.valid_to, 'items', (select count(*) from clinic_prices.items i where i.list_id = l.id),
               'reason', nullif(l.notes, ''),
               'at', coalesce((select max(a.created_at) from clinic_prices.audit a where a.list_id = l.id and a.action = 'submit'), l.created_at),
               'by', (select a.name from public.admins a where a.id = l.created_by), 'mine', false,
               'approve_blocked', case
                 when exists (select 1 from clinic_prices.batches b where b.list_id = l.id and b.status = 'draft')
                   then 'دفعات استيراد لسه مسودة — ضمها أو استبعدها من شاشة اللائحة الأول'
                 when l.list_kind = 'center' and l.contract_id is null and exists (select 1 from clinic_prices.lists o where o.id <> l.id and o.status = 'active'
                        and o.deleted_at is null and o.list_kind = 'center' and o.contract_id is null
                        and daterange(o.valid_from, o.valid_to, '[]') && daterange(l.valid_from, l.valid_to, '[]'))
                   then 'فترة اللائحة تتداخل مع لائحة مركز معتمدة — ارفضها أو عدّل الفترة' end,
               'note_required', true, 'rpc', 'price_lists_command', 'action', 'review') order by l.created_at), '[]'::jsonb)
        into x
        from clinic_prices.lists l
        left join public.contracting_entity_contracts cc on cc.id = l.contract_id
        left join public.contracting_entities ce on ce.id = cc.entity_id
       where l.status = 'pending' and l.deleted_at is null;
      part := part || x;
    end if;
  exception when others then null; end;
  -- custom packages (live workspaces the caller can open)
  begin
    if clinic_reception.custom_package_approver() then
      for wsx in select distinct q.workspace_id from clinic_reception.custom_package_requests q
                  join clinic_reception.workspaces w on w.id = q.workspace_id and w.mode = 'live' where q.status = 'pending' loop
        begin perform clinic_reception.access(wsx, 'view'); acc := acc || wsx; exception when others then null; end;
      end loop;
      select coalesce(jsonb_agg(jsonb_build_object('source', 'custom_package', 'kind', 'custom_package', 'id', q.id, 'workspace_id', q.workspace_id,
               'amount', round(q.price_per_visit * q.visits * (1 - q.upfront_discount / 100), 2), 'service', sv.name, 'doctor', pv.name, 'file_no', pa.file_no,
               'visits', q.visits, 'price_per_visit', q.price_per_visit, 'list_price', q.list_price,
               'off_percent', round(100 - 100 * q.price_per_visit / q.list_price, 1), 'first_percent', q.first_percent,
               'upfront_discount', q.upfront_discount, 'validity_days', q.validity_days, 'reason', nullif(q.note, ''),
               'at', q.requested_at, 'by', (select a.name from public.admins a where a.id = q.requested_by), 'mine', q.requested_by = me,
               'approve_blocked', null, 'note_required', true, 'rpc', 'clinic_reception_custom_package', 'action', 'review') order by q.requested_at), '[]'::jsonb)
        into x
        from clinic_reception.custom_package_requests q
        left join clinic_reception.patients pa on pa.id = q.patient_id
        left join clinic_reception.providers pv on pv.id = q.provider_id left join clinic_reception.services sv on sv.id = q.service_id
       where q.status = 'pending' and q.workspace_id = any(acc);
      part := part || x;
    end if;
  exception when others then null; end;
  -- exceptional discount / doctor waiver on a line (live workspaces)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'line_relief', 'kind', rr.kind, 'id', rr.id, 'workspace_id', rr.workspace_id,
             'amount', rr.amount, 'percent', rr.percent, 'gross', rr.gross,
             'service', coalesce(oo.snapshot->>'name', sv.name), 'doctor', (select pr.name from clinic_reception.providers pr where pr.id = rr.provider_id),
             'file_no', pa.file_no, 'reason', rr.reason,
             'at', rr.created_at, 'by', (select a.name from public.admins a where a.id = rr.created_by), 'mine', rr.created_by = me,
             'confirm_ref_required', rr.kind = 'waiver' and not clinic_reception.line_relief_is_doctor(rr.provider_id),
             'approve_blocked', clinic_finance.inbox3_relief_block(rr.order_id, rr.kind = 'waiver'),
             'note_required', true, 'rpc', 'clinic_reception_line_relief', 'action', 'decide') order by rr.created_at), '[]'::jsonb)
      into x
      from clinic_reception.line_reliefs rr
      join clinic_reception.workspaces w on w.id = rr.workspace_id and w.mode = 'live'
      left join clinic_reception.orders oo on oo.id = rr.order_id
      left join clinic_reception.services sv on sv.id = oo.service_id
      left join clinic_reception.visits v on v.id = oo.visit_id left join clinic_reception.patients pa on pa.id = v.patient_id
     where rr.status = 'pending'
       and ((rr.kind = 'discount' and clinic_reception.line_relief_can_approve(rr.percent))
         or (rr.kind = 'waiver' and (clinic_reception.line_relief_is_doctor(rr.provider_id) or super)));
    part := part || x;
  exception when others then null; end;
  -- permanent waiver terms in a doctor contract (decided against the live workspace)
  begin
    if live is not null and clinic_reception.line_relief_finance(true) then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'waiver_term', 'kind', 'waiver_term', 'id', t.id, 'workspace_id', live,
               'amount', null, 'doctor', coalesce((select pr.name from clinic_reception.providers pr where pr.doctor_key = t.doctor_key order by pr.active desc limit 1), c.doctor_name),
               'service', coalesce((select s.name from clinic_reception.services s where s.workspace_id = live and s.code = t.service_code limit 1), t.service_code),
               'valid_from', t.valid_from, 'reason', t.reason,
               'at', t.created_at, 'by', (select a.name from public.admins a where a.id = t.created_by), 'mine', t.created_by = me,
               'approve_blocked', null, 'note_required', true, 'rpc', 'clinic_reception_line_relief', 'action', 'term_decide') order by t.created_at), '[]'::jsonb)
        into x
        from clinic_finance.doctor_fee_waiver_terms t left join clinic_finance.doctor_contracts c on c.id = t.contract_id
       where t.status = 'pending';
      part := part || x;
    end if;
  exception when others then null; end;
  if jsonb_array_length(part) = 0 then return r; end if;
  select count(*) into n from jsonb_array_elements(part) e where not coalesce((e->>'mine')::boolean, false);
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part);
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< body <<<
commit;
