// Bodies, sleeves, and person(): one call = one finished half figure.
const K=require('./kit.js');const {sp,P,soft,clip,brush,lit,limb,samp,f,tex}=K;
const face=require('./face.js'),H=require('./hair.js'),hand=require('./hands.js'),pal=require('./palettes.js');
const fold=(p,w,cl,sgn,op=.7)=>soft(brush(p,w,'m'),cl.sh,Math.max(3,Math.min(6,Math.round(w/3))),op)+P(brush(p,w*.17,'m'),cl.deep,`opacity="${f(op*.6)}"`)+soft(brush(p.map(q=>[q[0]+sgn*w*.5,q[1]-w*.18]),w*.5,'m'),cl.hi,4,f(op*.7));
// two-bone arm: shoulder S, wrist W, bend +1/-1 chooses the elbow side
const ik=(S,W,a,b,bend)=>{let dx=W[0]-S[0],dy=W[1]-S[1],d=Math.hypot(dx,dy);const m=a+b-2;if(d>m){const k=d/m;a*=k;b*=k}if(d<Math.abs(a-b)+2)d=Math.abs(a-b)+2;const q=Math.acos(Math.max(-1,Math.min(1,(a*a+d*d-b*b)/(2*a*d)))),g=Math.atan2(dy,dx)+q*bend;return [S[0]+Math.cos(g)*a,S[1]+Math.sin(g)*a]};
function sleeve(S,E,W,o){const {cl,sgn=1,k=1,short=false,skin}=o;const inS=((E[0]-S[0])*(W[1]-E[1])-(E[1]-S[1])*(W[0]-E[0]))>0?1:-1;
 const R0=(o.loose||1)*k;
 const mid=(a,b,u)=>[a[0]+(b[0]-a[0])*u,a[1]+(b[1]-a[1])*u];
 // centre line: straight, a round bend at the elbow, straight. 41 samples, elbow at u=.5
 const e0=mid(E,S,.42),e1=mid(E,W,.42),rr0=[53,56,54,50,46,42,37];
 const s=Array.from({length:41},(_,i)=>{const u=i/40;let p;if(u<.3)p=mid(S,e0,u/.3);else if(u>.7)p=mid(e1,W,(u-.7)/.3);else{const t=(u-.3)/.4,A=mid(e0,E,t),B=mid(E,e1,t);p=mid(A,B,t)}const z=u*6,j=Math.min(5,Math.floor(z));return [...p,(rr0[j]+(rr0[j+1]-rr0[j])*(z-j))*R0]}),N=s.map((q,i)=>{const a=s[Math.max(0,i-1)],b=s[Math.min(40,i+1)],l=Math.hypot(b[0]-a[0],b[1]-a[1])||1;return [-(b[1]-a[1])/l,(b[0]-a[0])/l]});
 // v=+1 is the inner side of the elbow
 const pt=(u,v,x=1)=>{const i=Math.max(0,Math.min(40,Math.round(u*40))),q=s[i],n=N[i];return [q[0]+n[0]*inS*v*q[2]*x,q[1]+n[1]*inS*v*q[2]*x]};
 const wob=(u,v)=>{const e=Math.exp(-((u-.5)**2)/.006);return v>0?1-.2*e+.05*Math.sin(u*31):1+.05*e+.04*Math.sin(u*27+1)};
 const u1=short?.36:.985;const A=[],Bq=[];for(let i=0;i<=36;i++){const u=i/36*u1;A.push(pt(u,1,wob(u,1)));Bq.push(pt(u,-1,wob(u,-1)))}
 const d='M'+A.map(p=>f(p[0])+' '+f(p[1])).join('L')+'L'+Bq.reverse().map(p=>f(p[0])+' '+f(p[1])).join('L')+`A${60*R0} ${60*R0} 0 0 ${inS>0?0:1} ${f(A[0][0])} ${f(A[0][1])}Z`;
 let out='';
 if(short){const fa=limb([[...mid(S,E,.6),42*k],[...E,39*k],[...mid(E,W,.45),38*k],[...W,32*k],[...mid(W,E,-.12),30*k]],28,true,false);
  out+=soft(fa,'#1a0f20',12,.4,`transform="translate(${-sgn*6} 12)"`)+lit(fa,{base:skin.mid,sh:skin.sh,hi:skin.hi,dx:-sgn*14,dy:14,b:14,so:.85,ho:.6})}
 const body=K.soft(d,'#1a0f20',12,.42,`transform="translate(${-sgn*6} 13)"`)+lit(d,{base:cl.mid,sh:cl.sh,hi:cl.hi,dx:-sgn*24,dy:16,b:20,so:.95,ho:.5,inner:
  (short?[[.1,.95,.2,.1],[.2,.95,.27,-.2]]:[[.47,1,.37,-.3],[.49,1,.46,-.72],[.51,1,.55,-.72],[.53,1,.64,-.2],[.6,1,.74,.15],[.12,.95,.24,.0],[.7,-.95,.8,.2],[.86,.95,.92,-.4],[.3,-.95,.38,-.2]]).map(([a,b,c,e],i)=>{const p=pt(a,b),q=pt(c,e),m=pt((a+c)/2+(i%2?.015:-.015),(b+e)/2);return fold([p,m,q],(short?15:20-i*.9)*k,cl,sgn,i<5?.75:.5)}).join('')})+tex(d,'cloth',.08,[-700,-300,1500,1500]);
 out+=body;
 { // dissolve the top of the sleeve into the shoulder, keep a soft seam
  const m=K.id('sm'),dir=o.dir||1,cx=S[0]-dir*40*k,cy=S[1]-30*k;out=`<mask id="${m}" maskUnits="userSpaceOnUse" x="-900" y="-700" width="1900" height="2200"><rect x="-900" y="-700" width="1900" height="2200" fill="#fff"/><ellipse cx="${f(cx)}" cy="${f(cy)}" rx="${62*k}" ry="${78*k}" fill="#000" filter="url(#b18)"/></mask><g mask="url(#${m})">${out}</g>`;}
 const cuffs=(u,w)=>{const c0=pt(u,1,1.04),c1=pt(u,0),c2=pt(u,-1,1.04),e0=pt(u-w,1,1.05),e1=pt(u-w,0),e2=pt(u-w,-1,1.05);const sh=sp([[...c0,1],c1,[...c2,1],[...e2,1],e1,[...e0,1]]);return lit(sh,{base:cl.mid,sh:cl.sh,hi:cl.hi,dx:-sgn*10,dy:8,b:8,ho:.5})+P(brush([e0,e1,e2],2.4,'c'),cl.deep,'opacity=".55"')};
 if(o.cuff!==0)out+=cuffs(u1,short?.035:.06);
 return out}
