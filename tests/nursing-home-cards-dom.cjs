// ci:fast
// Staff request #67: «متابعات مطلوبة», «مبالغ على المرضى», «تذكيرات غدًا» and «تحصيل قبل إجراء الخدمة معايا» are hidden from
// somebody whose roles are nursing / head nursing only. Any other role as well → as today. Money on the nurse's name is never hidden.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const FILES=['roles','reception/reception-minicards','reception/reception-follow-ups','reception/reception-owed','reception/reception-reminders','reception/reception-pre-service-holds'];
async function cards(roles,holds){
 const w=new JSDOM('<body><div id="host"><section class="rx-section"></section></div></body>',{runScripts:'outside-only',url:'https://x.test/'}).window,d=w.document,calls=[];
 w.SSMPDToast={show(){}};w.SSMPDAuth={currentAdmin:{id:'a1',role:roles[0],roles,active:true}};
 w.SSMPDDb={client:{rpc:async(n)=>{calls.push(n);return {data:n==='clinic_reception_holds'?{live:true,take:false,aging:false,mine:0,mine_count:0,incoming:0,...holds}:{rows:[],counts:{}}};}}};
 for(const f of FILES)w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 const ctx={host:d.getElementById('host'),workspace:'ws1',data:{workspace:{id:'ws1',mode:'live'}}};
 for(const m of ['SSMPDFollowUps','SSMPDOwed','SSMPDReminders','SSMPDPreServiceHolds'])w[m].decorate(ctx,null);
 for(let i=0;i<5;i++)await new Promise(r=>setTimeout(r,0));
 return {keys:[...d.querySelectorAll('[data-mini]')].map(x=>x.getAttribute('data-mini')).sort(),calls};
}
(async()=>{
 for(const roles of [['nursing'],['head_nursing'],['nursing','head_nursing']]){const r=await cards(roles,{take:false});assert.deepEqual(r.keys,[],roles.join('+'));assert.deepEqual(r.calls.filter(n=>n!=='clinic_reception_holds'),[],'nothing else is even asked for');}
 for(const held of [{mine_count:1,mine:100},{incoming:1}])assert.deepEqual((await cards(['nursing'],held)).keys,['pre-holds'],'money on the name or waiting: shown');
 for(const roles of [['reception'],['super_admin'],['sono_doctor','head_nursing'],['nursing','reception'],['doctor_assistant','nursing']])
  assert.deepEqual((await cards(roles,{take:true})).keys,['owed','pre-holds','rfu','rtr'],roles.join('+')+' as today');
 console.log('PASS nursing home cards: hidden for nursing alone, money on the name stays, every other role as today');
})().catch(e=>{console.error(e);process.exit(1);});
