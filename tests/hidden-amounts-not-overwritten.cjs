// ci:fast
// 20270104406000 + hr-insurance / hr-custody / hr-tax: an account the amounts are hidden from (HR access without a money role) sees «مخفي», never 0,
// sees the leave balance (days, not money), and its save never writes over an amount it could not see.
// PGlite with the REAL functions (old bodies from the rollback) + the real screens in jsdom, joined: the payload the form sends goes to the function.
const {PGlite}=require('@electric-sql/pglite'),{JSDOM}=require('jsdom'),fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..'),read=f=>fs.readFileSync(path.join(root,f),'utf8'),N='20270104406000_hidden_amounts_not_overwritten',MIG=read('supabase/migrations/'+N+'.sql'),RB=read('supabase/rollbacks/'+N+'.rollback.sql');
const OLD=RB.slice(RB.indexOf('-- grant-decision'),RB.indexOf('-- <<< rollback')),A='00000000-0000-4000-8000-00000000000a',P='00000000-0000-4000-8000-00000000000b';
const PAT='(salar|amount|deduct|balance|value|taxable_base|tax)';
(async()=>{const db=new PGlite();try{
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema clinic_people;create schema clinic_finance;
 create function public.my_admin_id() returns uuid language sql stable as $$select '${A}'::uuid$$;create function clinic_people.manage() returns boolean language sql stable as $$select true$$;
 create function public.money_scope() returns text language sql stable as $$select coalesce(nullif(current_setting('t.scope',true),''),'all')$$;
 create table clinic_people.people(id uuid primary key,full_name text,status text default 'active',finance_subject text);insert into clinic_people.people(id,full_name) values('${P}','موظف تجربة');
 create table clinic_people.audit(actor_id uuid,action text,record_id uuid,before_data jsonb,after_data jsonb);
 create table clinic_people.insurance_enrollments(id uuid primary key default gen_random_uuid(),request_id uuid,person_id uuid,insurance_type text,insurance_number text,employee_deduction numeric,center_share numeric,started_on date,stopped_on date,stop_reference text default '',notification_deadline date,note text default '',status text default 'active',revision int default 1,created_by uuid,updated_at timestamptz);
 create table clinic_people.custody_items(id uuid primary key default gen_random_uuid(),request_id uuid,item_name text,category text,description text default '',serial_ref text default '',value numeric,note text default '',status text default 'in_store',holder_id uuid,came_from_id uuid,came_from_note text default '',issued_on date,returned_on date,revision int default 1,created_by uuid,updated_at timestamptz);
 create table clinic_people.custody_movements(item_id uuid,action text,from_person_id uuid,to_person_id uuid,on_date date,note text,actor_id uuid);
 create table clinic_finance.tax_types(code text,active boolean);insert into clinic_finance.tax_types values('salary_income',true);create table clinic_finance.business_requests(kind text,subject text,payload jsonb,status text);
 create table clinic_people.tax_entries(id uuid primary key default gen_random_uuid(),request_id uuid,person_id uuid,month date,tax_type text,amount numeric,taxable_base numeric,reference text default '',note text default '',revision int default 1,created_by uuid,updated_at timestamptz);
 insert into clinic_people.insurance_enrollments(person_id,insurance_type,insurance_number,employee_deduction,center_share,started_on) values('${P}','social','111',100,350,'2026-01-01');
 insert into clinic_people.custody_items(item_name,category,value) values('لابتوب','device',8000);insert into clinic_people.tax_entries(person_id,month,tax_type,amount,taxable_base,reference) values('${P}','2026-12-01','salary_income',150,6000,'T');`);
 await db.exec(OLD);
 const T={insurance:'insurance_enrollments',custody:'custody_items',tax:'tax_entries'},v=async(q,a)=>Object.values((await db.query(q,a)).rows[0])[0],row=async k=>(await db.query('select * from clinic_people.'+T[k])).rows[0];
 const cmd=async(k,p)=>v(`select public.hr_${k}_command('update',$1::jsonb)`,[JSON.stringify({id:(await row(k)).id,revision:(await row(k)).revision,...p})]),scope=s=>db.query("select set_config('t.scope',$1,false)",[s]);
 const strip=async j=>v('select public.money_strip_keys($1::jsonb,$2)',[JSON.stringify(j),PAT]);
 // the screen of an account without a money role: opens the row, writes only `typed`, saves; returns the page text, the form and the payload
 const screen=async(k,typed,hidden=true)=>{const r=await row(k),it={...r,person_id:P,full_name:'موظف تجربة',code:'EMP-1',started_on:'2026-01-01',notification_deadline:null,month:'2026-12-01',holder_name:null};
  let ws={can_manage:true,can_view_all:true,today:'2026-12-31',month:'2026-12-01',tax_types:[{code:'salary_income',name:'ضريبة'}],people:[],movements:[],items:[it]};if(hidden)ws={...await strip(ws),money_hidden:true};
  const dom=new JSDOM('<main><div id="h"></div></main>',{url:'https://test.invalid',runScripts:'outside-only'}),w=dom.window,d=w.document;let sent=null,submit=null,form=null;
  const esc=x=>String(x==null?'':x).replace(/&/g,'&amp;').replace(/"/g,'&quot;').replace(/</g,'&lt;');
  w.SSMPDAuth={currentAdmin:{id:'hr'}};w.SSMPDMoney={format:x=>Number(x||0).toFixed(2)};w.SSMPDWorkforceUtils={escape:esc,rpc:async(fn,a)=>{if(/_command$/.test(fn)){sent=a.p_payload;return 'x';}return ws;},
   field:(n,l,t,val,x)=>'<label>'+l+'<input name="'+n+'" type="'+t+'" value="'+esc(val)+'" '+(x||'')+'></label>',select:(n,l,o,val)=>'<label>'+l+'<select name="'+n+'">'+o.map(z=>'<option value="'+esc(z[0])+'"'+(z[0]===val?' selected':'')+'>'+esc(z[1])+'</option>').join('')+'</select></label>',
   table:(h,rows)=>'<table>'+rows.map(z=>'<tr>'+z.map(c=>'<td>'+c+'</td>').join('')+'</tr>').join('')+'</table>',modal:(t,b,cb)=>{form=d.createElement('form');form.innerHTML=b;d.body.append(form);submit=cb;return form;}};
  w.eval(read('assets/js/hr/hr-'+k+'.js'));w['SSMPDHR'+k[0].toUpperCase()+k.slice(1)].mount(d.getElementById('h'),true);for(let i=0;i<5;i++)await new Promise(z=>setTimeout(z,5));
  const text=d.getElementById('h').textContent;d.querySelector('[data-'+k+'=edit]').click();for(const [n,x] of Object.entries(typed||{}))form.elements[n].value=x;
  assert(form.checkValidity(),k+': an untouched form can be saved');await submit(Object.fromEntries([...form.elements].filter(e=>e.name).map(e=>[e.name,e.value])));return {text,form,sent};};
 // ---- the faults, on the old functions
 assert.equal((await strip({leave_balance:21,balance:5})).leave_balance,undefined,'the fault: days hidden as if they were money');
 await scope('none');await db.exec('begin');await cmd('insurance',{insurance_number:'222',employee_deduction:'0',center_share:'350',reason:'تصحيح الرقم'});assert.equal(Number((await row('insurance')).employee_deduction),0,'the fault: the deduction became 0');await db.exec('rollback');
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/مختلف عن المتوقع/);await db.exec('rollback');await scope('none');
 assert.deepEqual(await strip({leave_balance:21,balance:5,advance_balance:7,people:[{leave_balance:3,salary:9}]}),{leave_balance:21,people:[{leave_balance:3}]});
 // ---- an open old insurance form still sends 0
 await assert.rejects(()=>cmd('insurance',{insurance_number:'222',employee_deduction:'0',center_share:'350',reason:'تصحيح الرقم'}),/مخفي عن حسابك/);
 // ---- the new screens, then the payload into the function
 let s=await screen('insurance',{insurance_number:'222'});assert(s.text.includes('مخفي')&&!/\b0\.00/.test(s.text),'«مخفي», not 0');assert.equal(s.form.elements.employee_deduction.value,'');assert.match(s.form.elements.employee_deduction.placeholder,/مخفي/);
 await cmd('insurance',{...s.sent,id:(await row('insurance')).id});let r=await row('insurance');assert.deepEqual([r.insurance_number,+r.employee_deduction,+r.center_share],['222',100,350]);
 s=await screen('custody',{item_name:'لابتوب جديد'});assert(s.text.includes('مخفي')&&!/\b0\.00/.test(s.text));await cmd('custody',s.sent);r=await row('custody');assert.deepEqual([r.item_name,+r.value],['لابتوب جديد',8000]);
 s=await screen('tax',{reference:'T-2'});assert(s.text.includes('مخفي')&&!/\b0\.00/.test(s.text));await cmd('tax',s.sent);r=await row('tax');assert.deepEqual([r.reference,+r.amount,+r.taxable_base],['T-2',150,6000]);
 // ---- a money role: real numbers, may write 0 with a reason, may clear the tax base
 await scope('all');s=await screen('insurance',{},false);assert(s.text.includes('100.00')&&s.text.includes('450.00')&&!s.text.includes('مخفي'));assert.equal(s.form.elements.employee_deduction.value,'100');
 await assert.rejects(()=>cmd('insurance',{employee_deduction:'0',center_share:'350'}),/سبب تغيير المبلغ/);await cmd('insurance',{employee_deduction:'0',center_share:'350',reason:'اتلغى'});assert.equal(+(await row('insurance')).employee_deduction,0);
 s=await screen('tax',{taxable_base:''},false);await cmd('tax',s.sent);assert.equal((await row('tax')).taxable_base,null);await assert.rejects(()=>cmd('custody',{item_name:'لابتوب',value:'-1'}),/قيمة العهدة/);
 await db.exec(RB);assert.equal((await strip({leave_balance:21})).leave_balance,undefined,'rollback');
 console.log('PASS hidden amounts: «مخفي» on the insurance, custody and tax screens, the leave balance shown, nothing hidden is overwritten, money roles as before; rollback.');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
