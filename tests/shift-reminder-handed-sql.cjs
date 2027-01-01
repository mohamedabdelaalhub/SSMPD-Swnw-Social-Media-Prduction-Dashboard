// ci:fast
// 20261218120000 «اللي سلّم ما يتسألش تاني» (owner bug 2026-12-18, Mazen): the reception shift stayed 'open' after its linked FINANCE
// shift was handed over, so the home dialog kept saying «اقفل ورديتك … تسليم». The real clinic_reception_shift_reminder() + the patch:
// finance shift still open → unchanged (close_due when punched out); ended with a colleague handover waiting → 'handed' + the colleague's
// name; with a main-treasury transfer waiting → 'handed' «الخزينة الرئيسية»; received → 'hidden'; a reception shift with no finance link
// → unchanged; double apply refused; rollback restores the exact body. Sample data only.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception-bridge.cjs');
const MIG=fs.readFileSync('supabase/migrations/20261218120000_shift_reminder_handed.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218120000_shift_reminder_handed.rollback.sql','utf8');
{const L=fs.readFileSync('tests/shift-reminder-handed-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
(async()=>{const {db,as,call,owner,id}=await boot();
 try{
  await db.exec("alter table admins add column if not exists user_id uuid;alter table admins add column if not exists name text;create table if not exists admin_extra_roles(admin_id uuid,role text);create or replace function public.is_super() returns boolean language sql stable as $$select has_role('super_admin')$$;");
  const load=s=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(x=>x.endsWith('_'+s+'.sql')),'utf8');
  await db.exec(load('human_resources_workspace'));await db.exec(load('live_presence'));
  await db.exec(`create table stub_eval(person_id uuid, first_in timestamptz, exp_start timestamptz, exp_end timestamptz, status text);
   create or replace function clinic_people.attendance_eval(p_day date, p_now timestamptz default now())
   returns table(person_id uuid, template_id uuid, template_name text, color text, grace integer, exp_start timestamptz, exp_end timestamptz,
     device_user_id integer, first_in timestamptz, status text, late_min integer, since_start integer, excused boolean)
   language sql stable as $$ select s.person_id, null::uuid, null, null, 0, s.exp_start, s.exp_end, null::int, s.first_in, s.status, 0, 0, false from stub_eval s $$;
   alter table clinic_finance.shifts add column if not exists ended_at timestamptz;alter table clinic_finance.shifts add column if not exists is_main boolean not null default false;
   create table if not exists clinic_finance.peer_handovers(id uuid primary key default gen_random_uuid(),from_shift uuid,to_shift uuid,amount numeric,status text,created_at timestamptz default now());
   create table if not exists clinic_finance.treasury_transfers(id uuid primary key default gen_random_uuid(),from_shift uuid,amount numeric,status text,created_at timestamptz default now());`);
  await db.exec(load('reception_shift_reminder'));
  const rec=id(4),peer=id(3);await owner("update admins set name='زميلة الاستقبال' where id=$1",[peer]);
  const person=(await owner("insert into clinic_people.people(full_name,admin_id,status,created_by) values('موظف استقبال',$1,'active',$2) returning id",[rec,id(1)]))[0].id;
  await owner("insert into clinic_people.device_user_map(device_id,device_user_id,person_id) values('k14',7,$1)",[person]);
  const ago=m=>new Date(Date.now()-m*60000).toISOString();
  await owner('insert into stub_eval values($1,$2,$3,$4,$5)',[person,ago(30),ago(30),ago(-400),'present']);
  await owner("insert into clinic_people.device_punches(device_id,device_user_id,ts,punch) values('k14',7,$1,0),('k14',7,$2,1)",[ago(30),ago(1)]);   // punched out
  const ask=async()=>{await as(4);return call('clinic_reception_shift_reminder',[]);};
  const ws=(await owner("insert into clinic_reception.workspaces(name,mode,owner_id) values('ws','live',$1) returning id",[id(1)]))[0].id;
  const reg=(await owner("insert into clinic_reception.registers(workspace_id,name,direction) values($1,'خزينة','receive') returning id",[ws]))[0].id;
  const fsh=async(cashier,status,ended)=>{const freg=(await owner("insert into clinic_finance.registers(name,petty_limit,created_by) values('درج '||gen_random_uuid(),0,$1) returning id",[id(1)]))[0].id;
   return (await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,status,opening_book,ended_at) values($1,$2,gen_random_uuid(),$3,0,$4) returning id",[freg,cashier,status,ended]))[0].id;};
  const mine=await fsh(rec,'open',null),hers=await fsh(peer,'open',null);
  await owner("insert into clinic_reception.shifts(workspace_id,register_id,cashier_id,status,opened_at,finance_shift_id) values($1,$2,$3,'open',now()-interval '20 minutes',$4)",[ws,reg,rec,mine]);
  let r=await ask();assert.equal(r.state,'close_due','before: punched out, finance shift open');assert.equal(r.reason,'punched_out');
  await owner("update clinic_finance.shifts set status='submitted',ended_at=now() where id=$1",[mine]);
  const h=(await owner("insert into clinic_finance.peer_handovers(from_shift,to_shift,amount,status) values($1,$2,5710,'pending') returning id",[mine,hers]))[0].id;
  r=await ask();assert.equal(r.state,'close_due','before the patch: still asks (the bug)');
  await db.exec('reset role');await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
  r=await ask();assert.equal(r.state,'handed','handed to a colleague, waiting');assert.equal(r.receiver,'زميلة الاستقبال');assert.equal(+r.amount,5710);
  await owner("update clinic_finance.peer_handovers set status='accepted' where id=$1",[h]);r=await ask();assert.equal(r.state,'hidden','received → nothing');assert.equal(r.why,'handed');
  await owner("insert into clinic_finance.treasury_transfers(from_shift,amount,status) values($1,1160,'pending')",[mine]);r=await ask();assert.equal(r.state,'handed');assert.equal(r.receiver,'الخزينة الرئيسية');
  await owner("update clinic_finance.shifts set status='open',ended_at=null where id=$1",[mine]);r=await ask();assert.equal(r.state,'close_due','finance shift open again → unchanged');
  await owner("update clinic_reception.shifts set finance_shift_id=null where cashier_id=$1",[rec]);r=await ask();assert.equal(r.state,'close_due','no finance link → unchanged');
  const before=(await owner("select def from clinic_reception.shift_reminder_saved_defs"))[0].def;await db.exec('reset role');await db.exec(RB);
  assert.equal((await owner("select pg_get_functiondef('public.clinic_reception_shift_reminder()'::regprocedure) d"))[0].d,before,'rollback exact');
  if(process.env.STANDIN){await db.exec("reset role;update admins set user_id=id;alter table admins add column if not exists created_at timestamptz default now();");
   const r2=await db.exec(fs.readFileSync('tests/shift-reminder-handed-live-rollback.sql','utf8').replace(/\nrollback;\s*$/,'\n'));for(const x of r2.filter(x=>x.rows&&x.rows.length).at(-1).rows)console.log(x.n,x.ok,x.chk,'|',(x.detail||'').slice(0,80));await db.exec('rollback');}
  console.log('PASS shift reminder after handover: open finance shift unchanged; ended + colleague waiting → handed (name); main transfer waiting → handed «الخزينة الرئيسية»; received → hidden; no link unchanged; double apply refused; rollback exact');
 }finally{await db.close();}
})().catch(e=>{console.error(e);process.exit(1);});
