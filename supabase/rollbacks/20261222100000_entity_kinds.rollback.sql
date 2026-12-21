-- Rollback of 20261222100000_entity_kinds.sql. Refuses once a booking / visit used one of the new options, or an entity got a kind
-- (that data would be lost): undo those first.
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.entity_kinds_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_reception.entity_letters) or exists (select 1 from clinic_reception.appointments where payer_mode is not null or discount_kind = 'entity') then
    raise exception 'فيه زيارات اتسجلت بالاختيارات الجديدة — مينفعش رجوع'; end if;
  if exists (select 1 from public.contracting_entities where entity_kind is not null or entity_type in ('union', 'club')) or exists (select 1 from clinic_reception.entity_discount_terms) then
    raise exception 'فيه جهات اتحدد نوعها أو ليها خصومات — رجّعها الأول'; end if;
end $$;
do $$ begin
  if to_regprocedure('clinic_finance.review_inbox_before_entity_kinds()') is not null then
    drop function public.clinic_review_inbox();
    alter function clinic_finance.review_inbox_before_entity_kinds() rename to clinic_review_inbox;
    alter function clinic_finance.clinic_review_inbox() set schema public;
    revoke all on function public.clinic_review_inbox() from public, anon;
    grant execute on function public.clinic_review_inbox() to authenticated;
  end if;
end $$;
drop function public.contracting_entity_kinds_command(text, jsonb);
drop function public.contracting_entity_kinds();
drop function public.clinic_reception_entity_options(uuid, uuid, date);
drop trigger entity_marks_clear on clinic_reception.appointments;

drop function public.clinic_reception_command(uuid, text, jsonb, uuid);
alter function clinic_reception.command_before_entity_kinds(uuid, text, jsonb, uuid) set schema public;
alter function public.command_before_entity_kinds(uuid, text, jsonb, uuid) rename to clinic_reception_command;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;
drop function clinic_reception.set_payer(uuid, uuid, jsonb, uuid);
alter function clinic_reception.set_payer_before_entity_kinds(uuid, uuid, jsonb, uuid) rename to set_payer;
drop function clinic_reception.payer_quote(uuid, uuid);
alter function clinic_reception.payer_quote_before_entity_kinds(uuid, uuid) rename to payer_quote;
drop function clinic_reception.apply_visit_discount(uuid, uuid, text);
alter function clinic_reception.apply_visit_discount_before_entity_kinds(uuid, uuid, text) rename to apply_visit_discount;
do $$ declare r record; begin
  for r in select * from clinic_reception.entity_kinds_saved_defs loop
    if r.name like '%)' then execute r.def;
    else
      execute format('alter table %s drop constraint %I', case when r.name like 'contracting%' then 'public.contracting_entities' else 'clinic_reception.appointments' end, r.name);
      execute format('alter table %s add constraint %I %s', case when r.name like 'contracting%' then 'public.contracting_entities' else 'clinic_reception.appointments' end, r.name, r.def);
    end if;
  end loop;
end $$;
drop function clinic_reception.entity_order_payer(uuid, jsonb, uuid), clinic_reception.entity_line_label(text, text, numeric, text), clinic_reception.entity_discount_arrival(uuid, uuid),
  clinic_reception.entity_order_discount(uuid, numeric, text, uuid), clinic_reception.entity_marks_clear(), clinic_reception.entity_letter_release(uuid, text),
  clinic_reception.entity_mark_appointment(uuid, jsonb, uuid), clinic_reception.entity_link_patient(uuid, uuid, text, uuid), clinic_reception.entity_letter_lock(jsonb),
  clinic_reception.entity_letter_add(uuid, uuid, uuid, uuid, uuid, jsonb, uuid), clinic_reception.entity_letter_drop(uuid, uuid, text),
  clinic_reception.entity_payer_check(jsonb, uuid, date, uuid), clinic_reception.entity_money(text), clinic_reception.entity_doc_key(text),
  clinic_reception.entity_type_label(text), clinic_reception.entity_percent(uuid, uuid, date), clinic_reception.entity_terms_can_decide(numeric);
drop table clinic_reception.entity_letters, clinic_reception.entity_discount_terms, clinic_reception.entity_kinds_saved_defs;
alter table clinic_reception.appointments drop column payer_mode, drop column payer_entity_id, drop column payer_note, drop column payer_claim, drop column payer_doc_until;
alter table public.contracting_entities drop constraint contracting_entities_merged_check, drop column entity_kind, drop column kind_before_close,
  drop column entity_aliases, drop column merged_into, drop column reception_default_mode;
notify pgrst, 'reload schema';
commit;
