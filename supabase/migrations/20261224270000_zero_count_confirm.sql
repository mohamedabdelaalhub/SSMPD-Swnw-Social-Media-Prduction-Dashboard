-- A count of 0 is not saved while the book still holds cash, unless the person says the safe is empty (main chat, 2026-12-24; draft, applied only with
-- the owner's word).
-- Fault: the count boxes start at 0. Saving them untouched closed the main safe with «counted 0» and turned its whole book into a shortage, unasked.
-- Now, when every box is 0 and the book is above 0, the close is refused (hint 'zero_count') and the shift stays open, unless:
--   * the screen sends empty_confirmed = true (inside p_counts for clinic_finance_close_shift / clinic_finance_main_count; in the payload elsewhere), or
--   * a screen that does not know the flag: the note says «الخزنة فاضية» (a safe), or gives a reason of 5+ letters (a drawer: the owner's rule of
--     2026-11-25 «التسليم بصفر», until now asked by one screen only).
--   Either way: audit 'zero_count_confirmed' with the book figure, the note and which of the two it was. A difference still opens its case as today.
-- Covered: the main count, the custody take, the plain close, the reception close, the end of shift to the main safe. Not changed: the hand-over to
-- the intermediate safe (already needs a reason), «سلّمت الفلوس» (already asks for a second count), «استلمت 0» (its own button), the visible
-- expected amount. No data is touched. In-place anchored patches (old bodies saved).
-- Rollback: supabase/rollbacks/20261224270000_zero_count_confirm.rollback.sql — live dry-run: tests/zero-count-confirm-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.zero_count_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.carries_cash(uuid)') is null or to_regprocedure('clinic_finance.shift_in_transit(uuid)') is null
     or to_regprocedure('clinic_finance.shift_available(uuid)') is null then raise exception 'طبّق رصيد الخزنة الحي (20261223236000) الأول'; end if;
end $$;

-- a count that adds up to 0 while the book still holds cash. Nothing to say when: the count is not 0, the shift is not open (a replay), the book is
-- empty, or the caller is not the one who may close it (the function itself refuses him; no figure is told here).
create function clinic_finance.zero_count_check(p_shift uuid, p_counts jsonb, p_confirmed boolean, p_note text) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); z record; safe boolean; held numeric; why text := btrim(coalesce(p_note, '')); how text;
begin
  if jsonb_typeof(p_counts) is distinct from 'object' or p_counts = '{}'::jsonb
     or exists (select 1 from jsonb_each_text(p_counts) q where q.value is null or q.value !~ '^0{1,7}$') then return; end if;
  select x.id, x.register_id, x.cashier_id, x.is_main into z from clinic_finance.shifts x where x.id = p_shift and x.status = 'open' and x.ended_at is null;
  if not found or me is null or (z.cashier_id is distinct from me and not (coalesce(z.is_main, false) and clinic_finance.main_custodian())) then return; end if;
  perform clinic_finance.lock_day();
  safe := clinic_finance.carries_cash(z.register_id);
  held := case when safe then clinic_finance.treasury_balance(z.register_id) - clinic_finance.shift_in_transit(z.id) else clinic_finance.shift_available(z.id) end;
  if coalesce(held, 0) <= 0 then return; end if;
  -- the flag of the new screens; else, on a screen that does not know it: a safe needs the words themselves, a drawer keeps the owner's rule of
  -- 2026-11-25 (0 with a written reason)
  how := case when p_confirmed then 'flag'
              when safe and why ~ '(^|\s)(الخزنة|الخزينة)\s+(فاضية|فارغة)' then 'note'
              when not safe and length(why) >= 5 then 'note' end;
  if how is null then
    if safe then
      raise exception 'العدّ اتكتب 0، والدفتر فيه % ج.م. لو فيها فلوس: عدّوها واكتبوا عدد الورق. لو فاضية فعلًا: اكتبوا في الملاحظة «الخزنة فاضية» واحفظوا تاني', trim_scale(held)
        using hint = 'zero_count', detail = trim_scale(held)::text; end if;
    raise exception 'العدّ اتكتب 0، والدرج لسه عليه فلوس في الدفتر. لو فيه فلوس: عدّها واكتب عدد الورق. لو فاضي فعلًا: اكتب السبب في الملاحظة (5 حروف على الأقل) واحفظ تاني'
      using hint = 'zero_count'; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'zero_count_confirmed', z.id,
    jsonb_build_object('book', held, 'by', how, 'note', left(why, 500), 'safe', safe));
end $$;
revoke all on function clinic_finance.zero_count_check(uuid, jsonb, boolean, text) from public, anon, authenticated;

create table clinic_finance.zero_count_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.zero_count_saved_defs enable row level security;
revoke all on clinic_finance.zero_count_saved_defs from public, anon, authenticated;
do $$
declare x record; d text; n int;
begin
  for x in select * from (values
    -- «جرد الخزينة الرئيسية» (clinic_finance_main_count) and «جرد وإغلاق» close through this one; the flag travels inside the counts and is taken out here
    ('public.clinic_finance_close_shift(uuid,jsonb,text)', $a$  return clinic_finance.close_shift_before_cash_guard(p_shift, p_counts, p_note);$a$,
     $b$  if jsonb_typeof(p_counts) = 'object' then
    perform clinic_finance.zero_count_check(p_shift, p_counts - 'empty_confirmed', coalesce(p_counts->>'empty_confirmed' = 'true', false), p_note);
    p_counts := p_counts - 'empty_confirmed';
  end if;
  return clinic_finance.close_shift_before_cash_guard(p_shift, p_counts, p_note);$b$),
    ('public.clinic_booking_shift(text,jsonb,uuid)', $a$ v:=(p_payload->>'shift_id')::uuid;perform clinic_finance.check_shift(v);$a$,
     $b$ v:=(p_payload->>'shift_id')::uuid;perform clinic_finance.zero_count_check(v, p_payload->'counts', coalesce(p_payload->>'empty_confirmed' = 'true', false), p_payload->>'note');perform clinic_finance.check_shift(v);$b$),
    ('clinic_finance.treasury_command_before_receipt(text,jsonb,uuid)', $a$  v := clinic_finance.treasury_command_before_counts(p_action, p, p_token);$a$,
     $b$  if p_action = 'end_shift' and jsonb_typeof(p) = 'object' then
    perform clinic_finance.zero_count_check(nullif(p->>'shift_id', '')::uuid, p->'counts', coalesce(p->>'empty_confirmed' = 'true', false), p->>'note'); end if;
  v := clinic_finance.treasury_command_before_counts(p_action, p, p_token);$b$),
    ('clinic_finance.main_custody_before_receipt(text,jsonb,uuid)', $a$    v_expected := clinic_finance.shift_cash(s.id);
    update clinic_finance.shifts set counted = total$a$,
     $b$    perform clinic_finance.zero_count_check(s.id, p->'counts', coalesce(p->>'empty_confirmed' = 'true', false), p->>'note');
    v_expected := clinic_finance.shift_cash(s.id);
    update clinic_finance.shifts set counted = total$b$)) t(f, a, b) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % مش موجودة', x.f; end if;
    d := pg_get_functiondef(x.f::regprocedure);
    n := (length(d) - length(replace(d, x.a, ''))) / length(x.a);
    if n <> 1 then raise exception 'نقطة الربط في % موجودة % مرة — النسخة الحية اتغيّرت (md5 %)', x.f, n, md5(d); end if;
    insert into clinic_finance.zero_count_saved_defs values (x.f, d);
    execute replace(d, x.a, x.b);
  end loop;
end $$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
