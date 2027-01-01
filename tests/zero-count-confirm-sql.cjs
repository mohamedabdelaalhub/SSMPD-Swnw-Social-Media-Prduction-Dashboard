// ci:fast
// 20261224270000: every count box left at 0 no longer closes a safe whose book holds cash. PGlite on the real treasury, main count, custody and live-book
// code. The evening it happened is replayed with INVENTED figures: first as it was (the whole book becomes a shortage), then refused with the shift still
// open and the same press going through with the real count. Then: the flag, the words in the note for a screen that does not know it, the custody take,
// an empty book, somebody else's shift, a drawer (a written reason, the owner's rule of 2026-11-25), rights, exact rollback, live file = migration.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const N='20261224270000_zero_count_confirm',rd=f=>fs.readFileSync(f,'utf8'),M=rd(`supabase/migrations/${N}.sql`),RB=rd(`supabase/rollbacks/${N}.rollback.sql`),L=rd('tests/zero-count-confirm-live-rollback.sql'),part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];
assert.equal(part(L,'body'),part(M,'body'));assert.equal(part(L,'rollback'),part(RB,'rollback'));assert.match(L.trim(),/\nrollback;$/);assert.match(M,/ro_wall_attach\(\); end if; end \$\$;/);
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
 const shift=s=>one('select status,counted,denominations,ended_at from clinic_finance.shifts where id=$1',[s]),cases=s=>num('select count(*) from clinic_finance.cash_cases where shift_id=$1',[s]),said=s=>owner("select detail from clinic_finance.audit where action='zero_count_confirmed' and entity_id=$1",[s]);
 const refused=re=>e=>{assert.equal(e.hint,'zero_count',e.message);assert.match(e.message,re);return true;},SAFE=/العدّ اتكتب 0، والدفتر فيه 7300 ج\.م.*«الخزنة فاضية»/;
 const dry=async f=>{await db.exec('reset role');await db.exec('begin');await f();await db.exec('rollback');await db.exec('reset role');};
 await as(3);const s1=await call('clinic_finance_open_shift',[main.id,key()]);await collect(s1,7300);
 // as it was: the form is saved untouched
 await dry(async()=>{await as(3);const r=await count(ZERO,'جرد آخر اليوم');assert.deepEqual([+r.counted,+r.expected,+r.difference],[0,7300,-7300]);assert.equal(await num('select difference from clinic_finance.cash_cases where shift_id=$1',[s1]),-7300,'the whole book is a shortage, unasked');});
 const shot=async()=>JSON.stringify(await owner("select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) m,p.proacl::text a from pg_proc p where p.pronamespace in ('clinic_finance'::regnamespace,'public'::regnamespace) and p.prokind='f' order by 1"));
 const s0=await shot();await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/من قبل/);await db.exec('rollback');await db.exec(RB);assert.equal(await shot(),s0,'exact rollback');await db.exec(M);
 // now: refused, nothing moved, and the same press goes through with the real count
 const k=key();await as(3);for(const c of [ZERO,{'1':0},{'200':'000'}])await assert.rejects(()=>count(c,'جرد آخر اليوم',k),refused(SAFE));await assert.rejects(()=>count(ZERO,'الخزنة مش فاضية',k),refused(SAFE));await assert.rejects(()=>count({...ZERO,empty_confirmed:false},'',k),refused(SAFE));
 assert.deepEqual([(await shift(s1)).status,await cases(s1),(await said(s1)).length],['open',0,0]);await as(3);await assert.rejects(()=>count({},''),/جرد الفئات/);
 await dry(async()=>{await as(3);const r=await count({'200':36,'100':1},'جرد آخر اليوم',k);assert.equal(+r.difference,0);assert.equal((await said(s1)).length,0);});
 // an old screen: the words in the note; and a new one: the flag, which is not kept with the boxes; the same token answers again
 for(const note of ['الخزنة فاضية','اتأكدت: الخزينة فاضية فعلًا'])await dry(async()=>{await as(3);await count(ZERO,note);assert.equal((await said(s1))[0].detail.by,'note');});
 await as(3);const r1=await count({...ZERO,empty_confirmed:true},'',k),z1=await shift(s1),d1=(await said(s1)).map(r=>r.detail);assert.deepEqual([+r1.difference,z1.status!=='open',+z1.counted,'empty_confirmed' in z1.denominations,d1.length,d1[0].by,+d1[0].book,await cases(s1)],[-7300,true,0,false,1,'flag',7300,1]);
 await as(3);assert.deepEqual(JSON.parse(JSON.stringify(await count({...ZERO,empty_confirmed:true},'',k))),JSON.parse(JSON.stringify(r1)),'same token replays');assert.equal((await said(s1)).length,1);
 // the plain close, and taking the safe over from somebody
 const s2=r1.new_shift;await as(3);await assert.rejects(()=>call('clinic_finance_close_shift',[s2,ZERO,'']),refused(SAFE));
 const take=p=>call('clinic_finance_main_custody',['take',{counts:ZERO,reason:'other',note:'تجربة استلام',...p},key()]);await as(5);await assert.rejects(()=>take({}),refused(SAFE));assert.equal((await shift(s2)).status,'open');
 await dry(async()=>{await as(5);await take({note:'الخزنة فاضية'});});await as(5);const t=await take({empty_confirmed:true});assert.equal(+t.difference,-7300);assert.equal((await said(s2))[0].detail.by,'flag');
 // somebody who may not close it hears the old refusal, with no figure in it
 await as(4);await assert.rejects(()=>call('clinic_finance_close_shift',[t.new_shift,ZERO,'']),e=>{assert.notEqual(e.hint,'zero_count');assert.doesNotMatch(e.message,/7300/);return true;});
 // an empty book: 0 is just the count
 await owner("insert into clinic_finance.entries(id,source,source_id,description,shift_id,created_by) values($1,'fixture',$1,'x',$2,$3)",[id(77),t.new_shift,id(3)]);await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'5227',7300,0),($1,'1111',0,7300)",[id(77)]);
 await as(5);const e0=await count(ZERO,'');assert.deepEqual([+e0.counted,+e0.difference,(await said(t.new_shift)).length],[0,0,0]);
 // a drawer: 0 needs a written reason (the screen already asks for it), then closes as today; an empty drawer needs nothing
 const end=(s,p)=>treasury('end_shift',{shift_id:s,counts:ZERO,...p}),open=async()=>{await as(4);return call('clinic_booking_shift',['open',{register_id:dr.id},key()]);};
 const a=await open();await collect(a,260);await as(4);await assert.rejects(()=>end(a,{}),refused(/الدرج لسه عليه فلوس/));await assert.rejects(()=>end(a,{note:'لا'}),refused(/5 حروف/));await assert.rejects(()=>call('clinic_booking_shift',['close',{shift_id:a,counts:ZERO},key()]),refused(/الدرج/));
 {const z=await shift(a);assert.deepEqual([z.status,z.ended_at,await cases(a)],['open',null,0]);}
 await dry(async()=>{await as(4);await end(a,{empty_confirmed:true});assert.equal((await said(a))[0].detail.by,'flag');});await as(4);await end(a,{note:'الفلوس اتسلمت قبل كده'});assert.deepEqual([(await shift(a)).status!=='open',await cases(a),(await said(a))[0].detail.by],[true,1,'note']);
 await owner("update clinic_finance.shifts set status='reviewed' where id=$1",[a]);const b=await open();await as(4);await end(b,{});assert.equal((await said(b)).length,0);
 const g=async(r,f)=>(await one('select has_function_privilege($1,$2,$3) v',[r,f,'execute'])).v;assert.deepEqual([await g('authenticated','clinic_finance.zero_count_check(uuid,jsonb,boolean,text)'),await g('authenticated','public.clinic_finance_close_shift(uuid,jsonb,text)'),await g('anon','public.clinic_finance_close_shift(uuid,jsonb,text)')],[false,true,false]);
 await db.exec('reset role');await db.exec(RB);assert.equal(await shot(),s0,'exact rollback after use');
 console.log('PASS zero count: the untouched form is refused and the shift stays open, the flag or the words close it and are audited, custody take, plain close, drawers with a reason, exact rollback');
}catch(e){console.error(e.message,e.stack.split('\n').filter(l=>/zero-count/.test(l)).slice(0,3).join('\n'),e.where||'');process.exitCode=1;}finally{await db.close();process.exit();}
})();
