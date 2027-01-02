// ci:fast
// 20270104301000: an accounts' correction that RAISES a receipt pays what the visit still owes first, the rest is credit; the preview says the same.
// The setting (real functions, a live workspace, the drawer of a receptionist) is the one of tests/receipt-amount-fix-sql.cjs.
const fs=require('fs'),assert=require('node:assert/strict'),{place,def,mig,rollback}=require('./helpers/desk-money-db.cjs'),N='raised_receipt_settles';
const src=fs.readFileSync('tests/receipt-amount-fix-sql.cjs','utf8'),end=src.indexOf('    // ---- 1) receipt written 600');assert(end>0,'setup marker moved; update this test');
const body=async t=>{const {db,as,owner,id,ws,rsh,pat,inv,cmd,due,credit,payment,cash,balanced}=t;
 const file=async s=>{await db.exec('reset role');try{await db.exec(s);}catch(e){await db.exec('rollback');throw e;}};
 await file("set check_function_bodies=off;alter table clinic_reception.invoices add column if not exists credit_amount numeric not null default 0;"+def('clinic_reception.correction_impact','public.clinic_reception_self_fix')+"create table if not exists clinic_reception.credit_uses(allocation_id uuid,payment_id uuid,amount numeric);create table if not exists clinic_reception.payment_visits(payment_id uuid,workspace_id uuid,visit_id uuid,how text);");
 const fns=()=>owner("select p.oid::regprocedure::text f,pg_get_functiondef(p.oid) d,p.proacl::text a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='clinic_reception' and p.prokind='f' order by 1"),f0=await fns();
 let k=0;const paid=async(amount,typed)=>{const i=await inv(amount),ref='UP-'+(++k);await as(4);await cmd('collect',{patient_id:pat,method:'cash',amount:String(typed),reference:ref,shift_id:rsh,invoice_id:i});return {i,p:await payment(ref),ref};};
 const fix=async(x,to,ok=true)=>{await as(4);const q=await cmd('request',{kind:'receipt_amount_fix',subject_id:x.p.id,amount:'0',amount_to:String(to),reason:'المريض دفع المبلغ ده',evidence:'RC',remaining:'due'});await as(3);await cmd('request_review',{id:q.id||q,approve:ok,note:'تمام كده'});};
 const see=async x=>{const p=await payment(x.ref);return [await due(x.i),+p.amount,+p.credit_amount,await credit()];};
 const view=async(x,to)=>{const r=(await owner("select clinic_reception.correction_impact($1,'receipt_amount_fix',$2,$3) r",[ws,x.p.id,JSON.stringify({amount_to:String(to)})]))[0].r;return [+r.credit,+r.unpaid,+r.drawer];};
 let x=await paid(400,40);await fix(x,400);assert.deepEqual(await see(x),[360,400,360,360],'the fault: still owed 360 with 360 credit');const c0=360;
 const UP=await place(owner,mig(N)),DOWN=rollback(N).split('clinic_reception.review_operation_before_finance_only(uuid,jsonb,uuid)').join((UP.match(/\('(clinic_reception\.review_operation[a-z_]*\(uuid,jsonb,uuid\))'/)||[])[1]);await file(UP);await assert.rejects(()=>file(UP));
 x=await paid(400,40);const d0=await cash();assert.deepEqual(await view(x,400),[0,-360,360]);await fix(x,400);assert.deepEqual(await see(x),[0,400,0,c0],'paid, no credit');assert.equal(await cash()-d0,360,'the drawer');
 x=await paid(400,40);assert.deepEqual(await view(x,450),[50,-360,410]);await fix(x,450);assert.deepEqual(await see(x),[0,450,50,c0+50],'only the rest is credit');
 x=await paid(400,40);await fix(x,100);assert.deepEqual(await see(x),[300,100,0,c0+50],'a part');await fix(x,150,false);assert.deepEqual(await see(x),[300,100,0,c0+50],'refused: nothing moves');
 assert.deepEqual(await view(x,60),[0,40,-40]);await fix(x,60);assert.deepEqual(await see(x),[340,60,0,c0+50],'downwards as before');
 await balanced();await file(DOWN);assert.deepEqual(await fns(),f0,'the exact old text');
 console.log('PASS a raised receipt pays the visit first');process.exit(0);
};
new Function('require','body','process',src.slice(0,end)+'\n await body({db,as,owner,id,ws,rsh,pat,inv,cmd,due,credit,payment,cash,balanced}); } finally {} })().catch(e=>{console.error(e);process.exit(1);});')(m=>require(m),body,process);
