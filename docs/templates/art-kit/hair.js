// Hair, hijab. Each builder takes the face object F (from face.js) and returns {back, front}. back goes behind the neck, front over the face.
const K=require('./kit.js');const {sp,P,soft,clip,brush,lit,R,samp,f,limb}=K;
const rad=Math.PI/180;
const pick=a=>a[Math.floor(R(0,a.length-.001))];
// skull outline point at angle (deg, 0 = right, -90 = top)
const skull=(F,a,g=1)=>{const t=F.t,cx=-20*t,cy=-58,rx=(F.kid?136:132)+12*t,ry=F.kid?138:142;return [cx+Math.cos(a*rad)*rx*g,cy+Math.sin(a*rad)*ry*g]};
const at=(line,u)=>{const s=samp(line.map(p=>[p[0],p[1],0]),60);return s[Math.max(0,Math.min(60,Math.round(u*60)))]};
// combed locks from the hairline to the outline. flow>0 sweeps to the right at the root.
function comb(inn,outl,hc,n,o={}){let s='';const {bend=14,w=9,jit=4,sgn=1,pw=1}=o;
 for(let i=0;i<n;i++){const u=Math.min(1,Math.max(0,(i+R(-.5,.5))/(n-1))),a=at(inn,u),v=Math.min(1,Math.max(0,u+(o.lag||0))),b=at(outl,v);
  const k=R(.0,.35)*(o.deep||0),A=[a[0]+(b[0]-a[0])*k+R(-jit,jit)*.5,a[1]+(b[1]-a[1])*k+R(-jit,jit)*.4],M=[(a[0]+b[0])/2+bend*(u-.5+(o.skew||0))*2+R(-jit,jit),(a[1]+b[1])/2-Math.abs(bend)*.3+R(-jit,jit)],E=[b[0]+R(-jit,jit),b[1]+R(-jit,jit)];
  const light=(E[0]*sgn+90)/260; const col=R(0,1)<.34+.3*light?(R(0,1)<.5?hc.md:hc.mid):pick([hc.mid,hc.dk,hc.mid]);
  s+=P(brush([A,M,E],w*R(.35,1.1),'m'),col,`opacity="${f(R(.55,.95))}"`);
  if(R(0,1)<.5*Math.max(0,light)+.12)s+=P(brush([[A[0]+(M[0]-A[0])*.45,A[1]+(M[1]-A[1])*.45],M,[M[0]+(E[0]-M[0])*.5,M[1]+(E[1]-M[1])*.5]],w*R(.12,.26),'m'),hc.hi,`opacity="${f(R(.25,.6))}"`);}
 return s}
