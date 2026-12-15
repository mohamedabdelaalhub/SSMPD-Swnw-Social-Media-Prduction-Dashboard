// ci:fast
// 20261215240000 — «قيود بتاريخ مختلف»: the owner list windows its rows on their WORK day (clinic_reception.business_day(e.at)), not the
// Cairo calendar date. PGlite with the REAL business_day (20261127340000) and the REAL clinic_finance_business_date body (20261214240000) +
// small stand-ins. Work day D: one row at D 05:00 Cairo and one at D+1 02:00 Cairo (same work day D), one at D+1 05:00 (work day D+1).
// Before: the list for D..D misses the 02:00 row and the list for D+1 wrongly shows it. After: both rows on D, the 05:00 next-day row on
// D+1; a row made now is always in the default window. Double apply refused; exact rollback; live body == migration body.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG=fs.readFileSync('supabase/migrations/20261215240000_business_date_night_list.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261215240000_business_date_night_list.rollback.sql','utf8');
{const L=fs.readFileSync('tests/business-date-night-list-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(L.trim(),/\nrollback;$/);}
const cut=(file,start,end)=>{const t=fs.readFileSync('supabase/migrations/'+file,'utf8'),i=t.indexOf(start);assert(i>=0,start);const j=t.indexOf(end,i);assert(j>=0,end);return t.slice(i,j+end.length);};
(async()=>{const db=new PGlite(),q=async(s,p)=>(await db.query(s,p)).rows;
 const SA='11111111-1111-4111-8111-111111111111';
 await db.exec(`create role anon;create role authenticated;create schema clinic_reception;create schema clinic_finance;
  create table public.admins(id uuid primary key,role text,active boolean default true);insert into public.admins values('${SA}','super_admin',true);
  create function public.my_admin_id() returns uuid language sql stable as $$select '${SA}'::uuid$$;
  create function public.has_role(r text) returns boolean language sql stable as $$select r='super_admin'$$;
  create table clinic_reception.settings(id boolean primary key default true,business_day_cutoff time);insert into clinic_reception.settings(id) values(true);
  create table clinic_reception.providers(id uuid primary key,name text);create table public.inventory_branches(id uuid primary key,name text);
  create table clinic_reception.journal_lines(entry_id uuid,debit numeric);create table clinic_finance.lines(entry_id uuid,debit numeric);
  create table clinic_finance.business_date_settings(id boolean primary key default true,locked_day_mode text not null default 'post_today',max_back_days integer not null default 7,applied_at timestamptz not null default now(),updated_by uuid,updated_at timestamptz,reason text);
  insert into clinic_finance.business_date_settings(id) values(true);
  create table clinic_finance.business_date_exceptions(id bigint generated always as identity primary key,entry_id uuid not null,ledger text not null,source text not null,description text,
   wanted_day date not null,used_day date not null,reason text not null,doctor_key text,provider_id uuid,visit_id uuid,branch_id uuid,created_by uuid,at timestamptz not null default now());`);
 await db.exec(cut('20261127340000_business_day.sql','create function clinic_reception.business_day_cutoff()','$$;'));
 await db.exec(cut('20261127340000_business_day.sql','create function clinic_reception.business_day(p_at timestamptz default now())','$$;'));
 await db.exec(cut('20261214240000_business_date.sql','create function public.clinic_finance_business_date(','end $$;'));
 const D='2026-12-10',ins=(at,src)=>q("insert into clinic_finance.business_date_exceptions(entry_id,ledger,source,wanted_day,used_day,reason,at) values(gen_random_uuid(),'finance',$1,'2026-12-20','2026-12-10','future',$2)",[src,at]);
 await ins('2026-12-10T05:00:00+02:00','d-0500');await ins('2026-12-11T02:00:00+02:00','d-night-0200');await ins('2026-12-11T05:00:00+02:00','next-0500');await ins(new Date().toISOString(),'now');
 const list=async p=>(await q("select public.clinic_finance_business_date('list',$1::jsonb) r",[JSON.stringify(p||{})]))[0].r;
 const src=r=>r.rows.map(x=>x.source).sort();
 assert.equal((await q("select clinic_reception.business_day('2026-12-11T02:00:00+02:00') d"))[0].d.toISOString().slice(0,10),D,'02:00 is still work day D');
 const def0=(await q("select pg_get_functiondef('public.clinic_finance_business_date(text,jsonb)'::regprocedure) d"))[0].d;
 // before: the calendar window
 assert.deepEqual(src(await list({from:D,to:D})),['d-0500'],'before: the night row is missing from its work day');
 assert.deepEqual(src(await list({from:'2026-12-11',to:'2026-12-11'})),['d-night-0200','next-0500'],'before: …and shows on the next day');
 // the fix
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 assert.deepEqual(src(await list({from:D,to:D})),['d-0500','d-night-0200'],'after: 05:00 and the next 02:00 are the same work day');
 assert.deepEqual(src(await list({from:'2026-12-11',to:'2026-12-11'})),['next-0500']);
 assert(src(await list()).includes('now'),'a row made now is in the default window at any hour');
 const def1=(await q("select pg_get_functiondef('public.clinic_finance_business_date(text,jsonb)'::regprocedure) d"))[0].d;
 assert.equal(def1,def0.replace("where (e.at at time zone 'Africa/Cairo')::date between f and t","where clinic_reception.business_day(e.at) between f and t"),'only that line changed');
 // rollback
 await db.exec(RB);assert.equal((await q("select pg_get_functiondef('public.clinic_finance_business_date(text,jsonb)'::regprocedure) d"))[0].d,def0,'exact rollback');
 assert.equal((await q("select to_regclass('clinic_finance.business_date_night_saved_defs') t"))[0].t,null);
 console.log('PASS business-date night list: rows windowed on their work day (D 05:00 + D+1 02:00 → D; D+1 05:00 → D+1), a row made now always in the default window; one line changed; double apply refused; exact rollback');
})().catch(e=>{console.error(e);process.exit(1);});
