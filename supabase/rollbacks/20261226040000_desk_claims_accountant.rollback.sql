-- Back from 20261226040000_desk_claims_accountant. Run it before the rollback of 20261224240000.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $$ begin
  if to_regprocedure('clinic_finance.desk_claim_team(uuid)') is null then raise exception 'الملف مش متطبق'; end if;
end $$;
do $patch$
declare g record; d text; n int;
begin
  for g in select * from (values
    ('public.entity_claim_collect(uuid,numeric,text,text,uuid,uuid)', $a$(c.created_by<>me and not clinic_finance.allowed('review') and not clinic_finance.desk_claim_team(c.id))$a$, $b$(c.created_by<>me and not clinic_finance.allowed('review'))$b$),
    ('public.entity_claim_batch_command(text,jsonb,uuid)', $a$(c.created_by<>me and not clinic_finance.allowed('review') and not clinic_finance.desk_claim_team(c.id))$a$, $b$(c.created_by<>me and not clinic_finance.allowed('review'))$b$),
    ('public.clinic_finance_insurance_action(jsonb,uuid)', $a$(c.created_by<>me and not clinic_finance.allowed('review') and not clinic_finance.desk_claim_team(c.id))$a$, $b$(c.created_by<>me and not clinic_finance.allowed('review'))$b$),
    ('clinic_finance.entity_claims_workspace_before_desk(uuid,date,date,text)', $a$where (clinic_finance.allowed('review') or b.created_by=me or clinic_finance.desk_batch_team(b.id)) and clinic_finance.in_branches((select i2.branch_id$a$, $b$where (clinic_finance.allowed('review') or b.created_by=me) and clinic_finance.in_branches((select i2.branch_id$b$),
    ('public.entity_claim_document(text,uuid)', $a$where b.id=p_id and (b.created_by=public.my_admin_id() or clinic_finance.allowed('review') or clinic_finance.desk_batch_team(b.id))$a$, $b$where b.id=p_id and (b.created_by=public.my_admin_id() or clinic_finance.allowed('review'))$b$)
    ) t(sig, a, b) loop
    if to_regprocedure(g.sig) is null then raise exception 'الدالة % مش موجودة — مفيش حاجة اتطبقت', g.sig; end if;
    d := pg_get_functiondef(g.sig::regprocedure);
    n := (length(d) - length(replace(d, g.a, ''))) / length(g.a);
    if n <> 1 then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل 1) — مفيش حاجة اتطبقت', g.sig, n; end if;
    execute replace(d, g.a, g.b);
  end loop;
end $patch$;
drop function clinic_finance.desk_batch_team(uuid);
drop function clinic_finance.desk_claim_team(uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
