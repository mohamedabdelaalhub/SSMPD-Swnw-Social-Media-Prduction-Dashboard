// One head, any angle. Front view = yaw 0, three-quarter = yaw 20..34 (facing right). Mirror by wrapping in a negative-x scale.
// Units: eye line y=0, chin y=188, crown about y=-205, face half width 121. Draw with T(x,y,rot,scale,...).
const K=require('./kit.js');const {sp,P,soft,clip,brush,R,samp,f}=K;
const lerp=(a,b,t)=>a+(b-a)*t;
const EX={ // bi/bo inner/outer brow (+ = down), open = upper lid, low = lower lid raised, cor = mouth corner (+ = down), cv = middle of the lip line, mw = width, part = gap
 calm:{bi:0,bo:0,open:1,low:0,cor:-2,cv:1,mw:1,part:0},
 smile:{bi:-2,bo:-1,open:.88,low:.42,cor:-7,cv:4,mw:1.24,part:0,cheek:1},
 worried:{bi:-10,bo:6,open:.9,low:.12,cor:5,cv:-2,mw:.95,part:0,frown:.8,fore:1},
 pain:{bi:5,bo:5,open:0,low:.3,cor:5,cv:-2,mw:1.16,part:0,frown:1.6,tight:1},
 tired:{bi:-5,bo:5,open:.5,low:.05,cor:4,cv:-1,mw:.94,part:0,bags:1},
 asleep:{bi:-1,bo:1,open:0,low:0,cor:-3,cv:2,mw:.95,part:0},
 reading:{bi:0,bo:0,open:.42,low:0,cor:-2,cv:1,mw:.95,part:0,gy:5}};