// torso. type: tee | blouse | shirt | hoodie | galabeya | polo
function torso(o){const {cl,w,sgn=1,neck=56,type='tee',k=1,y0=0,bottom=980}=o;const S=(x,y)=>[x*k,y0+y*k];
 const d=sp([S(-neck-4,232),S(-w*.66,262),S(-w*.97,300),S(-w*1.04,372),S(-w*.95,470),S(-w*.92,640),S(-w*.98,bottom),S(w*.98,bottom),S(w*.92,640),S(w*.97,470),S(w*1.06,372),S(w*.97,300),S(w*.66,262),S(neck+4,232),S(0,type=='galabeya'||type=='shirt'||type=='polo'?300:282)]);
 const F=(p,ww,op)=>fold(p.map(q=>S(...q)),ww*k,cl,sgn,op);
 let s=soft(d,'#140b1e',18,.5,`transform="translate(${-sgn*10} 14)"`)+lit(d,{base:cl.mid,sh:cl.sh,hi:cl.hi,dx:-sgn*46*k,dy:22,b:30,so:.95,ho:.5,inner:
  F([[-w*.9,420],[-w*.6,470],[-w*.35,560]],26,.65)+F([[w*.9,420],[w*.62,480],[w*.4,580]],26,.6)+F([[w*.62,330],[w*.5,400],[w*.56,470]],18,.3)+F([[-w*.66,340],[-w*.56,400],[-w*.6,440]],14,.25)+F([[-w*.5,600],[-w*.28,690],[w*.1,730]],26,.5)+F([[w*.7,610],[w*.45,700],[w*.3,840]],26,.45)+F([[-w*.8,700],[-w*.6,790],[-w*.2,840]],22,.45)+F([[-w*.1,470],[w*.05,540],[w*.02,620]],18,.22)})+tex(d,'cloth',.09,[-700,-300,1500,1500]);
 const ins=q=>clip(d,q);
 if(type=='tee'||type=='blouse'||type=='hoodie'){const r=type=='hoodie'?17:9,c=[[-neck-10,236,r*.8],[-neck*.8,266,r],[0,292+(type=='hoodie'?14:0),r+1],[neck*.8,266,r],[neck+10,236,r*.8]].map(q=>[...S(q[0],q[1]),q[2]*k]);
  s+=ins(soft(limb(c.map(q=>[q[0],q[1]+10*k,q[2]])),cl.deep,6,.5))+lit(limb(c,30),{base:cl.mid,sh:cl.sh,hi:cl.hi,dx:-sgn*5,dy:6,b:5});
  if(type=='tee')s+=samp(c,40).map(q=>P(brush([[q[0]-1,q[1]-q[2]*.8],[q[0]+1,q[1]+q[2]*.8]],1.3,'c'),cl.deep,'opacity=".3"')).join('');
  if(type=='hoodie')[-1,1].forEach(z=>s+=P(brush([S(z*26,300),S(z*30,370),S(z*24,440)],6*k,'c'),'#fff3e2')+P(brush([S(z*24,436),S(z*24,452)],8*k,'c'),cl.deep));
  if(type=='blouse')for(let i=0;i<7;i++)s+=ins(F([[-60+i*20,292-Math.abs(i-3)*8],[-64+i*21,322],[-70+i*23,352-Math.abs(i-3)*4]],8,.45));}
 if(type=='shirt'||type=='polo'||type=='galabeya'){const end=type=='shirt'?bottom:type=='polo'?430:520;
  s+=ins(P(`M${f(S(-15,300)[0])} ${f(S(0,296)[1])}H${f(S(15,0)[0])}V${f(S(0,end)[1])}H${f(S(-15,0)[0])}Z`,cl.mid,'opacity=".9"')+soft(brush([S(-15,300),S(-15,end)],6*k,'c'),cl.sh,2,.7)+P(brush([S(15,300),S(15,end)],2,'c'),cl.deep,'opacity=".45"')+P(brush([S(-14,300),S(-14,end)],2,'c'),cl.deep,'opacity=".55"'));
  for(let y=340;y<end-10;y+=type=='shirt'?84:44){const q=S(0,y);s+=`<circle cx="${f(q[0]-1)}" cy="${f(q[1]+2)}" r="${5.5*k}" fill="${cl.deep}" opacity=".5"/><circle cx="${f(q[0])}" cy="${f(q[1])}" r="${5*k}" fill="${cl.hi}"/>`}
  if(type!='galabeya')[-1,1].forEach(z=>{const c=sp([[...S(z*(neck+8),222),1],S(z*(neck+18),250),[...S(z*(neck+4),318),1],[...S(z*6,298),1],S(z*(neck*.6),268)]);s+=soft(c,cl.deep,6,.55,'transform="translate(0 7)"')+lit(c,{base:cl.mid,sh:cl.sh,hi:cl.hi,dx:-sgn*9,dy:8,b:8,ho:.7})+`<path d="${c}" fill="none" stroke="${cl.deep}" stroke-width="1.6" opacity=".35"/>`});
  else s+=lit(limb([[-neck-10,236,7],[-neck*.7,272,8],[0,300,8],[neck*.7,272,8],[neck+10,236,7]].map(q=>[...S(q[0],q[1]),q[2]*k]),30),{base:cl.hi,sh:cl.sh,hi:'#fff',dx:-sgn*4,dy:5,b:4});}
 if(o.pattern)s+=clip(d,o.pattern);
 return s}
