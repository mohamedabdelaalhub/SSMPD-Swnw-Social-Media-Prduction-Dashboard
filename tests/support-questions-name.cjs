// ci:fast
// Owner 2026-12-27 «عايز بدل اسم أسئلة كلود، خليها أسئلة الدعم الفني»: nobody reads «كلود» in the questions, decisions, requests and phone notifications any more. Fails when it comes back in
// a text of their scripts (comments in the code are free), in their help, or in a later migration of theirs. The old name stays as a search word, and the help says once that it is an AI assistant.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),ts=require('typescript');
const ROOT=path.resolve(__dirname,'..'),rd=p=>fs.readFileSync(path.join(ROOT,p),'utf8'),OLD=/كلود|كلاود/;
// every text of a script: quoted, template and regular expression; not its comments
function texts(p,code=rd(p)){const out=[],f=ts.createSourceFile(p,code,ts.ScriptTarget.Latest,true,ts.ScriptKind.JS);(function walk(n){if(ts.isStringLiteralLike(n)||ts.isTemplateHead(n)||ts.isTemplateMiddleOrTemplateTail(n)||n.kind===ts.SyntaxKind.RegularExpressionLiteral)out.push(n.text);ts.forEachChild(n,walk);})(f);return out;}
assert.deepEqual(texts('x',"/* كلود */ var a = 'كلود', b = `x ${a} كلود`; // كلود").filter(t=>OLD.test(t)).length,2,'the reader sees texts, not comments');
const JS=['ask-staff','ask-push','ask-push-sw','push-hours','item-talk','modification-request','request-files','header-layout','questions-decisions','management/admin-workspace'].map(n=>`assets/js/${n}.js`).concat('server/ask-push/ask-push.mjs');
for(const p of JS){const t=texts(p);assert(t.length>5,p+' was read');assert.deepEqual(t.filter(x=>OLD.test(x)).map(x=>x.slice(0,120)),[],p+': write «الدعم الفني», not «كلود»');}
const HELP=['articles/ask-push','articles/claude-asks','articles/item-comments','articles/modification-request','articles/push-hours','articles/questions-decisions',...fs.readdirSync(path.join(ROOT,'assets/help/fields')).filter(f=>/^(claude-asks|push-hours|ask-push|questions-decisions)/.test(f)).map(f=>'fields/'+f.slice(0,-5))];
for(const n of HELP){const {terms,...seen}=JSON.parse(rd(`assets/help/${n}.json`));assert(!OLD.test(JSON.stringify(seen)),n+': write «الدعم الفني», not «كلود»');}
// the bell's lines and the refusals come from the database: 20261227200000 wrote them, a later file must not bring the old name back
const part=/modreq\.|claude_(question|decision|push|person|ask)/,later=fs.readdirSync(path.join(ROOT,'supabase/migrations')).filter(f=>f>'20261227200000~');
for(const f of later){const s=rd('supabase/migrations/'+f).replace(/--[^\n]*/g,'');assert(!(part.test(s)&&OLD.test(s)),f+': write «الدعم الفني», not «كلود»');}
// found by both names
for(const n of ['ask-push','claude-asks','questions-decisions']){const t=JSON.parse(rd(`assets/help/articles/${n}.json`)).terms;assert(t.includes('أسئلة الدعم الفني')&&t.includes('كلود'),n+': both names are search words');}
assert.match(texts('assets/js/search-destinations.js').find(t=>t.includes('أرشيف الأسئلة'))||'',/أسئلة الدعم الفني.*كلود/);
// said once, plainly
const all=rd('assets/help/articles/claude-asks.json').replace(/^ {2}"terms".*$/m,'');assert.equal(all.split('مساعد ذكاء اصطناعي').length,2);assert.match(all,/«الدعم الفني» هنا مساعد ذكاء اصطناعي شغال مع الإدارة/);
console.log('PASS support questions name: '+JS.length+' scripts and '+HELP.length+' help files say «الدعم الفني», both names are found, the AI sentence is there once.');
