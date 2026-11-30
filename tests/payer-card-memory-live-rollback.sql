-- Live dry run of 20261129220000_payer_card_memory. Ends in ROLLBACK: nothing is kept.
-- Run: psql -v ON_ERROR_STOP=1 -v body="$(sed '/^begin;$/d;/^commit;$/d' supabase/migrations/20261129220000_payer_card_memory.sql)" \
--        -v rb="$(sed '/^begin;$/d;/^commit;$/d' supabase/rollbacks/20261129220000_payer_card_memory.rollback.sql)" -f tests/payer-card-memory-live-rollback.sql
-- Rule 9 as real accounts: inside this transaction one existing appointment of the live workspace is turned into a contract booking
-- with a TEST card («ROLLBACK-CARD», 73 %) — rolled back at the end. A real reception member of that workspace calls the RPC and must
-- get exactly that card for that contract; an account that is not a member (and has no super role) must be refused. Results are
-- t/f only (no patient, no real card number). A final table lists every expected step; a step that could not run is false «did not run».
begin;
:body
create temp table pcm_results(step text, ok boolean, note text);
grant all on pcm_results to authenticated;
do $$ declare ws uuid; ap record; k uuid; rec uuid; outsider uuid; outsider_role text; r jsonb; begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live'
   order by (select count(*) from clinic_reception.appointments a where a.workspace_id = w.id) desc, w.id limit 1;
  select a.id, a.patient_id into ap from clinic_reception.appointments a where a.workspace_id = ws and a.patient_id is not null
   order by (a.status = 'booked') desc, a.starts_at desc limit 1;
  select c.id into k from public.contracting_entity_contracts c join public.contracting_entities e on e.id = c.entity_id
   where c.status = 'active' and e.category in ('insurance', 'unions', 'clubs') order by c.id limit 1;
  if ap.id is null or k is null then
    insert into pcm_results values ('test contract booking', false, 'did not run: no appointment / active contract'); return; end if;
  begin
    update clinic_reception.appointments set payer_kind = 'contract', payer_contract_id = k, payer_coupon_no = 'ROLLBACK-CARD',
           payer_coverage_percent = 73, payer_at = now() where id = ap.id;
    insert into pcm_results values ('test contract booking', true, 'one appointment, rolled back');
  exception when others then insert into pcm_results values ('test contract booking', false, 'did not run: ' || sqlerrm); return; end;
  -- a real reception member of this workspace with «view»
  select ad.user_id into rec from public.admins ad join clinic_reception.members m on m.admin_id = ad.id and m.workspace_id = ws
   where ad.active and ad.user_id is not null and 'view' = any(m.capabilities) order by (ad.role = 'reception') desc, ad.created_at limit 1;
  if rec is null then insert into pcm_results values ('reception gets the card', false, 'did not run: no reception member');
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec::text, true);
    execute 'set local role authenticated';
    begin r := public.clinic_reception_payer_last_cards(ws, ap.patient_id);
      insert into pcm_results values ('reception gets the card', r->k::text->>'coupon_no' = 'ROLLBACK-CARD' and (r->k::text->>'coverage_percent')::numeric = 73, 'contracts returned: ' || (select count(*) from jsonb_object_keys(r)));
    exception when others then insert into pcm_results values ('reception gets the card', false, sqlerrm); end;
    execute 'reset role';
  end if;
  -- a real account that is NOT a member of the workspace and has no super / general manager role
  select ad.user_id, ad.role into outsider, outsider_role from public.admins ad where ad.active and ad.user_id is not null and ad.role not in ('super_admin', 'general_manager', 'ai_assistant')
     and not exists (select 1 from clinic_reception.members m where m.admin_id = ad.id and m.workspace_id = ws)
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = ad.id and x.role in ('super_admin', 'general_manager'))
   order by (ad.role in ('nursing', 'head_nursing', 'sono_doctor')) desc, ad.created_at limit 1;  -- the roles that may VIEW the live workspace without membership first
  if outsider is null then insert into pcm_results values ('non-member refused', false, 'did not run: no account outside the workspace');
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', outsider, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', outsider::text, true);
    execute 'set local role authenticated';
    begin perform public.clinic_reception_payer_last_cards(ws, ap.patient_id); insert into pcm_results values ('non-member refused', false, 'NOT refused (role ' || outsider_role || ')');
    exception when others then insert into pcm_results values ('non-member refused', true, 'refused (role ' || outsider_role || ')'); end;
    execute 'reset role';
  end if;
end $$;
select 'expected steps' part, e.step, coalesce(d.ok, false) ok, coalesce(d.note, 'did not run') note
  from (values (1, 'test contract booking'), (2, 'reception gets the card'), (3, 'non-member refused')) e(n, step)
  left join pcm_results d on d.step = e.step order by e.n;
select 'all ok' part, bool_and(coalesce(d.ok, false)) from (values ('test contract booking'), ('reception gets the card'), ('non-member refused')) e(step)
  left join pcm_results d on d.step = e.step;
:rb
select 'after rollback' part, to_regprocedure('public.clinic_reception_payer_last_cards(uuid,uuid)') is null gone;
rollback;
