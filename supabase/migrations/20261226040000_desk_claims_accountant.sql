-- An accountant works on the claims that came from the desk (option A of the question on #1782; needs 20261224240000 first).
-- Before: the accountant sees a desk claim but «تحصيل الجهة», «تجهيز مطالبة من المحدد» and «طلب معالجة» are refused, because the claim's maker is whoever
--   pressed «نفّذ», and only the maker or a reviewer passes. A batch the financial manager made of such claims is not shown either.
-- Now, for a claim that came from the desk and in a branch the person sees: whoever has the finance «create» right may collect on it, put it in a batch and ask
--   for a settlement. A batch made only of such claims is shown to them, to open, print and collect on.
-- The same as before: approving a batch or a settlement needs the review right and a second person; sending, returning or cancelling a batch is for its maker or
--   a reviewer; claims on finance invoices; every amount and entry.
-- Rollback: supabase/rollbacks/20261226040000_desk_claims_accountant.rollback.sql (before the rollback of 20261224240000) - live dry-run: tests/desk-claims-accountant-live-rollback.sql
begin;
set local lock_timeout = '5s';
-- >>> body >>>
do $$ begin
  if to_regclass('clinic_finance.desk_claims_saved_defs') is null then raise exception 'طبّق 20261224240000 (مطالبات الاستقبال في مستحقات الجهات) الأول'; end if;
  if to_regprocedure('clinic_finance.desk_claim_team(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- a claim that came from the desk, in a branch this person sees: it belongs to the accounts team, not to whoever pressed «نفّذ»
create function clinic_finance.desk_claim_team(p_claim uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.insurance_claims k where k.id = p_claim and k.desk_claim_id is not null
                    and clinic_finance.branch_visible(clinic_finance.desk_claim_branch(k.desk_claim_id))) $$;
revoke all on function clinic_finance.desk_claim_team(uuid) from public, anon, authenticated;
-- a batch made of such claims only; one invoice of another kind in it and it stays with its maker and the reviewers
create function clinic_finance.desk_batch_team(p_batch uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select bool_and(clinic_finance.desk_claim_team(l.claim_id)) from clinic_finance.entity_claim_batch_lines l where l.batch_id = p_batch), false) $$;
revoke all on function clinic_finance.desk_batch_team(uuid) from public, anon, authenticated;

do $patch$
declare g record; d text; n int;
begin
  for g in select * from (values
    ('public.entity_claim_collect(uuid,numeric,text,text,uuid,uuid)', $a$(c.created_by<>me and not clinic_finance.allowed('review'))$a$, $b$(c.created_by<>me and not clinic_finance.allowed('review') and not clinic_finance.desk_claim_team(c.id))$b$),
    ('public.entity_claim_batch_command(text,jsonb,uuid)', $a$(c.created_by<>me and not clinic_finance.allowed('review'))$a$, $b$(c.created_by<>me and not clinic_finance.allowed('review') and not clinic_finance.desk_claim_team(c.id))$b$),
    ('public.clinic_finance_insurance_action(jsonb,uuid)', $a$(c.created_by<>me and not clinic_finance.allowed('review'))$a$, $b$(c.created_by<>me and not clinic_finance.allowed('review') and not clinic_finance.desk_claim_team(c.id))$b$),
    ('clinic_finance.entity_claims_workspace_before_desk(uuid,date,date,text)', $a$where (clinic_finance.allowed('review') or b.created_by=me) and clinic_finance.in_branches((select i2.branch_id$a$, $b$where (clinic_finance.allowed('review') or b.created_by=me or clinic_finance.desk_batch_team(b.id)) and clinic_finance.in_branches((select i2.branch_id$b$),
    ('public.entity_claim_document(text,uuid)', $a$where b.id=p_id and (b.created_by=public.my_admin_id() or clinic_finance.allowed('review'))$a$, $b$where b.id=p_id and (b.created_by=public.my_admin_id() or clinic_finance.allowed('review') or clinic_finance.desk_batch_team(b.id))$b$)
    ) t(sig, a, b) loop
    if to_regprocedure(g.sig) is null then raise exception 'الدالة % مش موجودة — مفيش حاجة اتطبقت', g.sig; end if;
    d := pg_get_functiondef(g.sig::regprocedure);
    n := (length(d) - length(replace(d, g.a, ''))) / length(g.a);
    if n <> 1 then raise exception 'نقطة التعديل في % اتغيرت (لقيتها % مرة بدل 1) — مفيش حاجة اتطبقت', g.sig, n; end if;
    execute replace(d, g.a, g.b);
  end loop;
end $patch$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
