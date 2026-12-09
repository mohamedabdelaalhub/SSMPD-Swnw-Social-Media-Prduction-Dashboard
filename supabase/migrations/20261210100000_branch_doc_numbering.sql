-- Zamzam step 1 / PR 1 — document numbers by branch (owner 2026-12-09: «ZM-INV-2026-000001 تمام جدا»; build order «نفذ وابعتلي»).
-- The two places that number reception documents now ask public.branch_doc_no(<the workspace's branch>, kind) instead of
-- clinic_reception.next_doc_no(kind):
--   * clinic_reception.payment_numbering()                      (trigger on clinic_reception.payments → receipt_no  RC / T-RC)
--   * clinic_reception.invoice_print_before_referrer(ws, visit) (first print of a visit invoice → visits.invoice_no INV / T-INV)
-- Sono stays byte-identical: its workspace's branch is the default branch (or no branch, e.g. the trial workspaces), and for the default
-- branch branch_doc_no simply returns clinic_reception.next_doc_no(kind) — same counter (doc_counters), same text «RC-2026-000204».
-- A workspace of another branch (Zamzam, doc_prefix ZM) gets its own yearly counter in public.branch_doc_counters:
-- «ZM-RC-2026-000001», «ZM-INV-2026-000001» (same pattern: prefix-kind-year-6 digits, new count each year). Receipt / invoice numbers
-- stay globally unique (the existing unique indexes on payments.receipt_no / visits.invoice_no; the prefix can never equal «RC-» / «INV-»).
-- Exact anchor patches with a count check; the previous bodies are saved for the rollback. No other line changes.
-- Rollback: supabase/rollbacks/20261210100000_branch_doc_numbering.rollback.sql — live dry-run: tests/branch-doc-numbering-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.branch_numbering_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.branch_doc_no(uuid,text)') is null or to_regprocedure('clinic_reception.payment_numbering()') is null
     or to_regprocedure('clinic_reception.invoice_print_before_referrer(uuid,uuid)') is null or to_regprocedure('clinic_reception.next_doc_no(text)') is null
  then raise exception 'مكونات الترقيم أو الفروع مش موجودة'; end if;
end $$;

create table clinic_reception.branch_numbering_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.branch_numbering_saved_defs enable row level security;
revoke all on clinic_reception.branch_numbering_saved_defs from public, anon, authenticated;
insert into clinic_reception.branch_numbering_saved_defs(name, def) values
  ('payment_numbering', pg_get_functiondef('clinic_reception.payment_numbering()'::regprocedure)),
  ('invoice_print_before_referrer', pg_get_functiondef('clinic_reception.invoice_print_before_referrer(uuid,uuid)'::regprocedure));

do $$
declare d text; n int;
  a1 text := $a$new.receipt_no := clinic_reception.next_doc_no(case when live then 'RC' else 'T-RC' end);$a$;
  b1 text := $b$new.receipt_no := public.branch_doc_no((select w.branch_id from clinic_reception.workspaces w where w.id = new.workspace_id), case when live then 'RC' else 'T-RC' end);$b$;
  a2 text := $a$invoice_no = clinic_reception.next_doc_no(case when live then 'INV' else 'T-INV' end)$a$;
  b2 text := $b$invoice_no = public.branch_doc_no((select w.branch_id from clinic_reception.workspaces w where w.id = p_workspace), case when live then 'INV' else 'T-INV' end)$b$;
begin
  d := pg_get_functiondef('clinic_reception.payment_numbering()'::regprocedure);
  n := (length(d) - length(replace(d, a1, ''))) / length(a1);
  if n <> 1 then raise exception 'نقطة التعديل في payment_numbering اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a1, b1);
  d := pg_get_functiondef('clinic_reception.invoice_print_before_referrer(uuid,uuid)'::regprocedure);
  n := (length(d) - length(replace(d, a2, ''))) / length(a2);
  if n <> 1 then raise exception 'نقطة التعديل في invoice_print_before_referrer اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a2, b2);
end $$;
notify pgrst, 'reload schema';

commit;
