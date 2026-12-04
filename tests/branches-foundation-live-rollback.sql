-- Live dry-run for 20261204230000_branches_foundation.sql (run by main chat 7 only).
-- Usage: in ONE transaction, run the migration body WITHOUT its final `commit;`, then this file. It ends with ROLLBACK, so nothing stays.
-- Checks against the real data: every existing finance row reads as Sono, Sono numbering continues from the live counters, a Zamzam
-- main treasury can be created next to Sono's (one main per branch), a second Sono main is refused, the inter-branch request needs a
-- second approver and nets to zero, the per-branch report runs, and a single-branch staff member sees only that branch.
do $$
declare SONO uuid:='00000000-0000-4000-8000-000000000002';ZM uuid:='b0000000-0000-4000-8000-000000000002';
  a1 uuid;a2 uuid;a3 uuid;u1 uuid;u2 uuid;u3 uuid;prefix text;code text;parent text;zm_reg jsonb;sono_main boolean;mv jsonb;ctx jsonb;rep jsonb;n bigint;expected text;got text;t text;
  ref text:='BRANCH-DRYRUN-'||to_char(clock_timestamp(),'HH24MISS');y int:=extract(year from (now() at time zone 'Africa/Cairo'))::int;
begin
  foreach t in array array['registers','shifts','entries','lines','invoices','payments','requests','treasury_transfers'] loop
    execute format('select count(*) from clinic_finance.%I where branch_id<>%L',t,SONO) into n;
    if n<>0 then raise exception '% has % non-Sono rows after backfill',t,n;end if;
  end loop;
  if exists(select 1 from clinic_reception.workspaces where mode='live' and branch_id is distinct from SONO) then raise exception 'live workspace not Hadayek';end if;
  if not exists(select 1 from public.inventory_branches where id=ZM) then raise exception 'Zamzam not added to inventory_branches';end if;
  -- numbering continuity on the live counters
  select 'INV-'||y||'-'||lpad((coalesce((select last from clinic_reception.doc_counters where kind='INV' and year=y),0)+1)::text,6,'0') into expected;
  got:=public.branch_doc_no(SONO,'INV');if got<>expected then raise exception 'Sono numbering broke: % <> %',got,expected;end if;
  if public.branch_doc_no(ZM,'INV')<>'ZM-INV-'||y||'-000001' then raise exception 'Zamzam numbering';end if;

  select id,user_id into a1,u1 from public.admins where role='super_admin' and active and user_id is not null order by id limit 1;
  select id,user_id into a2,u2 from public.admins where role in('super_admin','general_manager') and active and user_id is not null and id<>a1 order by id limit 1;
  select id,user_id into a3,u3 from public.admins where active and user_id is not null and role not in('super_admin','general_manager') order by id limit 1;
  if u1 is null or u2 is null or u3 is null then raise exception 'Requires two managers and one staff account';end if;

  -- direct table reads run as the migration owner (authenticated has no USAGE on clinic_finance); only RPCs run as authenticated
  select v::text into prefix from generate_series(90,99) v where not exists(select 1 from clinic_finance.accounts where accounts.code like v::text||'%') limit 1;
  if prefix is null then raise exception 'No isolated test prefix';end if;parent:=null;
  sono_main:=exists(select 1 from clinic_finance.registers where treasury_kind='main' and branch_id=SONO);
  perform set_config('request.jwt.claim.sub',u1::text,true);execute 'set local role authenticated';
  ctx:=public.branches_context();if not (ctx->'branches') @> jsonb_build_array(jsonb_build_object('id',SONO),jsonb_build_object('id',ZM)) or not (ctx->>'can_switch')::boolean then raise exception 'owner context %',ctx;end if;
  perform public.set_active_branch(ZM);
  for i in 1..5 loop code:=prefix||repeat('01',i-1);
    perform public.clinic_finance_ledger_command('account_create',jsonb_build_object('code',code,'name',ref||' level '||i,'kind','asset','parent_code',parent,'is_postable',i=5,'active',true),gen_random_uuid());parent:=code;end loop;
  perform public.clinic_finance_ledger_command('account_create',jsonb_build_object('code',prefix||'01010102','name',ref||' second','kind','asset','parent_code',prefix||'010101','is_postable',true),gen_random_uuid());
  zm_reg:=public.clinic_finance_treasury_command('register_save',jsonb_build_object('name',ref||' Zamzam main','treasury_kind','main','assigned_to',a2,'account_code',parent,'limit',1000),gen_random_uuid());
  execute 'reset role';
  if (select branch_id from clinic_finance.registers where id=(zm_reg->>'id')::uuid)<>ZM then raise exception 'Zamzam main not stamped Zamzam';end if;
  execute 'set local role authenticated';perform public.set_active_branch(null);
  if sono_main then
    begin perform public.clinic_finance_treasury_command('register_save',jsonb_build_object('name',ref||' second Sono main','treasury_kind','main','assigned_to',a2,'account_code',prefix||'01010102','limit',1),gen_random_uuid());
      raise exception 'SECOND_MAIN_ALLOWED';exception when unique_violation then null;end;
  end if;
  -- inter-branch: requester cannot approve; second manager approves; company nets to zero
  mv:=public.clinic_finance_interbranch('request',jsonb_build_object('from_branch',SONO,'to_branch',ZM,'amount',10,'from_account','4110','to_account','5216','reason',ref,'evidence',ref),gen_random_uuid());
  begin perform public.clinic_finance_interbranch('approve',jsonb_build_object('id',mv->>'id'),gen_random_uuid());raise exception 'SELF_APPROVED';exception when insufficient_privilege then null;end;
  perform set_config('request.jwt.claim.sub',u2::text,true);
  mv:=public.clinic_finance_interbranch('approve',jsonb_build_object('id',mv->>'id','note','dry-run'),gen_random_uuid());
  if mv->>'status'<>'approved' then raise exception 'interbranch not approved';end if;
  execute 'reset role';
  if (select sum(debit-credit) from clinic_finance.lines where account='1180')<>0 then raise exception '1180 does not net to zero';end if;
  execute 'set local role authenticated';
  rep:=public.clinic_finance_branch_report(date_trunc('month',now() at time zone 'Africa/Cairo')::date,(now() at time zone 'Africa/Cairo')::date,null);
  if (rep->'company'->>'interbranch_total')::numeric<>0 then raise exception 'report interbranch total %',rep->'company';end if;
  -- staff isolation
  perform public.branches_admin('set_admin_branches',jsonb_build_object('admin_id',a3,'branch_ids',jsonb_build_array(ZM)));
  perform set_config('request.jwt.claim.sub',u3::text,true);
  ctx:=public.branches_context();
  if jsonb_array_length(ctx->'branches')<>1 or ctx->'branches'->0->>'id'<>ZM::text or (ctx->>'can_switch')::boolean then raise exception 'staff context %',ctx;end if;
  begin perform public.set_active_branch(SONO);raise exception 'STAFF_SWITCHED';exception when insufficient_privilege then null;end;
  execute 'reset role';
  raise notice 'PASS branches foundation live dry-run (rolled back): Sono backfill, numbering %, Zamzam main, one main per branch, interbranch nets 0, staff isolation',got;
end $$;
rollback;
