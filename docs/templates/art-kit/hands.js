// Hands. Local box: wrist at 0,0, hand points to +x, thumb side is -y. Length about 235 (face is 290). Mirror with sx=-1 (flips the thumb side).
// poses: rest (flat on a surface), grip (round an upright object, object axis at x=0), pinch (thumb + index), fist, open (palm up)
const K=require('./kit.js');const {sp,P,soft,clip,brush,limb,samp,f}=K;
function fing(p,c,l,o={}){const d=limb(p,22,true,true);const [dx,dy]=l;
 let s=soft(d,c.deep,4,o.ao??.5,`transform="translate(${f(dx*4)} ${f(dy*5+1)})"`)+P(d,c.mid);
 const sh=soft(`M-900-900H900V900H-900Z${d}`,c.sh,5,.8,`fill-rule="evenodd" transform="translate(${f(-dx*7)} ${f(-dy*7)})"`),hi=soft(`M-900-900H900V900H-900Z${d}`,c.hi,4,.75,`fill-rule="evenodd" transform="translate(${f(dx*4.5)} ${f(dy*4.5)})"`);
 const cr=(o.creases||[1,2]).map(i=>{const q=p[i],a=p[i-1],b=p[i+1];if(!a||!b)return '';const L=Math.hypot(b[0]-a[0],b[1]-a[1]),ux=(b[0]-a[0])/L,uy=(b[1]-a[1])/L,r=q[2];return [-.16,.16].map(z=>P(brush([[q[0]-uy*r*.5+ux*r*z,q[1]+ux*r*.5+uy*r*z],[q[0]+ux*r*z*2,q[1]+uy*r*z*2],[q[0]+uy*r*.5+ux*r*z,q[1]-ux*r*.5+uy*r*z]],1.8),c.deep,'opacity=".3"')).join('')+soft(`M${f(q[0]-r*.6)} ${f(q[1])}a${f(r*.6)} ${f(r*.6)} 0 1 0 ${f(r*1.2)} 0a${f(r*.6)} ${f(r*.6)} 0 1 0 ${f(-r*1.2)} 0Z`,c.blush,5,.22)}).join('');
 s+=clip(d,sh+hi+cr);
 s+=`<path d="${d}" fill="none" stroke="${c.deep}" stroke-width="1.7" opacity=".42"/>`;
 if(o.nail!==0){const e=p[p.length-1],a=p[p.length-2],g=Math.atan2(e[1]-a[1],e[0]-a[0]),r=e[2],w=(o.nail??0)*r;const N=(x,y)=>[e[0]+Math.cos(g)*x-Math.sin(g)*y,e[1]+Math.sin(g)*x+Math.cos(g)*y];
  const nd=sp([N(-r*.7,-r*.5+w),N(-r*.95,w),N(-r*.7,r*.5+w),N(r*.3,r*.5+w),N(r*.72,w),N(r*.3,-r*.5+w)]);s+=clip(d,P(nd,c.hi,'opacity=".75"')+`<path d="${nd}" fill="none" stroke="${c.sh}" stroke-width="1.5" opacity=".7"/>`+soft(brush([N(-r*.5,-r*.18+w),N(r*.3,-r*.18+w)],r*.2),'#fff',1,.6))}
 return s}
