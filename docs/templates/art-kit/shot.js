// node shot.js in.html out.png [x y w h zoom]
const {execSync}=require('child_process');
const {chromium}=require(execSync('npm root -g').toString().trim()+'/playwright');
const path=require('path');
(async()=>{const [,,i,o,x,y,w,h,z]=process.argv;const b=await chromium.launch({args:['--disable-background-networking','--disable-component-update','--no-first-run']});
const p=await b.newPage({viewport:{width:1080,height:+process.env.ART_H||1350},deviceScaleFactor:+z||1});
p.on('console',m=>console.log(m.text()));await p.goto('file://'+path.resolve(i));await p.evaluate(()=>document.fonts.ready);
console.log(await p.evaluate(()=>[...document.fonts].map(f=>f.family+f.weight+':'+f.status).join(' ')));
await p.screenshot({path:o,omitBackground:true,...(w?{clip:{x:+x,y:+y,width:+w,height:+h}}:{})});await b.close()})()
