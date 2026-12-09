// ci:fast
// social_agent_owns + clinic_reception_agent_messages_flags v2 (mig 20261209100000, main chat 8: «الوكيل هو اللي بيرد على الصفحة دي»).
// PGlite: only GM / super admin can read or flip the switch, every real change is logged with who and when, the default is false/false
// (dashboard keeps replying), the agent's flags say agent_owns per page in both directions, guard, and the rollback restores v1.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG0='supabase/migrations/20261207730000_agent_messages_flags.sql',MIG='supabase/migrations/20261209100000_agent_owns_page.sql',RB='supabase/rollbacks/20261209100000_agent_owns_page.rollback.sql';
(async()=>{const db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;grant usage on schema public to anon,authenticated,service_role;
  create table public.social_settings(key text primary key,value jsonb not null default '{}'::jsonb,updated_at timestamptz not null default now());
  create table public.admins(id uuid primary key,name text,role text);
  create function public.my_admin_id() returns uuid language sql as $$select nullif(current_setting('test.me',true),'')::uuid$$;
  create function public.has_role(r text) returns boolean language sql as $$select current_setting('test.role',true)=r$$;
  grant execute on function public.my_admin_id() to authenticated; grant execute on function public.has_role(text) to authenticated;
  insert into public.admins values('00000000-0000-4000-8000-000000000001','GM One','general_manager'),('00000000-0000-4000-8000-000000000002','SA Two','super_admin'),('00000000-0000-4000-8000-000000000003','Rec Three','reception');`);
 await db.exec(fs.readFileSync(MIG0,'utf8'));
 const M=fs.readFileSync(MIG,'utf8');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);
 const GM='00000000-0000-4000-8000-000000000001',SA='00000000-0000-4000-8000-000000000002',REC='00000000-0000-4000-8000-000000000003';
 const as=async(id,role,sql,params)=>{await db.query("select set_config('test.me',$1,false),set_config('test.role',$2,false)",[id||'',role||'']);await db.exec('set role authenticated');try{return (await db.query(sql,params)).rows[0];}finally{await db.exec('reset role');}};
 const ao=(id,role,action,p)=>as(id,role,'select public.social_agent_owns($1,$2::jsonb) v',[action,JSON.stringify(p||{})]).then(r=>r.v);
 const flags=async()=>{await db.exec('set role service_role');try{return (await db.query('select public.clinic_reception_agent_messages_flags() v')).rows[0].v;}finally{await db.exec('reset role');}};
 // default: false/false, the dashboard keeps replying (autopilot row missing = on)
 let f=await flags();
 assert.deepEqual(f,{version:2,agent_owns:{sono:false,dr_dina:false},dashboard_autoreply:{sono:true,dr_dina:true},changed_at:null,changed_by:null});
 assert.deepEqual(Object.keys(f).sort(),['agent_owns','changed_at','changed_by','dashboard_autoreply','version'],'no top-level page keys (the live agent reads them as «agent replies»)');
 // role gate: reception / no login refused (read and write); flags not callable by authenticated
 await assert.rejects(()=>ao(REC,'reception','get'),/للمدير العام أو السوبر أدمن بس/);
 await assert.rejects(()=>ao(REC,'reception','set',{page:'sono',agent_owns:true}),/للمدير العام أو السوبر أدمن بس/);
 await assert.rejects(()=>ao(null,null,'get'),/سجّل دخولك الأول/);
 await assert.rejects(()=>as(GM,'general_manager','select public.clinic_reception_agent_messages_flags()'),/permission denied/);
 await assert.rejects(async()=>{await db.exec('set role anon');try{await db.query("select public.social_agent_owns('get')");}finally{await db.exec('reset role');}},/permission denied/);
 await assert.rejects(()=>as(GM,'general_manager','select count(*) from public.social_agent_owns_log'),/permission denied/,'log table only through the RPC');
 // validation
 await assert.rejects(()=>ao(GM,'general_manager','set',{page:'x',agent_owns:true}),/اختار الصفحة/);
 await assert.rejects(()=>ao(GM,'general_manager','set',{page:'sono'}),/حدد مين هيرد/);
 await assert.rejects(()=>ao(GM,'general_manager','set',{page:'sono',agent_owns:'true'}),/حدد مين هيرد/);
 await assert.rejects(()=>ao(GM,'general_manager','drop'),/إجراء غير معروف/);
 // direction 1: GM hands Sono to the agent
 let g=await ao(GM,'general_manager','set',{page:'sono',agent_owns:true,note:'  الوكيل جاهز  '});
 assert.deepEqual(g.agent_owns,{sono:true,dr_dina:false});assert.deepEqual(g.dashboard_autoreply,{sono:false,dr_dina:true});
 assert.equal(g.log.length,1);assert.deepEqual([g.log[0].page,g.log[0].agent_owns,g.log[0].by,g.log[0].note],['sono',true,'GM One','الوكيل جاهز']);assert(g.log[0].at);
 f=await flags();assert.deepEqual([f.agent_owns,f.dashboard_autoreply,f.sono,f.dr_dina,f.changed_by],[{sono:true,dr_dina:false},{sono:false,dr_dina:true},undefined,undefined,'GM One']);assert(f.changed_at);
 // same value again: no new log row
 g=await ao(GM,'general_manager','set',{page:'sono',agent_owns:true});assert.equal(g.log.length,1,'no-op is not logged');
 // SA hands Dr Dina over too, then direction 2: SA gives Sono back to the dashboard
 await ao(SA,'super_admin','set',{page:'dr_dina',agent_owns:true});
 g=await ao(SA,'super_admin','set',{page:'sono',agent_owns:false});
 assert.deepEqual(g.agent_owns,{sono:false,dr_dina:true});assert.equal(g.log.length,3);assert.deepEqual([g.log[0].page,g.log[0].agent_owns,g.log[0].by],['sono',false,'SA Two']);
 f=await flags();assert.deepEqual([f.agent_owns,f.dashboard_autoreply,f.changed_by],[{sono:false,dr_dina:true},{sono:true,dr_dina:false},'SA Two']);
 // autopilot messages off: the dashboard replies on no page, agent_owns unchanged
 await db.query(`insert into public.social_settings(key,value) values('autopilot','{"comments":true,"messages":false}')`);
 f=await flags();assert.deepEqual([f.agent_owns,f.dashboard_autoreply,f.sono,f.dr_dina],[{sono:false,dr_dina:true},{sono:false,dr_dina:false},undefined,undefined]);
 g=await ao(GM,'general_manager','get');assert.equal(g.autopilot_messages,false);
 // a broken stored value reads as false (dashboard replies) and the next set repairs it
 await db.query(`update public.social_settings set value='{"sono":"yes","dr_dina":1}' where key='agent_owns'`);
 assert.deepEqual((await flags()).agent_owns,{sono:false,dr_dina:false});
 g=await ao(GM,'general_manager','set',{page:'dr_dina',agent_owns:true});assert.deepEqual(g.agent_owns,{sono:false,dr_dina:true});
 assert.deepEqual((await db.query(`select value from public.social_settings where key='agent_owns'`)).rows[0].value,{sono:false,dr_dina:true});
 // edge allowlist still has the flags RPC
 assert.match(fs.readFileSync('supabase/functions/clinic-reception-agent/index.ts','utf8'),/"clinic_reception_agent_messages_flags"/);
 // rollback: v1 back (agent_messages based, service_role only), RPCs gone, log + setting kept
 await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal((await db.query(`select to_regprocedure('public.social_agent_owns(text,jsonb)') r`)).rows[0].r,null);
 assert.equal((await db.query(`select to_regprocedure('public.social_agent_owns_value()') r`)).rows[0].r,null);
 assert.deepEqual(await flags(),{sono:false,dr_dina:false},'v1 shape back');
 assert.equal((await db.query(`select count(*)::int n from public.social_agent_owns_log`)).rows[0].n,4,'history kept');
 await assert.rejects(()=>as(GM,'general_manager','select public.clinic_reception_agent_messages_flags()'),/permission denied/);
 console.log('PASS agent owns page (mig 20261209100000): GM/SA only, set/get both directions, change log with who+when, no-op not logged, default false/false, flags v2 per page + autopilot (no top-level page keys), bad value → false, guard, rollback to v1.');
})().catch(e=>{console.error(e);process.exit(1);});
