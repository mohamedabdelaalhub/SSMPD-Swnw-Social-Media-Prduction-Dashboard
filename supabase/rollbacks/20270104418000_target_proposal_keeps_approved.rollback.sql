-- Rollback of 20270104418000_target_proposal_keeps_approved. The old index allows one row for both: a proposal waiting beside an approved target is refused
-- (the approved one stays), as the owner would have to decide it first.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
update public.report_targets p set status = 'rejected', note = left(p.note || ' (رجوع التحديث)', 300) from public.report_targets a
 where p.status = 'pending' and a.status = 'approved' and a.metric = p.metric and a.period = p.period and a.month is not distinct from p.month and a.branch_id is not distinct from p.branch_id
   and a.admin_id is not distinct from p.admin_id and a.role is not distinct from p.role and a.campaign_code is not distinct from p.campaign_code;
drop index public.report_targets_uq;
create unique index report_targets_uq on public.report_targets (coalesce(month, '0001-01-01'::date), coalesce(branch_id::text, ''), coalesce(admin_id::text, ''), coalesce(role, ''), metric, coalesce(campaign_code, ''), period) where status <> 'rejected';
-- grant-decision: public.report_targets_admin
do $patch$ declare d text := pg_get_functiondef('public.report_targets_admin(text,jsonb)'::regprocedure); e record; h text; begin
  if md5(d) not in ('24bf6f3ff5fb8332a40bcff6621c3f2f', '7afd1fa0c622895282392cdb559a3d7b') then raise exception 'نص الدالة public.report_targets_admin على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  for e in select * from (values
      ($a$    if not v_appr then raise exception 'الموافقة على التارجت للمالك بس'; end if;
    if p_action = 'approve' then
      update public.report_targets o set status = 'rejected', note = left(o.note || ' (اتستبدل)', 300) from public.report_targets n
       where n.id = (p_payload->>'id')::uuid and n.status = 'pending' and o.status = 'approved' and o.metric = n.metric and o.period = n.period
         and o.month is not distinct from n.month and o.branch_id is not distinct from n.branch_id and o.admin_id is not distinct from n.admin_id
         and o.role is not distinct from n.role and o.campaign_code is not distinct from n.campaign_code;
    end if;
$a$, $b$    if not v_appr then raise exception 'الموافقة على التارجت للمالك بس'; end if;
$b$),
      ($a$v_me, coalesce(case when jsonb_array_length(v_before) = 1 then v_before->0 else v_before end, '{}'::jsonb), p_payload);$a$, $b$v_me, coalesce(v_before, '{}'::jsonb), p_payload);$b$),
      ($a$where id in (select (e->>'id')::uuid from jsonb_array_elements(v_before) e);$a$, $b$where id = (v_before->>'id')::uuid;$b$),
      ($a$coalesce(v_campaign, '') and (t.status = 'pending' or t.status = 'approved' and v_appr) and t.period = v_period;$a$, $b$coalesce(v_campaign, '') and t.status <> 'rejected' and t.period = v_period;$b$),
      ($a$    -- a proposal replaces a waiting proposal only; the approved target stays in force until the owner approves another (20270104418000)
    select jsonb_agg(to_jsonb(t) order by t.status) into v_before from public.report_targets t
$a$, $b$    select to_jsonb(t) into v_before from public.report_targets t
$b$)) x(a, b) loop
    if (length(d) - length(replace(d, e.a, ''))) <> length(e.a) then raise exception 'سطر التعديل غير موجود مرة واحدة — لم يُرجَع أي شيء'; end if;
    d := replace(d, e.a, e.b);
  end loop;
  execute d;
  h := md5(pg_get_functiondef('public.report_targets_admin(text,jsonb)'::regprocedure));
  if h not in ('6f4fc0438613d87d695201ed09fb4078', 'fd2ac975709a4ada09d5d9d206aac7eb') then raise exception 'نص الدالة بعد التعديل مختلف عن المتوقع (%) — لم يُرجَع أي شيء', h; end if;
end $patch$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
