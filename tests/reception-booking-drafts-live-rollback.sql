-- Live rollback test for 20261206230000_reception_booking_drafts.sql («استكمل لاحقاً» / «حجوزات مش مكتملة»).
-- Run the WHOLE file as postgres AFTER the migration is applied (or paste the migration body right after «begin;»). ONE transaction,
-- ends with ROLLBACK. Acts as Mazen (reception, auth sub f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb) in the live workspace: saves a draft,
-- lists it, continues it, checks no appointment was created, expires it, deletes one. Nothing is kept. Last output = one result table.
begin;
-- >>> apply supabase/migrations/20261206230000_reception_booking_drafts.sql here (without its own begin / commit) if not applied yet <<<

create temp table drafts_live_results(n serial, step text, expected text, actual text, ok boolean);

do $$
declare
  sub uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; me uuid; w uuid; pat uuid; r jsonb; l jsonb; did uuid; did2 uuid; n0 int; n1 int;
begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into me from public.admins where user_id = sub;
  if w is null or me is null then raise exception 'live workspace % / admin for sub % missing', w, sub; end if;
  if to_regclass('clinic_reception.booking_drafts') is null then raise exception 'apply 20261206230000 first (inside this transaction)'; end if;
  select id into pat from clinic_reception.patients where workspace_id = w order by created_at desc limit 1;
  select count(*) into n0 from clinic_reception.appointments where workspace_id = w;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sub, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sub::text, true);

  begin
    execute 'set local role authenticated';
    r := public.clinic_reception_booking_draft(w, 'save', jsonb_build_object('patient_id', pat, 'patient_label', 'rollback test', 'step', 2,
      'values', jsonb_build_object('source', 'phone', 'payer_kind', 'cash')));
    did := (r->>'id')::uuid;
    l := public.clinic_reception_booking_draft(w, 'list', '{}'::jsonb);
    execute 'reset role';
    insert into drafts_live_results(step, expected, actual, ok) values ('a save + list', 'draft listed at step 2 with my name',
      coalesce((select x->>'step' || ' / ' || coalesce(x->>'created_by_name','?') from jsonb_array_elements(l) x where (x->>'id')::uuid = did), 'missing'),
      exists (select 1 from jsonb_array_elements(l) x where (x->>'id')::uuid = did and x->>'step' = '2'));
    insert into drafts_live_results(step, expected, actual, ok) values ('a expires', '≈ 24 h',
      (r->>'expires_at'), ((r->>'expires_at')::timestamptz - now()) between interval '23 hours 59 minutes' and interval '24 hours 1 minute');
  exception when others then execute 'reset role'; insert into drafts_live_results(step, expected, actual, ok) values ('a save + list', 'works', sqlerrm, false); end;

  begin
    execute 'set local role authenticated';
    r := public.clinic_reception_booking_draft(w, 'save', jsonb_build_object('id', did, 'patient_id', pat, 'patient_label', 'rollback test', 'step', 3,
      'values', jsonb_build_object('source', 'phone', 'payer_kind', 'cash', 'day', (now() at time zone 'Africa/Cairo')::date)));
    execute 'reset role';
    select count(*) into n1 from clinic_reception.appointments where workspace_id = w;
    insert into drafts_live_results(step, expected, actual, ok) values ('b continue — no booking made', n0::text || ' appointments', n1::text, n1 = n0);
    insert into drafts_live_results(step, expected, actual, ok) values ('b step', '3', (select step::text from clinic_reception.booking_drafts where id = did),
      (select step from clinic_reception.booking_drafts where id = did) = 3);
  exception when others then execute 'reset role'; insert into drafts_live_results(step, expected, actual, ok) values ('b continue', 'works', sqlerrm, false); end;

  begin
    update clinic_reception.booking_drafts set expires_at = now() - interval '1 minute' where id = did;
    execute 'set local role authenticated';
    r := public.clinic_reception_booking_draft(w, 'save', jsonb_build_object('patient_label', 'rollback test 2', 'step', 1, 'values', '{}'::jsonb));
    did2 := (r->>'id')::uuid;
    l := public.clinic_reception_booking_draft(w, 'list', '{}'::jsonb);
    perform public.clinic_reception_booking_draft(w, 'delete', jsonb_build_object('id', did2));
    execute 'reset role';
    insert into drafts_live_results(step, expected, actual, ok) values ('c expired gone', 'not listed, row deleted',
      (select count(*)::text from clinic_reception.booking_drafts where id = did),
      not exists (select 1 from jsonb_array_elements(l) x where (x->>'id')::uuid = did) and not exists (select 1 from clinic_reception.booking_drafts where id = did));
    insert into drafts_live_results(step, expected, actual, ok) values ('c delete (✕)', '0', (select count(*)::text from clinic_reception.booking_drafts where id = did2),
      not exists (select 1 from clinic_reception.booking_drafts where id = did2));
  exception when others then execute 'reset role'; insert into drafts_live_results(step, expected, actual, ok) values ('c expiry/delete', 'works', sqlerrm, false); end;

  begin
    execute 'set local role authenticated';
    perform 1 from clinic_reception.booking_drafts limit 1;
    execute 'reset role';
    insert into drafts_live_results(step, expected, actual, ok) values ('d direct table read', 'refused', 'allowed', false);
  exception when others then execute 'reset role'; insert into drafts_live_results(step, expected, actual, ok) values ('d direct table read', 'refused', 'refused', true); end;
end $$;

select step, expected, actual, ok from drafts_live_results order by n;
rollback;
