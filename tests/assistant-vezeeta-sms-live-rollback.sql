-- Live dry-run: «✦ مساعد الاستقبال» books «فيزيتا شامل» with the Vezeeta SMS in the same «نفّذ» (owner 2026-12-08 via main chat 7:
-- «اشتغل على اللي ما بيعملوش ده وخليه يعمله»). No migration: the assistant's hold_book sends the booking as it is to
-- clinic_reception_command('book') — the booking screen's own command — with discount_kind 'vezeeta', discount_percent 40 and the
-- pasted SMS as discount_proof_text, exactly the fields of the screen's «خصم ← فيزيتا شامل»; the server checks the SMS with
-- clinic_reception.vezeeta_sms_ok (Shamel + Hadayek El-Ahram + the patient's phone). ONE transaction ending in ROLLBACK, run as
-- postgres; every call AS A PLAIN reception account (xr_a / xr_e pick). Output: ONE table — codes and yes/no only (no names, no phones).
--   V1 an SMS that is not Shamel → refused with the screen's words; nothing held
--   V2 a Shamel SMS with another phone → refused «رقم تليفون المريض مش هو اللي في رسالة فيزيتا»; nothing held
--   V3 the right SMS → hold + confirm (one tap) → booked by the member, source vezeeta, discount vezeeta 40% with the SMS as proof
begin;
set local lock_timeout = '5s';
create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare ws uuid; rec_uid uuid; rec_id uuid; src record; g timestamptz; pat record; bk jsonb; r jsonb; c jsonb; err text; n0 int; appt uuid; ph text; dd text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.user_id, xr_a.id into rec_uid, rec_id from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if ws is null or rec_uid is null then raise exception 'dry-run: no live workspace or plain reception account'; end if;
  -- a doctor + service the reception booked recently, with a free slot ahead
  select a.provider_id, a.service_id, greatest(15, (extract(epoch from a.ends_at - a.starts_at) / 60)::int) m into src
    from clinic_reception.appointments a join clinic_reception.services s on s.id = a.service_id
   where a.workspace_id = ws and s.active and a.created_at > now() - interval '30 days'
     and exists (select 1 from clinic_reception.availability v where v.workspace_id = ws and v.provider_id = a.provider_id and v.ends_at > now() + interval '2 hours')
   order by a.created_at desc limit 1;
  if src.provider_id is null then raise exception 'dry-run: no recent booking of a doctor with future hours'; end if;
  select gg into g from clinic_reception.availability v, generate_series(v.starts_at, v.ends_at - make_interval(mins => src.m), interval '15 minutes') gg
   where v.workspace_id = ws and v.provider_id = src.provider_id and gg > now() + interval '1 hour'
     and not exists (select 1 from clinic_reception.appointments x where x.provider_id = src.provider_id and x.status not in ('cancelled','no_show')
                       and x.starts_at < gg + make_interval(mins => src.m) and x.ends_at > gg)
   order by gg limit 1;
  if g is null then raise exception 'dry-run: no free slot'; end if;
  -- a reception file with a mobile and no open booking of that doctor that day (the SMS carries its number)
  select rp.id, rp.file_no, right(regexp_replace(coalesce(nullif(btrim(ar.phone), ''), rp.phone, ''), '\D', '', 'g'), 10) p10 into pat
    from clinic_reception.patients rp left join public.patients ar on ar.id = rp.patient_id
   where rp.workspace_id = ws and right(regexp_replace(coalesce(nullif(btrim(ar.phone), ''), rp.phone, ''), '\D', '', 'g'), 10) ~ '^1[0125]\d{8}$'
     and not exists (select 1 from clinic_reception.appointments x where x.patient_id = rp.id and x.status in ('booked', 'arrived') and x.starts_at::date = g::date)
   order by rp.created_at desc limit 1;
  if pat.id is null then raise exception 'dry-run: no reception file with a mobile'; end if;
  ph := '0' || pat.p10; dd := to_char(g at time zone 'Africa/Cairo', 'DD/MM/YYYY');
  bk := jsonb_build_object('patient_id', pat.id, 'provider_id', src.provider_id, 'service_id', src.service_id, 'starts_at', g, 'source', 'vezeeta',
          'source_evidence', 'patient', 'same_day_ok', true, 'confirm_duplicate', true, 'discount_kind', 'vezeeta', 'discount_percent', 40);
  select count(*) into n0 from clinic_reception.assistant_actions where workspace_id = ws and kind = 'book';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);

  -- V1 not a Shamel message
  set local role authenticated;
  begin r := public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('token', gen_random_uuid(), 'booking',
          bk || jsonb_build_object('discount_proof_text', 'Dear Doctor Test Doctor, You received a new booking Test Patient - ' || ph || ' ' || dd || ' - Hadayek El-Ahram'))); err := 'accepted';
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('V1 SMS not Shamel', 'refused «الرسالة دي مش «فيزيتا شامل»…», nothing held',
    err || ' / held=' || ((select count(*) from clinic_reception.assistant_actions where workspace_id = ws and kind = 'book') - n0),
    err like 'الرسالة دي مش «فيزيتا شامل»%' and (select count(*) from clinic_reception.assistant_actions where workspace_id = ws and kind = 'book') = n0);

  -- V2 Shamel, another phone
  set local role authenticated;
  begin r := public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('token', gen_random_uuid(), 'booking',
          bk || jsonb_build_object('discount_proof_text', 'Dear Doctor Test Doctor, You received a new Shamel booking Test Patient - 01999000999 ' || dd || ' - Hadayek El-Ahram'))); err := 'accepted';
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('V2 Shamel SMS, another phone', 'refused «رقم تليفون المريض مش هو اللي في رسالة فيزيتا…», nothing held',
    err || ' / held=' || ((select count(*) from clinic_reception.assistant_actions where workspace_id = ws and kind = 'book') - n0),
    err like 'رقم تليفون المريض مش هو اللي في رسالة فيزيتا%' and (select count(*) from clinic_reception.assistant_actions where workspace_id = ws and kind = 'book') = n0);

  -- V3 the right SMS → one tap (hold + confirm)
  set local role authenticated;
  begin
    r := public.clinic_reception_assistant(ws, 'hold_book', jsonb_build_object('token', gen_random_uuid(), 'booking',
          bk || jsonb_build_object('discount_proof_text', 'Dear Doctor Test Doctor, You received a new Shamel booking Test Patient - ' || ph || ' ' || dd || ' - Hadayek El-Ahram')));
    c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
  exception when others then c := null; err := sqlerrm; end;
  reset role;
  appt := (r->>'appointment_id')::uuid;
  insert into dry values ('V3 ' || pat.file_no || ' right SMS (one tap)', 'booked by the member, source vezeeta, discount vezeeta 40% + the SMS as proof',
    coalesce(c->>'state', err) || ' / ' || coalesce((select a.status || ' source=' || a.source || ' discount=' || coalesce(a.discount_kind, '-') || ' ' || coalesce(a.discount_percent::text, '-')
        || ' proof=' || (a.discount_proof_text ~* 'shamel') || ' proof_by_member=' || (a.discount_proof_by = rec_id) || ' by_member=' || (a.assistant_confirmed_by = rec_id)
      from clinic_reception.appointments a where a.id = appt), 'none'),
    c->>'state' = 'confirmed' and exists (select 1 from clinic_reception.appointments a where a.id = appt and a.status = 'booked' and a.source = 'vezeeta'
      and a.discount_kind = 'vezeeta' and a.discount_percent = 40 and a.discount_proof_text ~* 'shamel' and a.discount_proof_by = rec_id and a.assistant_confirmed_by = rec_id));
end $t$;
select * from dry;
rollback;
