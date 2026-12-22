-- «العروض»: a service listed BY CODE in an offer is not dropped by the offer's name patterns (owner 2026-12-19 «والخلع الجراحي يدخل في العرض»).
-- Why: new_year_2027_list copied the derm exclusion patterns, so three listed services were refused at the desk (read on live 2026-12-22):
--   0000104 خلع جراحي (سنة أو ضرس) and 0000110 خلع جراحي ضرس عقل مدفون (pattern %جراح%), 0000575 CSF Report (pattern %report%).
-- Change: ONE line in clinic_reception.desk_offer_service_out, after excluded_service_codes and is_home (both still win) and before the patterns.
--   A service that is in only by its department or its doctor is still filtered by the patterns. No data change; grants kept (create or replace).
-- Guards: md5 of the current body, the anchor exactly once, md5 of the new body. The old definition is saved for the rollback.
-- Rollback: supabase/rollbacks/20261222130000_desk_offer_listed_codes.rollback.sql — Live dry-run: tests/desk-offer-listed-codes-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';
set local statement_timeout = '20s';

do $do$
declare fn constant regprocedure := to_regprocedure('clinic_reception.desk_offer_service_out(text,uuid,uuid)');
  d text; m text; a constant text := $a$  foreach pat in array c.excluded_specialty_patterns loop
$a$;
  ins constant text := $b$  if coalesce(s->>'code', '') = any(c.scope_service_codes) then return null; end if;  -- listed by code: the name patterns do not drop it
$b$;
begin
  if fn is null then raise exception 'العروض (20261220130000) لازم تتطبق الأول'; end if;
  if to_regclass('clinic_reception.offer_listed_codes_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  select md5(prosrc) into m from pg_proc where oid = fn;
  if m <> 'dcdc1f5e8397ed54b9360bea36262371' then raise exception 'desk_offer_service_out اتغيّرت عن النسخة المتوقعة (md5 %) — راجع الفرق قبل التطبيق', m; end if;
  d := pg_get_functiondef(fn);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في desk_offer_service_out مش موجودة مرة واحدة'; end if;
  create table clinic_reception.offer_listed_codes_saved(name text primary key, def text not null);
  alter table clinic_reception.offer_listed_codes_saved enable row level security;
  revoke all on clinic_reception.offer_listed_codes_saved from public, anon, authenticated;
  insert into clinic_reception.offer_listed_codes_saved values ('clinic_reception.desk_offer_service_out(text,uuid,uuid)', d);
  execute replace(d, a, ins || a);
  select md5(prosrc) into m from pg_proc where oid = fn;
  if m <> '24f500d6c959dc8e8774906bf5a73cd8' then raise exception 'النسخة الجديدة مش زي المتوقع (md5 %)', m; end if;
end $do$;
-- <<< body <<<

-- system-supervisor write wall (#1605): the new table gets the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
commit;
