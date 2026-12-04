// ci:fast
// 20261202250000: the platform share counts «كشف» (consult_kind K) only — استشارة (S) no longer — in platform_cut (doctor fee),
// month_end_lines (what the centre owes the platform) and ec_claim_audit (visits not in the claim). The real definitions of
// platform_cut and month_end_lines are loaded from their migrations; rollback restores K + S; applying twice is refused.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const grab=(file,start,end)=>{const s=fs.readFileSync('supabase/migrations/'+file,'utf8');const i=s.indexOf(start);assert.ok(i>=0,start);const j=s.indexOf(end,i);assert.ok(j>i,end);return s.slice(i,j+end.length);};
(async()=>{const db=new PGlite(),one=async(s,p)=>(await db.query(s,p)).rows[0];
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;create schema clinic_finance;
  create table clinic_reception.auto_time_saved_defs(name text primary key,def text not null);
  create table clinic_reception.workspaces(id uuid primary key,mode text);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(),name text,pricing_service_id uuid);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,service_id uuid,source text,discount_kind text,starts_at timestamptz);
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),appointment_id uuid,visit_no int);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,status text,price numeric,quantity numeric default 1,discount numeric default 0,net_revenue numeric,completed_at timestamptz,created_at timestamptz default now());
  create table clinic_finance.month_end_parties(key text primary key,percent numeric);
  create table clinic_finance.month_end_items(party text,day date,ref text,description text,amount numeric,voided_at timestamptz);
  insert into clinic_finance.month_end_parties values('vezeeta',25);
  insert into clinic_reception.workspaces values('11111111-1111-1111-1111-111111111111','live');`);
 await db.exec(grab('20261124210000_auto_book_consult_only.sql','create function clinic_reception.consult_kind(p_text text)','$$;'));
 await db.exec(grab('20261126200000_platform_doctor_fee.sql','create function clinic_reception.platform_cut(','\n$$;'));
 await db.exec(grab('20261126180000_platform_audit.sql','create or replace function clinic_finance.month_end_lines(','end $$;'));
 // ec_claim_audit: only its platform-visit filter matters here
 await db.exec(`create function clinic_finance.ec_claim_audit(p_claim uuid) returns jsonb language plpgsql stable as $f$ begin
   return (select coalesce(jsonb_agg(s.name order by s.name),'[]') from clinic_reception.appointments a join clinic_reception.services s on s.id=a.service_id
     where coalesce(clinic_reception.consult_kind(s.name), '') in ('K', 'S') and a.source='vezeeta'); end $f$;`);
 const WS='11111111-1111-1111-1111-111111111111';
 const mk=async name=>{const s=(await one('insert into clinic_reception.services(name) values($1) returning id',[name])).id;
   const a=(await one("insert into clinic_reception.appointments(workspace_id,service_id,source,starts_at) values($1,$2,'vezeeta','2026-12-02 10:00+02') returning id",[WS,s])).id;
   const v=(await one('insert into clinic_reception.visits(appointment_id,visit_no) values($1,1) returning id',[a])).id;
   return (await one("insert into clinic_reception.orders(workspace_id,visit_id,service_id,status,price) values($1,$2,$3,'completed',600) returning id",[WS,v,s])).id;};
 const K=await mk('كشف الاستشاري'),S=await mk('استشارة نفسية'),F=await mk('متابعة'),J=await mk('جلسة علاج نفسي');
 const cut=async o=>+(await one('select clinic_reception.platform_cut($1,600) c',[o])).c;
 const owed=async()=>(await db.query("select description,amount from clinic_finance.month_end_lines('vezeeta','2026-12-01','2026-12-31') order by description")).rows.map(r=>r.description+':'+(+r.amount));
 const claim=async()=>(await one('select clinic_finance.ec_claim_audit(null) r')).r;
 // before: K and S
 assert.equal(await cut(K),150);assert.equal(await cut(S),150);assert.equal(await cut(F),0);assert.equal(await cut(J),0);
 assert.deepEqual(await owed(),['استشارة نفسية:150','كشف الاستشاري:150']);
 const M=fs.readFileSync('supabase/migrations/20261202250000_platform_cut_kashf_only.sql','utf8');
 await db.exec(M);
 assert.equal(await cut(K),150,'كشف: 25% off');assert.equal(await cut(S),0,'استشارة: nothing');assert.equal(await cut(F),0);assert.equal(await cut(J),0,'جلسة: nothing');
 assert.deepEqual(await owed(),['كشف الاستشاري:150'],'month end: كشف only');
 assert.deepEqual(await claim(),['كشف الاستشاري']);
 await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // rollback restores K + S
 await db.exec(fs.readFileSync('supabase/rollbacks/20261202250000_platform_cut_kashf_only.rollback.sql','utf8'));
 assert.equal(await cut(S),150);assert.deepEqual(await owed(),['استشارة نفسية:150','كشف الاستشاري:150']);assert.equal((await claim()).length,2);
 assert.equal((await one("select count(*)::int n from clinic_reception.auto_time_saved_defs")).n,0);
 // a changed definition is refused, nothing half-applied
 await db.exec(`create or replace function clinic_finance.ec_claim_audit(p_claim uuid) returns jsonb language sql as $f$ select '[]'::jsonb $f$`);
 await assert.rejects(()=>db.exec(M),/مش النسخة المتوقعة/);await db.exec('rollback');
 assert.equal(await cut(S),150,'nothing changed');
 console.log('platform cut kashf only sql: ok');
})().catch(e=>{console.error(e);process.exit(1);});