const arc=(F,a0,a1,g,n=12,wob=0)=>Array.from({length:n+1},(_,i)=>skull(F,a0+(a1-a0)*i/n,g+(wob?R(-wob,wob):0)));
// ---- men / boys: short hair. style: 'short' | 'side' | 'crop' | 'receding' | 'curly'
exports.short=(F,hc,o={})=>{const st=o.style||'short';K.setSeed(o.seed||11);const t=F.t,pr=F.pr,kid=F.kid;
 const rec=st=='receding'?1:0,hl=(kid?-70:-92)-rec*34+(o.line||0);
 const hp=[[-119,24],[-118,-8],[-112,-52],[-100-rec*-4,-78-rec*12],[-62,hl-4-rec*10],[-10,hl-8],[46,hl-2-rec*6],[92,-74-rec*20],[109,-46],[116,-8],[119,20]].map(p=>{const w=pr(...p);return w});
 const top=st=='curly'?1.13:st=='crop'?1.045:rec?1.02:kid?1.09:1.085;
 const O=arc(F,172,372,top,16,st=='crop'||rec?.004:.016);O[0]=[O[0][0],O[0][1]+34];O[16]=t>.4?[pr(117,-20)[0]+3,-22]:[O[16][0],O[16][1]+20];
 if(t>.4){O[15]=[pr(112,-60)[0]+7,-62];O[14]=[pr(104,-100)[0]+9,-104]}
 if(t>.15){const ex=-121*F.cy-6*F.sy+8*t;O[0]=[-136-18*t,70];O[1]=skull(F,172,top);hp.splice(0,2,[ex-4,62],[ex-16,20],[ex-10,-22],[ex+6,-34],[ex+13,-8],[ex+18,26],[ex+25,4])}
 const mass=sp([...O.map((p,i)=>i==0||i==16?[p[0],p[1],1]:p),...hp.slice().reverse().map((p,i,a)=>i==0||i==a.length-1?[p[0],p[1],1]:p)]);
 let back='',s='';
 if(t>.15){// hair behind the near ear, to the nape
  const nape=sp([skull(F,172,1.06),[-140-16*t,60],[-122-10*t,104],[-92,126],[-70,110],[-90,40],[-100,-10]]);back+=P(nape,hc.dk)+clip(nape,Array.from({length:26},()=>{const x=R(-160,-80),y=R(-10,70);return P(brush([[x,y],[x+6,y+18],[x+14,y+34]],3),pick([hc.mid,hc.dk,hc.md]),'opacity=".7"')}).join(''));}
 s+=clip(F.fd,soft(mass,F.c.deep,8,.5,'transform="translate(0 7)"'));
 s+=P(mass,hc.mid)+clip(mass,soft(sp(arc(F,168,260,.9,6).concat([[-60,-60],[-130,40]])),hc.dk,20,.8));
 const sg=F.sgn;
 let h='';const inMass=p=>{const u=(p[0]+110)/220,a=at(hp,Math.max(.04,Math.min(.96,u)));return p[1]<a[1]-2||p[0]<-112||p[0]>112};
 if(st=='curly'){for(let i=0;i<330;i++){const a=R(165,375),g=R(.42,1.1);const p=skull(F,a,g);const r=R(8,15),b=R(0,6.28);const lt=Math.max(0,(p[0]*sg-p[1]*.7)/260);
   if(!inMass(p))continue;h+=P(brush([[p[0]+Math.cos(b)*r,p[1]+Math.sin(b)*r],[p[0]+Math.cos(b+1.6)*r,p[1]+Math.sin(b+1.6)*r],[p[0]+Math.cos(b+3.2)*r,p[1]+Math.sin(b+3.2)*r],[p[0]+Math.cos(b+4.4)*r*.6,p[1]+Math.sin(b+4.4)*r*.6]],R(4,8)),pick([hc.mid,hc.dk,hc.mid,lt>.35?hc.md:hc.dk]),'opacity=".95"');
   if(lt>.3&&R(0,1)<.6)h+=P(brush([[p[0]+Math.cos(b)*r,p[1]+Math.sin(b)*r-2],[p[0]+Math.cos(b+.8)*r,p[1]+Math.sin(b+.8)*r-2],[p[0]+Math.cos(b+1.6)*r,p[1]+Math.sin(b+1.6)*r-2]],2.2),hc.hi,'opacity=".55"')}
  for(let i=0;i<46;i++){const a=at(hp,.16+.68*i/45),r=R(8,13),b=R(0,6.28),x=a[0]+R(-3,3),y=a[1]+R(-22,1);h+=P(brush([0,1.5,3,4.3].map(z=>[x+Math.cos(b+z)*r,y+Math.sin(b+z)*r]),R(5,8)),pick([hc.mid,hc.dk,hc.mid,hc.md]),'opacity=".97"')+(i%3?'':P(brush([0,.8,1.6].map(z=>[x+Math.cos(b+z)*r,y+Math.sin(b+z)*r-2]),2.2),hc.hi,'opacity=".5"'))}
  s+=h;return {back,front:s}}
 h+=comb(hp,O,hc,st=='crop'||rec?150:150,{bend:st=='side'?60:34,lag:st=='side'?-.12:-.05,w:st=='crop'||rec?6:10,jit:4,sgn:sg,deep:1.3,skew:.1});
 s+=clip(mass,h+(rec?'':soft(brush(arc(F,sg>0?262:192,sg>0?345:276,.86,6),26),hc.hi,8,.3)));
 // soft root transition on the temples and hairline
 samp(hp.map(p=>[p[0],p[1],0]),70).forEach((p,i)=>{if(i<4||i>66)return;const up=i<12||i>58;s+=P(brush([[p[0]+R(-2,2),p[1]+(up?5:R(3,8))],[p[0]+R(0,5),p[1]-5],[p[0]+R(4,12),p[1]-16]],2.3),hc.mid,`opacity="${rec?.35:.6}"`)});
 if(!rec&&st!='crop')for(let i=0;i<(kid?9:7);i++){const a=pr((t>.15?-58:-66)+i*(kid?15:19),hl+4),L=kid?30:20;s+=clip(F.fd+mass,'')+soft(brush([[a[0]-16,a[1]-26],[a[0]+2,a[1]-4],[a[0]+18,a[1]+L*(.55+.3*Math.sin(i*2.1))]],13,'m'),F.c.deep,3,.35,'transform="translate(-2 5)"')+P(brush([[a[0]-22,a[1]-34],[a[0]-2,a[1]-10],[a[0]+18,a[1]+L*(.55+.3*Math.sin(i*2.1))]],13,'m'),i%2?hc.mid:hc.md)+P(brush([[a[0]-16,a[1]-32],[a[0]+2,a[1]-10],[a[0]+15,a[1]+L*.35]],2.6),hc.hi,'opacity=".4"')}
 // flyaways
 for(let i=0;i<(rec?6:16);i++){const a=R(190,345),p=skull(F,a,top-.02),d=skull(F,a+R(4,12),top+R(.02,.06));s+=P(brush([p,[(p[0]+d[0])/2,(p[1]+d[1])/2-2],d],2.2),hc.mid,'opacity=".8"')}
 return {back,front:s}};
