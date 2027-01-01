-- Rollback of 20261229600000_support_typing: no typing sign. Only signs that end by themselves are lost; questions, requests and messages are not touched.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regclass('modreq.typing') is null then raise exception 'الملف مش مطبق'; end if; end $$;
drop trigger typing_over on modreq.messages;
drop trigger typing_over on modreq.requests;
drop trigger typing_over on modreq.questions;
drop function public.support_typing_now(), modreq.typing_over(), modreq.support_typing(text, bigint, int, text);
drop table modreq.typing;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
