-- Exact rollback of 20261219210000_shift_auto_review_actor: the saved shift_auto_review body (audit actor = p_actor again).
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
declare d text;
begin
  if to_regclass('clinic_finance.auto_review_actor_saved') is null then raise exception 'الملف 20261219210000 مش متطبّق'; end if;
  select def into d from clinic_finance.auto_review_actor_saved where name = 'shift_auto_review';
  if d is null then raise exception 'النسخة المحفوظة مش موجودة'; end if;
  execute d;
end $$;
revoke all on function clinic_finance.shift_auto_review(uuid, uuid) from public, anon, authenticated;
drop table clinic_finance.auto_review_actor_saved;
-- <<< rollback <<<
commit;
