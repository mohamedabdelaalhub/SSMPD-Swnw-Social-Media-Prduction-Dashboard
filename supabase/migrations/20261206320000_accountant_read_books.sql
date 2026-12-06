-- «افتح للمحاسب عرض الدفاتر» (owner 2026-12-06, relayed by main chat 7). The accountant SEES — no approval, no writing:
--   «القيود وميزان المراجعة» (trial balance + journal + entry origin), «القوائم المالية», «تحصيل ماسا», «صافي القديم (ماسا)»,
--   «مصروفات الورديات». Financial manager only, unchanged: «الأرصدة والتصحيحات», «الشجرة المحاسبية», «الإعدادات والإقفال»,
--   «سجل المراجعة», «حسابات التحويل».
-- Server (reads only; every write / approval keeps its check):
--   clinic_finance.can_view_books() = can review, or an accountant with finance view access (clinic_finance.allowed('view'));
--   clinic_finance.require_books() raises 42501 otherwise.
--   snapshot_base: 'accounts' / 'trial' / 'entries' follow can_view_books() (were reviewer only); 'audit' stays reviewer;
--     a new key 'can_view_books' tells the screen.
--   advance_snapshot_base: 'finance_accounts' + 'financial_reports' follow can_view_books(); 'manual_batches' stays reviewer.
--   public.clinic_finance_reports + public.clinic_finance_entry_origin + clinic_finance.statement_origin_base (called by entry_origin
--     for every non-voucher entry): require_books() instead of require_access('review').
--   Masa (already readable with finance view): the two NAME/CLASSIFY writes (clinic_finance_masa_payments name_cashier/name_safe
--     + its 'admins' picker, clinic_finance_masa_net classify) move from allowed('update') to allowed('review'), so an accountant
--     with an «update» module grant can read the tabs but not change them («يشوف بس»). FM / GM / super admin keep them.
--   «مصروفات الورديات» list was already finance view; its review / set_limits stay review.
-- Every patch replaces one anchor that must appear exactly once in the live body; old bodies are saved for the rollback.
-- Rollback: supabase/rollbacks/20261206320000_accountant_read_books.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.can_view_books()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.snapshot_base(date,date,integer)') is null or to_regprocedure('clinic_finance.advance_snapshot_base(date,date,integer)') is null
     or to_regprocedure('public.clinic_finance_reports(date,date)') is null or to_regprocedure('public.clinic_finance_entry_origin(uuid)') is null
     or to_regprocedure('clinic_finance.statement_origin_base(uuid)') is null
     or to_regprocedure('public.clinic_finance_masa_payments(text,jsonb)') is null or to_regprocedure('public.clinic_finance_masa_net(text,jsonb)') is null then
    raise exception 'دوال الدفاتر المتوقعة مش موجودة'; end if;
end $$;

create function clinic_finance.can_view_books() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.allowed('review') or (public.has_role('accountant') and clinic_finance.allowed('view'));
$$;
revoke all on function clinic_finance.can_view_books() from public, anon, authenticated;

create function clinic_finance.require_books() returns uuid
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if not clinic_finance.can_view_books() then raise exception 'عرض الدفاتر للمحاسب والمدير المالي بس' using errcode = '42501'; end if;
  return public.my_admin_id();
end $$;
revoke all on function clinic_finance.require_books() from public, anon, authenticated;

create table clinic_finance.books_saved_defs(name text primary key, def text not null);
revoke all on clinic_finance.books_saved_defs from public, anon, authenticated;

