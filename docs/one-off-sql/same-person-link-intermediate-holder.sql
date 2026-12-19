-- One-off ops: link the intermediate-register holder's two admin accounts as ONE person
-- (clinic_finance.same_person_links, created by 20261219230000_intermediate_always_target — run only AFTER #1630 is applied).
-- Effect: maker≠checker in public.clinic_finance_peer_handover then also refuses a NON-zero drawer handed by her other
-- account to her own intermediate register ('لا يمكنك تسليم درجك لخزينتك الوسيطة — سلّمه للخزينة الرئيسية'). Zero stays allowed.
--
-- HOW TO RUN (ops bridge, owner's word required for the APPLY):
--   1. Replace the OTHER_ADMIN_ID placeholder (the only one, in other_txt below) with the uuid of her second (reception) admin account. admin_a is resolved
--      automatically as the holder of the active intermediate register (clinic_finance.inter_target()).
--   2. DRY-RUN: run the file as is (it ends with ROLLBACK). Every step must be ok.
--   3. APPLY: change the last line `rollback;` to `commit;` and run once more. Re-running is harmless (on conflict do nothing).
-- Output: ids (8-char prefixes), roles and flags only — no names, e-mails or phones.
-- Undo: delete from clinic_finance.same_person_links where (admin_a, admin_b) = ('holder id', 'other admin id');
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;

do $$
declare
  other_txt constant text := '<OTHER_ADMIN_ID>';
  a uuid; b uuid; ra text; rb text; aa boolean; ab boolean; reg uuid; same_before boolean; same_after boolean; dup int;
begin
  if to_regclass('clinic_finance.same_person_links') is null or to_regprocedure('clinic_finance.same_person(uuid,uuid)') is null then
    raise exception 'same_person_links / same_person() missing — apply #1630 (20261219230000) first'; end if;
  if other_txt !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception 'replace <OTHER_ADMIN_ID> with a real admin uuid'; end if;
  b := other_txt::uuid;

  select t.register_id, t.holder into reg, a from clinic_finance.inter_target() t limit 1;
  insert into _r(step, ok, detail) values ('01 intermediate holder resolved', a is not null,
    'register ' || coalesce(left(reg::text, 8), '-') || ' holder ' || coalesce(left(a::text, 8), '-'));
  if a is null then return; end if;

  select role, active into ra, aa from public.admins where id = a;
  select role, active into rb, ab from public.admins where id = b;
  insert into _r(step, ok, detail) values ('02 other account exists, active, different', rb is not null and coalesce(ab, false) and a <> b,
    'holder ' || coalesce(ra, '-') || '/' || coalesce(aa::text, '-') || ' · other ' || left(b::text, 8) || ' ' || coalesce(rb, 'MISSING') || '/' || coalesce(ab::text, '-'));
  if rb is null or a = b then return; end if;

  select count(*) into dup from public.admins x join public.admins y on y.id = b
   where x.id = a and nullif(lower(trim(x.email)), '') = nullif(lower(trim(y.email)), '');
  same_before := clinic_finance.same_person(a, b);
  insert into _r(step, ok, detail) values ('03 state before', true,
    'same_person=' || same_before || ' (same e-mail=' || (dup > 0) || ', link rows=' ||
    (select count(*) from clinic_finance.same_person_links l where (l.admin_a, l.admin_b) in ((a, b), (b, a))) || ')');

  insert into clinic_finance.same_person_links(admin_a, admin_b) values (a, b) on conflict do nothing;
  same_after := clinic_finance.same_person(a, b) and clinic_finance.same_person(b, a);
  insert into _r(step, ok, detail) values ('04 linked both ways', same_after,
    'same_person(a,b)=' || clinic_finance.same_person(a, b) || ' same_person(b,a)=' || clinic_finance.same_person(b, a) ||
    ' · total link rows=' || (select count(*) from clinic_finance.same_person_links));
  insert into _r(step, ok, detail) values ('05 nobody else affected', not clinic_finance.same_person(b, gen_random_uuid()), 'random id not linked');
end $$;

select step, ok, detail from _r order by n;
rollback;
