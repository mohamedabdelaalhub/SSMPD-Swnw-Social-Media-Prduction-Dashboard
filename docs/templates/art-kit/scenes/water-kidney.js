// woman with hijab and a glass of water in a bright kitchen (Swnw)
const D='../';const K=require(D+'kit.js'),{person}=require(D+'body.js'),O=require(D+'objects.js'),M=require(D+'rooms.js'),L=require(D+'layout.js');const T=K.T;
module.exports=out=>{const p=M.pals.swnwDay;K.setSeed(3);
 let s=M.kitchen(p)+O.plant(985,420,.62)+M.glow(900,260,520,'#fff',.45);
 s+=M.table(p,690)+O.bowl(215,742,190)+[[170,668,'#8cc152'],[250,672,'#f0b429'],[212,650,'#ee7440']].map(a=>K.lit(O.ell(a[0],a[1],38,36),{base:a[2],sh:'#7a4a1a',hi:'#fff3c0',dx:-9,dy:8,b:8,so:.5})).join('')+K.clip('M100 672h230v80h-230z',O.bowl(215,742,190));
 const P1={who:'woman',hijab:'navy',under:'#9cc0ff',expr:'smile',yaw:0,tilt:-3,skin:'wheat',top:{type:'blouse',cloth:'orange'},
  near:{hand:[-96,690],rot:12,pose:'rest'},far:{hand:[250,262],elbow:[372,500],rot:180,sx:-1,pose:'grip',gap:30,held:T(0,0,180,1,T(0,0,0,1,O.glass(0,96,86,190,{noShadow:1,solid:.8}),-1))}};
 const w=person(P1);
 s+=T(560,310,0,.84,w);
 s+=M.fade(640,850,'#0F369D')+M.logoShade()+M.finish({v:.18,g:.08});
 L.post({brand:'swnw',art:s,tag:'صحة الكلى',title:'المية.. أبسط<br>حماية <i>لكليتك</i>',sub:'إزاي تعرف إنك بتشرب كفاية؟',cta:'احجز موعدك',src:'NHS',out});};
