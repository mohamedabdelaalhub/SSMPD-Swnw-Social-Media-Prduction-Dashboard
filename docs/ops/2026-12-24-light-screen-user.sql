-- ONE user on the light reception screen (after 20261223290000, 20261223300000 and 20261223340000 are applied and the page is released).
-- Needs the owner's words with the name. Put the account id of the named employee below; names stay out of this file.
-- Back for that user at any time: his own button «ارجع للشاشة القديمة», or the last line here.
begin;
set local lock_timeout = '3s';
insert into clinic_reception.light_screen_users(admin_id, note)
  select a.id, 'أول مستخدم للتجربة' from public.admins a where a.id = '00000000-0000-0000-0000-000000000000'::uuid /* ← account id */ and a.active;
do $$ begin if (select count(*) from clinic_reception.light_screen_users where is_on) <> 1 then raise exception 'لازم موظف واحد بس — راجع رقم الحساب'; end if; end $$;
commit;
-- off for everyone at once: update clinic_reception.light_screen_users set is_on = false;
-- the day it opens for everyone (separate words from the owner; the trial line goes, nothing else moves): update clinic_reception.light_screen_all set is_on = true, changed_at = now() where id;
-- and back: the same line with false.
