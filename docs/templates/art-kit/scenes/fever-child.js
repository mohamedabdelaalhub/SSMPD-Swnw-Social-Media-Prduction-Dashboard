// mother checks her child's temperature (Swnw)
const D='../';const K=require(D+'kit.js'),{person}=require(D+'body.js'),O=require(D+'objects.js'),M=require(D+'rooms.js'),L=require(D+'layout.js');const T=K.T;
module.exports=out=>{const p=M.pals.swnw;K.setSeed(3);
 let s=M.living(p,{night:true,wx:720,wy:80})+M.glow(930,200,420,'#8fb4ff',.35)+'<!--lamp-->'+M.sofa(p,500);
 s=s.replace('<!--lamp-->',O.lamp(110,560,1.05))+M.glow(110,340,420,'#ffcf8a',.4);
 const mom=person({parts:1,who:'woman',hijab:'orange',under:'#8c3a22',expr:'worried',x:{gx:6,gy:6},yaw:24,pitch:6,tilt:-3,top:{type:'blouse',cloth:'cream'},bounce:'#7fa6ff',
  near:{hand:[-330,214],elbow:[-352,440],rot:-20,pose:'rest',spread:.7},far:{hand:[238,330],rot:-82,pose:'pinch',sx:1,bend:-1,elbow:[262,540],held:O.thermometer(150,-46,97,1.15,'39.1',1)}});
 const kid=person({who:'boy',expr:'tired',yaw:8,tilt:9,fever:1,sweat:.42,hair:{col:'brown'},top:{type:'tee',cloth:'teal'},bounce:'#7fa6ff',near:{hand:[-120,900],rot:90}});
 s+=T(590,290,0,.8,mom.all);
 s+=T(418,490,0,.78,kid)+K.clip('M200 400H362V556L310 600V660H200Z',T(590,290,0,.8,mom.near))+T(590,290,0,.8,mom.nearHand+mom.farHand);
 s+=M.fade(620,830,'#0F369D')+M.finish();
 L.post({brand:'swnw',art:s,tag:'صحة طفلك',title:'ابنك <i>سخن</i>؟<br>إمتى تقلقي؟',sub:'علامات تخليكي تروحي للدكتور فورًا',cta:'احجز موعدك',src:'NHS',out});};
