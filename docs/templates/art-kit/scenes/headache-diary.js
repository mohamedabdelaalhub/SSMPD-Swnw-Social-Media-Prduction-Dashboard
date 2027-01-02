// objects only: a headache diary at night (Dr. Dina)
const D='../';const K=require(D+'kit.js'),O=require(D+'objects.js'),M=require(D+'rooms.js'),L=require(D+'layout.js');
module.exports=out=>{const p=M.pals.dina;K.setSeed(3);
 let s=M.study(p,{night:true})+M.glow(300,420,620,'#ffb56a',.55);
 s+=M.table(p,560);
 s+=O.lamp(190,600,1.35)+O.plant(985,610,.85,{mid:'#4c8068',sh:'#1f3f3c',hi:'#a9d9ac'},{mid:'#c0496a',sh:'#7a2049',hi:'#ffb3b0'});
 s+=O.clock(405,622,66,undefined,[2,40])+O.mug(820,640,112,108,undefined,{mark:K.T(820,590,0,1.1,K.P('M0 16C-26 -2 -16 -22 0 -10C16 -22 26 -2 0 16Z','#E3141B'))});
 const y='#f6b23c',r='#E3141B',o='#f08a52';
 s+=O.notebook(560,810,640,190,{marks:{2:y,5:r,8:o,9:r,13:y,17:r,18:r,22:o,26:y,30:r}});
 s+=O.pencil(770,700,-24,1.25)+O.glass(210,775,92,150)+O.blister(960,745,.95,-10,'#f0a04a');
 s+=`<g style="mix-blend-mode:screen">${K.soft(K.poly([[130,300],[250,300],[760,860],[-80,860]]),'#ffb56a',40,.3)}</g>`;
 s+=M.fade(715,920,'#4a1540')+M.finish();
 L.post({brand:'dina',art:s,tag:'الصداع النصفي',title:'صداعك بيتكرر؟<br><i>سجّله في مفكرة</i>',sub:'4 حاجات اكتبها قبل ما تيجي الكشف',cta:'احفظ البوست',src:'NHS',out,size:86});};