// ---- women / girls. style: 'long' | 'bob' | 'bun' | 'pony'
exports.long=(F,hc,o={})=>{const st=o.style||'long';K.setSeed(o.seed||21);const t=F.t,pr=F.pr,kid=F.kid,sg=F.sgn;
 const px=o.part??-22,hl=kid?-84:-104;
 const len=st=='long'?330:st=='bob'?(kid?140:176):st=='bun'||st=='pony'?60:330;
 const g=1.085;
 let back='';
 const bx=-24*t;
 const Bk=(st=='bun'||st=='pony')?sp([skull(F,182,g),skull(F,215,g),skull(F,270,g),skull(F,325,g),skull(F,358,g),[92-10*t,70],[40,120],[-60,120],[-118-10*t,70]])
  :sp([skull(F,185,g),skull(F,225,g),skull(F,270,g),skull(F,315,g),[128+bx*.2,-40],[136+bx*.4,60],[130+bx,len*.6],[142+bx,len],[60+bx,len+26],[-60+bx,len+22],[-150+bx,len],[-150+bx,len*.6],[-152+bx*.6,60]]);
 back+=P(Bk,hc.dk)+clip(Bk,Array.from({length:110},()=>{const x=R(-160,150)+bx,y=R(-120,len);return P(brush([[x,y],[x+R(-8,8),y+50],[x+R(-14,14),y+110]],R(3,8)),pick([hc.dk,hc.mid,hc.mid,hc.md]),`opacity="${f(R(.35,.8))}"`)}).join(''));
 if(st=='bun'){const b=[-96-52*t,-132+20*t];const d=sp(Array.from({length:12},(_,i)=>[b[0]+Math.cos(i/12*6.283)*(58+R(-3,3)),b[1]+Math.sin(i/12*6.283)*(54+R(-3,3))]));back+=P(d,hc.mid)+clip(d,Array.from({length:50},(_,i)=>{const r=R(12,54),a=R(0,6.28);return P(brush([0,.5,1,1.5].map(k=>[b[0]+Math.cos(a+k)*r,b[1]+Math.sin(a+k)*r]),R(3,7)),pick([hc.mid,hc.dk,hc.md]),'opacity=".8"')}).join('')+soft(brush([[b[0]-10,b[1]-36],[b[0]+20,b[1]-36],[b[0]+40,b[1]-12]],9),hc.hi,4,.5));}
 if(st=='pony'){const tails=o.two===false?[-1]:[-1,1];tails.forEach(k=>{const x0=k<0?-122-16*t:120-26*t,y0=-20;const d=sp([[x0,y0-14],[x0+k*36,y0-4],[x0+k*56,y0+60],[x0+k*48,y0+130],[x0+k*18,y0+176],[x0+k*10,y0+120],[x0-k*2,y0+60],[x0-k*6,y0+10]]);
   const S=P(d,hc.mid)+clip(d,Array.from({length:30},()=>{const u=R(0,1);return P(brush([[x0+k*R(-4,14),y0],[x0+k*(8+u*44),y0+60],[x0+k*(8+u*34),y0+150]],R(3,8)),pick([hc.mid,hc.dk,hc.md]),'opacity=".85"')}).join('')+soft(brush([[x0+k*26,y0+14],[x0+k*40,y0+60],[x0+k*34,y0+104]],8),hc.hi,4,.5));
   const T=S+lit(sp([[x0-k*6,y0-20],[x0+k*10,y0-22],[x0+k*14,y0+10],[x0-k*4,y0+12]]),{base:o.tie||'#F15A22',sh:'#8f2c2a',hi:'#ffc0a0',dx:-3,dy:4,b:3});back+=T})}
 // front: two curtains from the parting
 let s='';const P0=pr(px,hl-40),top=skull(F,270+px*.25,g);
 const side=k=>{const X=k<0?-1:1,end=(st=='bun'||st=='pony')?30:(st=='bob'?len-6:len*.94),far=k>0&&t>.3;
  const e0=pr(X*122,-30);
  const inner=[[P0[0],P0[1]+34],pr(px+X*34,hl+6),pr(X*84,-68),pr(X*108,-34),pr(X*116,0)];
  const outer=[];const a0=270+px*.25,a1=k<0?178:(far?352:362);for(let i=0;i<=8;i++)outer.push(skull(F,a0+(a1-a0)*i/8,g));
  if(far){outer[8]=[pr(118,-6)[0]+9,-20];outer[7]=[pr(112,-50)[0]+12,-56];outer[6]=[pr(104,-90)[0]+14,-96]}
  const low=st=='bun'||st=='pony';
  const In=low?[...inner]:[...inner,[X*(far?108:112)+bx*.3+(far?8:0),60],[X*(far?100:106)+bx*.3,120],[X*100+bx*.5,end*.75],[X*112+bx*.8,end+6]];
  const Ou=low?[...outer]:[...outer,[X*(far?126:148)+bx*.5,70],[X*(far?128:150)+bx*.7,end*.55],[X*150+bx,end*.85],[X*124+bx*.9,end+(st=='bob'?8:34)]];
  const d=sp([...In.map((p,i)=>i==0||i==In.length-1?[p[0],p[1],1]:p),...Ou.slice().reverse().map((p,i)=>(i==0||i==Ou.length-1)?[p[0],p[1],1]:p)]);
  let h=soft(d,F.c.deep,6,.5,`transform="translate(${-X*-3} 7)"`);h=clip(F.fd,h);
  h+=P(d,hc.mid);
  let q='';const n=low?52:70;const A=samp(In.map(p=>[p[0],p[1],0]),60),Bq=samp(Ou.map(p=>[p[0],p[1],0]),60);
  for(let i=0;i<n;i++){const u=Math.pow((i+R(0,1))/n,.9),w=R(3,9);const pts=[0,.14,.3,.46,.64,.82,1].map((v,j)=>{const a=A[Math.round(v*60)],b=Bq[Math.round(v*60)];const uu=Math.max(0,Math.min(1,u+R(-.03,.03)));return [a[0]+(b[0]-a[0])*uu+(low?0:Math.sin(v*9+k)*3),a[1]+(b[1]-a[1])*uu]});
   q+=P(brush(pts,w,'c'),pick([hc.mid,hc.mid,hc.dk,hc.md]),`opacity="${f(R(.45,.9))}"`);
   if(R(0,1)<(X==sg?.5:.22)){const j=R(0,1)<.5?1:3;q+=P(brush(pts.slice(j,j+3),w*.3),hc.hi,`opacity="${f(R(.3,.6))}"`)}}
  q+=soft(sp(low?[[X*120,-20],[X*150,-20],[X*150,30],[X*110,30]]:[[X*96+bx*.3,80],[X*116+bx*.3,60],[X*110+bx*.6,end],[X*78+bx,end]]),hc.dk,8,.5);
  h+=clip(d,q);
  return h};
 s+=side(1)+side(-1);
 s+=P(brush([[P0[0],P0[1]+30],[(P0[0]+top[0])/2-2,(P0[1]+30+top[1])/2],[top[0],top[1]+6]],3.2),F.c.sh,'opacity=".7"');
 if(o.bangs){for(let i=0;i<11;i++){const u=i/10,x=-88+u*172,a=pr(x,hl+2+Math.abs(u-.5)*26),b=pr(x+6,-50+Math.abs(u-.5)*10+R(-4,4));const d=brush([[a[0]+(top[0]-a[0])*.25,a[1]-34],[a[0],a[1]],[b[0],b[1]]],28,'m');s+=clip(F.fd,soft(d,F.c.deep,4,.4,'transform="translate(0 7)"'))+P(d,i%3?hc.mid:hc.md)+P(brush([[a[0]+4,a[1]-20],[a[0]+4,a[1]+2],[b[0]+3,b[1]-10]],3),hc.hi,'opacity=".4"')}}
 for(let i=0;i<14;i++){const a=R(195,345),p=skull(F,a,g-.01),d=skull(F,a+R(5,14),g+R(.01,.045));s+=P(brush([p,[(p[0]+d[0])/2,(p[1]+d[1])/2-2],d],2),hc.mid,'opacity=".7"')}
 return {back,front:s}};
