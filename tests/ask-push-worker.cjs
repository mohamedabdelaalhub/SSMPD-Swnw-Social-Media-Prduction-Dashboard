// ci:fast
// assets/js/ask-push-sw.js: it shows the notification and opens the question, and can do nothing else: no fetch handler, no cache, no import, a scope of its own. The fixed words for
// 1 / 2 / 3 / 11, junk that arrives, a dashboard open in front of him (not on Apple), the tap: an open dashboard, a page that does not answer, no page.
const fs=require('fs'),vm=require('vm'),assert=require('node:assert/strict'),SRC=fs.readFileSync('assets/js/ask-push-sw.js','utf8'),PAGE=fs.readFileSync('assets/js/ask-push.js','utf8'),Q='00000000-0000-4000-8000-000000000001';
const code=SRC.replace(/\/\*[\s\S]*?\*\//g,'');assert(!/fetch|caches|importScripts|indexedDB|claim/.test(code));assert.match(PAGE,/register\('assets\/js\/ask-push-sw\.js\?v=[\w-]+', \{ scope: 'assets\/js\/ask-push\/' \}\)/);
function load(ua='Mozilla/5.0 (Linux; Android 14) Chrome/140 Mobile',clients=[]){const on={},shown=[],opened=[],asked=[];const self={location:{href:'https://app.test/dash/assets/js/ask-push-sw.js?v=h-1'},navigator:{userAgent:ua},addEventListener:(t,f)=>{on[t]=f;},skipWaiting(){},registration:{showNotification:async(t,o)=>shown.push([t,o])},
  clients:{matchAll:async o=>{assert.equal(o.includeUncontrolled,true);return clients.map(c=>({visibilityState:c.see?'visible':'hidden',postMessage:(m,p)=>{asked.push(m);if(c.ok)setTimeout(()=>p[0].postMessage(true),1);},focus:async()=>opened.push('focus '+c.id)}));},openWindow:async u=>opened.push(u)}};
 vm.runInNewContext(SRC,{self,URL,MessageChannel,setTimeout,clearTimeout,Promise,Math,Number});const fire=async(t,e)=>{let w;on[t]({...e,waitUntil:p=>{w=p;}});await w;};
 return{on,shown,opened,asked,push:d=>fire('push',{data:d===undefined?null:{json:()=>{if(d==='junk')throw new Error();return d;}}}),tap:async go=>{let closed=0;await fire('notificationclick',{notification:{data:{go},close:()=>closed++}});assert.equal(closed,1);}};}
(async()=>{
 let s=load();assert.deepEqual(Object.keys(s.on).sort(),['install','notificationclick','push']);
 await s.push({n:1,q:Q});assert.deepEqual([s.shown[0][0],s.shown[0][1].body,s.shown[0][1].tag,s.shown[0][1].data.go,s.shown[0][1].icon],['سؤال جديد من الدعم الفني','افتح للمتابعة والرد','claude-ask',Q,'https://app.test/dash/assets/img/app-icon-192.png']);assert.equal(s.shown[0][1].badge,'https://app.test/dash/assets/img/app-badge-96.png');
 for(const [n,t] of [[2,'سؤالين من الدعم الفني'],[3,'3 أسئلة من الدعم الفني'],[11,'11 سؤال من الدعم الفني']]){await s.push({n});const x=s.shown.pop();assert.deepEqual([x[0],x[1].body,x[1].data.go],[t,'افتح للمتابعة والرد','list']);}
 for(const j of [undefined,'junk',{n:'<b>',q:'https://evil.invalid.test',title:'x',body:'y'}]){await s.push(j);const x=s.shown.pop();assert.deepEqual([x[0],x[1].data.go],['سؤال جديد من الدعم الفني','list'],'only the fixed words');}
 await s.push({n:2,d:true});assert.equal(s.shown.pop()[1].data.go,'decisions');
 // the branch (20261229710000): plain text on the first line; junk is not shown
 await s.push({n:1,q:Q,b:'  فرع\n تجربة '});assert.equal(s.shown.pop()[1].body,'الفرع: فرع تجربة\nافتح للمتابعة والرد');await s.push({n:2,b:'أ، ب'});assert.equal(s.shown.pop()[1].body,'الفرع: أ، ب\nافتح للمتابعة والرد');for(const b of [null,7,{},'  ']){await s.push({n:1,b});assert.equal(s.shown.pop()[1].body,'افتح للمتابعة والرد');}
 s=load(undefined,[{see:true,ok:true}]);await s.push({n:1,q:Q});assert.equal(s.shown.length,0,'open in front of him: its own signal is enough');s=load(undefined,[{see:false,ok:true}]);await s.push({n:1});assert.equal(s.shown.length,1,'open but behind');
 s=load(undefined,[{see:true,ok:false}]);await s.push({n:1});assert.equal(s.shown.length,1,'the sign-in page does not answer');s=load('Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) Version/18.1 Safari/604.1',[{see:true,ok:true}]);await s.push({n:1});assert.equal(s.shown.length,1,'Apple: always shown');
 s=load(undefined,[{id:1,ok:false},{id:2,ok:true}]);await s.tap(Q);assert.deepEqual(s.opened,['focus 2']);assert.equal(s.asked[1].go,Q);s=load(undefined,[{id:1,ok:false}]);await s.tap(Q);assert.deepEqual(s.opened,['https://app.test/dash/?ask='+Q]);s=load();await s.tap('decisions');assert.deepEqual(s.opened,['https://app.test/dash/?ask=decisions']);
 const m=JSON.parse(fs.readFileSync('assets/data/app-manifest.json','utf8')),at='https://app.test/dash/assets/data/app-manifest.json';assert.equal(new URL(m.start_url,at).href,'https://app.test/dash/');assert.equal(new URL(m.scope,at).href,'https://app.test/dash/');assert.equal(m.display,'standalone');for(const i of m.icons)assert(fs.existsSync(new URL(i.src,at).pathname.replace('/dash/','')));
 assert.equal(m.id,'../../','the id of an installed icon never changes');
 // the badge: 96x96 with a see-through ground (PNG colour type 4 = grey + alpha, 6 = colour + alpha)
 const png=b=>{assert.equal(b.toString('latin1',1,4),'PNG');return[b.readUInt32BE(16),b.readUInt32BE(20),b[25]];},g=png(fs.readFileSync('assets/img/app-badge-96.png'));assert.deepEqual(g.slice(0,2),[96,96]);assert([4,6].includes(g[2]),'transparent');
 // the iPhone's icon and name (owner 2026-12-31): once, inside the page as it will be built, and nowhere else
 const B=await import('../scripts/build-index.mjs'),html=B.build(B.sources(),B.tokensOf(fs.readFileSync('index.html','utf8'))).replace(/<!--[\s\S]*?-->/g,''),icons=html.match(/<link[^>]*apple-touch-icon[^>]*>/g)||[];
 assert.equal(icons.length,1,'exactly one apple-touch-icon');const i=/ sizes="180x180" href="data:image\/png;base64,([A-Za-z0-9+/=]+)"/.exec(icons[0]);assert(i,'the picture is inside the page');const pic=Buffer.from(i[1],'base64');assert.deepEqual(png(pic).slice(0,2),[180,180]);assert(pic.length<4096,'small: '+pic.length);
 assert.equal((html.match(/<meta name="apple-mobile-web-app-title" content="سونو">/g)||[]).length,1);assert(html.indexOf(icons[0])<html.indexOf('</head>'));assert(!/apple-touch-icon|apple-mobile-web-app-title/.test(PAGE),'not added a second time');
 // the page's builder does not take that line for an asset line (it would be written into a second file and shown twice)
 assert.equal(B.parsePage(html).runs.flatMap(r=>r.lines).filter(l=>/data:/.test(l.line||'')).length,0);
 console.log('PASS ask-push worker: notification and tap only, fixed words, junk, open dashboard, Apple, tap, manifest, badge, one iPhone icon inside the page.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
