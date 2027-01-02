const K=require('./kit.js');const {sp,P,soft,clip,brush,strands,lit,R,limb,lin,rad,GP,poly,f,samp}=K;
// water drop with refraction: dark top, bright caustic at the bottom, specular dot, contact shadow
exports.drop=(x,y,s,r=0,run=0,c={d:'#2b3f86',m:'#8fb4ef',l:'#eaf5ff'})=>{
 const d=sp([[0,-10-run,1],[3.2,-4],[6,3],[3.8,8.6],[0,10],[-3.8,8.6],[-6,3],[-3.2,-4]]);
 return `<g transform="translate(${x} ${y}) rotate(${r}) scale(${s})">${soft(d,'#150f3a',3,.55,'transform="translate(-2 2.4)"')}${P(d,c.m,'opacity=".55"')}${clip(d,soft(sp([[-6,-12-run],[6,-12-run],[6,1],[-6,2]]),c.d,3,.6)+soft(sp([[-5,5],[0,8],[5,4],[4,10],[-4,10]]),c.l,2,1))}<path d="${d}" fill="none" stroke="${c.l}" stroke-width=".7" opacity=".7"/>${P(sp([[1.2,-3],[3.2,0],[3,3],[1.6,1]]),'#fff')}</g>`};
// standing/desk fan, centre x,y radius r
exports.fan=(x,y,r,c)=>{let s='';
 // pole + base
 s+=soft(`M${x-60} ${y+r*2.05}h120v14h-120z`,c.dk,10,.6);
 s+=lit(limb([[x,y+r*.6,9],[x,y+r*1.9,11]],6,false,false),{base:c.mid,sh:c.dk,hi:c.hi,dx:-6,dy:0,b:4});
 s+=lit(sp([[x-54,y+r*2.02],[x-40,y+r*1.9],[x,y+r*1.84],[x+40,y+r*1.9],[x+54,y+r*2.02],[x+50,y+r*2.1],[x-50,y+r*2.1]]),{base:c.mid,sh:c.dk,hi:c.hi,dx:-10,dy:4,b:6});
 // motor behind
 s+=`<circle cx="${x}" cy="${y}" r="${r}" fill="${c.dk}" opacity=".45"/>`;
 // back grille
 for(let i=0;i<40;i++){const a=i/40*6.283;s+=`<path d="M${f(x+Math.cos(a)*r*.2)} ${f(y+Math.sin(a)*r*.2)}L${f(x+Math.cos(a)*r)} ${f(y+Math.sin(a)*r)}" stroke="${c.mid}" stroke-width="1" opacity=".35"/>`}
 // blades with motion smear
 const blade=(a)=>{const pt=(q,t)=>[x+Math.cos(a+t)*r*q,y+Math.sin(a+t)*r*q];return sp([pt(.14,-.5),pt(.5,-.42),pt(.86,-.30),pt(.9,.1),pt(.82,.52),pt(.5,.5),pt(.16,.7)])};
 [0,1,2].forEach(k=>{const a=k*2.094+.3;[-.5,-.34,-.18].forEach((d,i)=>s+=soft(blade(a+d),c.bl,5,.14+.08*i));
  const d=blade(a),g=rad(x,y,r,[[0,c.dk],[.35,c.mid],[.75,c.bl],[1,c.hi]]);
  s+=g[1]+P(d,g[0],'opacity=".82"')+clip(d,soft(brush([[x,y],[x+Math.cos(a+.3)*r*.5,y+Math.sin(a+.3)*r*.5],[x+Math.cos(a+.42)*r*.88,y+Math.sin(a+.42)*r*.88]],r*.14),'#fff',4,.35)+soft(brush([[x,y],[x+Math.cos(a-.35)*r*.5,y+Math.sin(a-.35)*r*.5],[x+Math.cos(a-.26)*r*.9,y+Math.sin(a-.26)*r*.9]],r*.13),c.dk,4,.6))});
 // front grille: curved spokes, rings
 for(let i=0;i<48;i++){const a=i/48*6.283,b=a+.22;const lt=Math.max(0,Math.cos(a+.6));
  s+=`<path d="M${f(x+Math.cos(a)*r*.2)} ${f(y+Math.sin(a)*r*.2)}Q${f(x+Math.cos(a+.02)*r*.6)} ${f(y+Math.sin(a+.02)*r*.6)} ${f(x+Math.cos(b)*r)} ${f(y+Math.sin(b)*r)}" stroke="${lt>.5?c.hi:c.bl}" stroke-width="1.3" fill="none" opacity="${f(.35+.5*lt)}"/>`}
 [.42,.64,.84].forEach(q=>s+=`<circle cx="${x}" cy="${y}" r="${r*q}" fill="none" stroke="${c.bl}" stroke-width="1.2" opacity=".5"/>`);
 s+=`<circle cx="${x}" cy="${y}" r="${r}" fill="none" stroke="${c.mid}" stroke-width="7"/><path d="M${x+r*Math.cos(-1.5)} ${y+r*Math.sin(-1.5)}A${r} ${r} 0 0 1 ${x+r*Math.cos(.8)} ${y+r*Math.sin(.8)}" fill="none" stroke="${c.hi}" stroke-width="3" stroke-linecap="round"/>`;
 const hub=`M${x-r*.2} ${y}a${r*.2} ${r*.2} 0 1 0 ${r*.4} 0a${r*.2} ${r*.2} 0 1 0 ${-r*.4} 0Z`;
 s+=lit(hub,{base:c.mid,sh:c.dk,hi:c.hi,dx:-6,dy:5,b:5});
 return s};
