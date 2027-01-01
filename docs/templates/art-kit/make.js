// node make.js scenes/<name>.js out.png   (ART_REPO = repo root when the kit is copied elsewhere). Prints build + render time.
const path=require('path'),{execFileSync}=require('child_process');const [,,sc,out,...z]=process.argv;const t=Date.now();
const html=path.resolve(out.replace(/\.(png|webp)$/,'')+'.html');require(path.resolve(sc))(html);
process.stdout.write(execFileSync('node',[path.join(__dirname,'shot.js'),html,out,...z]).toString().replace(/ ?\S+:unloaded/g,''));
require('fs').unlinkSync(html);console.log(((Date.now()-t)/1000).toFixed(1)+' s');