module.exports=function face(o){
 const {skin:c,age='adult',sex='f',L=1}=o,yaw=o.yaw??26,t=Math.min(1,yaw/30),a=yaw*Math.PI/180,sy=Math.sin(a),cy=Math.cos(a),pt=(o.pitch||0)*Math.PI/180;
 const kid=age=='child',old=age=='old',m=sex=='m';
 const e={...EX[o.expr||'calm'],...(o.x||{})};
 // age / sex proportions
 const YS=y=>kid?(y>0?y*.84:y*1.02):y;
 const zf=(x,y)=>(kid?90:96)*Math.sqrt(1-Math.min(.97,(x/127)**2))*(1-.1*Math.max(0,(y-40)/150)**2);
 const pr=(x,y,dz=0)=>{const z=zf(x,y)+dz;return [x*cy+z*sy,YS(y)*Math.cos(pt)+z*Math.sin(pt)*.9]};
 const q=(p,dz=0)=>p.map(v=>{const w=pr(v[0],v[1],v[3]??dz);return v[2]?[w[0],w[1],1]:w});
 // --- outline, front and three-quarter, blended
 const F0=[[0,-152],[70,-138],[108,-95],[120,-45],[120,-12],[121,18],[117,50],[105,92],[89,126],[64,160],[34,181],[0,188],[-34,181],[-64,160],[-89,126],[-105,92],[-117,50],[-121,10],[-120,-40],[-108,-95],[-70,-138]];
 const F1=[[24,-152],[86,-136],[113,-95],[118,-50],[112,-14],[115,18],[117,46],[108,88],[99,122],[84,156],[60,181],[34,189],[6,182],[-30,164],[-66,134],[-92,92],[-106,48],[-114,8],[-117,-40],[-108,-95],[-56,-138]];
 const jaw=m?1.055:1;
 const out=F0.map((p,i)=>{let x=lerp(p[0],F1[i][0],t),y=lerp(p[1],F1[i][1],t);const mx=lerp(0,26,t);
  if(y>60)x=mx+(x-mx)*(kid?(y>150?.98:1.045):old?1.045:jaw*(m?1:.985)); if(m&&!kid&&y>150)y+=4; return [x,YS(y)+Math.sin(pt)*(y>100?34:12)]});
 const fd=sp(out);
 const sgn=L; // +1: light from the right of the picture
 let s='';
 // --- ears
 const ear=(side)=>{const ex=side*121*cy-6*sy*1+(side<0?8*t:0), yy=YS(16);const d=sp([[ex,yy-30],[ex+side*16,yy-38],[ex+side*25,yy-22],[ex+side*21,yy+6],[ex+side*13,yy+28],[ex+side*2,yy+32]].map(p=>p));
  return P(d,c.mid)+clip(d,soft(d,c.sh,5,.55,`transform="translate(${-side*6} 3)"`)+P(brush([[ex+side*4,yy-24],[ex+side*16,yy-26],[ex+side*17,yy-8],[ex+side*9,yy+14]],4),c.deep,'opacity=".5"')+P(brush([[ex+side*3,yy-8],[ex+side*9,yy],[ex+side*4,yy+14]],5),c.deep,'opacity=".4"')+(side==sgn?soft(brush([[ex+side*12,yy-35],[ex+side*23,yy-20],[ex+side*18,yy+6]],4),c.hi,2,.8):''))};
 if(!o.noEars){s+=ear(-1);if(t<.45)s+=ear(1)}
 // --- skin: broad gradient first, then small soft patches
 const g0=K.lin(sgn*118,-60,-sgn*122,90,[[0,c.hi],[.34,c.mid],[.72,c.mid],[1,c.sh]]);
 s+=K.GP(fd,g0);
 let g='';
 // form shadow along the far-from-light side and under the cheekbone / jaw
 const sx=-sgn;
 const sideEdge=sx<0?[[-130,-120],[-96,-90],[-98,-20],[-92,40],[-70,100],[-30,150],[20,180],[20,230],[-150,230]]:[[140,-120],[100,-90],[101,-20],[95,40],[74,100],[36,150],[-10,180],[-10,230],[160,230]];
 g+=soft(sp(sideEdge.map(p=>[p[0]+(sx<0?0:10*t),YS(p[1])])),c.sh,20,.75);
 g+=soft(sp([[-90,168],[-30,172],[40,178],[90,160],[90,230],[-90,230]].map(p=>[p[0]+20*t,YS(p[1])+4])),c.sh,10,.7);
 if(!o.noHairShade)g+=soft(sp([[-130,-160],[130,-160],[124,-80],[60,-104],[0,-108],[-60,-102],[-124,-70]].map(p=>[p[0]+8*t,p[1]+(o.hairShade||0)])),c.sh,10,.65);
 // forehead, cheek light
 g+=soft(sp(q([[-34+sgn*20,-88],[20+sgn*20,-90],[34+sgn*22,-62],[0+sgn*18,-50],[-34+sgn*16,-60]])),c.hi,16,.55);
 [-1,1].forEach(k=>{const lightSide=k==sgn;
  g+=soft(sp(q([[k*40,34],[k*72,24],[k*96,34],[k*86,62],[k*58,70],[k*38,56]])),c.hi,12,lightSide?.62:.28);
  g+=soft(sp(q([[k*44,48],[k*78,38],[k*96,52],[k*80,80],[k*50,80]])),c.blush,14,(kid?.5:old?.24:m?.18:.34)+(e.cheek?.1:0));
  // socket: soft, never a patch
  g+=soft(sp(q([[k*22,-26],[k*56,-34],[k*90,-22],[k*92,0],[k*58,-8],[k*26,4]])),c.sh,14,old?.6:m?.5:.42);
  g+=soft(brush(q([[k*30,16],[k*56,23],[k*84,12]]),9),c.sh,4,(old||e.bags)?.6:.24);
 });
 // --- nose
 const nk=kid?.78:m?1.08:1, ny=kid?58:old?70:66, tip=kid?16:28;
 const ns=-sgn;
 g+=soft(sp(q([[ns*8,-22,0,8],[ns*17,-4,0,2],[ns*13,26,0,8],[ns*23*nk,ny-4,0,4],[ns*19*nk,ny+6,0,6],[ns*4,ny+2,0,tip],[ns*3,20,0,tip*.6]])),c.sh,5,kid?.4:m?.72:.55);
 g+=soft(brush(q([[sgn*3,-14,0,10],[sgn*3,20,0,tip*.6],[sgn*3,ny-12,0,tip]]),kid?7:10),c.hi,4,.75);
 g+=soft(sp(q([[-15*nk,ny-14,0,tip*.8],[0,ny-20,0,tip],[15*nk,ny-14,0,tip*.8],[13*nk,ny+2,0,tip*.8],[-13*nk,ny+2,0,tip*.8]])),c.blush,12,kid?.34:.2);
 g+=soft(sp(q([[sgn*1,ny-14,0,tip],[sgn*9,ny-13,0,tip],[sgn*9,ny-5,0,tip],[sgn*1,ny-5,0,tip]])),'#fff',3,.5);
 g+=soft(sp(q([[-22*nk,ny+6,0,4],[0,ny+9,0,14],[22*nk,ny+6,0,4],[14,ny+20,0,2],[-14,ny+20,0,2]])),c.sh,4,.5);
 // wings + nostrils: curves, not holes
 [-1,1].forEach(k=>{const far=k>0;
  g+=P(brush(q([[k*16*nk,ny-12,0,10],[k*22*nk,ny-3,0,6],[k*17*nk,ny+6,0,8]]),m?2.6:2.2),c.deep,`opacity="${(far?.5:.45)*(m||old?1:.8)-(k==sgn&&!t?.1:0)}"`);
  g+=P(brush(q([[k*15*nk,ny+6,0,10],[k*9*nk,ny+2.5,0,16],[k*4*nk,ny+7,0,18]]),kid?3.4:4.6),c.line,'opacity=".72"');});
 g+=P(brush(q([[-6*nk,ny+7,0,18],[0,ny+10,0,20],[6*nk,ny+7,0,18]]),2.4),c.deep,'opacity=".5"');
 if(t>.35)g+=P(brush(q([[3,-16,0,10],[3,10,0,tip*.5],[4,ny-20,0,tip],[7,ny-6,0,tip+2]]),2.4,'e'),c.deep,`opacity="${.32*t}"`);
 // --- mouth
 const my=kid?104:112,mw=(kid?26:m?35:32)*e.mw,cor=e.cor,cv=e.cv,pa=e.part||0,lh=kid?.8:old?.62:m?.75:1;
 const cl=[[-mw,my+cor,1],[-mw*.45,my+cv*.55+cor*.25-1],[0,my+cv],[mw*.45,my+cv*.55+cor*.25-1],[mw,my+cor,1]];
 const M=(p,dz=6)=>q(p.map(v=>[v[0],v[1],v[2]||0,dz-Math.abs(v[0])*.12]));
 const upL=sp(M([cl[0],[-mw*.5,my-7*lh+cor*.4],[-7,my-11*lh+cv*.5],[0,my-8.5*lh+cv*.5],[7,my-11*lh+cv*.5],[mw*.5,my-7*lh+cor*.4],cl[4],cl[3],cl[2],cl[1]]));
 const loL=sp(M([[-mw*.94,my+cor+pa*.5,1],[-mw*.45,my+cv*.55+cor*.25-1+pa],[0,my+cv+pa],[mw*.45,my+cv*.55+cor*.25-1+pa],[mw*.94,my+cor+pa*.5,1],[mw*.55,my+11*lh+cor*.3+cv*.6+pa],[0,my+15*lh+cv*.8+pa],[-mw*.55,my+11*lh+cor*.3+cv*.6+pa]]));
 const lo=m?.5:old?.55:.78;
 g+=soft(sp(M([[-mw*.7,my+19+cv],[0,my+23+cv],[mw*.7,my+19+cv],[mw*.45,my+30+cv],[-mw*.45,my+30+cv]])),c.sh,5,.6);
 g+=soft(sp(M([[-18+sgn*6,my+38],[14+sgn*6,my+38],[20+sgn*4,my+56],[-14+sgn*4,my+58]],12)),c.hi,8,.5);
 let mouth='';
 if(pa)mouth+=P(sp(M([[-mw*.94,my+cor,1],[0,my+cv-1],[mw*.94,my+cor,1],[mw*.5,my+cv+pa+1],[-mw*.5,my+cv+pa+1]])),'#4a1a20')+P(sp(M([[-mw*.72,my+cor*.5+cv*.5],[0,my+cv-.5],[mw*.72,my+cor*.5+cv*.5],[mw*.5,my+cv+pa*.6],[-mw*.5,my+cv+pa*.6]])),'#f3e8de','opacity=".9"');
 mouth+=P(upL,c.lip2,`opacity="${lo}"`)+P(loL,c.lip,`opacity="${lo}"`)+clip(loL,soft(sp(M([[-9+sgn*7,my+6+cv+pa],[11+sgn*7,my+6+cv+pa],[9+sgn*7,my+11+cv+pa],[-7+sgn*7,my+11+cv+pa]])),'#fff',3,m?.25:.5));
 if(!pa)mouth+=P(brush(M(cl.map(v=>[v[0]*1.05,v[1]])),3.6,'c'),c.line,'opacity=".88"');else mouth+=P(brush(M(cl.map(v=>[v[0]*1.03,v[1]])),2.6,'c'),c.line,'opacity=".8"');
 [-1,1].forEach(k=>{mouth+=soft(brush(M([[k*(mw+1),my+cor-5],[k*(mw+4.5),my+cor],[k*(mw+1),my+cor+6]]),5),c.deep,2,.42);
  // smile line / nasolabial: a soft fold, strong only with age
  const nl=old?.6:e.cheek?(m?.3:.17):m?.26:(e.tight?.4:.1);
  mouth+=soft(brush(M([[k*25,ny-2],[k*(mw+(e.cheek?13:8)),my-20],[k*(mw+(e.cheek?14:9)),my+cor+4]]),old?7:6),c.sh,3,nl)+(old?P(brush(M([[k*25,ny-2],[k*(mw+9),my-20],[k*(mw+10),my+cor+4]]),2),c.deep,'opacity=".42"'):'');});
 mouth+=soft(brush(M([[0,ny+14],[0,my-14]]),7,'c'),c.sh,2,.34);
 // --- beard / moustache (hair colour passed in)
 const hc=o.hairCol;
 if(o.beard||o.moustache){K.setSeed(33);const id=K.id('m');
  const top=o.beard?sp([...[[-124,-4],[-106,30],[-92,66],[-52,80],[-26,86],[0,88],[26,86],[52,80],[92,66],[106,30],[124,-4]].map(p=>pr(p[0],p[1])),[150,120],[120,230],[-130,230],[-150,110]]):sp(q([[-44,my+2],[-26,ny+18],[0,ny+15],[26,ny+18],[44,my+2],[20,my-5],[0,my-5],[-20,my-5]]));
  const hole=sp(M([[-mw*1.12,my+cor],[-mw*.5,my-8*lh],[0,my-9*lh],[mw*.5,my-8*lh],[mw*1.12,my+cor],[mw*.6,my+18],[0,my+22],[-mw*.6,my+18]]));
  const hole2=o.beard?sp(q([[-20,ny+12],[20,ny+12],[16,ny+18],[-16,ny+18]])):'';
  const st=o.beard?(typeof o.beard=='number'?o.beard:.9):.95;
  let h=`<mask id="${id}" maskUnits="userSpaceOnUse" x="-200" y="-100" width="420" height="420"><rect x="-200" y="-100" width="420" height="420" fill="#000"/><path d="${top}" fill="#fff" filter="url(#b${o.beard?24:3})"/><path d="${hole}" fill="#000" filter="url(#b${o.beard?6:3})"/></mask><g mask="url(#${id})"><path d="${top}" fill="${hc.mid}" opacity="${st*(st<.5?.75:.85)}"/>`;
  const n=st<.5?2600:1500;
  for(let i=0;i<n;i++){const x=R(-125,125),y=R(-10,200),w=pr(x,y),an=1.57-x/125*.6+R(-.35,.35),l=(st<.5?R(1.5,4):R(8,16))*(o.beard?1:.8);
   h+=`<path d="M${f(w[0])} ${f(w[1])}l${f(Math.cos(an)*l)} ${f(Math.sin(an)*l)}" stroke="${[hc.mid,hc.dk,hc.md,hc.md,hc.hi][Math.floor(R(0,x*sgn>20?5:3.6))]}" stroke-width="${f(R(.8,1.9))}" opacity="${st<.5?.42:.7}"/>`}
  g+=h+'</g>';}
 g+=mouth;
 // --- eyes
 const eh=kid?1.42:old?.86:m?.92:1.14, ew=kid?1.12:m?.96:1.06, eo=kid?55:54;
 const eye=k=>{let s='';const X=x=>k*(eo+(x)*ew);
  const fs=Math.abs(pr(X(4),0)[0]-pr(X(-4),0)[0])/(8*ew);
  const op=e.open, top=-15*eh*op, bot=(11*eh)*(1-.55*e.low), ic=[X(-25),5], oc=[X(27),m?0:-3];
  const U=[[...ic,1],[X(-13),top*.72+1],[X(1),top],[X(15),top*.74-1],[...oc,1]];
  const Lw=[[...oc,1],[X(16),bot*.75],[X(1),bot],[X(-14),bot*.8+1],[...ic,1]];
  if(op>.15){const wd=sp(q([...U,...Lw.slice(1,4)],3)),ir=(kid?16:m||old?12.6:13.4),ip=pr(X(0)+(e.gx||0)*1,-1+(e.gy||0)+(1-op)*3,3),rx=ir*Math.min(1,fs*1.02);
   s+=P(wd,'#f7efe8')+clip(wd,
     `<ellipse cx="${f(ip[0])}" cy="${f(ip[1])}" rx="${f(rx)}" ry="${f(ir)}" fill="#1d100d"/><ellipse cx="${f(ip[0])}" cy="${f(ip[1])}" rx="${f(rx*.86)}" ry="${f(ir*.86)}" fill="${o.iris||'#4f2c1a'}"/>`
     +soft(`M${f(ip[0]-rx*.7)} ${f(ip[1]+3)}a${f(rx*.7)} ${f(ir*.7)} 0 0 0 ${f(rx*1.4)} 0z`,'#b87a48',2,.85)+`<ellipse cx="${f(ip[0])}" cy="${f(ip[1])}" rx="${f(rx*.4)}" ry="${f(ir*.42)}" fill="#0a0506"/>`
     +soft(brush(q(U.map(v=>[v[0],v[1]+1]),3),11,'c'),c.deep,3,.55)
     +`<circle cx="${f(ip[0]+sgn*rx*.34)}" cy="${f(ip[1]-ir*.36)}" r="${f(ir*.25)}" fill="#fff"/><circle cx="${f(ip[0]-sgn*rx*.36)}" cy="${f(ip[1]+ir*.4)}" r="${f(ir*.12)}" fill="#fff" opacity=".65"/>`
     +soft(sp(q([[X(-26),1],[X(-19),0],[X(-19),9],[X(-26),9]],3)),c.blush,1,.7));
   s+=P(brush(q([[ic[0],ic[1]+1],...U.slice(1,4),[X(m||kid?28:33),m?0:kid?-3:-7]],3),m?5.4:kid?5.6:6.6,'c'),o.lash||'#24131a');
   if(!m&&!kid){[[16,1],[23,2]].forEach((z,i)=>{const p0=[X(z[0]),(i<1?top*.86:i<2?top*.55:top*.2)];s+=P(brush(q([p0,[p0[0]+k*3,p0[1]-2.5],[p0[0]+k*7,p0[1]-4.5+i]],3),2.6,'s'),o.lash||'#24131a')})}
   s+=P(brush(q([[X(24),bot*.35],[X(14),bot*.85],[X(0),bot+1],[X(-14),bot*.8+2]],3),1.8),c.deep,'opacity=".55"');
   s+=soft(brush(q([[X(-16),top-3],[X(2),top-7],[X(20),top*.8-5]],3),6),c.hi,2,.5);
   s+=P(brush(q([[X(-22),top*.55-3],[X(-10),top-7-(1-op)*6],[X(4),top-9-(1-op)*7],[X(17),top*.84-8-(1-op)*5],[X(26),top*.5-7]],3),old?3:2.3),c.deep,`opacity="${old?.6:.55}"`);
  }else{const tg=e.tight?1:0, y0=tg?2:5;
   const C=[[X(-25),y0+1],[X(-12),y0+(tg?1:6)],[X(2),y0+(tg?0:8)],[X(16),y0+(tg?2:5)],[X(29),y0+(tg?5:-1)]];
   s+=soft(sp(q([[X(-22),0],[X(-6),-13],[X(12),-13],[X(26),-2],[X(14),4],[X(-10),5]],3)),c.hi,4,.55);
   s+=P(brush(q([[X(-22),-9],[X(0),-15],[X(24),-9]],3),2.2),c.deep,'opacity=".4"');
   s+=P(brush(q(C,3),m?4.6:5.8,'c'),o.lash||'#24131a');
   if(!m||kid)samp(C,7).forEach((z,i)=>{if(i<2)return;s+=P(brush(q([[z[0],z[1]],[z[0]+k*2,z[1]+5],[z[0]+k*5,z[1]+8]],3),2,'s'),o.lash||'#24131a')});
   if(tg){s+=P(brush(q([[X(-22),y0+9],[X(-4),y0+13],[X(14),y0+10]],3),2.2),c.deep,'opacity=".5"');[0,1,2].forEach(i=>s+=P(brush(q([[X(31),y0+2+i*5],[X(38),y0-3+i*7],[X(44),y0-5+i*10]],2),2),c.deep,'opacity=".5"'))}
  }
  if(e.bags||old)s+=P(brush(q([[X(-19),15],[X(0),21],[X(18),14]],2),2),c.deep,`opacity="${old?.42:.36}"`)+soft(brush(q([[X(-18),12],[X(0),17],[X(18),11]],2),6),c.deep,3,.3);
  if(old)[0,1,2].forEach(i=>s+=P(brush(q([[X(33),1+i*5],[X(40),-3+i*7],[X(46),-5+i*10]],1),1.8),c.deep,'opacity=".38"'));
  // brow
  const bw=(o.browW||(m?12.5:kid?6:old?8:7.5)),by=kid?-36:m?-32:-35;
  const Br=kid?[[k*34,by+3+e.bi],[k*50,by-3+e.bi*.5],[k*68,by-5+e.bo*.4],[k*86,by+3+e.bo]]:[[k*(m?22:27),by+6+e.bi],[k*45,by-2+e.bi*.55],[k*70,by-7+e.bo*.4],[k*95,by+5+e.bo]];
  const bcol=o.browCol||(hc?hc.mid:'#2a1a1a');
  s+=P(brush(q(Br,2).map(v=>v),bw*.9,'c'),bcol,`opacity="${kid?.5:m||old?.68:.86}"`);K.setSeed(5+k);
  samp(Br,m?26:20).forEach((z,i,A)=>{const u=i/A.length;if(!m&&!old&&i%3||!m&&u>.8)return;const p0=[z[0]-k*2,z[1]+bw*.36*(1-u*.5)];s+=P(brush(q([p0,[p0[0]+k*4,p0[1]-bw*.5],[p0[0]+k*(8+u*4),p0[1]-bw*(.62-u*.4)]],2),1.5),i%4?bcol:(hc?hc.md:bcol),`opacity="${kid?.35:.6}"`)});
  return s};
 g+=eye(-1)+eye(1);
 if(e.frown)g+=[-1,1].map(k=>P(brush(q([[k*8,-50],[k*(10-e.frown*2),-40],[k*9,-30]],4),2.6),c.deep,`opacity="${.3*e.frown}"`)).join('');
 if(e.fore||old)g+=[[-66,1],[-80,.8],[-93,.55]].slice(0,old?3:2).map(v=>P(brush(q([[-44*v[1],v[0]+3],[-16,v[0]-(old?1:4)],[16,v[0]-(old?1:4)],[44*v[1],v[0]+3]]),2.2),c.deep,`opacity="${old?.34:m?.26:.15}"`)+soft(brush(q([[-40*v[1],v[0]+7],[0,v[0]+1],[40*v[1],v[0]+7]]),4),c.hi,2,.35)).join('');
 if(old)g+=[-1,1].map(k=>soft(brush(q([[k*(mw+10),my+18],[k*(mw+14),my+34],[k*(mw+6),my+50]]),6),c.sh,3,.55)).join('')+[[60,66],[-76,-50],[82,20],[-70,80]].map(v=>{const w=pr(...v);return `<ellipse cx="${f(w[0])}" cy="${f(w[1])}" rx="4" ry="3" fill="${c.sh}" opacity=".35"/>`}).join('');
 if(o.fever)g+=[-1,1].map(k=>soft(sp(q([[k*34,40],[k*72,26],[k*100,42],[k*84,84],[k*46,86]])),'#e2452f',14,.32)).join('')+soft(sp(q([[-12,50],[12,50],[14,70],[-14,70]],20)),'#e2452f',9,.22);
 if(o.sweat){const D=(x,y,s,run=0)=>{const w=pr(x,y);return sweat(w[0],w[1],s,run)};
  const all=[[-62,-80,1.15,0],[-20,-92,1,0],[34,-84,1.25,6],[72,-62,1,0],[8,-66,.8,0],[-92,-44,1.2,8],[92,44,.95,8],[-96,52,1.2,18],[-60,112,1.1,10],[-40,-72,.7,0],[54,-74,.7,0],[20,150,1,4]];
  g+=soft(sp(q([[-50,-92],[40,-94],[60,-66],[0,-58],[-54,-66]])),'#fff',6,.4)+soft(sp(q([[-70,34],[-46,30],[-44,52],[-68,56]])),'#fff',6,o.fever?0:.22)+soft(brush(q([[2,-10,0,10],[2,40,0,20]]),5),'#fff',3,.5)+all.slice(0,Math.round(all.length*o.sweat)).map(a=>D(...a)).join('');}
 // rim light on the lit edge + cool bounce on the other
 g+=soft(`M-900-900H900V900H-900Z${fd}`,o.rim||'#fff3dc',2,.75,`fill-rule="evenodd" transform="translate(${-sgn*3} 0)"`);
 if(o.bounce)g+=soft(`M-900-900H900V900H-900Z${fd}`,o.bounce,5,.5,`fill-rule="evenodd" transform="translate(${sgn*5} -3)"`);
 if(o.inner)g+=o.inner(pr,q);
 s+=clip(fd,g);
 // glasses sit over everything
 if(o.glasses){const G=o.glasses===true?{}:o.glasses,col=G.col||'#2b2230';const rim=k=>q([[k*23,-16],[k*52,-22],[k*84,-18],[k*89,2],[k*80,24],[k*54,29],[k*28,22],[k*21,2]],10);
  let h='';[-1,1].forEach(k=>{const d=sp(rim(k));h+=P(d,'#dff0ff','opacity=".16"')+clip(d,P(sp(q([[k*20+4,-30],[k*20+22,-30],[k*20-6,36],[k*20-24,36]].map(p=>[p[0]+k*34,p[1]]),10)),'#fff','opacity=".16"'))+`<path d="${d}" fill="none" stroke="${c.deep}" stroke-width="6" opacity=".25" transform="translate(${-sgn*2} 5)"/><path d="${d}" fill="none" stroke="${col}" stroke-width="${G.w||6}"/><path d="${d}" fill="none" stroke="#fff" stroke-width="1.3" opacity=".4" transform="translate(${sgn} -1.4)"/>`});
  h+=P(brush(q([[-22,-6],[0,-13],[22,-6]],14),6,'c'),col);
  const eL=[-121*cy-6*sy+8*t,YS(-8)];h+=P(brush([q([[-88,-8]],8)[0],[(q([[-88,-8]],8)[0][0]+eL[0])/2,-10],eL],6,'c'),col);
  if(t<.45)h+=P(brush([q([[88,-8]],8)[0],[121*cy,YS(-8)]],6,'c'),col);
  s+=h;}
 return {svg:s,pr,q,out,fd,t,yaw,c,sgn,YS,kid,old,m,cy,sy};
};
const sweat=(x,y,s,run=0)=>{const d=sp([[0,-9-run,1],[3,-3],[5.6,3],[3.8,8.4],[0,10],[-3.8,8.4],[-5.6,3],[-3,-3]]);
 return `<g transform="translate(${f(x)} ${f(y)}) scale(${s})">${soft(d,'#5b2b33',3,.6,'transform="translate(-1.5 2.6)"')}${P(d,'#cfe3f7','opacity=".72"')}${clip(d,soft(sp([[-6,-12-run],[6,-12-run],[6,0],[-6,1]]),'#5d79b8',3,.55)+soft(sp([[-5,5],[0,8],[5,4],[4,10],[-4,10]]),'#fff',1,1))}${P(sp([[1,-3],[3,0],[2.8,3],[1.4,1]]),'#fff')}</g>`};
module.exports.sweat=sweat;module.exports.EX=EX;
