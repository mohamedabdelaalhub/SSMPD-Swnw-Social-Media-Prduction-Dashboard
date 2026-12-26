// ci:fast
// 20261224300000 one cash figure per drawer: the spending limit, «المتاح للتسليم» and shift_available are the same number = what is really in the drawer.
// The same random days (collect, spend, send, refuse, cancel, receive, count over or short, end, open again, the main safe) run twice, before the file and after it:
// before it the figures are wrong many times, after it never once.
const boot=require('./helpers/simple-shifts.cjs'),fs=require('fs'),assert=require('assert/strict');
const file='20261224300000_one_cash_figure',M=fs.readFileSync(`supabase/migrations/${file}.sql`,'utf8'),RB=fs.readFileSync(`supabase/rollbacks/${file}.rollback.sql`,'utf8'),L=fs.readFileSync('tests/one-cash-figure-live-rollback.sql','utf8'),PAY=fs.readFileSync('tests/fixtures/doctor-payout-before-review.live.sql','utf8');
const part=(s,n)=>s.split(`-- >>> ${n} >>>\n`)[1].split(`\n-- <<< ${n} <<<`)[0];
const patches=[...M.matchAll(/\('([^']+)', (\d+), \$a\$([\s\S]*?)\$a\$, \$b\$([\s\S]*?)\$b\$\)/g)].map(m=>({sig:m[1],a:m[3],b:m[4]}));
const rng=seed=>()=>{seed=(seed*1664525+1013904223)>>>0;return seed/4294967296;};

async function setup(){
 const x=await boot(),{db,mig}=x;
 await db.exec("reset role;create table if not exists public.admin_extra_roles(admin_id uuid,role text);create or replace function clinic_reception.shift_guard_state() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$ select null::jsonb $$;");
 await db.exec(mig('20261218180000'));   // the receiver may count a different amount: a colleague …
 {const f=mig('20261218220000'),a=f.indexOf('create table clinic_finance.main_receive_saved'),g='grant execute on function public.clinic_finance_treasury_command(text, jsonb, uuid) to authenticated;',e=f.indexOf(g,a);assert.ok(a>0&&e>a);await db.exec(f.slice(a,e+g.length));}   // … and the main safe: the real receipt
 for(const n of ['20261223120000','20261223140000','20261223150000','20261223160000','20261223170000'])await db.exec(mig(n));
 await db.exec("alter table clinic_finance.cash_cases add column if not exists carried_duplicate boolean not null default false, add column if not exists original_difference numeric(14,2);create table clinic_finance.platform_custody(register_id uuid primary key, active boolean default true);");
 for(const n of ['20261124190000','20261125050000','20261208920000','20261223234000'])await db.exec(mig(n));
 {const f=mig('20261223235000');await db.exec(f.slice(f.indexOf('alter function clinic_finance.case_settle_amount(uuid) rename'),f.indexOf('create function public.clinic_finance_case_reopen')));}
 await db.exec(mig('20261223236000'));await db.exec(mig('20261224120000'));
 {const f=mig('20261224150000'),a=f.indexOf('create function clinic_finance.cash_short_text'),e=f.indexOf('end $$;',a);assert.ok(a>0&&e>a);await db.exec(f.slice(a,e+7));}   // the real sentence
 // functions of other parts that this fixture does not carry: only their lines this file changes (their behaviour is in the live dry-run)
 await db.exec('set check_function_bodies=off');
 // the doctor's payout exactly as it is on the server (its md5 is checked, so an old text here cannot pass again)
 await db.exec(PAY);assert.equal((await db.query("select md5(pg_get_functiondef('clinic_finance.doctor_payout_before_review(text,jsonb,uuid)'::regprocedure)) h")).rows[0].h,'80e7fa42090dd4bbc51fcceaea7797cf');
 const by={};for(const p of patches)(by[p.sig]=by[p.sig]||[]).push(p.a);
 for(const [sig,as] of Object.entries(by))if(!await x.has(sig)||/shift_guard_state/.test(sig))await db.exec(`create or replace function ${sig.replace('shift_guard_state()','shift_guard_state_before_simple()')} returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $x$ begin /* ${as.join('\n')} */ return null; end $x$`);
 // the live line guard lets a collection drawer pay some spends; here one source stands for them
 await db.exec(`do $x$ declare d text:=pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure);a text:=$a$e.source<>'treasury_transfer_out'$a$;begin if position(a in d)=0 then raise exception 'guard';end if;execute replace(d,a,$b$e.source not in ('treasury_transfer_out','deposit')$b$);end $x$;`);
 // blind counting is off on live (owner: no screen hides a figure)
 await db.exec('create or replace function clinic_finance.blind_mask(p jsonb) returns jsonb language sql stable security definer set search_path=pg_catalog,public as $x$ select p $x$');
 return x;
}
const shape=async db=>{await db.exec('reset role');return JSON.stringify((await db.query(`select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) d,(select string_agg(a::text,',' order by a::text) from unnest(proacl) a) g from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname in ('clinic_finance','clinic_reception','public') and prokind='f'
  union all select c.oid::regclass::text,c.relkind::text,null from pg_class c join pg_namespace s on s.oid=c.relnamespace where nspname='clinic_finance' order by 1`)).rows);};

// one set of random days; returns how many figures were wrong and how many times a button answered wrongly
async function days(x,seed,steps){
 const {db,as,key,id,owner,call,open,collect,treasury,main}=x,r=rng(seed),pick=a=>a[Math.floor(r()*a.length)],amt=()=>Math.ceil(r()*60)*5;
 const one=async(q,a=[])=>(await owner(q,a))[0],N=Number,ph=(a,p)=>call('clinic_finance_peer_handover',[a,p,key()]),ok=async f=>{try{return [true,await f()];}catch(e){await db.exec('rollback').catch(()=>{});assert.match(e.message,/النقد المتاح تغير|المتاح|أقل|أكبر|يتجاوز|لا يكفي|حسب الدفاتر/,e.message);return [false];}};
 let safeLim=()=>Math.min(book,phys==null?book:phys),phys=null;const D=[{who:4,r:x.r1},{who:5,r:x.r2},{who:7,r:x.r3}],way=[],bad=[],odd=[];let safe,book=0;
 const safeOpen=async()=>{await as(3);safe=(await one("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book,is_main) select $1,$2,$3,clinic_finance.treasury_balance($1),true returning id",[main.id,id(3),key()])).id;};
 const post=async(who,shift,src,a,credit)=>{await as(who);await db.exec('reset role');return db.query('select clinic_finance.post($1,$2,$3,$4,$5,$6,$7)',[src,key(),'تجربة',shift,credit==='1111'?(src==='deposit'?'1112':'5216'):'1111',credit,a]);};
 for(const d of D){d.s=(await open(d.who,d.r)).id||(await one("select id from clinic_finance.shifts where register_id=$1 and status='open' and ended_at is null",[d.r.id])).id;d.has=0;}
 await safeOpen();
 const check=async why=>{for(const d of [...D,{s:safe,has:book,safe:true}]){
   const v=await one('select clinic_finance.cash_limit($1)::float l,clinic_finance.shift_available($1)::float a',[d.s]);const lim=d.safe?Math.max(0,safeLim()):d.has;if(v.l!==lim)bad.push([why,d.safe?'safe':d.who,'limit',v.l,lim]);if(v.a!==d.has)bad.push([why,d.safe?'safe':d.who,'available',v.a,d.has]);
   if(!d.safe){await as(d.who);const o=(await ph('options',{})).shift;if(N(o.available)!==d.has||N(o.cash)!==d.has)bad.push([why,d.who,'screen',N(o.available),d.has]);}}};
 const answer=(did,should,why)=>{if(did!==should)odd.push([why,did?'allowed':'refused']);};
 // the whole drawer sent and counted less, equal or more on arrival, at the main safe and by a colleague (the first random days did not meet «all of it» and «less» together)
 for(const [t,cnt] of [[1,300],[1,395],[1,400],[1,500],[0,300],[0,395],[0,400],[0,500]]){const d=D[0],to=D[1],why=(t?'safe':'colleague')+' counts '+cnt+' of 400';if(d.has<400)await collect(d.s,400-d.has,d.who);d.has=400;await as(d.who);
  const h=t?await treasury('transfer_request',{from_shift:d.s,to_register:main.id,amount:400,reason:'تسليم للخزنة',reference:'ALL-'+cnt}):await ph('request',{from_shift:d.s,to_shift:to.s,amount:400});d.has=0;await check(why+', sent');
  await as(t?3:to.who);const [did]=await ok(()=>t?treasury('transfer_review',{id:h.id,approve:true,note:'استلام',counted:cnt}):ph('accept',{id:h.id,counted:cnt,note:'العد مختلف'}));answer(did,true,why);
  if(!did){if(t){await as(3);await treasury('transfer_review',{id:h.id,approve:false,note:'رجوع'});}else{await as(d.who);await ph('cancel',{id:h.id});}d.has=400;}else if(t)book+=cnt;else to.has+=cnt;await check(why);}
 for(let i=0;i<steps;i++){const d=pick(D),k=r();let why;
  if(k<.27){const a=amt();await collect(d.s,a,d.who);d.has+=a;why='collect';}
  else if(k<.45){const a=Math.max(5,r()<.5?d.has:amt());const [did]=await ok(()=>post(d.who,d.s,'deposit',a,'1111'));answer(did,a<=d.has,'spend');if(did)d.has-=a;why='spend';}
  else if(k<.63){const to=pick(D.filter(z=>z!==d)),a=r()<.3?Math.max(5,d.has):amt();if(way.some(w=>w.d===d&&w.t))continue;await as(d.who);const [did,h]=await ok(()=>ph('request',{from_shift:d.s,to_shift:to.s,amount:a}));answer(did,a<=d.has,'send');if(did){d.has-=a;way.push({d,to,id:h.id,a});}why='send';}
  else if(k<.70){if(way.some(w=>w.d===d))continue;const a=r()<.4?Math.max(5,d.has):amt();await as(d.who);const [did,t]=await ok(()=>treasury('transfer_request',{from_shift:d.s,to_register:main.id,amount:a,reason:'تسليم للخزنة',reference:'T-'+i}));answer(did,a<=d.has,'to the safe');if(did){d.has-=a;way.push({d,t:true,id:t.id,a});}why='to the safe';}
  else if(k<.88){if(!way.length)continue;const w=way.splice(Math.floor(r()*way.length),1)[0],yes=r()<.7;
   if(w.t){await as(3);const got=yes&&w.a>10?w.a+pick([0,0,10,-10]):w.a;const [did]=await ok(()=>treasury('transfer_review',yes?{id:w.id,approve:true,note:'استلام',counted:got}:{id:w.id,approve:false,note:'استلام'}));answer(did,true,'safe receives');if(!did)way.push(w);else if(yes){book+=got;if(phys!=null)phys+=got;}else w.d.has+=w.a;}
   else{await as(yes?w.to.who:r()<.5?w.to.who:w.d.who);const me=yes?'accept':null;let got=w.a;const [did]=await ok(async()=>{if(me){got=w.a>10?w.a+pick([0,0,0,10,-10]):w.a;return ph('accept',{id:w.id,counted:got,note:'العد مختلف'});}try{return await ph('reject',{id:w.id,note:'مش وقته'});}catch(e){await as(w.d.who);return ph('cancel',{id:w.id});}});answer(did,true,'colleague receives');if(!did)way.push(w);else if(yes)w.to.has+=got;else w.d.has+=w.a;}why=(yes?'receive':'refuse')+(w.t?' safe':'');}
  else if(k<.95){   // count, 10 over, 10 short or exact, end, and the same drawer opens again
   if(way.some(w=>w.d===d||w.to===d))continue;const to=pick(D.filter(z=>z!==d)),c=d.has+pick([0,10,-10]);if(c<=0||way.some(w=>w.d===to&&w.t))continue;await as(d.who);const h=await ph('request',{from_shift:d.s,to_shift:to.s,end_shift:true,counts:{'5':c/5},note:'فرق في العد'});await as(to.who);await ph('accept',{id:h.id,counted:c});to.has+=c;
   d.s=(await open(d.who,d.r)).id||(await one("select id from clinic_finance.shifts where register_id=$1 and status='open' and ended_at is null",[d.r.id])).id;d.has=0;why='end';}
  else if(k<.98){const a=Math.max(5,r()<.5?book:amt());const [did]=await ok(()=>post(3,safe,'deposit',a,'1111'));answer(did,a<=safeLim(),'safe pays');if(did){book-=a;if(phys!=null)phys-=a;}why='safe pays';}
  else{const over=pick([0,10,-10]);if(book+over<0)continue;await owner("update clinic_finance.shifts set status='submitted',closed_at=clock_timestamp(),counted=$2,close_event_no=(select max(event_no) from clinic_finance.entries) where id=$1",[safe,book+over]);phys=book+over;await safeOpen();why='safe counted';}
  await check(i+' '+why);}
 return {bad,odd};
}
(async()=>{
 assert.equal(part(L,'body'),part(M,'body'),'live dry-run body == migration body');assert.equal(part(L,'rollback'),part(RB,'rollback'),'live dry-run rollback == rollback file');assert.match(L,/\nrollback;\s*$/);assert.ok(!/\bcommit;/i.test(L),'never commits');
 const seeds=[11,29,47],steps=70,wrong={before:0,after:0};
 for(const seed of seeds){
  {const x=await setup();const v=await days(x,seed,steps);wrong.before+=v.bad.length+v.odd.length;await x.db.close();}
  const x=await setup(),{db,has}=x;try{
   // the body is found by its text: a second function with the same lines, or a body whose line has changed, stops the file and nothing is applied
   if(!setup.done){setup.done=true;const z=await shape(db),T="clinic_reception.shift_guard_state_before_simple()";
    const def=(await db.query("select pg_get_functiondef($1::regprocedure) d",[T])).rows[0].d;
    await db.exec(def.replace('shift_guard_state_before_simple','shift_guard_state_copy'));await assert.rejects(()=>db.exec(M),/found 2 times by its text/);await db.exec('rollback');await db.exec('drop function clinic_reception.shift_guard_state_copy()');
    await db.exec(def.replace('as expected','as expected_'+'x').replace('shift_cash(','shift_cash ('));await assert.rejects(()=>db.exec(M),/found 0 times by its text/);await db.exec('rollback');await db.exec(def);assert.equal(await shape(db),z,'nothing applied');}
   const s0=await shape(db);await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await shape(db),s0,'exact rollback');await db.exec(M);
   for(const f of ['cash_limit(uuid)','shift_available(uuid)','promised_is_there(uuid)','in_transit_text()'])for(const r of ['anon','authenticated'])assert.equal((await db.query('select has_function_privilege($1,$2,$3) p',[r,'clinic_finance.'+f,'execute'])).rows[0].p,false,f);
   const v=await days(x,seed,steps);assert.deepEqual(v.odd,[],'a button answered wrongly, days '+seed);assert.deepEqual(v.bad,[],'a wrong figure, days '+seed);
   // a shift that does not exist can never spend; the sentence says why
   await db.exec('reset role');assert.equal(Number((await db.query('select clinic_finance.cash_limit(gen_random_uuid()) v')).rows[0].v),0);
  }finally{await db.close();}
 }
 assert.ok(wrong.before>50,'the same days must be wrong before the file: '+wrong.before);
 // no caller subtracts the money on its way a second time, and none asks the shift's book how much can be spent
 for(const p of patches)assert.ok(!/reserved|shift_in_transit\(q|shift_cash/.test(p.b),p.sig);
 console.log(`PASS one cash figure: ${seeds.length} sets of random days, ${wrong.before} wrong figures or answers before the file, 0 after; exact rollback`);process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