const neckSvg=(F,n,k=1)=>{const c=F.c,sg=F.sgn,t=F.t,yc=F.YS(120);const d=sp([[-n+2*t,yc],[-n*1.0,200],[-n*1.25,238],[-n*2.3,276],[-n*2,330],[n*2,330],[n*2.3,276],[n*1.25,238],[n*1.0+8*t,200],[n+18*t,yc]]);
 return P(d,c.mid)+clip(d,soft(sp([[-120,100],[140,100],[120,188],[60,216],[10,222],[-50,212],[-110,180]]),c.sh,10,.95)+soft(sp([[-120,100],[140,100],[90,186],[20,200],[-60,186]]),c.deep,10,.5)+soft(sg>0?sp([[-n*1.3,150],[-n*.5,170],[-n*.4,300],[-n*1.6,330]]):sp([[n*1.5,150],[n*.6,170],[n*.5,300],[n*1.6,330]]),c.sh,12,.7)+soft(brush([[sg*n*.5,220],[sg*n*.3,256],[sg*8,286]],10),c.hi,5,.45)+(F.old?[0,1].map(i=>P(brush([[-n*.6,208+i*16],[0,216+i*16],[n*.6,208+i*16]],2.4),c.deep,'opacity=".3"')).join(''):'')+soft(brush([[-n*.9,286],[-n*.3,294],[-6,300]],6),c.sh,3,.5)+soft(brush([[n*.9,286],[n*.3,294],[6,300]],6),c.sh,3,.5))};
