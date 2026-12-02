-- Live rollback check for the automatic reference of wallet / InstaPay / bank (owner 2026-12-02; client change only, no migration).
-- ONE transaction ending in ROLLBACK, as postgres. As Mazen (reception): the server function the screen calls,
-- clinic_reception_reference_free (live since 20261128020000), answers the exact bases the screen now builds at once —
-- VF-<file no>-<dd-mm>, IP-…, BK-… — as is when free, and with -2 (or the next free) when a live payment already uses it.
-- No file number → <letter>-0-<dd-mm> is still valid. Nothing is written. Output: ONE table (step, expected, actual, ok), no patient data.
begin;
select set_config('ar_live.in_txn', 'yes', true);
do $$ begin
  if current_setting('ar_live.in_txn', true) is distinct from 'yes' then
    raise exception 'NOT inside begin … rollback — nothing done; run the whole file as one transaction'; end if;
end $$;
create temp table ar_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on ar_live to authenticated; grant usage on sequence ar_live_n_seq to authenticated;
do $$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; fno text; dm text := to_char((now() at time zone 'Africa/Cairo') - interval '4 hours', 'DD-MM');
  ex record; r text; m text; b text;
begin
  select regexp_replace(coalesce(p.file_no, ''), '[^A-Za-z0-9]', '', 'g') into fno from clinic_reception.patients p
   join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live' where coalesce(p.file_no, '') <> '' order by p.created_at desc limit 1;
  fno := right(coalesce(nullif(fno, ''), '0'), 12);
  select p.method, p.reference into ex from clinic_reception.payments p where p.method in ('wallet', 'instapay', 'bank') and p.reference ~ '^[A-Za-z0-9-]{3,50}$'
   order by p.created_at desc limit 1;
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  foreach m in array array['wallet', 'instapay', 'bank'] loop
    b := case m when 'wallet' then 'VF' when 'instapay' then 'IP' else 'BK' end || '-' || fno || '-' || dm;
    begin r := public.clinic_reception_reference_free(m, b); exception when others then r := 'ERROR ' || sqlerrm; end;
    insert into ar_live(step, expected, actual, ok) values ('A ' || m || ': the base the screen builds (file no + day)', b || ' or ' || b || '-N', r, r = b or r like b || '-%');
  end loop;
  begin r := public.clinic_reception_reference_free('wallet', 'VF-0-' || dm); exception when others then r := 'ERROR ' || sqlerrm; end;
  insert into ar_live(step, expected, actual, ok) values ('B no file number → VF-0-<dd-mm>', 'accepted (as is or -N)', r, r like 'VF-0-' || dm || '%');
  if ex.reference is not null then
    begin r := public.clinic_reception_reference_free(ex.method, ex.reference); exception when others then r := 'ERROR ' || sqlerrm; end;
    insert into ar_live(step, expected, actual, ok) values ('C an existing live ' || ex.method || ' reference never repeats', 'ref-2 (or next free)', r, r like ex.reference || '-%');
  end if;
  execute 'reset role';
end $$;
select step, expected, actual, ok from ar_live order by n;
rollback;
