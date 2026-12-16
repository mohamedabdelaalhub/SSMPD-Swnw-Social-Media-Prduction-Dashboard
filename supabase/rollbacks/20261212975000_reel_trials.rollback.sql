-- Rollback for 20261212975000_reel_trials.sql: drops only what it added (the trial rows and the setting go with it).
begin;
drop function if exists public.set_reel_trials_enabled(boolean);
drop function if exists public.reel_trials_overview();
drop function if exists public.reel_trials_report();
drop function if exists public.measure_reel_trials();
drop function if exists public.reel_trial_baseline(text, timestamptz);
drop function if exists public.claim_reel_trial(uuid);
drop table if exists public.reel_trials;
delete from public.social_settings where key = 'reel_trials';
notify pgrst, 'reload schema';
commit;
