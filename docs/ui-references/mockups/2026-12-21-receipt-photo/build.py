# builds mockup.html (invented data only)
A='../../../../assets/'
css='''
@font-face{font-family:"BigVesta Arabic";src:url("%sfonts/BigVesta-Regular.woff2")}@font-face{font-family:"BigVesta Arabic";font-weight:700;src:url("%sfonts/BigVesta-Bold.woff2")}
@font-face{font-family:"Hiragino Kaku";src:url("%sfonts/Hiragino-W3.woff2")}@font-face{font-family:"Hiragino Kaku";font-weight:700;src:url("%sfonts/Hiragino-W6.woff2")}
*{box-sizing:border-box}body{margin:0;background:var(--calm-canvas);color:var(--calm-ink);font-family:"Hiragino Kaku","BigVesta Arabic",system-ui,Tahoma,sans-serif;font-size:14px;line-height:1.7;padding:24px 16px 48px}
.wrap{max-width:1240px;margin:0 auto;display:grid;gap:16px}h1{margin:0;font-size:20px;color:var(--calm-blue)}.cap{margin:0;font-size:14px;font-weight:700;color:var(--calm-ink-2)}
.grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:24px 16px;align-items:start}.fr{display:grid;gap:8px;min-width:0}
.sh{background:#fff;border-radius:20px;box-shadow:var(--calm-shadow);display:grid;min-width:0}.sh header{display:flex;align-items:center;justify-content:space-between;gap:8px;padding:12px 16px;border-bottom:1px solid var(--calm-line)}
.sh h2{margin:0;font-size:16px;color:var(--calm-blue);min-width:0}.x{width:40px;height:40px;border:0;border-radius:12px;background:var(--calm-sunk);font-size:18px;color:var(--calm-ink);flex:none}
.bd{padding:16px;display:grid;gap:12px;min-width:0}.f{display:grid;gap:4px;font-size:13px;font-weight:700;min-width:0}.f i{color:var(--calm-red);font-style:normal}
.in{min-height:44px;border:1.5px solid var(--calm-line);border-radius:12px;padding:8px 12px;font-size:14px;font-weight:400;background:#fff;display:flex;align-items:center;justify-content:space-between;gap:8px;min-width:0}
.in.ok{border-color:var(--calm-blue);background:var(--calm-blue-tint);font-weight:700}.in.q{border-color:var(--calm-orange);background:var(--calm-orange-tint)}.in.e{border-color:var(--calm-orange);background:#fff;color:var(--calm-ink-2)}
.src{font-size:12px;font-weight:400;color:var(--calm-ink-2);white-space:nowrap}.hint{font-size:12.5px;font-weight:400;color:var(--calm-orange-ink)}
.ph{border:2px dashed var(--calm-ink-4);border-radius:14px;padding:12px;display:flex;flex-wrap:wrap;gap:8px;justify-content:center}
.done{display:flex;align-items:center;gap:12px;border-radius:14px;background:var(--calm-sunk);padding:8px 12px}.th{width:44px;height:56px;border-radius:8px;background:#fff;border:1px solid var(--calm-line);display:grid;gap:3px;padding:6px;align-content:start;flex:none}.th u{height:3px;background:var(--calm-ink-4);border-radius:2px}
.done b{flex:1}.b{min-height:44px;border-radius:12px;border:1px solid var(--calm-line);background:#fff;font:inherit;font-weight:700;padding:0 16px;color:var(--calm-ink)}.b.p{background:var(--calm-blue);color:#fff;border-color:var(--calm-blue)}.b[disabled]{background:var(--calm-line-2);border-color:var(--calm-line-2);color:var(--calm-ink-2)}
.ln{border-radius:14px;padding:10px 12px;font-weight:700}.g{background:var(--c-positive-tint)}.w{background:var(--calm-orange-tint)}.r{background:var(--calm-red-tint)}
.facts{margin:0;display:grid;grid-template-columns:auto 1fr;gap:4px 12px;font-size:13px}.facts dt{color:var(--calm-ink-2)}.facts dd{margin:0;font-weight:700;overflow-wrap:anywhere}
.ch{display:grid;gap:8px}.ch span{border:1.5px solid var(--calm-line);border-radius:12px;padding:8px 12px;font-size:13px;display:grid;overflow-wrap:anywhere}.ch b{font-size:14px}.ch small{color:var(--calm-ink-2);font-size:12.5px}
.ft{display:flex;flex-wrap:wrap;gap:8px;align-items:center}.sp{flex:1}.lk{color:var(--calm-blue);font-weight:700;font-size:13px;text-decoration:underline;text-underline-offset:4px;min-height:40px;display:inline-flex;align-items:center}
.cases{display:grid;gap:8px}.cases div{display:grid;gap:2px;border-radius:14px;padding:10px 12px}.cases small{font-size:12.5px;color:var(--calm-ink-2)}
ol{margin:0;padding-inline-start:20px;display:grid;gap:8px}bdi{white-space:nowrap}.wrapn{white-space:normal;overflow-wrap:anywhere}
.ask{background:#fff;border-radius:20px;box-shadow:var(--calm-shadow);padding:16px;display:grid;gap:8px}.ask{grid-column:span 2;margin-top:36px}@media(max-width:900px){.ask{grid-column:auto;margin-top:0}}.ask h3{margin:0;font-size:16px;color:var(--calm-orange-ink)}
.tag{justify-self:start;background:var(--calm-orange-tint);color:var(--calm-orange-ink);border-radius:999px;padding:2px 12px;font-size:12.5px;font-weight:700}
@media(max-width:900px){.grid{grid-template-columns:minmax(0,1fr)}body{padding:16px 12px 40px}}
'''.replace('%s',A)
REF='<bdi dir="ltr">10203040506</bdi>';OP='<bdi dir="ltr" class="wrapn">70010020030040050060</bdi>'
def sheet(t,b,foot): return f'<section class="sh"><header><h2>{t}</h2><button class="x" aria-label="إغلاق">✕</button></header><div class="bd">{b}<div class="ft">{foot}</div></div></section>'
def f(l,v,c='',s='',h=''): return f'<div class="f"><span>{l}</span><div class="in {c}"><span>{v}</span>'+(f'<span class="src">{s}</span>' if s else '')+'</div>'+(f'<span class="hint">{h}</span>' if h else '')+'</div>'
how='<span class="lk">إزاي؟</span><span class="sp"></span>'
save='<button class="b">رجوع</button><button class="b p">حصّل</button>';nosave='<button class="b">رجوع</button><button class="b p" disabled>حصّل</button>'
meth=f('طريقة السداد <i>*</i>','فيزا');shot='<div class="done"><span class="th"><u></u><u></u><u></u><u></u></span><b>الصورة جاهزة</b><button class="b">صوّر تاني</button></div>'
P='من الصورة';M='من الماكينة';T='تحصيل — مريض تجربة'
facts=lambda t='14:05',d='21/12/2026',n='1000200030',L=OP:f'<dl class="facts"><dt>حالة العملية</dt><dd>عملية ناجحة</dd><dt>الرقم الطويل</dt><dd>{L}</dd><dt>الماكينة</dt><dd><bdi dir="ltr">{n}</bdi></dd><dt>الوقت</dt><dd><bdi dir="ltr">{d} {t}</bdi></dd></dl>'
two=f('رقم العملية <i>*</i>',REF,'ok',P)
F=[('1) قبل التصوير',sheet(T,f('المبلغ المطلوب','300 ج.م')+meth+'<div class="ph"><button class="b p">صوّر إيصال الماكينة</button><button class="b">اختار صورة</button></div>'+f('رقم العملية <i>*</i>','اكتبه، أو صوّر الإيصال','e'),how+nosave)),
('2) الصورة اتقرت',sheet(T,f('المبلغ','300 ج.م','ok',P)+meth+shot+two+facts()+'<div class="ln g">المبلغ مظبوط. راجع الرقم وبعدها «حصّل».</div>',how+save)),
('3) رقم مش واضح في الصورة',sheet(T,f('المبلغ','300 ج.م','ok',P)+meth+shot+f('رقم العملية <i>*</i>','<bdi dir="ltr">102030_0506</bdi>','q','مش واضح','رقم ناقص. اكتبه من الإيصال.')+facts('مش واضح',L='مش واضح')+'<div class="ln w">اكتب الرقم الناقص، أو صوّر تاني.</div>',how+nosave)),
('4) المبلغ مختلف',sheet(T,f('المبلغ المطلوب','300 ج.م')+meth+shot+'<div class="ln r">الإيصال فيه 250 ج.م والمطلوب 300 ج.م. ماينفعش يتسجل كده.</div><div class="ft"><button class="b">صوّر الإيصال الصح</button><button class="b">سجّل 250 بس</button></div>',how+nosave)),
('5) باقي الحالات','<section class="sh"><header><h2>الرسالة اللي بتظهر مكان السطر</h2></header><div class="bd"><div class="cases">'+''.join(f'<div class="{c}"><b>{a}</b><small>{b}</small></div>' for c,a,b in [
 ('r','الإيصال ده متسجل قبل كده','بيقف، لو أي رقم من الرقمين اتسجل قبل كده. ويعرض التاريخ ومين سجّله.'),('r','العملية مش ناجحة','بيقف، لو الحالة أي حاجة غير «عملية ناجحة».'),('r','ده مش إيصال دفع بالكارت','بيقف، لو الخدمة غير «الدفع بالكارت».'),
 ('w','الإيصال من يوم تاني: 20/12/2026','تنبيه، ولازم الموظف يكتب السبب.'),('w','الماكينة ضافت 5 ج.م تكلفة خدمة','تنبيه، والمقارنة بخانة «المبلغ» مش «المبلغ الكلي».'),('w','مقدرتش أقرا الصورة','تنبيه، ويكتب الخانات بإيده زي النهارده.')])+'</div></div></section>'),
('6) لما يدوس «إزاي؟»',sheet('تصوير إيصال الماكينة','<ol><li>صوّر الإيصال الورق، أو شاشة «معلومات الايصال» على الماكينة. الاتنين ينفعوا.</li><li>الصورة بتتقري على جهازك، ومش بتتبعت لأي شركة برّه.</li><li>راجع المبلغ ورقم العملية بعينك. اللي مش واضح بيبقى برتقالي وتكتبه بإيدك.</li><li>لو رقم الكارت ظاهر على الورق، غطّيه قبل التصوير. السيستم مش بيقراه ومش بيسجله.</li><li><b>الصورة مش إثبات إن الفلوس وصلت.</b> الإثبات هو مطابقة كشف الماكينة في الحسابات.</li></ol>','<span class="sp"></span><button class="b p">تمام</button>'))]
fut='<div class="grid"><div class="fr"><span class="tag">بعد تفعيل فوري</span>'+sheet(T,f('المبلغ','300 ج.م','ok',M)+meth+f('رقم العملية <i>*</i>',REF,'ok',M)+facts()+'<div class="ln g">الماكينة أكدت الدفع.</div>',how+save)+'</div>'
ask='''<section class="ask"><h3>محتاجين قرارك في حاجة واحدة</h3><p style="margin:0"><b>الصورة تتحفظ ولا لأ؟</b> النهارده صورة الإيصال إجبارية وبتتحفظ مع التحصيل (قرارك <bdi dir="ltr">2026-11-19</bdi>). تفضل كده، ولا تتقري وتتمسح؟</p><p style="margin:0;color:var(--calm-ink-2)">إيصال الماكينة فيه رقمين، وهنسجل الاتنين: «الرقم المرجعي» في خانة رقم العملية، و«رقم العملية» الطويل تحته في التفاصيل. أول كشف من فوري هيأكد أنهي فيهم بيظهر عندهم.</p></section>'''
open('mockup.html','w').write('<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>تصور — تصوير إيصال الماكينة</title><link rel="stylesheet" href="'+A+'css/styles.css"><link rel="stylesheet" href="'+A+'css/swnw-calm.css"><style>'+css+'</style></head><body class="calm"><main class="wrap"><h1>تصوير إيصال الفيزا وملء خانات الدفع — تصور ببيانات تجربة</h1><div class="grid">'+''.join(f'<div class="fr"><p class="cap">{a}</p>{b}</div>' for a,b in F)+'</div>'+fut+ask+'</div></main></body></html>')