do $$
declare
  def text;
  -- [function, anchor, replacement]
  p text[][] := array[
    ['clinic_finance.snapshot_base(date,date,integer)', $a$'can_review',reviewer,$a$, $a$'can_review',reviewer,'can_view_books',clinic_finance.can_view_books(),$a$],
    ['clinic_finance.snapshot_base(date,date,integer)', $a$'accounts',case when reviewer then$a$, $a$'accounts',case when clinic_finance.can_view_books() then$a$],
    ['clinic_finance.snapshot_base(date,date,integer)', $a$'trial',case when reviewer then$a$, $a$'trial',case when clinic_finance.can_view_books() then$a$],
    ['clinic_finance.snapshot_base(date,date,integer)', $a$'entries',case when reviewer then$a$, $a$'entries',case when clinic_finance.can_view_books() then$a$],
    ['public.clinic_finance_reports(date,date)', $a$clinic_finance.require_access('review')$a$, $a$clinic_finance.require_books()$a$],
    ['public.clinic_finance_entry_origin(uuid)', $a$perform clinic_finance.require_access('review');$a$, $a$perform clinic_finance.require_books();$a$],
    ['clinic_finance.statement_origin_base(uuid)', $a$perform clinic_finance.require_access('review');$a$, $a$perform clinic_finance.require_books();$a$],
    ['public.clinic_finance_masa_net(text,jsonb)', $a$clinic_finance.allowed('update')$a$, $a$clinic_finance.allowed('review')$a$]];
  f text; prev text := '';
begin
  for i in 1 .. array_length(p, 1) loop
    f := p[i][1];
    if f <> prev then
      if prev <> '' then execute def; end if;
      def := pg_get_functiondef(f::regprocedure);
      insert into clinic_finance.books_saved_defs values (f, def);
      prev := f;
    end if;
    if (length(def) - length(replace(def, p[i][2], ''))) / length(p[i][2]) <> 1 then
      raise exception 'نقطة الربط % في % مش موجودة مرة واحدة (md5 %)', p[i][2], f, md5(def); end if;
    def := replace(def, p[i][2], p[i][3]);
  end loop;
  execute def;

  -- masa payments: the two writes and the 'admins' picker (both anchors are the same text — exactly 2 expected)
  f := 'public.clinic_finance_masa_payments(text,jsonb)';
  def := pg_get_functiondef(f::regprocedure);
  insert into clinic_finance.books_saved_defs values (f, def);
  if (length(def) - length(replace(def, $a$clinic_finance.allowed('update')$a$, ''))) / length($a$clinic_finance.allowed('update')$a$) <> 2 then
    raise exception 'نقاط الربط في % مش مرتين (md5 %)', f, md5(def); end if;
  execute replace(def, $a$clinic_finance.allowed('update')$a$, $a$clinic_finance.allowed('review')$a$);

  -- advance snapshot: small body, saved and redefined (manual batches stay reviewer, reports for book viewers)
  f := 'clinic_finance.advance_snapshot_base(date,date,integer)';
  def := pg_get_functiondef(f::regprocedure);
  if position($a$if clinic_finance.allowed('review') then v:=v||jsonb_build_object('manual_batches'$a$ in def) = 0
     or position($a$'financial_reports',public.clinic_finance_reports(p_from,p_to))$a$ in def) = 0 then
    raise exception 'advance_snapshot_base اتغيّرت (md5 %)', md5(def); end if;
  insert into clinic_finance.books_saved_defs values (f, def);
end $$;

create or replace function clinic_finance.advance_snapshot_base(p_from date, p_to date, p_offset integer default 0) returns jsonb
language plpgsql stable security definer set search_path to 'pg_catalog', 'public' as $function$
declare v jsonb := clinic_finance.manual_snapshot_base(p_from, p_to, p_offset);
begin
  if clinic_finance.allowed('review') then
    v := v || jsonb_build_object('manual_batches', (select coalesce(jsonb_agg(x), '[]') from (select * from clinic_finance.manual_batches order by created_at desc limit 200 offset p_offset) x));
  end if;
  if clinic_finance.can_view_books() then
    v := v || jsonb_build_object('finance_accounts', (select jsonb_agg(a order by code) from clinic_finance.accounts a),
                                 'financial_reports', public.clinic_finance_reports(p_from, p_to));
  end if;
  return v;
end $function$;

commit;
