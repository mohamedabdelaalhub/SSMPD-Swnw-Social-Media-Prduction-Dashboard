// ci:fast
// «الاجتماعات» (owner 2026-12-15): the Gemini notes parser in assets/js/content/task-meetings.js on made-up notes in the real export shape
// (BOM, CRLF, Arabic headings with/without shadda, «* [name] title: detail», decisions split into «تم التوافق» / «تتطلب مناقشة إضافية»,
// «التفاصيل» with ____ separators, the closing Gemini lines) and in English; date + time from the header line in Arabic digits; doc title.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const dom=new JSDOM('<body></body>',{url:'https://x.test/',runScripts:'outside-only'});const w=dom.window;w.__SSMPDMeetingsNoBoot=true;
w.eval(fs.readFileSync('assets/js/content/task-meetings.js','utf8'));const M0=w.SSMPDMeetings,M={parse:(...a)=>JSON.parse(JSON.stringify(M0.parse(...a))),when:M0.when};
const AR='﻿'+['ديسمبر 13, 2026','اجتماع في ‎١٣ ديسمبر ٢٠٢٦ عند الساعة 16:01 UTC','','ملخّص','اتكلمنا عن مواعيد الحجز وعن خطة المحتوى للأسبوع الجاي.','',
 'مواعيد الحجز','الفريق اتفق يراجع جدول الأسبوع كل يوم أحد.','','القرارات','','تم التوافق','* تقليل وقت الانتظار الانتظار يبقى 15 دقيقة بالكتير.','* نشر ريل كل يوم: ريل واحد على الأقل يوميًا.','',
 'تتطلب مناقشة إضافية','* ميزانية الإعلانات محتاجين أرقام الشهر اللي فات.','','الخطوات التالية','* [Swnw Reception] مراجعة جدول الحجوزات: تراجع حجوزات الأسبوع الجاي وتأكد على المرضى.',
 '* [shrouk shaltout] تصميم بوست العروض: بوست واحد للعرض الجديد.','  ومعاه ستوري للإعلان.','* [Unassigned] تحديث الأسعار على الموقع','* [All] حضور تدريب الخدمة يوم الخميس.','* [مريم] متابعة المرضى',
 '','التفاصيل','مواعيد الحجز: كلام طويل عن الحجوزات.','________________','المحتوى: كلام عن الريلز.','','يجب مراجعة الملاحظات التي أنشأها Gemini للتأكد من دقتها.','* [Fake] خطوة بعد النهاية'].join('\r\n');
let r=M.parse(AR,{title:'اجتماع الإدارة الأسبوعي - 2026/12/13 16:01 GMT - ملاحظات بواسطة Gemini',created:'2026-12-13T17:00:00Z'});
assert.equal(r.title,'اجتماع الإدارة الأسبوعي','doc name cleaned');assert.equal(r.held_at,'2026-12-13T16:01:00.000Z','Arabic digits + UTC');
assert.match(r.summary,/^اتكلمنا عن مواعيد الحجز/);assert.match(r.summary,/مواعيد الحجز\nالفريق اتفق/);
assert.deepEqual(r.steps.map(s=>[s.owner,s.title]),[['Swnw Reception','مراجعة جدول الحجوزات'],['shrouk shaltout','تصميم بوست العروض'],['Unassigned','تحديث الأسعار على الموقع'],['All','حضور تدريب الخدمة يوم الخميس.'],['مريم','متابعة المرضى']],'in order, nothing after the closing line');
assert.equal(r.steps[0].detail,'تراجع حجوزات الأسبوع الجاي وتأكد على المرضى.');assert.equal(r.steps[1].detail,'بوست واحد للعرض الجديد. ومعاه ستوري للإعلان.','continuation line joins');
assert.deepEqual(r.agreed.map(x=>x.title),['تقليل وقت الانتظار الانتظار يبقى 15 دقيقة بالكتير.','نشر ريل كل يوم']);assert.equal(r.agreed[1].detail,'ريل واحد على الأقل يوميًا.');
assert.deepEqual(r.pending.map(x=>x.title),['ميزانية الإعلانات محتاجين أرقام الشهر اللي فات.']);
// no doc name: the «اجتماع في …» line is the title
r=M.parse(AR);assert.match(r.title,/^اجتماع في 13 ديسمبر 2026/);
// English notes + local time (Cairo) + numbered steps, decisions with no sub-heading → agreed
const EN=['Dec 14, 2026','Meeting Dec 14, 2026 at 10:30','','Summary','Weekly sync.','','Decisions','* Keep Friday off','','Suggested next steps','1. [Zina] Write the reel script: two hooks','2) [Maryam] Call back the leads','- Update the price list','','Details','x: y'].join('\n');
r=M.parse(EN);assert.equal(r.held_at,'2026-12-14T08:30:00.000Z','no zone → Cairo');assert.deepEqual(r.steps.map(s=>s.owner+'|'+s.title),['Zina|Write the reel script','Maryam|Call back the leads','|Update the price list']);
assert.deepEqual(r.agreed.map(x=>x.title),['Keep Friday off']);assert.equal(r.pending.length,0);assert.equal(r.title,'Meeting Dec 14, 2026 at 10:30');
// long step with no colon → cut title, full text kept
const long='* [Zina] '+'كلمة '.repeat(60);r=M.parse('الخطوات التالية\n'+long);assert.ok(r.steps[0].title.length<=180);assert.ok(r.steps[0].title.endsWith('…'));assert.ok(r.steps[0].detail.length>180);
// not notes at all
r=M.parse('سلام عليكم\nده مش ملخص');assert.equal(r.steps.length+r.agreed.length+r.pending.length,0);
// dates
assert.equal(M.when('اجتماع في 5 يناير 2027 عند الساعة 9:05 GMT+4'),'2027-01-05T05:05:00.000Z');assert.equal(M.when('بدون تاريخ'),null);
console.log('PASS meetings parser: Arabic export (BOM, CRLF, shadda, [name] title: detail, continuation, agreed / pending, details and closing lines ignored), English with numbered steps, date + zone, doc title, long steps, non-notes.');