// glass of water
exports.glass=(x,y,w,h,c)=>{const o=poly([[x,y],[x+w,y],[x+w*.9,y+h],[x+w*.1,y+h]]),wl=y+h*.38;
 return soft(`M${x-6} ${y+h-4}h${w+4}v10h${-w-4}z`,c.dk,5,.7)+P(o,c.bl,'opacity=".18"')+clip(o,P(`M${x} ${wl}h${w}v${h}h${-w}z`,c.bl,'opacity=".35"')+`<ellipse cx="${x+w/2}" cy="${wl}" rx="${w*.46}" ry="${w*.09}" fill="${c.hi}" opacity=".5"/>`+soft(`M${x+w*.72} ${y+6}h${w*.1}v${h*.8}h${-w*.1}z`,'#fff',1,.8)+P(`M${x+w*.16} ${y+6}h${w*.04}v${h*.8}h${-w*.04}z`,'#fff','opacity=".35"')+soft(`M${x+w*.2} ${y+h*.86}h${w*.6}v${h*.1}h${-w*.6}z`,c.hi,2,.7))+`<ellipse cx="${x+w/2}" cy="${y}" rx="${w/2}" ry="${w*.1}" fill="none" stroke="${c.hi}" stroke-width="1.6" opacity=".9"/><path d="M${x} ${y}L${x+w*.1} ${y+h}H${x+w*.9}L${x+w} ${y}" fill="none" stroke="${c.hi}" stroke-width="1.5" opacity=".55"/>`};
// fold: soft valley + lit ridge on the light side
exports.fold=(p,w,sh,hi,o=.8,side=[5,-2])=>soft(brush(p,w,'m'),sh,Math.max(3,Math.min(6,Math.round(w/3))),o)+P(brush(p,w*.22,'m'),sh,`opacity="${f(o*.8)}"`)+soft(brush(p.map(q=>[q[0]+w*.5*Math.sign(side[0]),q[1]+w*.2*Math.sign(side[1])]),w*.55,'m'),hi,3,f(o*.8));
// vertical curtain
exports.curtain=(x0,x1,y0,y1,n,c,seed=3)=>{K.setSeed(seed);const top=[],bot=[];let d=`M${x0} ${y0}H${x1}V${y1}H${x0}Z`;let g='';
 const w=(x1-x0)/n;for(let i=0;i<=n;i++){const x=x0+i*w+R(-w*.15,w*.15);const sway=R(-8,8);
  g+=soft(brush([[x,y0-30],[x+sway*.4,(y0+y1)/2],[x+sway,y1+30]],w*.75,'c'),c.sh,6,.85)+soft(brush([[x+w*.52,y0-30],[x+w*.5+sway*.4,(y0+y1)/2],[x+w*.55+sway,y1+30]],w*.3,'c'),c.hi,5,.6)+P(brush([[x+w*.1,y0-30],[x+w*.08+sway*.5,(y0+y1)/2],[x+w*.12+sway,y1+30]],w*.09,'c'),c.sh,'opacity=".8"')}
 return P(d,c.mid)+clip(d,g)+K.tex(d,'knit',.22)};
