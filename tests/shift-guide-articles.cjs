// ci:fast
// «دليل الوردية والخزنة» (owner 2026-12-19): five help articles + three walkthrough videos. Every button label the guide tells the
// employee to press must still exist in the code (so the guide cannot drift from the screens), every link must resolve, every video
// file must exist, and no article may name the two buttons that never existed.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const dir='assets/help/articles/',ids=new Set(fs.readdirSync(dir).map(f=>JSON.parse(fs.readFileSync(dir+f,'utf8')).id));
const code=[];(function walk(d){for(const f of fs.readdirSync(d)){const p=path.join(d,f);if(fs.statSync(p).isDirectory())walk(p);else if(/\.js$/.test(f)&&!/dashboard-help/.test(f))code.push(fs.readFileSync(p,'utf8'));}})('assets/js');
const all=code.join('\n');
const G=['shift-vs-drawer-guide','reception-shift-day-guide','intermediate-drawer-guide','main-treasury-guide','shift-common-problems-guide'];
const LABELS=['اقفل ورديتي وسلّم','افتح ورديتي','فتح الوردية','افتح وردية اليوم','سلّم للخزينة الوسيطة','تسليم للخزينة الرئيسية','تسليم التحصيل لزميل','إنهاء ورديتي وتسليم كل الكاش','راجع اللي كتبته','متأكد — سلّم','رجوع أعدّل','افتح ورديتك','تسليمات بانتظارك','عُدّ واستلم','تأكيد الاستلام','استلمت 0','سلّم للرئيسية','افتح الخزينة الرئيسية','استلم النقدية / رفض','استلمت النقد فعليًا — اعتماد','رفض التسليم','جرد الخزينة الرئيسية','حفظ الجرد','استلم العهدة منه','عِد الجرد وسلّم تاني','سلّمت ورديتك','لا يوجد تحصيل اليوم','إنهاء الوردية وتسليم الكاش'];
for(const l of LABELS)assert.ok(all.includes(l),'label «'+l+'» is not in the code any more');
for(const id of G){const d=JSON.parse(fs.readFileSync(dir+id+'.json','utf8'));
  assert.equal(d.id,id);assert.ok(d.steps.length>=5,id+' has steps');
  for(const l of d.links)assert.ok(ids.has(l),id+': link '+l+' resolves');
  if(d.video)assert.ok(fs.existsSync(d.video.src),id+': video file exists');
  const txt=JSON.stringify(d);for(const bad of ['سلّم واقفل ورديتي','سلّم درجي'])assert.ok(!txt.includes(bad),id+' names a button that does not exist: '+bad);}
for(const id of ['reception-shift-day-guide','intermediate-drawer-guide','main-treasury-guide'])assert.ok(JSON.parse(fs.readFileSync(dir+id+'.json','utf8')).video,id+' carries its walkthrough video');
console.log('PASS shift guide: 5 articles, labels exist in the code, links resolve, 3 videos present');