/* person(o): who = woman | man | grandpa | grandma | boy | girl
 o.hair {style,col} or o.hijab clothName; top {type,cloth,short}; expr, yaw, pitch, tilt, glasses, beard, skin name, L light side (+1 right)
 o.near / o.far = {hand:[x,y], rot, pose, sx, bend, held, front:true} arms; near = left of the picture. Omit = arm hangs down.
 Returns svg in head units (eye line 0). Place with K.T(x,y,rot,scale,person(...)). */
const WHO={woman:{sex:'f',age:'adult',w:196,n:47},man:{sex:'m',age:'adult',w:240,n:64},grandpa:{sex:'m',age:'old',w:226,n:56},grandma:{sex:'f',age:'old',w:204,n:48},boy:{sex:'m',age:'child',w:142,n:38,k:.72,y0:0},girl:{sex:'f',age:'child',w:136,n:36,k:.72,y0:0}};
function person(o){const W=WHO[o.who||'woman'],kid=W.age=='child',sgn=o.L||1,k=kid?.74:1,cl=typeof o.top?.cloth=='object'?o.top.cloth:pal.cloth[o.top?.cloth||'blue'],skin=typeof o.skin=='object'?o.skin:pal.skin[o.skin||'wheat'];
 const hc=pal.hair[o.hair?.col||(W.age=='old'?'grey':'black')];
 const F=face({skin,age:W.age,sex:W.sex,L:sgn,yaw:o.yaw,pitch:o.pitch,expr:o.expr,x:o.x,hairCol:hc,browCol:o.hijab&&W.age!='old'?'#3a2522':undefined,noEars:!!o.hijab||o.hair?.style=='long'||o.hair?.style=='bob',glasses:o.glasses,beard:o.beard,moustache:o.moustache,sweat:o.sweat,fever:o.fever,rim:o.rim,bounce:o.bounce});
 const hr=o.hijab?H.hijab(F,typeof o.hijab=='object'?o.hijab:pal.cloth[o.hijab],{shoulder:W.w*.97,under:o.under,pin:o.pin}):W.sex=='f'?H.long(F,hc,{style:o.hair?.style||(kid?'pony':'long'),bangs:o.hair?.bangs??kid,tie:o.hair?.tie,seed:o.hair?.seed,part:o.hair?.part}):H.short(F,hc,{style:o.hair?.style||(W.age=='old'?'receding':'short'),seed:o.hair?.seed});
 const dy=kid?-84:W.age=='old'?-34:-24; // children: shorter neck
 const tilt=`rotate(${o.tilt||0} 10 190)`;
 let s='';const g=(x,t2)=>`<g transform="${t2}">${x}</g>`;
 const w=W.w,sx=w-46*k,shY=(346*k+(kid?66:0))+dy;
 const by=kid?66+dy:dy; // torso offset so that the small torso meets the neck
 const bodyK=k;
 const S={near:[-sx*(kid?.9:1),shY],far:[sx*(kid?.9:1),shY]};
 const handOnly={};const arm=(side)=>{if(o[side]===null)return '';const a=o[side];const dir=side=='near'?-1:1;const A=Object.assign({hand:[dir*(w+6),shY+470*k],rot:90,pose:'rest',sx:dir>0?-1:1,bend:dir>0?-1:1},a||{});
  const scale=k*(W.sex=='m'?1:.88)*(kid?.92:1);let WR=A.hand;if(A.pose=='grip'){const r=A.rot*Math.PI/180||0,x=-132*scale,y=108*scale*A.sx;WR=[A.hand[0]+x*Math.cos(r)-y*Math.sin(r),A.hand[1]+x*Math.sin(r)+y*Math.cos(r)]}
  const E=A.elbow||ik(S[side],WR,252*k,228*k,A.bend)
;
  const sl=sleeve(S[side],E,WR,{cl,sgn,k:k*(W.sex=='m'?1.06:.92),short:o.top?.short,dir,loose:o.top?.loose||1,skin,cuff:o.top?.cuff});
  const hd=hand({pose:A.pose,x:A.hand[0]+(A.off?.[0]||0),y:A.hand[1]+(A.off?.[1]||0),rot:A.rot,sx:A.sx,skin,sgn,held:A.held,scale,melt:o.top?.short,spread:A.spread,curl:A.curl,thumbIn:A.thumbIn,gap:A.gap});
  handOnly[side]=hd;return o.top?.short?sl+hd:hd+sl};
 if(o.parts){const nr=arm('near'),fr=arm('far');return {all:person({...o,parts:0}),main:person({...o,parts:0,near:null,far:null}),near:nr,far:fr,nearHand:handOnly.near,farHand:handOnly.far}}
 if(hr.back)s+=g(hr.back,tilt);
 if(!o.hijab)s+=g('',tilt)+neckSvgAt(F,W.n,dy,k);
 s+=torso({cl,w:w/bodyK,sgn,neck:(W.n+ (kid?6:10))/bodyK,type:o.top?.type||'tee',k:bodyK,y0:by,bottom:o.bottom||980,pattern:o.top?.pattern});
 const order=o.armsBehindHead?['far','near']:[];
 if(o.near?.behind)s+=arm('near');
 const hj=!!o.hijab; // with a hijab the sleeve goes under the scarf and only the hand comes back on top
 s+=(o.far?.top&&!hj?'':arm('far'))+((o.near?.top&&!hj)||o.near?.behind?'':arm('near'));
 if(hr.drape)s+=hr.drape;
 s+=g(F.svg+hr.front,tilt);
 for(const z of ['far','near'])if(o[z]?.top)s+=hj?handOnly[z]:arm(z);
 return s}
const neckSvgAt=(F,n,dy,k)=>`<g transform="translate(0 ${dy})">${neckSvg(F,n,k)}</g>`;
module.exports={person,torso,sleeve,ik,fold,neckSvg,WHO};
