-- A never-collected drawer could not be closed at 0 (live 2026-12-19, a reception cashier opened at 0 with zero visits).
-- clinic_finance.shift_auto_review (20261218150000) closes a collection shift by itself when it is submitted at count 0 with no difference.
-- It writes `insert into clinic_finance.audit(actor, …) values (p_actor, …)`. p_actor is the last receiver of a handover, so it is NULL for a
-- shift that never handed anything, and audit.actor is NOT NULL (20261017003349). The whole end_shift(0) / clinic_finance_end_empty
-- therefore failed with «null value in column "actor" of relation "audit"».
-- Change (one anchored in-place patch of shift_auto_review; the old body is saved for the exact rollback):
--   the audit actor becomes coalesce(p_actor, public.my_admin_id(), s.cashier_id), i.e. the receiver, else the person closing, else the
--   cashier. reviewed_by is unchanged (it stays NULL when nobody received, as designed); nothing else changes.
-- Rollback: supabase/rollbacks/20261219210000_shift_auto_review_actor.rollback.sql — live dry-run: tests/shift-auto-review-actor-live-rollback.sql
begin;
-- >>> body (copied verbatim into tests/shift-auto-review-actor-live-rollback.sql) >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.shift_auto_review(uuid,uuid)') is null or to_regclass('clinic_finance.shift_auto_review_zero_saved') is null then
    raise exception 'طبّق 20261218150000 الأول'; end if;
  if to_regclass('clinic_finance.auto_review_actor_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.auto_review_actor_saved(name text primary key, def text not null);
alter table clinic_finance.auto_review_actor_saved enable row level security;
revoke all on clinic_finance.auto_review_actor_saved from public, anon, authenticated;

do $$
declare d text; n int;
  a constant text := $a$values (p_actor, 'shift_reviewed', s.id,$a$;
  b constant text := $b$values (coalesce(p_actor, public.my_admin_id(), s.cashier_id), 'shift_reviewed', s.id,$b$;
begin
  d := pg_get_functiondef('clinic_finance.shift_auto_review(uuid,uuid)'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في shift_auto_review اتغيّرت (% مرة، md5 %)', n, md5(d); end if;
  insert into clinic_finance.auto_review_actor_saved values ('shift_auto_review', d);
  execute replace(d, a, b);
end $$;
revoke all on function clinic_finance.shift_auto_review(uuid, uuid) from public, anon, authenticated;
-- system-supervisor write wall (#1605): the new table gets the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
