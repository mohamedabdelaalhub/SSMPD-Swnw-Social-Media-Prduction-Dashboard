// ci:fast
// 20261224420000: the number from before a hand-over is not saved as the count of a safe. PGlite on the real treasury, main count, custody and live-book
// code, INVENTED figures. First the evening as it was, and its correction with what exists today (a recount, then the case closed as a record error: no
// entry). Then every way of closing refuses it, and what must stay as today does. Exact rollback, live file = migration.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const N='20261224420000_same_old_safe_count',rd=f=>fs.readFileSync(f,'utf8'),M=rd(`supabase/migrations/${N}.sql`),RB=rd(`supabase/rollbacks/${N}.rollback.sql`),L=rd('tests/same-old-safe-count-live-rollback.sql'),part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];
assert.equal(part(L,'body'),part(M,'body'));assert.equal(part(L,'rollback'),part(RB,'rollback'));assert.match(L.trim(),/\nrollback;$/);
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const mig=n=>rd('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)));
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000','20261120110000','20261116150000','20261118160000','20261122010000'])try{await db.exec(mig(n));}catch(e){if(n!=='20261116150000')throw e;await db.exec('rollback');}
 await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
  create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$select null::uuid$$;
  create or replace function clinic_finance.branch_visible(p uuid) returns boolean language sql stable as $$select true$$;alter table clinic_finance.shifts add column if not exists branch_id uuid;
  create table if not exists clinic_finance.cash_vouchers(id uuid primary key default gen_random_uuid(),shift_id uuid,status text not null default 'pending');
  create table if not exists clinic_finance.month_end_settlements(id uuid primary key default gen_random_uuid(),month date,amount numeric,method text,shift_id uuid,status text not null default 'pending');
  create or replace function public.clinic_review_inbox() returns jsonb language sql stable as $$select '{}'::jsonb$$;`);
 await owner("insert into admins(id,name,role) values($1,'Two','super_admin')",[id(5)]);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>call('clinic_finance_treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++)parent=(await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5})).code;
 await chart('account_create',{code:'0101010102',name:'درج',kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000}),dr=await treasury('register_save',{name:'درج تجربة',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 for(const n of ['20261122200000','20261130320000','20261218010000','20261218020000','20261218140000','20261218150000','20261218160000','20261218180000','20261218270000','20261218220000','20261219210000','20261124190000','20261125050000','20261206300000','20261206610000']){await db.exec('reset role');await db.exec(mig(n));}
 {const s=mig('20261223235000'),a=s.indexOf('alter function clinic_finance.case_settle_amount('),b=s.indexOf('create function public.clinic_finance_case_reopen(');assert(a>0&&b>a);await db.exec(s.slice(a,b));}
 await db.exec(mig('20261223236000'));
 const one=async(q,p)=>(await owner(q,p))[0],num=async(q,p)=>Number(Object.values(await one(q,p))[0]);
 const collect=async(s,v)=>{const e=(await one("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('fixture',$1,'x',$2,$3) returning id",[key(),s,id(3)])).id;await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,v]);};
 const DEN=['200','100','50','20','10','5','1','0.5','0.25'],ZERO=Object.fromEntries(DEN.map(d=>[d,0])),count=(c,n='',k=key())=>call('clinic_finance_main_count',[c,n,k]);
 const shift=s=>one('select status,counted,note from clinic_finance.shifts where id=$1',[s]),kase=s=>one('select * from clinic_finance.cash_cases where shift_id=$1',[s]),said=s=>owner("select detail from clinic_finance.audit where action='same_old_count_confirmed' and entity_id=$1",[s]);
 const dry=async f=>{await db.exec('reset role');await db.exec('begin');await f();await db.exec('rollback');await db.exec('reset role');};
 const book=()=>num('select clinic_finance.treasury_balance($1)',[main.id]),entries=()=>num('select count(*) from clinic_finance.entries'),refused=e=>{assert.equal(e.hint,'same_old_count',e.message);assert.match(e.message,/عدّيت تاني/);return true;};
 const got=async(s,v)=>{const e=(await one("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('treasury_transfer_in',$1,'x',$2,$3) returning id",[key(),s,id(3)])).id;await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'1119',0,$2)",[e,v]);};
 const take=(c,note='تجربة استلام')=>call('clinic_finance_main_custody',['take',{counts:c,reason:'other',note},key()]);
 // the evening it happened, with invented figures: 2,000 counted and level; 500 and 300 come in; the next person writes 2,000 again
 await as(3);const s1=await call('clinic_finance_open_shift',[main.id,key()]);await collect(s1,2000);await as(3);const s2=(await count({'200':10},'مطابق')).new_shift;await got(s2,500);await got(s2,300);
 const shot=async()=>JSON.stringify([await owner("select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) m,p.proacl::text a from pg_proc p where p.pronamespace in ('clinic_finance'::regnamespace,'public'::regnamespace) and p.prokind='f' order by 1"),await owner("select tgname from pg_trigger where tgrelid='clinic_finance.shifts'::regclass order by 1")]);
 // as it was, and the correction with what is there today: no entry at all
 await dry(async()=>{await as(5);const t=await take({'200':10});assert.equal(+t.difference,-800,'the hand-overs became a shortage');const c=await kase(s2),n=await entries();assert.equal(await num('select clinic_finance.shift_available($1)',[t.new_shift]),2800,'a wrong count does not lower the new shift');
  await as(5);const r=await count({'200':14},'عدّ جديد');assert.deepEqual([+r.expected,+r.difference],[2800,0]);assert.equal(await kase(t.new_shift),undefined,'a level recount opens no case');
  const step=(who,...a)=>as(who).then(()=>call('clinic_finance_case_step',[c.id,...a]));
  await db.exec('savepoint z');await assert.rejects(()=>step(3,'review','تجربة',null,null,null),/ورديتك بنفسك/);await db.exec('rollback to z');
  await step(5,'review','المبلغ وصل واتعدّ',null,null,null);await step(5,'responsibility','المبلغ وصل واتعدّ','process_error',null,null);await step(5,'decision','المبلغ وصل واتعدّ',null,null,'correct_records');
  await as(5);await call('clinic_finance_review_shift',[s2,'العدّ كان ناقص تسليمين وصلوا']);
  assert.deepEqual([(await one('select clinic_finance.case_todo($1) t',[c.id])).t,(await kase(s2)).status,(await kase(s2)).settle_status,await entries(),await book(),(await shift(s2)).status],[null,'decided',null,n,2800,'reviewed'],'finished, nothing posted');});
 const s0=await shot();await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/من قبل/);await db.exec('rollback');await db.exec(RB);assert.equal(await shot(),s0,'exact rollback');await db.exec(M);
 // now: every door refuses it and the shift stays open
 await as(5);await assert.rejects(()=>take({'200':10}),refused);await as(3);await assert.rejects(()=>count({'200':10},'جرد آخر اليوم'),e=>{assert.match(e.message,/300 \(\d\d:\d\d\)، 500 \(/);assert.match(e.message,/\(2000\) ناقص 800/);return refused(e);});
 await assert.rejects(()=>call('clinic_finance_close_shift',[s2,{'200':10},'']),refused);assert.deepEqual([(await shift(s2)).status,await kase(s2)],['open',undefined]);
 // the newest alone, one of them alone: the same mistake. Another shortage, the level count, a surplus: as today
 for(const c of [{'200':12,'100':1},{'200':11,'100':1}]){await as(3);await assert.rejects(()=>count(c,''),refused);}
 for(const [c,d] of [[{'200':13},-200],[{'200':14},0],[{'200':15},200]])await dry(async()=>{await as(3);assert.equal(+(await count(c,'')).difference,d);assert.equal((await said(s2)).length,0);});
 // counted again and really not there: the words, spelled the ways people type them
 for(const w of ['عدّيت تاني','عديت تاني والمبلغ مش موجود','عدّيت تانى'])await dry(async()=>{await as(3);assert.equal(+(await count({'200':10},w)).difference,-800);const a=(await said(s2))[0].detail;assert.deepEqual([+a.missing,a.received_since.length,+a.last_count],[800,2,2000]);});
 for(const w of ['تاني','مش هعدّ','عدّوا تاني'])await assert.rejects(()=>as(3).then(()=>count({'200':10},w)),refused);
 // money paid out between: the old number is still the old number; and with nothing received since, a real shortage closes as today
 await dry(async()=>{const e=(await one("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('fixture',$1,'x',$2,$3) returning id",[key(),s2,id(3)])).id;await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'5227',150,0),($1,'1111',0,150)",[e]);await as(3);await assert.rejects(()=>count({'200':10},''),refused);});
 await as(3);const s3=(await count({'200':14},'')).new_shift;await as(3);assert.equal(+(await count({'200':10},'')).difference,-800,'nothing came in since the last count');
 // a drawer that opens at 0 is not a safe
 await as(4);const a=await call('clinic_booking_shift',['open',{register_id:dr.id},key()]);await collect(a,260);await as(4);await treasury('end_shift',{shift_id:a,counts:{'200':1},note:'نهاية الوردية'});assert.notEqual((await one('select ended_at e from clinic_finance.shifts where id=$1',[a])).e,null);
 assert.equal((await one("select has_function_privilege('authenticated','clinic_finance.safe_same_old_count()','execute') v")).v,false);
 await db.exec('reset role');await db.exec(RB);assert.equal(await shot(),s0,'exact rollback after use');
 console.log('PASS same old count: the evening replayed, corrected with no entry, then refused at every door; a recount or the words go on; other counts as today; exact rollback');
}catch(e){console.error(e.message,e.stack.split('\n').filter(l=>/same-old/.test(l)).slice(0,3).join('\n'),e.where||'');process.exitCode=1;}finally{await db.close();process.exit();}
})();
