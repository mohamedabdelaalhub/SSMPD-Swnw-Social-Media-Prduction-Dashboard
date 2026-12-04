// ci:fast
// scripts/sql/hr-hoda-quick-shift-2026-11-27.sql on the real HR chain (PGlite): default ROLLBACK leaves nothing; COMMIT inserts one quick
// shift 13:30–21:30 Cairo; a second run inserts nothing; another shift that day or a wrong name stops it.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception-bridge.cjs');
const M=f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8');
(async()=>{const {db,as,call,owner,id,fin,key}=await boot(['reception_canonical_catalog','reception_catalog_readiness','reception_catalog_lock_order']);try{
await db.exec("alter table admins add column if not exists email text;alter table contracting_entities add column category text default 'cash';alter table pricing_services add column created_by uuid;create or replace function public.is_super() returns boolean language sql stable as $$select has_role('super_admin')$$;");
for(const suffix of ['human_resources_workspace','price_lists_workspace','price_lists_booking_integration'])await db.exec(M(fs.readdirSync('supabase/migrations').find(n=>n.endsWith('_'+suffix+'.sql')).slice(0,-4)));
await db.exec(M('20261024183344_contract_price_imports_and_service_identity'));await db.exec(M('20261024183400_hr_attendance_import_and_calculated_payroll'));
for(const f of ['20261115100000_hr_pay_guaranteed_minimum','20261112100000_live_presence','20261113100000_shift_schedules','20261113110000_attendance_reports','20261115130000_hr_attendance_from_punches',
  '20261115200000_hr_shift_swaps','20261115210000_hr_shift_swap_rules_credit','20261115230000_center_closures','20261116100000_hr_leave_rules','20261116110000_hr_holiday_comp_day',
  '20261116120000_hr_double_shift_payroll','20261116160000_hr_exit_autoclose','20261118010000_hr_overtime_control','20261126150000_hr_external_mission'])await db.exec(M(f));
// nursing layer: the real nurse_presence + a stand-in of the layer that holds staff_today (same anchor as the live body)
const rt=M('20261122310000_nursing_attendance_routing');const np=rt.slice(rt.indexOf('create function clinic_reception.nurse_presence'),rt.indexOf('$$;',rt.indexOf('create function clinic_reception.nurse_presence'))+3);
await db.exec(`alter table clinic_reception.availability add column if not exists source text not null default 'manual';
create or replace function clinic_reception.is_nurse(p uuid) returns boolean language sql stable as $$select exists(select 1 from admins where id=p and role='nursing')$$;
${np}
create function clinic_reception.nursing_before_vitals(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $f$
declare me uuid := public.my_admin_id(); mgr boolean := public.has_role('super_admin'); day date := (now() at time zone 'Africa/Cairo')::date;
begin
  if p_action = 'staff_today' then
    return (with ns as (select a5.id, a5.name nm, clinic_reception.nurse_presence(a5.id, day) as pr from public.admins a5 where clinic_reception.is_nurse(a5.id))
      select jsonb_build_object('nurses', coalesce((select jsonb_agg(jsonb_build_object('admin_id', ns.id, 'state', ns.pr->>'state',
            'late_min', case when mgr or public.has_role('head_nursing') or ns.id = me then (ns.pr->>'late_min')::int end,
            'first_in', ns.pr->'first_in')) from ns), '[]'::jsonb)));
  end if;
  raise exception 'unknown';
end $f$;
create function public.clinic_reception_nursing(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb language sql security definer as $f$select clinic_reception.nursing_before_vitals(p_workspace,p_action,p_payload)$f$;
grant execute on function public.clinic_reception_nursing(uuid,text,jsonb) to authenticated;
create table if not exists public.personal_notice_reads(admin_id uuid not null,notice_key text not null,read_at timestamptz not null default now(),primary key(admin_id,notice_key));
create function clinic_finance.home_inbox_before_unread_daily() returns jsonb language sql stable security definer as $f$select jsonb_build_object('notices',jsonb_build_array(jsonb_build_object('key','task:x','type','task','id','x','at',now()-interval '1 hour','message','مهمة قديمة','read',false)),'unread',1,'limited',false)$f$;
create function public.personal_home_inbox() returns jsonb language plpgsql stable security definer as $f$begin return clinic_finance.home_inbox_before_unread_daily(); end$f$;
grant execute on function public.personal_home_inbox() to authenticated;`);
const snap=async()=>owner(`select string_agg(p.oid::regprocedure::text||':'||md5(pg_get_functiondef(p.oid)),',' order by p.oid::regprocedure::text) s from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where p.prokind='f' and (p.proname in ('hr_attendance_today','hr_attendance_range','hr_shifts_workspace','nurse_presence','nursing_before_vitals','hr_payroll_calculate','personal_home_inbox','home_inbox_before_unread_daily') or p.proname like 'attendance_eval%' or p.proname like 'payroll_before%')`);
const before=(await snap())[0].s;
await db.exec(M('20261127130000_hr_flex_shifts'));
const S=fs.readFileSync('scripts/sql/hr-hoda-quick-shift-2026-11-27.sql','utf8');
assert.match(S.trimEnd(),/rollback;$/);const C=S.trimEnd().replace(/rollback;$/,'commit;');
await db.exec('reset role');await db.exec('alter table admins add column if not exists created_at timestamptz not null default now()');
const sa=(await db.query("select id from admins where role='super_admin' and active order by created_at limit 1")).rows[0];assert.ok(sa,'super admin');
const pr=(await db.query("insert into clinic_people.people(full_name,created_by,code) values('هدى حمدى',$1,'EMP-000007') returning id",[sa.id])).rows[0];
const cnt=async()=>(await db.query("select count(*)::int n from clinic_people.day_shifts where person_id=$1 and day='2026-11-27' and active",[pr.id])).rows[0].n;
await db.exec(S);assert.equal(await cnt(),0,'default ends in rollback');
await db.exec(C);assert.equal(await cnt(),1,'commit inserts one shift');
const r=(await db.query("select source,period,grace_minutes,created_by,to_char(start_at at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI') s,to_char(end_at at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI') e from clinic_people.day_shifts where person_id=$1 and active",[pr.id])).rows[0];
assert.deepEqual([r.source,r.period,r.grace_minutes,r.created_by,r.s,r.e],['quick',1,10,sa.id,'2026-11-27 13:30','2026-11-27 21:30']);
await db.exec(C);assert.equal(await cnt(),1,'second run inserts nothing');
// another shift that day → stop
await db.exec("update clinic_people.day_shifts set start_at=start_at+interval '1 hour' where person_id='"+pr.id+"'");
await assert.rejects(()=>db.exec(C),/وردية تانية/);await db.exec('rollback').catch(()=>{});
await db.exec("delete from clinic_people.day_shifts where person_id='"+pr.id+"'");
// wrong person on the code → stop
await db.exec("update clinic_people.people set full_name='شخص تاني' where id='"+pr.id+"'");
await assert.rejects(()=>db.exec(C),/مش هدى/);await db.exec('rollback').catch(()=>{});
assert.equal(await cnt(),0);
// the read-only companion script runs on the same chain and writes nothing
const R=fs.readFileSync('scripts/sql/hr-hoda-2026-11-27-read.sql','utf8');assert.match(R,/read only/);await db.exec(R);assert.equal(await cnt(),0);
console.log('hr-hoda-quick-shift-sql: PASS');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1)});
