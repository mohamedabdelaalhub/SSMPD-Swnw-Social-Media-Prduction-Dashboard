-- 2026-12-07 (main chat 7 + the WhatsApp agent chat): per-page handover of Messenger/Instagram DMs to the WhatsApp agent.
-- social_settings key 'agent_messages' = {"sono":bool,"dr_dina":bool}. Seeded FALSE for both pages = zero behaviour change.
-- When a page is true (flipped later by the main chat, with the owner's approval):
--   * its DMs still sync into social_messages (inbox + manual dashboard reply keep working);
--   * the dashboard sends no autopilot reply, runs no booking flow / flow reminders / handoff review for that page;
--   * the comment autopilot of that page answers with «أهلاً بحضرتك 🌷 كلّمنا في الرسايل وهنحجزلك على طول».
-- The logic lives in supabase/functions/meta-comments/agent.mjs. autopilot.comments / autopilot.messages are NOT touched.
-- Idempotent: an existing 'agent_messages' row is never overwritten.
-- Rollback: supabase/rollbacks/20261207700000_social_agent_messages.rollback.sql
begin;

do $$ begin
  if to_regclass('public.social_settings') is null then raise exception 'social_settings غير موجود'; end if;
end $$;

insert into public.social_settings(key, value)
values ('agent_messages', '{"sono":false,"dr_dina":false}'::jsonb)
on conflict (key) do nothing;

commit;
