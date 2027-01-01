// point slide: woman with a headache and a phone at night (Dr. Dina, beige)
const D='../';const K=require(D+'kit.js'),{person}=require(D+'body.js'),O=require(D+'objects.js'),M=require(D+'rooms.js'),L=require(D+'layout.js');const T=K.T;
module.exports=out=>{const p=M.pals.dina;K.setSeed(3);const {sp,P,soft,clip}=K;
 const blob=sp([[110,560],[126,420],[230,346],[540,332],[850,346],[958,420],[972,560],[960,720],[860,802],[540,812],[220,802],[122,720]]);
 const w=person({parts:1,who:'woman',expr:'pain',yaw:24,pitch:5,tilt:7,hair:{col:'brown',style:'long'},skin:'fair',top:{type:'blouse',cloth:'mustard'},bounce:'#b9a4ff',
  near:{hand:[-188,164],elbow:[-310,384],rot:-52,pose:'rest',spread:.75,top:1},far:{hand:[262,250],elbow:[330,470],rot:180,sx:-1,pose:'grip',gap:36,held:T(0,0,180,1,T(0,0,0,1,O.phone(0,-10,100,196,{noShadow:1}),-1))}});
 let a=T(0,250,0,1,M.bedroom(p,{head:330,night:true}))+O.lamp(160,640,.9)+M.glow(160,500,380,'#ffcf8a',.55)+O.pillow(330,680,330,210,{mid:'#e6d3e6',sh:'#a07ba8',hi:'#fff'},-8);
 a+=T(500,520,0,.72,w.all+w.farHand);
 a+=M.glow(690,760,300,'#cfe0ff',.35)+M.blanket([[60,800],[260,770],[520,790],[760,762],[1010,780]],{mid:'#c0496a',sh:'#7a2049',deep:'#4f1234',hi:'#ffb3b0'},{hemC:'#ffe4d6',hem:13});
 let s=soft('M150 800h780v22h-780z','#6e225b',18,.5)+clip(blob,a+M.finish({v:0}));
 L.point({art:s,n:2,count:'3 / 6',title:'شاشة <i>قبل النوم</i>',label:'الحقيقة',body:'السهر والإضاءة القوية ممكن يزوّدوا الصداع النصفي، فابعد الموبايل قبل النوم بساعة',out});};
