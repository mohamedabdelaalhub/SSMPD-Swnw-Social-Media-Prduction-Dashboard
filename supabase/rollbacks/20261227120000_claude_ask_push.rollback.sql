-- Rollback of 20261227120000_claude_ask_push: the phones' subscriptions and the notes of what was sent go; no question, answer or other function is touched.
-- Stop the server script (server/ask-push) first.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regclass('modreq.push_devices') is null then raise exception 'الملف ده مش مطبق'; end if; end $$;
drop function public.claude_push_state(text), public.claude_push_save(text, text, text), public.claude_push_remove(text), public.claude_push_here(), modreq.push_result(bigint, int), modreq.push_due(),
  modreq.push_waits(modreq.questions), modreq.push_reminders(uuid), modreq.push_window(boolean, timestamptz), modreq.push_allowed(uuid), modreq.push_set_key(text), modreq.push_everyone(boolean), modreq.push_allow(uuid, boolean);
drop table modreq.push_sends, modreq.push_told, modreq.push_open, modreq.push_devices, modreq.push_accounts, modreq.push_config;
drop function modreq.push_address_ok(text);
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