const palmShape=(d,c,l,inner='',edge='')=>{const [dx,dy]=l;const q=P(d,c.mid)+clip(d,soft(`M-900-900H900V900H-900Z${d}`,c.sh,12,.6,`fill-rule="evenodd" transform="translate(${f(-dx*14)} ${f(-dy*14)})"`)+soft(`M-900-900H900V900H-900Z${d}`,c.hi,8,.5,`fill-rule="evenodd" transform="translate(${f(dx*8)} ${f(dy*8)})"`)+inner)+edge;if(!MELT)return q;const m=K.id('pm'),g=K.lin(-30,0,26,0,[[0,'#000'],[1,'#fff']]);return g[1]+`<mask id="${m}" maskUnits="userSpaceOnUse" x="-300" y="-300" width="700" height="700"><rect x="-300" y="-300" width="700" height="700" fill="${g[0]}"/></mask><g mask="url(#${m})">${q}</g>`};let MELT=false;
const line=(p,w,c,o)=>P(brush(p,w,'c'),c.deep,`opacity="${o}"`);
// each pose returns {under, over}: `under` is drawn before the held object, `over` after it
const poses={
 rest(c,l,o){const s=o.spread??1,cu=o.curl??0;
  const F=[[[104,-34,16],[146,-44*s,15],[184,-46*s,13.5],[212,-42*s,11.5]],[[112,-10,16],[160,-15*s,15],[204,-14*s,13.5],[236,-9*s,11.5]],[[110,14,15.5],[154,14*s,14.5],[194,17*s,13],[222,22*s,11]],[[98,36,14],[132,42*s,12.5],[162,47*s,11.5],[184,53*s,10]]].map(a=>a.map((q,i)=>[q[0]-cu*i*i*3,q[1]+cu*i*i*5,q[2]]));
  const palm=sp([[-30,-33],[20,-36],[62,-48],[104,-54],[124,-38],[131,-10],[128,18],[112,44],[78,52],[30,42],[-30,33]]);
  const thumb=[[22,-26,21],[62,-62,18],[100,-84,15.5],[128,-92,12]].map((q,i)=>[q[0]+(o.thumbIn||0)*i*10,q[1]+(o.thumbIn||0)*i*17,q[2]]);
  const kn=F.map(a=>soft(brush([[a[0][0]-52,a[0][1]*.62],[a[0][0]-22,a[0][1]*.86],[a[0][0]+6,a[0][1]]],9),c.hi,4,.4)+soft(brush([[a[0][0]-44,a[0][1]*.7+12],[a[0][0]-10,a[0][1]+13],[a[0][0]+16,a[0][1]+13]],8),c.sh,4,.5)+soft(`M${a[0][0]-4} ${a[0][1]}a11 9 0 1 0 22 0a11 9 0 1 0 -22 0z`,c.blush,5,.25)).join('');
  return {under:'',over:fing(thumb,c,l,{nail:-.2})+F.slice().reverse().map(a=>fing(a,c,l,{creases:[1,2]})).join('')+palmShape(palm,c,l,kn+soft(sp([[18,-40],[60,-52],[60,-26],[24,-14]]),c.hi,8,.4))+line([[26,-37],[52,-50],[74,-58]],2.2,c,.35)}},
 grip(c,l,o){const g=o.gap||34; // finger tips reach x=+g
  const F=[[-46,15,0],[-17,15.5,6],[12,15,4],[39,13,-6]].map(([y,r,e])=>[[-74,y+6,r+1],[-44,y-1,r+.5],[-8,y-2,r],[g+e-12,y+1,r*.86]]);
  const palm=sp([[-164,88],[-136,38],[-112,-22],[-92,-56],[-66,-64],[-54,-44],[-52,0],[-54,40],[-72,64],[-92,92],[-106,144]]);
  const th=[[-84,-30,20],[-58,-70,17],[-28,-96,15],[2,-104,12]];
  return {under:fing(th,c,l,{nail:0}),over:F.slice().reverse().map(a=>fing(a,c,l,{creases:[1],nail:.1})).join('')+palmShape(palm,c,l,F.map(a=>soft(brush([[a[0][0]-34,a[0][1]+14],[a[0][0]-8,a[0][1]+4],[a[0][0]+16,a[0][1]-2]],10),c.hi,4,.4)+soft(brush([[a[0][0]-28,a[0][1]+26],[a[0][0],a[0][1]+17],[a[0][0]+22,a[0][1]+13]],8),c.sh,4,.5)).join(''))}},
 pinch(c,l,o){const F=[[[84,10,15],[118,16,14.5],[120,34,12.5],[96,40,11]],[[80,28,15],[108,38,14],[106,54,12],[84,58,10.5]],[[70,44,13.5],[92,54,12.5],[88,68,11],[70,70,9.5]]];
  const idx=[[84,-22,16],[124,-38,15],[150,-22,13.5],[160,2,11]],th=[[36,8,21],[78,22,18],[118,20,15.5],[150,10,12]];
  const palm=sp([[-30,-33],[24,-38],[68,-42],[98,-32],[104,0],[98,30],[78,54],[44,52],[10,42],[-30,33]]);
  return {under:F.slice().reverse().map(a=>fing(a,c,l,{creases:[1],nail:0})).join('')+fing(idx,c,l,{creases:[1,2],nail:.1}),over:palmShape(palm,c,l,soft(brush([[30,-28],[70,-32],[96,-24]],10),c.hi,5,.45)+soft(brush([[40,34],[70,36],[92,26]],14),c.sh,6,.45))+fing(th,c,l,{creases:[2],nail:-.1})}},
 fist(c,l,o){const F=[[[74,-36,16],[112,-34,17],[120,-18,14],[98,-14,12]],[[78,-12,16],[118,-8,17],[124,8,14],[100,10,12]],[[74,14,15.5],[112,18,16],[116,32,13.5],[96,34,11.5]],[[64,36,14],[98,42,14],[100,54,12],[84,56,10]]];
  const palm=sp([[-30,-33],[22,-40],[70,-52],[96,-44],[100,-10],[98,20],[86,48],[50,54],[14,44],[-30,33]]);const th=[[26,-30,20],[62,-50,18],[96,-46,15.5],[118,-26,13]];
  return {under:'',over:F.slice().reverse().map(a=>fing(a,c,l,{creases:[1],nail:0})).join('')+palmShape(palm,c,l,F.map(a=>soft(brush([[a[0][0]-40,a[0][1]*.7],[a[0][0]-10,a[0][1]*.9],[a[0][0]+14,a[0][1]]],9),c.hi,4,.4)).join(''))+fing(th,c,l,{nail:-.15})}},
 open(c,l,o){const F=[[[96,-36,15],[136,-52,14.5],[172,-62,13],[198,-64,11]],[[104,-12,15.5],[150,-20,14.5],[192,-26,13],[222,-28,11]],[[102,12,15],[148,10,14],[188,6,12.5],[214,4,10.5]],[[90,34,13.5],[126,38,12.5],[156,38,11],[178,36,9.5]]];
  const th=[[24,-26,21],[54,-66,18],[78,-96,15.5],[92,-122,12]];const palm=sp([[-30,-33],[20,-38],[62,-52],[100,-52],[118,-30],[122,0],[114,30],[92,50],[40,46],[-30,33]]);
  return {under:'',over:fing(th,c,l,{nail:0})+F.slice().reverse().map(a=>fing(a,c,l,{nail:0})).join('')+palmShape(palm,c,l,soft(sp([[16,-34],[56,-46],[70,-18],[46,10],[16,8]]),c.hi,10,.5)+soft(sp([[50,-10],[100,-16],[100,20],[56,24]]),c.sh,12,.4)+line([[36,-44],[62,-24],[64,6],[44,36]],2.4,c,.4)+line([[108,-22],[78,-18],[52,-30]],2.2,c,.35)+line([[108,24],[80,8],[66,-8]],2.2,c,.3))}}};
// place a hand: {pose,x,y,rot,sx,skin,sgn, held:svg drawn in the hand's local frame}
module.exports=function hand(o){const r=(o.rot||0)*Math.PI/180,w=[-(o.sgn||1)*.75,.66];let lx=w[0]*Math.cos(r)+w[1]*Math.sin(r),ly=-w[0]*Math.sin(r)+w[1]*Math.cos(r);if(o.sx==-1)ly=-ly;
 MELT=!!o.melt&&o.pose!='grip';const h=poses[o.pose||'rest'](o.skin,[lx,ly],o);
 return `<g transform="translate(${f(o.x)} ${f(o.y)}) rotate(${o.rot||0}) scale(${(o.scale||1)} ${(o.scale||1)*(o.sx||1)})">${h.under}${o.held||''}${h.over}</g>`};
module.exports.poses=poses;
