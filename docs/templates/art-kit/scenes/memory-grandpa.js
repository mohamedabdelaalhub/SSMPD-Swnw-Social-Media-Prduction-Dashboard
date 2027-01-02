// older man trying to remember, family photo in the frame (Dr. Dina)
const D='../';const K=require(D+'kit.js'),{person}=require(D+'body.js'),O=require(D+'objects.js'),M=require(D+'rooms.js'),L=require(D+'layout.js');const T=K.T;
module.exports=out=>{const p=M.pals.dina;K.setSeed(5);
 let s=M.study(p,{night:false,shaft:0})+M.glow(880,330,460,'#ffb98a',.3);
 s+=M.glow(190,300,420,'#ffe0b8',.4);
 s+=T(560,780,0,1.25,M.chair(p,0,0,1));
 const P1={who:'grandpa',expr:'worried',x:{gx:-4,gy:-5,open:.86},yaw:22,pitch:-3,tilt:5,moustache:1,glasses:1,skin:'tan',rim:'#ffe2b8',top:{type:'shirt',cloth:'sage'},
  near:{hand:[-196,172],elbow:[-318,392],rot:-62,pose:'rest',spread:.7,top:1},far:{hand:[120,640],rot:172,pose:'rest'}};
 s+=T(560,330,0,.86,person(P1));
 s+=M.fade(600,850,'#4a1540')+M.finish();
 L.post({brand:'dina',art:s,tag:'صحة المخ',title:'بابا بينسى..<br><i>سن ولا زهايمر؟</i>',sub:'الفرق بين النسيان العادي واللي محتاج كشف',cta:'احجز استشارتك',src:'NHS',out,size:86});};
