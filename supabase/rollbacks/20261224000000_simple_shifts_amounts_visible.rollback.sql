-- Rollback of 20261224000000_simple_shifts_amounts_visible.sql: puts back the exact bodies saved before the patch, and the trigger that turned the blind count on with the switch.
-- No count, shift, hand-in or entry changes. The released screens keep working: without the figures they go back to the count with one recount.
-- Run it while the simple shifts are OFF, and before the rollback of 20261223233000 or of any earlier file it patched.
begin;
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_finance.show_expected_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  for r in select sig, def from clinic_finance.show_expected_saved_defs loop execute r.def; end loop;
end $$;
create function clinic_finance.simple_shifts_blind() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.enabled and not old.enabled then
    new.blind_before := coalesce((select b.enabled from clinic_finance.blind_count_settings b where b.id), false);
    update clinic_finance.blind_count_settings set enabled = true, updated_by = new.updated_by, updated_at = now() where id and not enabled;
  elsif old.enabled and not new.enabled then
    update clinic_finance.blind_count_settings set enabled = new.blind_before, updated_by = new.updated_by, updated_at = now() where id and enabled is distinct from new.blind_before and new.blind_before is not null;
    new.blind_before := null;
  end if;
  return new;
end $$;
revoke all on function clinic_finance.simple_shifts_blind() from public, anon, authenticated;
create trigger simple_shifts_blind before update of enabled on clinic_finance.simple_shift_settings for each row execute function clinic_finance.simple_shifts_blind();
drop function clinic_finance.hand_in_doubt(jsonb, numeric, numeric);
drop function clinic_finance.hand_in_expected(uuid);
drop function clinic_finance.platform_share_next(uuid, numeric);
drop table clinic_finance.show_expected_saved_defs;
notify pgrst, 'reload schema';
commit;
