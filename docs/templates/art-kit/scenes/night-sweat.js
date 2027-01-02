// man wakes up soaked at night (Swnw): sweat, wet shirt, hand pulling the collar side
const D='../';const K=require(D+'kit.js'),{person}=require(D+'body.js'),O=require(D+'objects.js'),M=require(D+'rooms.js'),L=require(D+'layout.js'),Q=require(D+'props.js');const T=K.T,{sp,soft}=K;
module.exports=out=>{const p=M.pals.swnw;K.setSeed(3);
 let s=M.bedroom(p,{head:420})+`<g>${Q.fan(122,330,84,{mid:'#4f6cc4',dk:'#16246e',bl:'#8eaaf0',hi:'#e6f0ff'})}</g>`+O.pillow(250,640,430,250,{mid:'#9fb6f0',sh:'#3d55a8',hi:'#fff'},-6);
 const wet=soft(sp([[-96,262],[0,290],[96,262],[120,380],[70,520],[0,580],[-70,520],[-120,380]]),'#2f5196',14,.8)+soft(sp([[-250,380],[-190,390],[-170,480],[-250,520]]),'#2f5196',12,.75)+soft(sp([[250,380],[190,390],[170,480],[250,520]]),'#2f5196',12,.75);
 s+=T(520,320,0,.86,person({who:'man',expr:'worried',x:{open:.72,part:5,bi:-13,cor:7},sweat:1,beard:.32,skin:'tan',yaw:20,tilt:-4,hair:{seed:5},rim:'#cfe2ff',bounce:'#6f95ff',top:{type:'tee',cloth:'sky',short:1,pattern:wet},
  near:{hand:[-120,420],rot:-34,pose:'rest',spread:.7,top:1}}));
 s+=M.blanket([[-40,760],[240,800],[480,770],[760,742],[1120,690]],p.sofa)+M.fade(700,880,'#0F369D')+M.glow(560,330,420,'#8db4ff',.18)+M.finish();
 L.post({brand:'swnw',art:s,tag:'صحتك بالليل',title:'بتصحى غرقان<br><i>عرق</i> بالليل؟',sub:'إمتى العرق الليلي يستاهل كشف',cta:'احجز موعدك',src:'NHS',out});};
