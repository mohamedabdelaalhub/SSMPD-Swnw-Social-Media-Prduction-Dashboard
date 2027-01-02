// kit.js - drawing primitives for editorial SVG. All functions return SVG strings.
let uid=0, seed=7;
const id=p=>p+(++uid);
const rnd=()=>{seed=(seed*16807)%2147483647;return seed/2147483647};
const R=(a,b)=>a+(b-a)*rnd();
const setSeed=s=>{seed=s};
const f=n=>Math.round(n*10)/10;
// smooth spline through points. A point [x,y,1] is a hard corner.
function sp(p,closed=true,k=1/6){
  const n=p.length,g=i=>closed?p[(i+n)%n]:p[Math.max(0,Math.min(n-1,i))];
  let d=`M${f(p[0][0])} ${f(p[0][1])}`;
  for(let i=0;i<(closed?n:n-1);i++){
    const a=g(i-1),b=g(i),c=g(i+1),e=g(i+2);
    const c1=b[2]?[b[0]+(c[0]-b[0])*.25,b[1]+(c[1]-b[1])*.25]:[b[0]+(c[0]-a[0])*k,b[1]+(c[1]-a[1])*k];
    const c2=c[2]?[c[0]-(c[0]-b[0])*.25,c[1]-(c[1]-b[1])*.25]:[c[0]-(e[0]-b[0])*k,c[1]-(e[1]-b[1])*k];
    d+=`C${f(c1[0])} ${f(c1[1])} ${f(c2[0])} ${f(c2[1])} ${f(c[0])} ${f(c[1])}`;
  }
  return d+(closed?'Z':'');
}
const poly=p=>'M'+p.map(q=>f(q[0])+' '+f(q[1])).join('L')+'Z';
// resample an open spline (x,y,radius)
function samp(p,m=24){
  const o=[],n=p.length;
  for(let j=0;j<=m;j++){
    const t=j/m*(n-1),i=Math.min(n-2,Math.floor(t)),u=t-i;
    const a=p[Math.max(0,i-1)],b=p[i],c=p[i+1],e=p[Math.min(n-1,i+2)];
    const h=(q)=>{const A=a[q]??0,B=b[q]??0,C=c[q]??0,D=e[q]??0;
      return .5*((2*B)+(-A+C)*u+(2*A-5*B+4*C-D)*u*u+(-A+3*B-3*C+D)*u*u*u)};
    o.push([h(0),h(1),h(2)]);
  }
  return o;
}
// variable-width limb: points [x,y,radius]; round caps
function limb(p,m=22,cap0=true,cap1=true){
  const s=samp(p,m),L=[],Rr=[];
  s.forEach((q,i)=>{const a=s[Math.max(0,i-1)],b=s[Math.min(m,i+1)];
    const dx=b[0]-a[0],dy=b[1]-a[1],l=Math.hypot(dx,dy)||1,r=Math.max(.05,q[2]);
    L.push([q[0]-dy/l*r,q[1]+dx/l*r]);Rr.push([q[0]+dy/l*r,q[1]-dx/l*r]);});
  const arc=(r)=>`A${f(r)} ${f(r)} 0 0 0 `;
  const pt=q=>f(q[0])+' '+f(q[1]);
  let d='M'+L.map(pt).join('L');
  const e=Rr[m],b=L[0];
  d+=cap1?arc(Math.max(.1,s[m][2]))+pt(e):'L'+pt(e);
  d+='L'+Rr.slice(0,-1).reverse().map(pt).join('L');
  d+=cap0?arc(Math.max(.1,s[0][2]))+pt(b):'';
  return d+'Z';
}
// tapered brush stroke: 'm' thick middle, 's' thick start, 'e' thick end, 'c' even with tapered tips
function brush(p,w,mode='m',m=18){
  const s=samp(p,m).map((q,i)=>{const t=i/m;
    const k=mode=='m'?Math.sin(Math.PI*t):mode=='s'?Math.pow(1-t,.7):mode=='e'?Math.pow(t,.7):Math.min(1,Math.sin(Math.PI*Math.min(1,t*.96+.02))*1.5);
    return [q[0],q[1],w/2*Math.max(.04,k)]});
  return limb(s,m);
}
const P=(d,fill,x='')=>`<path d="${d}" fill="${fill}" ${x}/>`;
const B=n=>`filter="url(#b${n})"`;
const soft=(d,fill,b,o=1,x='')=>P(d,fill,`${B(b)} opacity="${o}" ${x}`);
function clip(d,inner,x=''){const c=id('c');return `<clipPath id="${c}"><path d="${d}"/></clipPath><g clip-path="url(#${c})" ${x}>${inner}</g>`}
const BIG='M-3000-3000H4000V4000H-3000Z';
// fill a shape and model it with one consistent light: shadow on the far side, light on the near side, rim line.
function lit(d,o){
  const {base,sh,hi,rim,dx=14,dy=10,b=12,so=.9,ho=.6,ro=.9,rw=3,inner='',rdx,rdy}=o;
  let s=P(d,base);
  const ring=(x,y)=>`<path fill-rule="evenodd" d="${BIG}${d}" transform="translate(${x} ${y})" `;
  let g='';
  if(sh) g+=ring(-dx,-dy)+`fill="${sh}" ${B(b)} opacity="${so}"/>`;
  if(hi) g+=ring(dx*.55,dy*.55)+`fill="${hi}" ${B(Math.max(2,Math.round(b/4)*2))} opacity="${ho}"/>`;
  g+=inner;
  if(rim) g+=ring(rdx??(dx>0?rw:-rw),rdy??rw*.5)+`fill="${rim}" ${B(1)} opacity="${ro}"/>`;
  return s+clip(d,g);
}
// NOTE dx,dy = direction light travels (light from the right => dx<0)
const blurs=[1,2,3,4,5,6,8,10,12,14,16,18,20,24,30,40,60,90];
const defs=(wood='.08  0 0 0 0 0  0 0 0 0 .05')=>`<defs>${blurs.map(b=>`<filter id="b${b}" x="-60%" y="-60%" width="220%" height="220%"><feGaussianBlur stdDeviation="${b==1?.7:b/1.6}"/></filter>`).join('')}
${[['grainW','.7',9,'1'],['grainK','.7',21,'0']].map(([n,q,s,v])=>`<filter id="${n}" x="0" y="0" width="100%" height="100%"><feTurbulence type="fractalNoise" baseFrequency="${q}" numOctaves="2" seed="${s}"/><feColorMatrix values="0 0 0 0 ${v}  0 0 0 0 ${v}  0 0 0 0 ${v}  1.8 0 0 0 -.95"/></filter>`).join('')}
<filter id="wood" x="0" y="0" width="100%" height="100%"><feTurbulence type="fractalNoise" baseFrequency=".004 .11" numOctaves="4" seed="3"/><feColorMatrix values="0 0 0 0 ${wood}  2.6 0 0 0 -1.1"/></filter>
<filter id="cloth" x="0" y="0" width="100%" height="100%"><feTurbulence type="fractalNoise" baseFrequency=".5 .09" numOctaves="2" seed="5"/><feColorMatrix values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 .1  1.6 0 0 0 -.75"/></filter>
<filter id="knit" x="0" y="0" width="100%" height="100%"><feTurbulence type="fractalNoise" baseFrequency=".09 .5" numOctaves="2" seed="15"/><feColorMatrix values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 .1  1.6 0 0 0 -.75"/></filter>
<filter id="mott" x="0" y="0" width="100%" height="100%"><feTurbulence type="fractalNoise" baseFrequency=".02" numOctaves="3" seed="8"/><feColorMatrix values="0 0 0 0 1  0 0 0 0 1  0 0 0 0 1  1.8 0 0 0 -.8"/></filter>
</defs>`;
const tex=(d,name,o,box=[0,0,1080,1350])=>clip(d,`<rect x="${box[0]}" y="${box[1]}" width="${box[2]}" height="${box[3]}" filter="url(#${name})" opacity="${o}"/>`);
const lin=(x1,y1,x2,y2,st)=>{const i=id('g');return [`url(#${i})`,`<linearGradient id="${i}" gradientUnits="userSpaceOnUse" x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}">${stops(st)}</linearGradient>`]};
const rad=(x,y,r,st,t)=>{const i=id('g');return [`url(#${i})`,`<radialGradient id="${i}" gradientUnits="userSpaceOnUse" cx="${x}" cy="${y}" r="${r}" ${t?`gradientTransform="${t}"`:''}>${stops(st)}</radialGradient>`]};
const stops=st=>st.map(a=>`<stop offset="${a[0]}" stop-color="${a[1]}" stop-opacity="${a[2]??1}"/>`).join('');
// gradient fill in one call
const GP=(d,g,x='')=>g[1]+P(d,g[0],x);
const T=(x,y,r,s,c,sx)=>`<g transform="translate(${x} ${y}) rotate(${r}) scale(${(sx||1)*s} ${s})">${c}</g>`;
// strands between two guide curves (A -> B)
function strands(A,Bb,n,w,cols,o={}){
  const {j=3,mode='c',op=1}=o;let s='';
  for(let i=0;i<n;i++){const t=(i+R(-.4,.4))/Math.max(1,n-1);
    const p=A.map((a,k)=>[a[0]+(Bb[k][0]-a[0])*t+R(-j,j),a[1]+(Bb[k][1]-a[1])*t+R(-j,j)]);
    s+=P(brush(p,w*R(.6,1.3),mode),cols[Math.floor(R(0,cols.length))],`opacity="${f(op*R(.7,1))}"`);}
  return s;
}
module.exports={id,rnd,R,setSeed,f,sp,poly,samp,limb,brush,P,B,soft,clip,lit,defs,tex,lin,rad,GP,T,strands,BIG};
