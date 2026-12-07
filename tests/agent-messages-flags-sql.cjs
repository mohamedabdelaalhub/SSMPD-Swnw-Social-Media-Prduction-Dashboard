// ci:fast
// public.clinic_reception_agent_messages_flags() (mig 20261207730000; WhatsApp-agent request via main chat 7: «مايبقاش في ردّين على
// ماسنجر/إنستجرام»). PGlite: service_role only (authenticated / anon refused), {"sono","dr_dina"} from social_settings 'agent_messages',
// false / false when the row, a key, or a boolean is missing; the edge allowlist has it; idempotency guard; rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG='supabase/migrations/20261207730000_agent_messages_flags.sql',RB='supabase/rollbacks/20261207730000_agent_messages_flags.rollback.sql';
(async()=>{const db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;grant usage on schema public to anon,authenticated,service_role;
  create table public.social_settings(key text primary key,value jsonb not null default '{}'::jsonb,updated_at timestamptz not null default now());`);
 const M=fs.readFileSync(MIG,'utf8');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);
 const call=async role=>{await db.exec('reset role;set role '+role);try{return (await db.query('select public.clinic_reception_agent_messages_flags() v')).rows[0].v;}finally{await db.exec('reset role');}};
 for(const r of ['authenticated','anon'])await assert.rejects(()=>call(r),/permission denied/,r+' refused');
 assert.deepEqual(await call('service_role'),{sono:false,dr_dina:false},'no row → false/false');
 await db.query(`insert into public.social_settings(key,value) values('agent_messages','{"sono":true}')`);
 assert.deepEqual(await call('service_role'),{sono:true,dr_dina:false},'missing key → false');
 await db.query(`update public.social_settings set value='{"sono":false,"dr_dina":true,"other":1}' where key='agent_messages'`);
 assert.deepEqual(await call('service_role'),{sono:false,dr_dina:true});
 await db.query(`update public.social_settings set value='{"sono":"true","dr_dina":null}' where key='agent_messages'`);
 assert.deepEqual(await call('service_role'),{sono:false,dr_dina:false},'non-boolean → false');
 assert.match(fs.readFileSync('supabase/functions/clinic-reception-agent/index.ts','utf8'),/"clinic_reception_agent_messages_flags"/,'edge allowlist');
 await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal((await db.query(`select to_regprocedure('public.clinic_reception_agent_messages_flags()') r`)).rows[0].r,null);
 assert.equal((await db.query(`select count(*)::int n from public.social_settings`)).rows[0].n,1,'social_settings untouched');
 console.log('PASS agent messages flags (mig 20261207730000): service_role only (authenticated/anon refused), {sono,dr_dina} from social_settings, missing row/key/non-boolean → false, edge allowlist, guard, rollback.');
})().catch(e=>{console.error(e);process.exit(1);});