// ---- hijab: cloth = {mid,sh,deep,hi}, under = colour of the under-scarf band
exports.hijab=(F,cl,o={})=>{const t=F.t,pr=F.pr,sg=F.sgn,old=F.old;const wide=o.shoulder||190;
 const Y=F.YS,bx=-18*t;
 const fold=(p,w,op=.7)=>soft(brush(p,w,'m'),cl.sh,5,op)+P(brush(p,w*.16,'m'),cl.deep,`opacity="${op*.55}"`)+soft(brush(p.map(q=>[q[0]+sg*w*.55,q[1]-w*.12]),w*.55,'m'),cl.hi,4,op*.75);
 // opening round the face
 const op=[[0,-106],[44,-101],[82,-78],[105,-36],[110,16],[104,70],[86,118],[58,154],[28,174],[0,179],[-28,174],[-58,154],[-86,118],[-104,70],[-110,16],[-105,-36],[-82,-78],[-44,-101]];
 const F1=F.out;const hole=op.map((p,i)=>{const w=pr(p[0],p[1]);
   // keep the lower part inside the drawn jaw
   return p[1]>60?[w[0]*(1-.25*t)+ (26*t)*.35,w[1]-(t*3)]:w});
 if(t>.3){// far side hugs the contour
  hole[3]=[pr(105,-36)[0]-2,-38];hole[4]=[pr(110,16)[0]-3,16];hole[5]=[108-4*t,Y(66)];hole[6]=[96,Y(112)];hole[7]=[78,Y(148)];hole[8]=[54,Y(171)];hole[9]=[30,Y(179)];hole[10]=[4,Y(173)];hole[11]=[-26,Y(154)];hole[12]=[-56,Y(120)];hole[13]=[-76,Y(72)];hole[14]=[-86,16]}
 const hd=sp(hole);
 const S=(a,g)=>skull(F,a,g);
 const shell=sp([S(270,1.12),S(300,1.115),S(330,1.1),[132-14*t,-34],[134-16*t,40],[122-12*t,110],[104,168],[70,212],[20,226],[-50,220],[-106,184],[-134+bx,124],[-150+bx,40],[-154+bx*1.1,-40],S(214,1.1),S(242,1.12)]);
 // drape on the chest (behind the chin fold)
 const sh=o.short?0:1;
 const drape=sp([[-96,150],[-120,196],[-wide*.86,262],[-wide*1.02,330],[-wide*.72,404],[-70,446+sh*26],[30,462+sh*30],[wide*.62,420+sh*10],[wide*.98,338],[wide*.84,262],[112,196],[92,150],[0,200]]);
 let dr=soft(drape,'#1a0f1c',14,.45,'transform="translate(-6 14)"')+lit(drape,{base:cl.mid,sh:cl.sh,hi:cl.hi,dx:-sg*26,dy:20,b:24,so:.9,ho:.55,inner:
   fold([[70,190],[20,270],[-90,330],[-150,350]],26)+fold([[78,196],[40,300],[-40,400]],26,.75)+fold([[86,200],[86,310],[50,440]],24,.7)+fold([[96,196],[130,280],[140,380]],20,.6)+fold([[40,196],[-40,244],[-150,280]],20,.6)+fold([[0,204],[-70,226],[-130,236]],14,.5)
   +soft(sp([[-110,170],[0,214],[106,170],[100,214],[0,250],[-110,214]]),cl.deep,12,.6)})+K.tex(drape,'cloth',.07,[-300,-50,700,700]);
 // edge hem
 dr+=clip(drape,`<path d="${drape}" fill="none" stroke="${cl.deep}" stroke-width="5" opacity=".35"/><path d="${drape}" fill="none" stroke="${cl.hi}" stroke-width="1.6" opacity=".5" transform="translate(0 -6)"/>`);
 const id=K.id('hj');
 let fr=`<mask id="${id}" maskUnits="userSpaceOnUse" x="-300" y="-320" width="640" height="640"><rect x="-300" y="-320" width="640" height="640" fill="#fff"/><path d="${hd}" fill="#000"/></mask>`;
 fr+=clip(F.fd,soft(`M-900-900H900V900H-900Z${hd}`,F.c.deep,8,.62,'fill-rule="evenodd" transform="translate(0 5)"'));
 // under-scarf band
 const band=sp([...[-96,-60,-20,20,60,94].map(x=>{const w=pr(x,-66-Math.sqrt(1-(x/112)**2)*46);return [w[0],w[1]]}),...[88,50,0,-50,-90].map(x=>{const w=pr(x,-104-Math.sqrt(1-(x/112)**2)*34);return w})]);
 fr+=lit(band,{base:o.under||cl.sh,sh:cl.deep,hi:cl.hi,dx:-sg*6,dy:-5,b:6,ho:.35});
 const hole2=hole.map(p=>p);[0,1,2,15,16,17].forEach(i=>{hole2[i]=[hole[i][0]*1.0,hole[i][1]-(i==0?15:i==1||i==17?13:6)]});const hd2=sp(hole2);
 fr=fr.replace(`<path d="${hd}" fill="#000"/></mask>`,`<path d="${hd2}" fill="#000"/></mask>`);
 const c0=t>.3?[-70,Y(140)]:[-60,Y(160)];
 fr+=`<g mask="url(#${id})">`+lit(shell,{base:cl.mid,sh:cl.sh,hi:cl.hi,dx:-sg*30,dy:16,b:24,so:.9,ho:.6,inner:
   fold([S(300,1.02),S(262,1.0),S(225,.99),[-132+bx,-20],[-118+bx*.6,70]],20,.5)+fold([S(315,.96),S(275,.93),S(235,.92),[-116+bx,0],[-96+bx*.4,96]],18,.5)+fold([S(290,1.09),S(250,1.09),[-150+bx,-60],[-140+bx,50],[-100,150]],18,.45)
   +fold([[118,-20],[120,50],[100,120],[62,176]],18,.55)+fold([[128,20],[116,110],[70,190]],14,.4)
   +fold([[104,120],[60,184],[-10,204],[-90,180]],20,.65)+fold([[96,150],[30,206],[-70,206]],16,.5)
   +soft(`M-900-900H900V900H-900Z${hd2}`,cl.deep,4,.0)})+K.tex(shell,'cloth',.06,[-300,-320,700,700])
  +`<path d="${hd2}" fill="none" stroke="${cl.deep}" stroke-width="7" opacity=".4" filter="url(#b3)"/><path d="${hd2}" fill="none" stroke="${cl.hi}" stroke-width="3.4" opacity=".75"/></g>`;
 if(o.pin)fr+=`<circle cx="${92-6*t}" cy="${Y(150)}" r="6" fill="${o.pin}"/><circle cx="${94-6*t}" cy="${Y(150)-2}" r="2" fill="#fff"/>`;
 return {back:'',front:fr,drape:dr}};
exports.skull=skull;
