// ci:fast
// 20270103420000: the server refuses the mixes the new booking screen refuses, and a letter / coupon for more than one. PGlite: the REAL command function of
// 20261223330000 with the migration on top, over a small stand-in of what is under it. Here: every source × type × discount against the screen's own two rules
// (srcOk / kindOk of reception-booking-wizard.js), off / start date / refuse / warn, old bookings, imports, the repeated press, the note, the rollback.
// Every real door runs in tests/booking-mix-live-rollback.sql (also run on the structure dump of the live database).
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const N='20270103420000_booking_mix',rd=p=>fs.readFileSync(p,'utf8'),MIG=rd(`supabase/migrations/${N}.sql`),RB=rd(`supabase/rollbacks/${N}.rollback.sql`),LIVE=rd('tests/booking-mix-live-rollback.sql');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];
assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);assert.match(MIG,/perform public\.ro_wall_attach\(\); end if; end \$\$;\n-- <<< body <<<\ncommit;\s*$/);
const CMD=rd('supabase/migrations/20261223330000_booking_follows_service.sql').match(/create function public\.clinic_reception_command[\s\S]*?\nend \$\$;/)[0];
const U=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
(async()=>{const db=new PGlite();try{
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema clinic_reception;grant usage on schema public to authenticated;
 create table public.admins(id uuid primary key,name text,role text,active boolean default true);create function public.my_admin_id() returns uuid language sql stable security definer as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
 create function public.has_role(r text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=my_admin_id() and role=r)$$;create function public.ro_shape(text,jsonb) returns jsonb language sql as $$select $2$$;
 create table public.contracting_entities(id uuid primary key,entity_type text,category text);create table public.contracting_entity_contracts(id uuid primary key,entity_id uuid);
 create table clinic_reception.workspaces(id uuid primary key);create table clinic_reception.auto_book_settings(id boolean primary key default true,system_admin_id uuid);create table clinic_reception.patients(id uuid primary key,name text,file_no text);
 create table clinic_reception.services(id uuid,workspace_id uuid,code text,active boolean,placeholder boolean,price numeric);create table clinic_reception.appointment_extra_lines(appointment_id uuid,service_id uuid,added_order_id uuid);create function clinic_reception.booking_follow_service(uuid,text,uuid) returns void language sql as $$select$$;
 create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,service_id uuid,starts_at timestamptz default now(),status text default 'booked',created_at timestamptz default now(),source text default 'unknown',package_id uuid,quantity int not null default 1,payer_kind text,payer_mode text,payer_entity_id uuid,payer_contract_id uuid,payer_note text,discount_kind text,discount_org_type text);
 create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),appointment_id uuid);create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid);
 create table clinic_reception.audit(workspace_id uuid,actor_id uuid,action text,entity_id uuid,detail jsonb);
 create function clinic_reception.source_fix_label(p text) returns text language sql immutable as $$select case p when 'vezeeta' then 'فيزيتا' when 'akshef' then 'اكشف' when 'clinidu' then 'كلينيدو' when 'kafaret' then 'كفارة وسلامتك' when 'club' then 'نادي' when 'syndicate' then 'نقابة' else p end$$;
 create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language plpgsql as $$begin if my_admin_id() is null or p_action='review' and not has_role('general_manager') then raise exception 'ليس لديك صلاحية' using errcode='42501';end if;return my_admin_id();end$$;
 -- the inside of the command: writes the booking the payload describes; walk_in through the inner book, as the live chain does
 create function clinic_reception.command_before_service_follow(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $$declare a uuid;p jsonb:=p_payload;begin
  if p_action in ('book','walk_in') then select id into a from clinic_reception.appointments where payer_note='token '||p_token;if found then return jsonb_build_object('id',a);end if;
   insert into clinic_reception.appointments(workspace_id,patient_id,source,quantity) values(p_workspace,'${U(9)}',coalesce(p->>'source','unknown'),coalesce((p->>'quantity')::int,1)) returning id into a;if p?'keep' then update clinic_reception.appointments set payer_note='token '||p_token where id=a;end if;
  elsif p_action in ('order_payer','order_discount','discount') then select v.appointment_id into a from clinic_reception.orders o join clinic_reception.visits v on v.id=o.visit_id where o.id=coalesce(p->>'order_id',p->>'id')::uuid;
  else a:=coalesce(p->>'id',p->>'appointment_id')::uuid;end if;
  if p_action<>'discount' then update clinic_reception.appointments x set source=coalesce(p->>'source',x.source),quantity=coalesce((p->>'quantity')::int,x.quantity),status=case when p_action='arrive' then 'arrived' else x.status end,
   payer_kind=case when p?'kind' then p->>'kind' else x.payer_kind end,payer_mode=case when p?'kind' then p->>'mode' else x.payer_mode end,payer_entity_id=case when p?'kind' then (p->>'ent')::uuid else x.payer_entity_id end,payer_note=case when p?'kind' then p->>'note' else x.payer_note end,
   discount_kind=case when p?'disc' then p->>'disc' else x.discount_kind end where x.id=a;end if;return jsonb_build_object('id',a);end$$;
 ${CMD}
 revoke all on function public.clinic_reception_command(uuid,text,jsonb,uuid) from public;grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated;
 create function public.import_probe(w uuid,p jsonb) returns jsonb language plpgsql security definer as $$begin return public.clinic_reception_command(w,'book',p,gen_random_uuid());end$$;
 create function public.clinic_reception_journey_reschedule(w uuid,p jsonb) returns jsonb language plpgsql security definer as $$begin return public.clinic_reception_command(w,'reschedule',p,gen_random_uuid());end$$;
 -- the other five bodies: the lines the migration hooks on
 create function clinic_reception.source_fix_before_case_doctor(p_workspace uuid,p_action text,p_payload jsonb) returns jsonb language plpgsql security definer as $$
declare ap clinic_reception.appointments%rowtype; fx record; src text := p_payload->>'source'; sug text; new_id uuid;
begin
  select * into ap from clinic_reception.appointments where id = (p_payload->>'appointment_id')::uuid;
  if p_action = 'request' then
    sug := clinic_reception.source_fix_suggest(ap.id);
    return jsonb_build_object('id', new_id, 'status', 'pending');
  end if;
  select src new_source into fx;
        update clinic_reception.appointments set source = fx.new_source where id = ap.id;
  return jsonb_build_object('id', new_id, 'status', case p_action when 'approve' then 'approved' when 'reject' then 'rejected' else 'cancelled' end);
end $$;create function clinic_reception.source_fix_suggest(uuid) returns text language sql as $$select null::text$$;
 create function clinic_reception.corrections_before_case_doctor(p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $$
declare ap clinic_reception.appointments%rowtype; src text := p_payload->>'source';
begin
      select * into ap from clinic_reception.appointments where id = (p_payload->>'appointment_id')::uuid;
      if ap.source = src then raise exception 'المصدر ده هو نفس المصدر الحالي'; end if;
  return '{"ok":true}';
end $$;
 create function clinic_reception.ad_code_apply(p_workspace uuid,p_appointment uuid,p_code text,p_lead_mode text,p_reason text,p_manager boolean,p_bulk boolean,p_write boolean) returns jsonb language plpgsql security definer as $$
declare a clinic_reception.appointments%rowtype; blk text;
begin
  select * into a from clinic_reception.appointments where id = p_appointment;
  if blk is not null then return jsonb_build_object('action', 'skip', 'reason', blk); end if;
  update clinic_reception.appointments set source = 'ad' where id = p_appointment and source is distinct from 'ad';
  return '{"action":"change"}';
end $$;
 create function clinic_reception.masa_apply_source(p_external uuid,p_include_done boolean) returns text language plpgsql security definer as $$
declare a clinic_reception.appointments%rowtype; src text := 'vezeeta';
begin
  select * into a from clinic_reception.appointments where id = p_external;
  update clinic_reception.appointments set source = src where id = a.id;
  return 'applied';
end $$;
 create function clinic_reception.bsms_match(p_id uuid) returns text language plpgsql security definer as $$
declare aid uuid := p_id; v record;
begin
  select 'akshef'::text source into v;
    update clinic_reception.appointments set source = v.source where id = aid and source = 'unknown';
  return 'matched';
end $$;
 insert into public.admins values('${U(1)}','x','reception'),('${U(2)}','x','general_manager'),('${U(3)}','x','super_admin'),('${U(4)}','x','super_admin');insert into clinic_reception.workspaces values('${U(5)}');insert into clinic_reception.auto_book_settings values(true,'${U(4)}');insert into clinic_reception.patients values('${U(9)}','مريض تجربة','T1');
 insert into public.contracting_entities values('${U(11)}','union','unions'),('${U(12)}','club','cash'),('${U(13)}','other','insurance'),('${U(14)}','other','unions');insert into public.contracting_entity_contracts values('${U(21)}','${U(14)}'),('${U(22)}','${U(13)}');`);
 const q=async(s,a)=>(await db.query(s,a)).rows,one=async(s,a)=>Object.values((await q(s,a))[0]||{})[0],sigs=()=>q("select p.oid::regprocedure::text||md5(pg_get_functiondef(p.oid))||coalesce(p.proacl::text,'') f from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('clinic_reception','public') and p.prokind='f' order by 1");
 const as=async(n,s,a)=>{await q("select set_config('test.admin',$1,false)",[n?U(n):'']);await db.exec('set role authenticated');try{return await one(s,a);}finally{await db.exec('reset role');}};
 const cmd=(x,p,o={})=>as(o.who===undefined?1:o.who,'select public.clinic_reception_command($1,$2,$3,$4) v',[U(5),x,p,o.token||crypto.randomUUID()]),mix=(n,x,p={})=>as(n,'select public.clinic_reception_booking_mix($1,$2,$3) v',[U(5),x,p]);
 const row=a=>q('select * from clinic_reception.appointments where id=$1',[a]).then(r=>r[0]),old=async c=>{c={workspace_id:U(5),patient_id:U(9),created_at:'2026-01-01',source:'phone',...c};const k=Object.keys(c);return one(`insert into clinic_reception.appointments(${k}) values(${k.map((_,i)=>'$'+(i+1))}) returning id`,k.map(x=>c[x]));};
 const lines=a=>q('select rule,by_staff from clinic_reception.booking_mix_reviews where appointment_id=$1 order by rule',[a]).then(r=>r.map(x=>x.rule+(x.by_staff?'':' import')));
 // 20270103400000 under it, and the arrival piece of 20270103410000 (its own test: booking-documents-sql.cjs)
 await db.exec(rd('supabase/migrations/20270103400000_booking_switches.sql'));await db.exec("create function clinic_reception.booking_documents_gate(uuid,jsonb) returns text language sql as $$select null::text$$");
 const before=await sigs();await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');

 // ── the verdict against the screen's own two functions, copied from reception-booking-wizard.js
 const PLATFORMS=['vezeeta','akshef','clinidu','kafaret'],isPlat=v=>PLATFORMS.includes(v),srcOk=(v,i)=>{if(isPlat(v))return !i.type||i.type==='cash';if(v==='syndicate')return i.etype==='union'||i.etype==='any';if(v==='club')return i.etype==='club'||i.etype==='any';return true;},kindOk=(s,v)=>isPlat(s)?s==='vezeeta'&&v==='vezeeta':v!=='vezeeta';
 const SRC=[...PLATFORMS,'facebook','instagram','whatsapp','ad','phone','walk_in','referral','doctor_referral','own_patient','website','club','syndicate'],TYPES=[['cash',null],['contract','other'],['contract','union'],['direct','other'],['direct','union'],['direct','club'],['direct','any'],['card','other'],['package',null]];let refused=0,n=0;
 for(const s of SRC)for(const [type,etype] of TYPES)for(const d of [null,...(type==='cash'?['vezeeta','special','family','staff','new_year','offer','syndicate']:[])]){n++;
  const ok=srcOk(s,{type,etype:etype||''})&&(!d||kindOk(s,d)),v=await one('select clinic_reception.booking_mix_verdict($1,$2,$3,$4)',[s,type,etype,d]);assert.equal(!v,ok,[s,type,etype,d,JSON.stringify(v)].join(' '));if(v){refused++;assert(v.message.length>20);assert.doesNotMatch(v.message,/[a-z_]/,'plain Arabic: '+v.message);}}
 for(const d of ['special','offer'])assert.equal((await one("select clinic_reception.booking_mix_verdict('syndicate','contract','union',$1)",[d])).rule,'source_discount');assert.equal(await one("select clinic_reception.booking_mix_verdict('syndicate','direct','union','entity')"),null,'the entity\'s own discount');
 assert.equal(await one("select clinic_reception.booking_mix_verdict('unknown','cash',null,'vezeeta')"),null,'an unknown source is not judged');
 // what the stored booking means
 const st=async c=>one('select clinic_reception.booking_mix_state($1)',[await old(c)]);for(const [c,t,e] of [[{payer_kind:'union',payer_mode:'entity_cash',payer_entity_id:U(11)},'contract','union'],[{payer_kind:'union',payer_mode:'direct',payer_entity_id:U(12)},'direct','club'],[{payer_kind:'union'},'direct','any'],[{payer_kind:'union',payer_mode:'card',payer_entity_id:U(13)},'card',null],
  [{payer_kind:'contract',payer_contract_id:U(21)},'contract','union'],[{payer_kind:'contract',payer_contract_id:U(22)},'contract','other'],[{package_id:U(99)},'package',null],[{payer_kind:'cash',discount_kind:'syndicate',discount_org_type:'club'},'cash','club'],[{},'cash',null]]){const s=await st(c);assert.deepEqual([s.type,s.etype],[t,e],JSON.stringify(c));}

 // ── off, and a start date that has not come: nothing is refused, warned or written
 const LET={kind:'contract',mode:'letter',ent:U(13)},UNI={kind:'union',mode:'direct',ent:U(11)};let r=await cmd('book',{source:'vezeeta',...LET,quantity:3});assert.deepEqual(Object.keys(r),['id']);
 await assert.rejects(()=>mix(2,'setting',{mode:'warn',starts_on:'2026-01-01',everyone:true}),/سوبر/);await assert.rejects(()=>mix(3,'setting',{mode:'warn'}),/تاريخ/);assert.equal((await mix(3,'setting',{mode:'refuse',starts_on:'2099-01-01',everyone:true})).active,false);
 r=await cmd('book',{source:'vezeeta',...LET});assert.deepEqual(Object.keys(r),['id']);assert.equal(+(await one('select count(*) from clinic_reception.booking_mix_reviews')),0);

 // ── refuse
 assert.equal((await mix(3,'setting',{mode:'refuse',starts_on:'2026-01-01',everyone:true})).active,true);const cnt=()=>one('select count(*)::int from clinic_reception.appointments');const n0=await cnt();
 await assert.rejects(()=>cmd('book',{source:'vezeeta',...LET}),/«فيزيتا» مع الكاش بس/);await assert.rejects(()=>cmd('walk_in',{source:'akshef',disc:'special'}),/مالوش خصم تاني/);await assert.rejects(()=>cmd('book',{source:'phone',...LET,quantity:2}),/^error: الجواب \/ الكوبون لخدمة واحدة — خلي العدد 1$|^الجواب \/ الكوبون لخدمة واحدة — خلي العدد 1$/);assert.equal(await cnt(),n0,'nothing half saved');
 await cmd('book',{source:'vezeeta',disc:'vezeeta'});await cmd('book',{source:'syndicate',...UNI});await cmd('book',{source:'phone',quantity:3});await cmd('book',{source:'phone',...UNI,quantity:3});
 // an old mix: moved with the same values, arrives, its quantity changes (cash) — never judged; a new source or payer is
 let a=await old({source:'akshef',discount_kind:'special'});await cmd('reschedule',{id:a,source:'akshef',disc:'special'});await cmd('reschedule',{id:a,source:'akshef',disc:'special',quantity:2});await assert.rejects(()=>cmd('reschedule',{id:a,source:'clinidu'}),/كلينيدو/);await cmd('arrive',{id:a});assert.equal((await row(a)).status,'arrived');
 a=await old({source:'vezeeta',payer_kind:'contract',payer_mode:'letter',payer_entity_id:U(13),quantity:3});await cmd('reschedule',{id:a,source:'vezeeta',quantity:3});await assert.rejects(()=>cmd('reschedule',{id:a,source:'vezeeta',quantity:2}),/خلي العدد 1/);await cmd('reschedule',{id:a,source:'vezeeta',quantity:1});
 a=await old({quantity:3});await assert.rejects(()=>cmd('set_payer',{id:a,...LET}),/خلي العدد 1/);await assert.rejects(()=>as(1,'select public.clinic_reception_journey_reschedule($1,$2) v',[U(5),{id:a,source:'vezeeta',...UNI}]),/مع الكاش بس/,'the day board\'s own move is a screen too');
 // after the arrival the quantity stays with the line's own check; a discount asked for on one service
 const V=await old({source:'vezeeta',quantity:3,status:'arrived'}),v1=await one('insert into clinic_reception.visits(appointment_id) values($1) returning id',[V]),o1=await one('insert into clinic_reception.orders(workspace_id,visit_id) values($1,$2) returning id',[U(5),v1]);
 await assert.rejects(()=>cmd('discount',{id:o1}),/فيزيتا شامل/);await assert.rejects(()=>cmd('order_payer',{order_id:o1,...LET}),/مع الكاش بس/);await q("update clinic_reception.appointments set source='phone' where id=$1",[V]);await cmd('discount',{id:o1});await cmd('order_payer',{order_id:o1,...LET});
 // the same press again: the saved answer
 await mix(3,'setting',{mode:'off'});const tok=crypto.randomUUID(),f={source:'vezeeta',...LET,keep:1,note:'token '+tok};r=await cmd('book',f,{token:tok});await q("update clinic_reception.appointments set created_at='2026-01-01' where id=$1",[r.id]);await mix(3,'setting',{mode:'refuse',starts_on:'2026-01-01',everyone:true});assert.equal((await cmd('book',f,{token:tok})).id,r.id);
 // imports: from inside another function, as the system's own user, or with nobody signed in — saved, recorded
 for(const go of [()=>as(1,'select public.import_probe($1,$2) v',[U(5),{source:'vezeeta',...LET,quantity:2}]),()=>cmd('book',{source:'vezeeta',...LET,quantity:2},{who:4})]){r=await go();assert.deepEqual(Object.keys(r),['id']);assert.deepEqual(await lines(r.id),['letter_quantity import','platform_entity import']);}
 for(const fn of ['masa_apply_source($1,false)','bsms_match($1)']){a=await old({source:'unknown',payer_kind:'union'});await q(`select clinic_reception.${fn}`,[a]);assert.deepEqual(await lines(a),['platform_entity import'],fn);await q(`select clinic_reception.${fn}`,[a]);assert.equal((await lines(a)).length,1,'one line');}
 // the note
 a=await old({source:'vezeeta'});await cmd('reschedule',{id:a,source:'phone',...LET,note:'ابن العضو'});assert.equal((await row(a)).payer_note,'ابن العضو — جاي من فيزيتا');await cmd('set_payer',{id:a,...UNI});assert.equal((await row(a)).payer_note,'جاي من فيزيتا');await cmd('set_payer',{id:a,...LET,note:'جاي من فيزيتا — تاني'});assert.equal((await row(a)).payer_note,'جاي من فيزيتا — تاني','once');
 // the source corrections and the ad code
 a=await old({payer_kind:'union'});const fix=(x,s)=>q('select clinic_reception.source_fix_before_case_doctor($1,$2,$3) v',[U(5),x,{appointment_id:a,source:s}]).then(z=>z[0].v);
 await assert.rejects(()=>fix('request','vezeeta'),/مع الكاش بس/);await assert.rejects(()=>fix('approve','vezeeta'),/مع الكاش بس/);await assert.rejects(()=>q("select clinic_reception.corrections_before_case_doctor('prepare',$1,null)",[{appointment_id:a,source:'akshef'}]),/مع الكاش بس/);assert.deepEqual(await fix('approve','syndicate'),{id:null,status:'approved'});
 a=await old({discount_kind:'vezeeta'});const ad=()=>one("select clinic_reception.ad_code_apply($1,$2,'x','none','x',true,false,true)",[U(5),a]);assert.match((await ad()).reason,/فيزيتا شامل/);assert.equal((await row(a)).source,'phone');

 // ── warn
 await mix(3,'setting',{mode:'warn',starts_on:'2026-01-01',everyone:true});assert.deepEqual(await ad(),{action:'change'});assert.deepEqual(await lines(a),['shamel_source']);
 r=await cmd('book',{source:'vezeeta',...LET,quantity:2});assert.match(r.mix_warning,/مع الكاش بس.* · .*خلي العدد 1/);assert.deepEqual(await lines(r.id),['letter_quantity','platform_entity']);
 const list=await mix(2,'list');assert(list.rows.some(x=>x.appointment_id===r.id&&x.rule==='letter_quantity'&&/خلي العدد/.test(x.message)));await assert.rejects(()=>mix(1,'list'),/صلاحية/);await q('update clinic_reception.appointments set quantity=1 where id=$1',[r.id]);assert(!(await mix(2,'list')).rows.some(x=>x.appointment_id===r.id&&x.rule==='letter_quantity'));
 const id=list.rows[0].id;assert.equal((await mix(2,'reviewed',{id,note:'تم'})).reviewed,true);assert(!(await mix(2,'list')).rows.some(x=>x.id===id));for(const t of ['settings','reviews','saved_defs'])await assert.rejects(()=>as(3,`select count(*) from clinic_reception.booking_mix_${t}`),/permission denied/);

 // ── rollback: refused when a newer file changed a body; exact otherwise
 const def=await one("select pg_get_functiondef('clinic_reception.bsms_match(uuid)'::regprocedure)");await db.exec(def.replace("return 'matched'","return 'newer'"));await assert.rejects(()=>db.exec(RB),/ارجع عن الأحدث/);await db.exec('rollback');await db.exec(def);await db.exec(RB);assert.deepEqual(await sigs(),before);await assert.rejects(()=>db.exec(RB),/مش متطبق/);await db.exec('rollback');
 // a body that no longer has the expected line → nothing is applied
 await db.exec(def.replace(/\n  *perform clinic_reception\.booking_mix_import[^\n]*|\n *if found then perform[^\n]*/,'').replace("source = 'unknown'","source is null"));const ch=await sigs();await assert.rejects(()=>db.exec(MIG),/لقيتها 0 مرة/);await db.exec('rollback');assert.deepEqual(await sigs(),ch);
 console.log(`PASS booking mix: ${n} combinations like the screen (${refused} refused), off = as before, refuse, warn, old bookings, imports recorded, repeated press, note, letter for one service, rollback.`);
}catch(e){console.error('FAIL',e.message,(e.where||'').slice(0,500),(e.stack||'').split('\n').filter(x=>x.includes('booking-mix')).join(' '));process.exitCode=1;}finally{await db.close();}})();
