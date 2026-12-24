// ci:fast
// 20261224290000 «كلود بيسألك»: PGlite with small stand-ins. The live dry-run file itself runs here (asked / seen / answered / corrected / photo / owner's list /
// bell / closed / rights / rollback), then what it does not reach: the 4 working hours (10:00–23:00 Cairo, winter and summer), limits, one reminder counted for the owner,
// a stopped account, the last 10 answers, a bell that fails, applying twice, a rollback that keeps people's answers.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const N='20261224290000_claude_asks',MIG=fs.readFileSync(`supabase/migrations/${N}.sql`,'utf8'),RB=fs.readFileSync(`supabase/rollbacks/${N}.rollback.sql`,'utf8'),LIVE=fs.readFileSync('tests/claude-asks-live-rollback.sql','utf8');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);assert.match(MIG,/perform public\.ro_wall_attach\(\); end if; end \$\$;\n-- <<< body <<<\ncommit;\s*$/);
const U=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
(async()=>{const db=new PGlite();try{
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema auth;create schema storage;create schema modreq;grant usage on schema public,auth,storage to authenticated;revoke all on schema modreq from public;
 create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
 create table storage.objects(id uuid primary key default gen_random_uuid(),bucket_id text,name text);alter table storage.objects enable row level security;grant select,insert on storage.objects to authenticated;
 create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean default true);
 create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=auth.uid() and active$$;create function public.has_role(r text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where user_id=auth.uid() and active and role=r)$$;
 create function public.ro_is_sup_user() returns boolean language sql stable security definer as $$select has_role('system_supervisor')$$;
 create function public.ro_wall() returns trigger language plpgsql security definer as $$begin if ro_is_sup_user() then raise exception 'للاطّلاع فقط' using errcode='42501';end if;return coalesce(new,old);end$$;
 create function public.ro_wall_attach() returns integer language plpgsql security definer as $$declare r record;begin for r in select c.oid::regclass t from pg_class c join pg_namespace s on s.oid=c.relnamespace where s.nspname='modreq' and c.relkind='r' and not exists(select 1 from pg_trigger g where g.tgrelid=c.oid and g.tgname='_ro_wall') loop execute format('create trigger _ro_wall before insert or update or delete on %s for each row execute function public.ro_wall()',r.t);end loop;return 1;end$$;
 create table modreq.requests(id uuid);create table public.personal_notice_reads(admin_id uuid,notice_key text,primary key(admin_id,notice_key));
 create function public.personal_home_inbox() returns jsonb language sql stable security definer as $$select '{"notices":[{"key":"x","type":"task","at":"2026-01-01T00:00:00Z","read":false,"message":"قديم"}],"unread":1}'::jsonb$$;revoke all on function public.personal_home_inbox() from public;grant execute on function public.personal_home_inbox() to authenticated,service_role;
 create function public.personal_home_read(p_keys text[]) returns void language sql security definer as $$insert into public.personal_notice_reads select my_admin_id(),k from unnest(p_keys) k on conflict do nothing$$;`);
 const q=async(s,a)=>(await db.query(s,a)).rows,one=async(s,a)=>Object.values((await q(s,a))[0]||{})[0],as=async(n,s,a)=>{await q("select set_config('request.jwt.claim.sub',$1,false)",[n?U(n):'']);await db.exec('set role authenticated');try{return await one(s,a);}finally{await db.exec('reset role');await q("select set_config('request.jwt.claim.sub','',false)");}};
 const lr=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW)console.table(lr);assert.equal(lr.length,16);for(const r of lr)assert.equal(r.ok,true,r.chk+' — '+r.detail);
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 for(const [n,r,on] of [[1,'reception',true],[2,'super_admin',true],[3,'reception',false]])await q('insert into public.admins(id,user_id,email,name,role,active) values($1,$1,$2,$3,$4,$5)',[U(n),n+'@invalid.test','تجربة '+n,r,on]);

 // 4 working hours: [asked, reminder] in Cairo time (summer is one hour further from UTC)
 for(const [a,b] of [['2026-12-24 10:00','2026-12-24 14:00'],['2026-12-24 18:59','2026-12-24 22:59'],['2026-12-24 19:00','2026-12-24 23:00'],['2026-12-24 21:30','2026-12-25 12:30'],['2026-12-24 23:00','2026-12-25 14:00'],['2026-12-24 23:40','2026-12-25 14:00'],['2026-12-25 02:00','2026-12-25 14:00'],['2026-07-10 22:00','2026-07-11 13:00'],['2026-12-31 22:59','2027-01-01 13:59']])
  assert.equal(await one("select to_char(modreq.ask_remind_at($1::timestamp at time zone 'Africa/Cairo') at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI')",[a]),b,a);

 const ask=(n,b,o={})=>one('select modreq.ask($1,$2,$3,$4,$5)',[U(n),b,o.why||'',o.c||[],!!o.photo]).then(Number),id=n=>one('select id from modreq.questions where number=$1',[n]),ans=(n,i,c,t,f)=>as(n,'select public.claude_question_answer($1,$2,$3,$4)',[i,c||null,t||'',f||null]);
 await assert.rejects(()=>ask(3,'سؤال؟'),/موقوف/);await assert.rejects(()=>ask(1,'سؤال؟',{c:['أ','ب','ج','د','هـ']}),/4 بالكتير/);await assert.rejects(()=>ask(1,'سؤال؟',{c:['أ','أ ']}),/تكرار/);await assert.rejects(()=>ask(1,'س'.repeat(501)),/check/);await assert.rejects(()=>ask(1,'  '),/check/);
 let n=await ask(1,'سؤال من غير صورة؟',{why:'سطر\nتاني',c:[' أيوه ','','لأ']}),i=await id(n);let v=await as(1,'select public.claude_questions()');assert.deepEqual([v.open[0].choices,v.open[0].why],[['أيوه','لأ'],'سطر تاني']);
 await assert.rejects(()=>ans(1,i,'أيوه','','ask/'+U(1)+'/'+U(9)+'.jpg'),/من غير صورة/);await assert.rejects(()=>ans(1,i,null,'س'.repeat(1001)),/1000/);await assert.rejects(()=>as(0,'select public.claude_questions()'),/سجل الدخول|permission/);
 // the reminder is counted once, and only when it was still waiting at that time
 const all=async()=>(await as(2,'select public.claude_questions_all()')).items.find(x=>x.number===n);assert.equal((await all()).reminders,0);await q("update modreq.questions set remind_at=now()-interval '9 days' where number=$1",[n]);assert.equal((await all()).reminders,1);assert.equal((await as(1,'select public.personal_home_inbox()')).unread,2);
 await ans(1,i,'لأ','تفاصيل');assert.equal((await as(1,'select public.personal_home_inbox()')).unread,1,'answered: no reminder');assert.equal((await all()).reminders,1);await q("update modreq.questions set remind_at=now()+interval '1 hour' where number=$1",[n]);assert.equal((await all()).reminders,0,'answered before it');
 const m=await ask(1,'سؤال من غير صورة؟',{c:['أيوه']});assert.notEqual(m,n,'answered already: the same words are a new question');assert.equal(await one('select modreq.ask_close($1)',[999]),'not found');
 // a photo used in one answer is not used in another
 const p='ask/'+U(1)+'/'+U(8)+'.jpg';await q("insert into storage.objects(bucket_id,name) values('modification-requests',$1)",[p]);const a=await id(await ask(1,'أول صورة؟',{photo:true})),b=await id(await ask(1,'تاني صورة؟',{photo:true}));await ans(1,a,null,'',p);await ans(1,a,null,'نفس الصورة وكلام',p);await assert.rejects(()=>ans(1,b,null,'',p),/الصورة/);await assert.rejects(()=>ans(1,b,null,'','ask/'+U(2)+'/'+U(8)+'.jpg'),/الصورة/);
 for(let k=0;k<12;k++)await ans(1,await id(await ask(1,'سؤال رقم '+k)),null,'رد '+k);v=await as(1,'select public.claude_questions()');assert.equal(v.answered.length,10);assert.equal(v.answered[0].answer_text,'رد 11');
 // the numbers our watcher follows only grow
 const ids=(await q('select id::int from modreq.question_answers order by at,id')).map(r=>r.id);assert.deepEqual(ids,[...ids].sort((x,y)=>x-y));
 // a broken addition never breaks the bell
 await db.exec('alter table modreq.questions rename to q_away');assert.equal((await as(1,'select public.personal_home_inbox()')).unread,1);await db.exec('alter table modreq.q_away rename to questions');
 await assert.rejects(()=>db.exec(RB),/هتضيع/);await db.exec('rollback');await db.exec("set swnw.claude_asks_drop='yes'");await db.exec(RB);assert.equal((await as(1,'select public.personal_home_inbox()')).unread,1);assert.equal(await one("select to_regclass('modreq.questions')"),null);
 console.log('PASS claude asks SQL: live dry-run file (16 rows), 4 working hours, limits, reminder, photos, last answers, bell, rollback.');
}catch(e){console.error('FAIL',e.message,(e.where||'').slice(0,400),(e.stack||'').split('\n').filter(x=>x.includes('claude-asks')).join(' '));process.exitCode=1;}finally{await db.close();}})();
