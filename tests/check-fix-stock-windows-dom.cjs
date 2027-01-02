// ci:fast
// The store windows: a double press on «تسجيل الهالك» / «تسجيل الصرف» sends one request with one key (and the old call on a server that has no such function yet).
const fs=require('fs'),assert=require('node:assert/strict'),{JSDOM}=require('./helpers/page-jsdom.cjs'),R=p=>fs.readFileSync(p,'utf8');
const tick=(n=5)=>new Promise(r=>setTimeout(r,n));
const C='00000000-0000-4000-8000-000000000001';
async function store(once){
 const w=new JSDOM('<!doctype html><body><div id="r"></div></body>',{runScripts:'outside-only',url:'https://x.test/'}).window,d=w.document,calls=[],toasts=[];let k=0;w.crypto.randomUUID=()=>'key-'+(++k);w.scrollTo=()=>{};
 const items=[{id:'i1',name:'شاش',category:'عام',base_unit:'قطعة',units_per_pack:10,minimum_quantity:0,on_hand:50,current_average_cost:2,current_sale_price:3},{id:'i2',name:'أمبول',category:'عام',base_unit:'أمبول',units_per_pack:10,minimum_quantity:0,on_hand:5,track_lots:true,current_average_cost:5,current_sale_price:8}];
 const line=(i,q,x)=>Object.assign({item_id:i.id,item_name:i.name,quantity:q,fulfilled_quantity:0,received_quantity:0,package_cost:50,requested_unit_cost:5},x);
 const snap={workspace_version:2,location_id:C,locations:[{id:C,name:'رئيسي'}],items,lots:[],alerts:[],schedules:[],counts:[],movements:[],suppliers:[],can_manage:true,me:'a1',
  requests:[{id:'q1',request_type:'issue',status:'approved',requester_id:'a1',requester_name:'م',requested_at:'2030-01-01T10:00:00Z',lines:[line(items[0],10)]},{id:'q2',request_type:'purchase',status:'approved',supplier_name:'مورد',requester_id:'a1',requester_name:'م',requested_at:'2030-01-01T10:00:00Z',lines:[line(items[1],20,{track_lots:true})]}]};
 w.SSMPDAuth={currentAdmin:{id:'a1'}};w.SSMPDRoles={canModuleAction:()=>true,canSeeTab:()=>true};w.SSMPDToast={success:m=>toasts.push(m),error:m=>toasts.push('ERR '+m)};
 w.SSMPDDb={taskPeople:async()=>[{id:'a1',name:'م'}],client:{rpc:async(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);await tick(3);if(n==='inventory_stock_out_once'&&!once)return {error:{code:'PGRST202',message:'not found'}};return {data:/snapshot/.test(n)?snap:null};}}};
 for(const f of ['inventory-batch-dates','inventory-workspace','render-inventory'])w.eval(R('assets/js/inventory/'+f+'.js'));w.SSMPDRenderInventory.go('items',true);w.SSMPDRenderInventory.render(d.getElementById('r'));await tick(40);
 return {w,d,calls,toasts,of:n=>calls.filter(c=>c[0]===n),open:async v=>{w.SSMPDRenderInventory.go(v,true);w.SSMPDRenderInventory.render(d.getElementById('r'));await tick(40);}};}
(async()=>{
 let s=await store(true);await s.open('items');s.d.querySelector('[data-writeoff]').click();let b=s.d.querySelector('.modal-backdrop');b.querySelector('[name=qty]').value='4';b.querySelector('[name=note]').value='اتكسر';
 let save=b.querySelector('[data-save]');save.click();save.click();await tick(60);let c=s.of('inventory_stock_out_once');assert.equal(c.length,1,'one request for a double press');
 assert.equal(c[0][1].p_action,'consume');assert.equal(c[0][1].p_payload.quantity,4);assert.equal(c[0][1].p_payload.location,C);assert.ok(c[0][1].p_token);assert.equal(s.of('inventory_consume_at').length,0);assert.deepEqual(s.toasts,['تم تسجيل الهالك']);
 await s.open('requests');s.d.querySelector('[data-fulfill="q1"]').click();b=s.d.querySelector('.modal-backdrop');b.querySelector('[name=qty]').value='3';save=b.querySelector('[data-save]');save.click();save.click();await tick(60);
 c=s.of('inventory_stock_out_once');assert.equal(c.length,2);assert.deepEqual([c[1][1].p_action,c[1][1].p_payload.id,c[1][1].p_payload.lines[0].quantity],['fulfill','q1',3]);assert.notEqual(c[0][1].p_token,c[1][1].p_token);
 // a server without the new function: the old call, once
 s=await store(false);await s.open('items');s.d.querySelector('[data-writeoff]').click();b=s.d.querySelector('.modal-backdrop');b.querySelector('[name=qty]').value='4';b.querySelector('[name=note]').value='اتكسر';save=b.querySelector('[data-save]');save.click();save.click();await tick(60);
 assert.equal(s.of('inventory_consume_at').length,1);assert.equal(s.of('inventory_consume_at')[0][1].p_kind,'waste');
 console.log('PASS store windows: one press one movement, the old server.');
})().catch(e=>{console.error(e);process.exitCode=1;});