// night skyline (flat silhouettes with lit windows + minaret + dome)
exports.sky=(x,y,w,h,c,seed=4)=>{K.setSeed(seed);let s='';const base=y+h;
 for(let l=0;l<2;l++){let q=x;while(q<x+w){const bw=R(22,46),bh=R(h*.14,h*.34)*(l?0.75:1.1);s+=`<rect x="${f(q)}" y="${f(base-bh)}" width="${f(bw)}" height="${f(bh)}" fill="${l?c.b2:c.b1}"/>`;
   if(R(0,1)>.5)s+=`<path d="M${f(q+bw*.3)} ${f(base-bh)}v-12M${f(q+bw*.3-6)} ${f(base-bh-9)}h12" stroke="${l?c.b2:c.b1}" stroke-width="1.6"/>`;
   for(let a=0;a<bw-10;a+=9)for(let b=8;b<bh-6;b+=12)if(R(0,1)>.72)s+=`<rect x="${f(q+5+a)}" y="${f(base-bh+b)}" width="4" height="6" fill="${c.win}" opacity="${f(R(.4,.95))}"/>`;q+=bw+R(-2,5)}
  if(!l){const mx=x+w*.34,my=base-h*.52;s+=`<path d="M${mx-7} ${base}V${my+40}h-4v-6h4V${my+16}h-3v-5h4q0-9 6-15q6 6 6 15h4v5h-3V${my+34}h4v6h-4V${base}Z" fill="${c.b1}"/><path d="M${mx} ${my-4}v-12" stroke="${c.b1}" stroke-width="2"/><path d="M${mx+14} ${base}v-${h*.2}q0-26 30-34q30 8 30 34v${h*.2}z" fill="${c.b1}"/>`}}
 return s};
exports.stars=(x,y,w,h,n,seed=9)=>{K.setSeed(seed);let s='';for(let i=0;i<n;i++)s+=`<circle cx="${f(R(x,x+w))}" cy="${f(R(y,y+h))}" r="${f(R(.6,1.9))}" fill="#fff" opacity="${f(R(.35,.95))}"/>`;return s};
exports.moon=(x,y,r,col='#fff6dc')=>{const d=`M${x-r} ${y}a${r} ${r} 0 1 0 ${2*r} 0a${r} ${r} 0 1 0 ${-2*r} 0Z`;
 return `<circle cx="${x}" cy="${y}" r="${r*3}" fill="#bcd4ff" opacity=".22" filter="url(#b40)"/><circle cx="${x}" cy="${y}" r="${r*1.5}" fill="#dfeaff" opacity=".45" filter="url(#b20)"/>`+P(d,col)+clip(d,[[-.3,-.3,.26],[.25,.1,.2],[-.1,.42,.17],[.42,-.42,.12],[-.55,.15,.1],[.1,-.6,.09]].map(a=>`<circle cx="${x+a[0]*r}" cy="${y+a[1]*r}" r="${a[2]*r}" fill="#cdbf9c" opacity=".55"/><circle cx="${x+a[0]*r+1.5}" cy="${y+a[1]*r+1.5}" r="${a[2]*r*.8}" fill="#e9dcb8" opacity=".7"/>`).join('')+soft(d,'#8f92c4',10,.0))};
