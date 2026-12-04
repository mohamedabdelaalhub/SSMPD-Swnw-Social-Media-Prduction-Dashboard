# -*- coding: utf-8 -*-
# Generates the inpatient mockups (screens + printed invoice) as static HTML.
import os
R = "/home/user/SSMPD-Swnw-Social-Media-Prduction-Dashboard"
OUT = os.path.dirname(os.path.abspath(__file__))
F = f"file://{R}/assets/fonts"

def m(x):  # money, English digits
    return f"{x:,.2f}"

# ---------------- sample case (one source for screen + invoice) ----------------
# group: (name, discount% of the contract for that group)
GROUPS = [
    ("الإقامة", 30), ("المستلزمات الطبية", 0), ("الكشف", 20), ("أتعاب الأطباء", 20), ("الأجهزة الطبية", 0),
    ("المعمل", 45), ("الرعاية الطبية", 30), ("غرفة العمليات", 30), ("العمليات — عظام", 0), ("الأدوية", 0),
    ("الأشعة", 45), ("الدمغة", 0), ("رسوم الخدمة", 0),
]
COPAY = 10  # patient copay % of the net after the contract discount
L = []  # (group, name, date, qty, price, auto_tag)
def add(g, n, d, q, p, tag=""): L.append((g, n, d, q, p, tag))
for d in ("25/06", "26/06", "27/06"):
    add("الإقامة", "غرفة مفردة — درجة أولى", d, 1, 2300, "تلقائي")
    add("المستلزمات الطبية", "المبلغ الثابت — الإقامة الداخلية", d, 1, 250, "تلقائي")
    add("الرعاية الطبية", "رعاية طبية — القسم الداخلي", d, 1, 580, "تلقائي")
add("المستلزمات الطبية", "المبلغ الثابت — العمليات", "27/06", 1, 850, "تلقائي")
add("المستلزمات الطبية", "سرنجة 10 مل (زيادة عن المبلغ الثابت)", "26/06", 6, 8.20, "صرف")
add("المستلزمات الطبية", "كانيولا 20 (زيادة عن المبلغ الثابت)", "27/06", 2, 22, "صرف")
add("المستلزمات الطبية", "شريحة تثبيت جانبية للشظية (خارج الباقة)", "27/06", 1, 7650, "صرف")
add("المستلزمات الطبية", "مسمار قفل 3.5 مم (خارج الباقة)", "27/06", 3, 1071.60, "صرف")
add("الكشف", "كشف طوارئ", "25/06", 1, 720, "")
add("أتعاب الأطباء", "الجراح — تثبيت كسور بالشرائح (مهارة) 100%", "27/06", 1, 15000, "عملية")
add("أتعاب الأطباء", "مساعد الجراح 15% — العملية الأولى", "27/06", 1, 2250, "عملية")
add("أتعاب الأطباء", "التخدير 25% — العملية الأولى", "27/06", 1, 3750, "عملية")
add("أتعاب الأطباء", "الجراح — جهاز تثبيت خارجي (كبرى) 50%", "27/06", 1, 5000, "عملية")
add("أتعاب الأطباء", "مساعد الجراح 15% — العملية الثانية 50%", "27/06", 1, 750, "عملية")
add("أتعاب الأطباء", "التخدير 25% — العملية الثانية 50%", "27/06", 1, 1250, "عملية")
add("الأجهزة الطبية", "جهاز أشعة بالعمليات — لكل ربع ساعة", "27/06", 4, 410, "")
add("الأجهزة الطبية", "مونيتور — لكل ساعة", "27/06", 6, 190, "")
add("المعمل", "صورة دم كاملة", "25/06", 1, 420, "طلب")
add("المعمل", "وظائف كلى (كرياتينين + يوريا)", "25/06", 1, 380, "طلب")
add("المعمل", "سكر عشوائي بالجلوكوميتر", "26/06", 4, 70, "طلب")
add("غرفة العمليات", "فتح غرفة العمليات — فئة مهارة", "27/06", 1, 3125, "عملية")
add("العمليات — عظام", "تثبيت كسور العظام بالشرائح والمسامير", "27/06", 1, 0, "عملية")
add("العمليات — عظام", "تركيب جهاز تثبيت خارجي", "27/06", 1, 0, "عملية")
add("الأدوية", "باراسيتامول 1 جم محلول وريدي", "25/06", 3, 34, "صرف")
add("الأدوية", "محلول ملح 0.9% 500 مل", "26/06", 5, 15, "صرف")
add("الأدوية", "سيفترياكسون 1 جم فيال", "27/06", 2, 25, "صرف")
add("الأشعة", "أشعة عادية — مفصل الكاحل", "25/06", 1, 360, "طلب")
add("الأشعة", "أشعة مقطعية — الكاحل", "25/06", 1, 1080, "طلب")
add("الدمغة", "دمغة طبية", "27/06", 1, 50, "")
gross = {g: 0.0 for g, _ in GROUPS}
for g, n, d, q, p, t in L: gross[g] += q * p
svc_base = sum(v for g, v in gross.items() if g not in ("الأدوية", "الدمغة", "رسوم الخدمة"))
svc = round(svc_base * 0.15, 2)
add("رسوم الخدمة", "رسوم خدمة 15% (على كل البنود ما عدا الأدوية)", "28/06", 1, svc, "تلقائي")
gross["رسوم الخدمة"] = svc
DISC = dict(GROUPS)
rows = []  # per group: gross, contract discount, net, patient, sponsor
for g, _ in GROUPS:
    G = round(gross[g], 2); D = round(G * DISC[g] / 100, 2); N = round(G - D, 2); P = round(N * COPAY / 100, 2); S = round(N - P, 2)
    rows.append((g, G, D, N, P, S))
T = [round(sum(r[i] for r in rows), 2) for i in range(1, 6)]
APPROVAL = 95000.0
DEPOSIT = 2000.0

# ---------------- shared screen CSS ----------------
CSS = f"""
@font-face{{font-family:"BigVesta Arabic";src:url("{F}/BigVesta-Regular.woff2") format("woff2");font-weight:400}}
@font-face{{font-family:"BigVesta Arabic";src:url("{F}/BigVesta-Bold.woff2") format("woff2");font-weight:700}}
@font-face{{font-family:"Hiragino Kaku";src:url("{F}/Hiragino-W3.woff2") format("woff2");font-weight:400}}
@font-face{{font-family:"Hiragino Kaku";src:url("{F}/Hiragino-W6.woff2") format("woff2");font-weight:700}}
:root{{--brand:#0F369D;--accent:#F15A22;--ink:#16212E;--pos:#00B0BD;--neg:#D0402A;--soon:#FF8800;--old:#525B6F;--none:#F1F4F8;--line:#E4E9F2;--muted:#5b6b82;--gap:16px}}
*{{box-sizing:border-box}}
body{{margin:0;background:#F4F7FD;font-family:"Hiragino Kaku","BigVesta Arabic",system-ui,Tahoma,sans-serif;color:var(--ink);line-height:1.6;font-variant-numeric:tabular-nums}}
.wrap{{max-width:1320px;margin:0 auto;padding:var(--gap);display:grid;gap:var(--gap)}}
.ltr{{direction:ltr;unicode-bidi:isolate}}
.top{{display:flex;align-items:center;gap:12px;flex-wrap:wrap}}
.back{{border:1px solid var(--line);background:#fff;border-radius:10px;min-width:44px;height:44px;font-size:20px;color:var(--ink);font-family:inherit}}
.ttl{{display:grid;gap:0;min-width:0;flex:1}}.ttl small{{color:var(--muted);font-size:13px}}.ttl h1{{margin:0;font-size:24px;color:var(--brand);line-height:1.3}}
.btn{{border:1px solid var(--line);background:#fff;border-radius:10px;padding:9px 16px;min-height:44px;font:inherit;font-size:14px;color:var(--ink);white-space:nowrap}}
.btn.pri{{background:var(--accent);border-color:var(--accent);color:#fff;font-weight:700}}
.btn.blue{{background:var(--brand);border-color:var(--brand);color:#fff}}
.card{{background:#fff;border:1px solid var(--line);border-radius:16px;padding:16px;min-width:0;display:grid;gap:12px;align-content:start}}
.card h3{{margin:0;font-size:16px;display:flex;gap:8px;align-items:center;flex-wrap:wrap}}.card h3 .c{{color:var(--muted);font-weight:400;font-size:13px}}
.kpis{{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:var(--gap)}}
.kpi{{background:#fff;border:1px solid var(--line);border-radius:16px;padding:14px 16px;display:grid;gap:2px;min-width:0}}
.kpi small{{color:var(--muted);font-size:13px}}.kpi b{{font-size:26px;line-height:1.25}}.kpi i{{font-style:normal;font-size:12.5px;color:var(--muted)}}
.kpi.hero{{background:linear-gradient(120deg,#0F369D,#1c4fc7);border-color:transparent;color:#fff}}.kpi.hero small,.kpi.hero i{{color:#dfe7ff}}
.bar{{height:8px;border-radius:99px;background:var(--none);overflow:hidden}}.bar span{{display:block;height:100%;border-radius:99px;background:var(--pos)}}
.kpi.hero .bar{{background:rgba(255,255,255,.25)}}.kpi.hero .bar span{{background:#fff}}
.pills{{display:flex;gap:8px;flex-wrap:wrap}}.pill{{border:1px solid var(--line);background:#fff;border-radius:99px;padding:6px 14px;font-size:13.5px;white-space:nowrap}}.pill.on{{background:var(--ink);color:#fff;border-color:var(--ink)}}.pill b{{margin-inline-start:4px}}
.chip{{display:inline-block;border-radius:99px;padding:1px 10px;font-size:12px;white-space:nowrap;background:var(--none);color:var(--old)}}
.c-busy{{background:#E7EDFB;color:var(--brand)}}.c-free{{background:#E0F6F8;color:#007a83}}.c-clean{{background:#FFF1E0;color:#9a5200}}.c-res{{background:#EEE9FB;color:#5b3fb0}}.c-day{{background:#E0F6F8;color:#007a83;border:1px dashed #00B0BD}}
.c-ins{{background:#E7EDFB;color:var(--brand)}}.c-cash{{background:#E0F6F8;color:#007a83}}.c-pvt{{background:#FDEBE4;color:#b23c10}}.c-warn{{background:#FDEBE4;color:var(--neg)}}.c-auto{{background:var(--none);color:var(--old)}}
input.search{{font:inherit;font-size:15px;padding:10px 12px;border:1px solid var(--line);border-radius:12px;width:100%;min-width:0;background:#fff}}
.note{{font-size:12.5px;color:#7a4300;background:#FFF3E0;border-radius:10px;padding:8px 12px}}
.cap{{font-size:13px;color:var(--muted);margin:0}}
@media(max-width:1100px){{.kpis{{grid-template-columns:repeat(2,minmax(0,1fr))}}}}
@media(max-width:600px){{:root{{--gap:12px}}.ttl h1{{font-size:20px}}.kpi b{{font-size:22px}}.card{{padding:12px}}}}
"""

def page(title, body, extra=""):
    return f'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>{title}</title><style>{CSS}{extra}</style></head><body>{body}</body></html>'

# ---------------- 1) bed board ----------------
DEPTS = [
    ("الإقامة الداخلية", "W", 16), ("الرعاية المتوسطة", "IM", 10), ("الرعاية المركزة", "ICU", 8),
    ("الحضانات", "N", 10), ("الطوارئ", "ER", 4), ("العمليات والإفاقة", "OR", 4),
]
PAT = [("كريمة صبحي", "تأمين", "c-ins", "اليوم 3", 62), ("محمود عادل", "كاش", "c-cash", "اليوم 2", 0), ("سارة فتحي", "حالة خاصة", "c-pvt", "اليوم 1", 0),
       ("حسن إبراهيم", "تأمين", "c-ins", "اليوم 5", 84), ("منى سامي", "جهة متعاقدة", "c-ins", "اليوم 2", 41), ("يوسف كامل", "كاش", "c-cash", "اليوم 4", 0)]
STATES = ["busy", "busy", "free", "busy", "clean", "busy", "res", "busy", "busy", "free"]
SL = {"busy": ("مشغول", "c-busy"), "free": ("فاضي", "c-free"), "clean": ("تحت التنظيف", "c-clean"), "res": ("محجوز", "c-res")}
EXTRA_BOARD = """
.depts{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:var(--gap);align-items:stretch}
.beds{display:grid;grid-template-columns:repeat(auto-fill,minmax(132px,1fr));gap:8px}
.bed{border:1px solid var(--line);border-inline-start:4px solid var(--brand);border-radius:10px;padding:8px 10px;display:grid;gap:2px;min-width:0;font-size:13px}
.bed.free{border-inline-start-color:var(--pos)}.bed.clean{border-inline-start-color:var(--soon)}.bed.res{border-inline-start-color:#7b5fd0}
.bed .h{display:flex;justify-content:space-between;gap:6px;align-items:center}.bed .h b{direction:ltr}
.bed .p{font-weight:700;overflow-wrap:anywhere}.bed .s{color:var(--muted);font-size:12px;display:flex;gap:6px;flex-wrap:wrap;align-items:center}
.bed.warn{box-shadow:inset 0 0 0 1px var(--neg)}
.legend{display:flex;gap:12px;flex-wrap:wrap;font-size:12.5px;color:var(--muted)}
@media(max-width:1100px){.depts{grid-template-columns:repeat(2,minmax(0,1fr))}}
@media(max-width:600px){.depts{grid-template-columns:1fr}.beds{grid-template-columns:repeat(2,minmax(0,1fr))}}
"""
def board():
    cards = []; k = 0; tot = busy = 0
    for name, code, n in DEPTS:
        beds = []; b_busy = 0
        for i in range(1, n + 1):
            st = STATES[(i + len(code)) % len(STATES)]
            if code == "OR": st = ["busy", "free", "busy", "free"][i - 1]
            label = f"{code}-{i:02d}" if code != "OR" else (["غرفة 1", "غرفة 2", "إفاقة 1", "إفاقة 2"][i - 1])
            if code == "N" and i <= 2: label = f"N-{i:02d} كبسولة"
            txt, cls = SL[st]; tot += 1
            if st == "busy":
                busy += 1; b_busy += 1; pn, pay, pc, day, used = PAT[k % len(PAT)]; k += 1
                warn = used >= 80
                extra = f'<span class="chip c-warn">الموافقة {used}%</span>' if warn else (f'<span>الموافقة {used}%</span>' if used else "")
                if code == "OR": pn, day = "عملية جارية", "بدأت 10:40"
                beds.append(f'<div class="bed{" warn" if warn else ""}"><div class="h"><b>{label}</b><span class="chip {cls}">{txt}</span></div><div class="p">{pn}</div><div class="s"><span class="chip {pc}">{pay}</span><span>{day}</span>{extra}</div></div>')
            else:
                fk = (i + len(code)) % 2
                if st == "free" and fk == 0:
                    hint = 'فاضي لحد 20:00<br><span class="s">دخول متوقع 21:00 · <span class="chip c-day">متاح لنهارية</span></span>'
                elif st == "free":
                    hint = 'مفيش دخول متوقع<br><span class="s"><span class="chip c-day">متاح لأي حالة</span></span>'
                elif st == "res":
                    hint = 'محجوز من 10:30<br><span class="s">وصول متوقع 14:00 · بيتلغي 16:00 لو ماوصلش</span>'
                else:
                    hint = 'من 09:15 · يخلص 10:15'
                beds.append(f'<div class="bed {st}"><div class="h"><b>{label}</b><span class="chip {cls}">{txt}</span></div><div class="p" style="color:var(--muted);font-weight:400">{hint}</div></div>')
        cards.append(f'<section class="card"><h3>{name} <span class="c">{b_busy} من {n} مشغول</span></h3><div class="beds">{"".join(beds)}</div></section>')
    occ = round(busy * 100 / tot)
    body = f"""<div class="wrap">
<div class="top"><button class="back" title="رجوع">→</button><div class="ttl"><small>خدمات الإقامة الداخلية</small><h1>لوحة الأسرّة</h1></div>
<button class="btn">التقارير</button><button class="btn pri">+ دخول جديد</button></div>
<div class="kpis">
<div class="kpi hero"><small>الإشغال دلوقتي</small><b>{occ}%</b><div class="bar"><span style="width:{occ}%"></span></div><i>{busy} سرير مشغول من {tot}</i></div>
<div class="kpi"><small>دخول النهارده</small><b>5</b><i>2 من الطوارئ · 3 عمليات مجدولة</i></div>
<div class="kpi"><small>خروج متوقع النهارده</small><b>4</b><i>1 مستني مراجعة الحسابات</i></div>
<div class="kpi"><small>موافقات قربت تخلص</small><b style="color:var(--neg)">2</b><i>استهلكت 80% أو أكتر</i></div>
</div>
<section class="card"><div class="top"><div style="flex:1;min-width:220px"><input class="search" type="search" placeholder="دوّر باسم المريض أو رقم الحالة أو رقم السرير…"></div></div>
<div class="pills"><span class="pill on">الكل<b>{tot}</b></span><span class="pill">فاضي<b>10</b></span><span class="pill">مشغول<b>{busy}</b></span><span class="pill">تحت التنظيف<b>6</b></span><span class="pill">محجوز<b>6</b></span><span class="pill">موافقة قربت تخلص<b>2</b></span></div>
<div class="legend"><span><span class="chip c-busy">مشغول</span></span><span><span class="chip c-free">فاضي</span></span><span><span class="chip c-clean">تحت التنظيف</span></span><span><span class="chip c-res">محجوز</span></span><span><span class="chip c-day">متاح لنهارية</span> = فاضي دلوقتي وعليه دخول متوقع بعدين</span><span>السرير بإطار أحمر = موافقة الجهة استهلكت 80% أو أكتر</span></div></section>
<div class="depts">{"".join(cards)}</div>
<p class="cap">الضغط على سرير مشغول بيفتح «ملف الحالة». الضغط على سرير فاضي بيفتح «دخول جديد» على السرير ده. بيانات تجريبية.</p>
</div>"""
    return page("لوحة الأسرّة — تصور", body, EXTRA_BOARD)

# ---------------- 2) case file (open account) ----------------
EXTRA_CASE = """
.head{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:4px 16px;font-size:14px}
.head div span{color:var(--muted)}
.main{display:grid;grid-template-columns:minmax(0,2fr) minmax(0,1fr);gap:var(--gap);align-items:stretch}
.side{align-content:start}
.side{display:grid;gap:var(--gap)}
.add{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:8px}
.quick{display:flex;gap:8px;flex-wrap:wrap}
.grp{border:1px solid var(--line);border-radius:12px;overflow:hidden}
.grp>header{display:flex;gap:8px;align-items:center;padding:8px 12px;background:#F7F9FD;font-weight:700;font-size:14px;flex-wrap:wrap}
.grp>header .sum{margin-inline-start:auto;direction:ltr}
.ln{display:grid;grid-template-columns:52px minmax(0,1fr) 44px 92px 104px;gap:8px;align-items:center;padding:7px 12px;border-top:1px solid var(--line);font-size:13.5px}
.ln .n{overflow-wrap:anywhere}.ln .v{direction:ltr;text-align:left}
.ln.hd{color:var(--muted);font-size:12px;background:#fff}
.kv{display:flex;justify-content:space-between;gap:8px;font-size:14px;padding:4px 0;border-bottom:1px dashed var(--line)}.kv:last-child{border-bottom:0}
.kv b{direction:ltr}.kv.big{font-size:17px;font-weight:700;color:var(--brand)}
.op{display:grid;gap:6px;font-size:13.5px}
.op .r{display:flex;justify-content:space-between;gap:8px}.op .r b{direction:ltr}
.more{color:var(--brand);font-size:13px}
@media(max-width:1100px){.main{grid-template-columns:1fr}.head{grid-template-columns:repeat(2,minmax(0,1fr))}}
@media(max-width:600px){.head{grid-template-columns:1fr}.ln{grid-template-columns:46px minmax(0,1fr) 36px 86px;font-size:13px}.ln .pr{display:none}.add{grid-template-columns:1fr}}
"""
def case():
    used = T[4]  # sponsor share so far
    pct = round(used * 100 / APPROVAL)
    grp_html = []
    for g, G, D, N, P, S in rows:
        items = [x for x in L if x[0] == g]
        lines = []
        for _, n, d, q, p, t in items[:4]:
            tag = f'<span class="chip c-auto">{t}</span> ' if t else ""
            lines.append(f'<div class="ln"><span class="ltr">{d}</span><span class="n">{tag}{n}</span><span>{q}</span><span class="v pr">{m(p)}</span><span class="v">{m(q*p)}</span></div>')
        more = f'<div class="ln"><span></span><span class="more">+ {len(items)-4} بنود تانية…</span><span></span><span class="pr"></span><span></span></div>' if len(items) > 4 else ""
        grp_html.append(f'<div class="grp"><header><span>{g}</span><span class="chip">{len(items)} بند</span><span class="sum">{m(G)}</span></header>'
                        f'<div class="ln hd"><span>التاريخ</span><span>البند</span><span>كمية</span><span class="pr">السعر</span><span>الإجمالي</span></div>{"".join(lines)}{more}</div>')
    body = f"""<div class="wrap">
<div class="top"><button class="back" title="رجوع للوحة الأسرّة">→</button><div class="ttl"><small>خدمات الإقامة الداخلية ← لوحة الأسرّة</small><h1>ملف الحالة — كريمة صبحي</h1></div>
<span class="chip c-busy" style="font-size:13px">الحساب مفتوح</span><button class="btn">فاتورة مرحلية</button><button class="btn blue">طلب مراجعة الخروج</button></div>
<section class="card"><div class="head">
<div><span>رقم الحالة: </span><b class="ltr">IP-2026-000214</b></div><div><span>السرير: </span><b class="ltr">W-07</b> · غرفة مفردة درجة أولى</div><div><span>الدخول: </span><span class="ltr">25/06 19:54</span> · اليوم 3</div><div><span>نوع الحالة: </span><span class="chip c-ins">حالة مستشفى</span></div>
<div><span>الجهة: </span>شركة تأمين تجريبية · خصم حسب المجموعة</div><div><span>تحمّل المريض: </span>{COPAY}%</div><div><span>الطبيب المعالج: </span>د. أحمد رمزي — عظام</div><div><span>رقم الموافقة: </span><b class="ltr">AUTH-58841</b></div>
</div></section>
<div class="kpis">
<div class="kpi hero"><small>المستهلك من الموافقة</small><b>{pct}%</b><div class="bar"><span style="width:{pct}%"></span></div><i>{m(used)} من {m(APPROVAL)}</i></div>
<div class="kpi"><small>إجمالي الحساب</small><b class="ltr">{m(T[0])}</b><i>قبل خصم الجهة</i></div>
<div class="kpi"><small>على المريض</small><b class="ltr">{m(T[3])}</b><i>اتدفع تأمين نقدي {m(DEPOSIT)}</i></div>
<div class="kpi"><small>المتبقي على المريض</small><b class="ltr" style="color:var(--neg)">{m(T[3]-DEPOSIT)}</b><i>يتحصّل قبل إذن الخروج</i></div>
</div>
<div class="main">
<section class="card"><h3>بنود الحساب <span class="c">{len(L)} بند في 13 مجموعة</span></h3>
<div class="add"><input class="search" type="search" placeholder="ضيف خدمة: اكتب اسم الخدمة أو الكود (تحليل، أشعة، جهاز، كشف…)"><button class="btn pri">إضافة</button></div>
<div class="quick"><button class="btn">+ عملية</button><button class="btn">+ صرف دواء/مستلزم</button><button class="btn">+ طلب معمل</button><button class="btn">+ طلب أشعة</button><button class="btn">+ جهاز بالوقت</button><button class="btn">+ منظار مؤجّر</button></div>
<div class="note">البنود اللي عليها «تلقائي» بتنزل لوحدها كل يوم (الإقامة، المبلغ الثابت، الرعاية) ورسوم الخدمة بتتحسب لوحدها. «صرف» = جاي من المخزن، و«طلب» = جاي من المعمل/الأشعة لما يتنفذ.</div>
{"".join(grp_html)}
</section>
<div class="side">
<section class="card"><h3>العمليات <span class="c">نفس الجلسة 27/06</span></h3>
<div class="op"><div class="r"><span>1) تثبيت كسور بالشرائح <span class="chip">مهارة</span></span><span class="chip c-busy">100%</span></div>
<div class="r"><span>الجراح + المساعد 15% + التخدير 25%</span><b>21,000.00</b></div>
<div class="r"><span>2) جهاز تثبيت خارجي <span class="chip">كبرى</span></span><span class="chip c-clean">50%</span></div>
<div class="r"><span>الجراح + المساعد + التخدير (بعد 50%)</span><b>7,000.00</b></div>
<div class="r" style="color:var(--muted)"><span>الأوضة والمبلغ الثابت مرة واحدة للجلسة</span><b>3,975.00</b></div></div></section>
<section class="card"><h3>تقسيم الحساب</h3>
<div class="kv"><span>الإجمالي</span><b>{m(T[0])}</b></div><div class="kv"><span>خصم الجهة</span><b>{m(T[1])}</b></div><div class="kv"><span>الصافي</span><b>{m(T[2])}</b></div>
<div class="kv big"><span>على الجهة</span><b>{m(T[4])}</b></div><div class="kv"><span>على المريض</span><b>{m(T[3])}</b></div></section>
<section class="card"><h3>الموافقات</h3>
<div class="kv"><span>موافقة الدخول <span class="chip c-free">معتمدة</span></span><b>{m(APPROVAL)}</b></div>
<div class="kv"><span>أيام الإقامة المعتمدة</span><b>4</b></div>
<div class="kv"><span>شريحة + مسامير <span class="chip c-clean">مستنية الجهة</span></span><b>10,864.80</b></div>
<button class="btn">+ طلب تمديد أو موافقة إضافية</button></section>
</div></div>
<p class="cap">بيانات تجريبية. أسعار الإقامة والرعاية والمعمل والأشعة مؤقتة لحد ما توصل قايمة أسعار المستشفى. الأتعاب من جدول الفئات (نسخة 4).</p>
</div>"""
    return page("ملف الحالة — تصور", body, EXTRA_CASE)

# ---------------- 3) add-operation sheet ----------------
EXTRA_OP = """
.overlay{background:rgba(22,33,46,.45);min-height:100vh;padding:var(--gap);display:grid;place-items:start center}
.sheet{background:#fff;border-radius:16px;width:100%;max-width:760px;padding:16px;display:grid;gap:12px;box-shadow:0 14px 40px rgba(22,33,46,.25)}
.sheet header{display:flex;gap:8px;align-items:center}.sheet h2{margin:0;font-size:19px;color:var(--brand);flex:1}
.res{border:1px solid var(--line);border-radius:12px;overflow:hidden}
.res div{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:8px;padding:8px 12px;border-top:1px solid var(--line);font-size:14px;align-items:center}
.res div:first-child{border-top:0}.res div.on{background:#EEF3FF}
.res b.ltr{direction:ltr}
.f{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px 12px}
.f label{display:grid;gap:4px;font-size:13px;color:var(--muted)}
.f .in{border:1px solid var(--line);border-radius:10px;padding:9px 10px;color:var(--ink);font-size:14px;background:#fff}
.calc{border:1px solid var(--line);border-radius:12px;overflow:hidden;font-size:13.5px}
.calc .r{display:grid;grid-template-columns:minmax(0,1fr) 90px 90px 90px;gap:8px;padding:7px 12px;border-top:1px solid var(--line);align-items:center}
.calc .r:first-child{border-top:0;background:#F7F9FD;color:var(--muted);font-size:12px}
.calc .r span:not(:first-child){direction:ltr;text-align:left}
.calc .t{font-weight:700;color:var(--brand)}
.act{display:flex;gap:8px;flex-wrap:wrap}
@media(max-width:600px){.f{grid-template-columns:1fr}.calc .r{grid-template-columns:minmax(0,1fr) 70px 70px 74px;font-size:12.5px;padding:7px 8px}.res div{grid-template-columns:minmax(0,1fr) auto}}
"""
def op_sheet():
    body = """<div class="overlay"><div class="sheet">
<header><h2>إضافة عملية — كريمة صبحي (IP-2026-000214)</h2><button class="back" title="قفل">✕</button></header>
<input class="search" type="search" value="تثبيت" placeholder="دوّر باسم العملية أو التخصص…">
<div class="res">
<div class="on"><span>تثبيت كسور العظام باستخدام الشرائح والمسامير — عظام</span><span class="chip c-busy">مهارة</span></div>
<div><span>تركيب جهاز تثبيت خارجي — عظام</span><span class="chip c-busy">كبرى</span></div>
<div><span>تثبيت كسور للعمود الفقري — عظام</span><span class="chip c-busy">مهارة</span></div>
<div><span>تثبيت داخلي العظام بواسطة أسلاك وير — عظام</span><span class="chip c-busy">كبرى</span></div>
</div>
<div class="f">
<label>الجراح<span class="in">د. أحمد رمزي — عظام</span></label><label>مساعد الجراح<span class="in">د. عبدالرحمن محمد</span></label>
<label>طبيب التخدير<span class="in">د. هشام يسري</span></label><label>الجلسة<span class="in">نفس جلسة العملية الأولى (27/06 — غرفة 1)</span></label>
</div>
<div class="note">دي العملية التانية في نفس الجلسة، فالأتعاب بتتحسب 50% لوحدها. العملية التالتة وما بعدها 25%. الأوضة والمبلغ الثابت مش بيتكرروا.</div>
<div class="calc">
<div class="r"><span>البند</span><span>سعر الفئة</span><span>النسبة</span><span>على الحساب</span></div>
<div class="r"><span>الجراح (كبرى)</span><span>10,000.00</span><span>50%</span><span>5,000.00</span></div>
<div class="r"><span>المساعد 15%</span><span>1,500.00</span><span>50%</span><span>750.00</span></div>
<div class="r"><span>التخدير 25%</span><span>2,500.00</span><span>50%</span><span>1,250.00</span></div>
<div class="r t"><span>إجمالي الأتعاب</span><span></span><span></span><span>7,000.00</span></div>
</div>
<div class="act"><button class="btn pri">إضافة العملية للحساب</button><button class="btn">إلغاء</button></div>
</div></div>"""
    return page("إضافة عملية — تصور", body, EXTRA_OP)

# ---------------- 4) printed invoice (A4, letterhead, فصحى) ----------------
INV = f"""
@font-face{{font-family:'BigVesta Arabic';src:url('{F}/BigVesta-Regular.woff2') format('woff2')}}
@font-face{{font-family:'BigVesta Arabic';font-weight:700;src:url('{F}/BigVesta-Bold.woff2') format('woff2')}}
@page{{size:A4;margin:0}}
html,body{{margin:0;background:#e9edf5;direction:rtl;font-family:'BigVesta Arabic',Tahoma,sans-serif;color:#16212E;font-variant-numeric:tabular-nums}}
.pg{{position:relative;width:210mm;height:297mm;overflow:hidden;background:#fff;margin:0 auto 10mm}}
.bg{{position:absolute;inset:0;width:100%;height:100%}}
.bd{{position:absolute;top:44mm;bottom:52mm;right:16mm;left:16mm;font-size:12px;line-height:1.5}}
.ttl{{display:flex;justify-content:space-between;align-items:flex-end;border-bottom:2px solid #0F369D;padding-bottom:5px;margin-bottom:7px}}
.ttl h2{{margin:0;color:#0F369D;font-size:21px}}.ttl small{{display:block;color:#5b6577;font-size:11.5px}}
.no{{font-size:11.5px;color:#3B4658;text-align:left}}.no b{{display:block;font-size:16px;color:#F15A22;direction:ltr}}
.meta{{display:grid;grid-template-columns:1fr 1fr 1fr;gap:2px 12px;margin:0 0 8px;padding:7px 10px;background:#f4f6fb;border-radius:8px;font-size:11.5px}}
.meta div span{{color:#5b6577}}
table{{width:100%;border-collapse:collapse;font-size:11px;margin-bottom:7px}}
th,td{{border:1px solid #c7d0e6;padding:3px 4px;text-align:center}}
th{{background:#0F369D;color:#fff;font-weight:700}}td.n{{text-align:right}}
.tot td{{font-weight:700;background:#f4f6fb}}.gh td{{background:#eef2fb;font-weight:700;text-align:right;color:#0F369D}}
.sum{{display:grid;grid-template-columns:1fr 1fr;gap:10px;align-items:start}}
.box{{border:1px solid #c7d0e6;border-radius:8px;padding:5px 10px}}
.box h4{{margin:0 0 3px;color:#0F369D;font-size:12.5px}}
.kv{{display:flex;justify-content:space-between;padding:2px 0;border-bottom:1px dashed #dde3f0}}.kv:last-child{{border-bottom:0}}
.kv.big{{font-size:14px;font-weight:700;color:#0F369D}}.kv.due{{color:#D0402A;font-weight:700}}
.ltr{{direction:ltr;unicode-bidi:isolate}}
.words{{font-size:11px;color:#3B4658;margin-top:3px}}
.sig{{display:grid;grid-template-columns:repeat(3,1fr);gap:16px;margin-top:10px;font-size:12px}}.sig div{{height:80px;padding:4px 8px;display:flex;flex-direction:column;justify-content:space-between;text-align:center;color:#3B4658}}.sig div b{{color:#0F369D}}.sig div i{{font-style:normal;font-size:11px;color:#8a94a6;border-top:1px solid #c7d0e6;padding-top:4px}}
.note{{font-size:10.5px;color:#5b6577;margin-top:6px}}
@media print{{html,body{{background:#fff}}.pg{{margin:0}}}}
"""
def invoice():
    LH = f"file://{R}/assets/img/swnw-official-letterhead.png"
    head = f"""<div class="meta">
<div><span>المريض:</span> كريمة صبحي مرسي</div><div><span>رقم الملف:</span> <span class="ltr">P-2026-000318</span></div><div><span>رقم الحالة:</span> <span class="ltr">IP-2026-000214</span></div>
<div><span>النشاط:</span> مستشفى زمزم</div><div><span>نوع الحالة:</span> حالة مستشفى — إقامة داخلية</div><div><span>القسم:</span> العظام · سرير <span class="ltr">W-07</span></div><div><span>الطبيب المعالج:</span> د. أحمد رمزي</div>
<div><span>جهة التعاقد:</span> شركة تأمين تجريبية</div><div><span>رقم الموافقة:</span> <span class="ltr">AUTH-58841</span></div><div><span>نسبة تحمّل المريض:</span> {COPAY}٪</div>
<div><span>الدخول:</span> <span class="ltr">25/06/2026 19:54</span></div><div><span>الخروج:</span> <span class="ltr">28/06/2026 12:10</span></div><div><span>مدة الإقامة:</span> 3 ليالٍ</div><div></div><div></div></div>"""
    srows = "".join(f'<tr><td>{i}</td><td class="n">{g}</td><td>{m(G)}</td><td>{m(D)}</td><td>{m(N)}</td><td>{m(P)}</td><td>{m(S)}</td></tr>' for i, (g, G, D, N, P, S) in enumerate(rows, 1))
    p1 = f"""<section class="pg"><img class="bg" src="{LH}" alt=""><div class="bd">
<div class="ttl"><div><h2>فاتورة إقامة داخلية</h2><small>ملخص الحساب حسب المجموعات — الصفحة 1 من 3</small></div><div class="no">رقم الفاتورة<b>IPV-2026-000214</b></div></div>
{head}
<table><tr><th>م</th><th>المجموعة</th><th>الإجمالي</th><th>خصم الجهة</th><th>الصافي</th><th>حصة المريض</th><th>حصة الجهة</th></tr>{srows}
<tr class="tot"><td colspan="2">الإجمالي</td><td>{m(T[0])}</td><td>{m(T[1])}</td><td>{m(T[2])}</td><td>{m(T[3])}</td><td>{m(T[4])}</td></tr></table>
<div class="sum">
<div class="box"><h4>حساب المريض</h4><div class="kv"><span>حصة المريض</span><span>{m(T[3])}</span></div><div class="kv"><span>المدفوع (تأمين نقدي <span class="ltr">RC-2026-001120</span>)</span><span>{m(DEPOSIT)}</span></div><div class="kv due"><span>المتبقي على المريض</span><span>{m(T[3]-DEPOSIT)}</span></div></div>
<div class="box"><h4>المطلوب من الجهة</h4><div class="kv big"><span>المبلغ المطالَب به</span><span>{m(T[4])}</span></div><div class="kv"><span>قيمة الموافقة</span><span>{m(APPROVAL)}</span></div><div class="kv"><span>رقم المطالبة</span><span class="ltr">CLM-2026-000188</span></div></div>
</div>
<div class="sig"><div><b>مراجع الحسابات</b><i>الاسم والتوقيع</i></div><div><b>المريض / المستفيد</b><i>الاسم والتوقيع</i></div><div><b>ختم المركز</b><i>&nbsp;</i></div></div>
<div class="note">الأسعار بالجنيه المصري. رسوم الخدمة 15٪ محسوبة على جميع البنود عدا الأدوية والدمغة. التفاصيل الكاملة لكل بند في الصفحات التالية. بيانات تجريبية.</div>
</div></section>"""
    # detail page (11 columns like the sample) — first groups only
    def drow(i, n, d, q, p, g):
        G = q * p; D = G * DISC[g] / 100; N = G - D; P = N * COPAY / 100; S = N - P
        return f'<tr><td>{i}</td><td class="n">{n}</td><td class="ltr">{d}</td><td>{q}</td><td>{m(p)}</td><td>{m(G)}</td><td>{m(D)}</td><td>{m(N)}</td><td>{m(P)}</td><td>{m(S)}</td></tr>'
    body = ""
    for g in ("الإقامة", "المستلزمات الطبية", "أتعاب الأطباء"):
        items = [x for x in L if x[0] == g]
        r = next(x for x in rows if x[0] == g)
        body += f'<tr class="gh"><td colspan="10">{g}</td></tr>' + "".join(drow(i, n, d, q, p, g) for i, (_, n, d, q, p, t) in enumerate(items, 1))
        body += f'<tr class="tot"><td colspan="5">إجمالي {g}</td><td>{m(r[1])}</td><td>{m(r[2])}</td><td>{m(r[3])}</td><td>{m(r[4])}</td><td>{m(r[5])}</td></tr>'
    p2 = f"""<section class="pg"><img class="bg" src="{LH}" alt=""><div class="bd">
<div class="ttl"><div><h2>فاتورة إقامة داخلية</h2><small>تفاصيل البنود — الصفحة 2 من 3</small></div><div class="no">رقم الفاتورة<b>IPV-2026-000214</b></div></div>
<table><tr><th>م</th><th>البند</th><th>التاريخ</th><th>الكمية</th><th>السعر</th><th>الإجمالي</th><th>خصم الجهة</th><th>الصافي</th><th>حصة المريض</th><th>حصة الجهة</th></tr>{body}</table>
<div class="note">يُستكمل في الصفحة التالية: الكشف، الأجهزة الطبية، المعمل، الرعاية الطبية، غرفة العمليات، العمليات، الأدوية، الأشعة، الدمغة، رسوم الخدمة. المستلزمات المشمولة في المبلغ الثابت لا تظهر بنودًا منفصلة.</div>
</div></section>"""
    return f'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><title>فاتورة إقامة داخلية — تصور</title><style>{INV}</style></head><body>{p1}{p2}</body></html>'

EXTRA_DAY = EXTRA_OP + """
.tl{display:grid;gap:6px;font-size:13px}.tl .track{position:relative;height:34px;border-radius:10px;background:var(--none);overflow:hidden}
.tl .seg{position:absolute;top:0;bottom:0;display:flex;align-items:center;justify-content:center;font-size:12px;white-space:nowrap;overflow:hidden}
.tl .ax{position:relative;height:18px;color:var(--muted);font-size:12px}.tl .ax span{position:absolute;top:0;transform:translateX(50%)}.tl .ax span:first-child{transform:none}.tl .ax span:last-child{transform:translateX(100%)}
@media(max-width:600px){.tl .seg{font-size:10.5px}}
.ok{background:#E0F6F8;color:#006a72;border-radius:10px;padding:8px 12px;font-size:13.5px}
"""
def day_sheet():
    body = """<div class="overlay"><div class="sheet">
<header><h2>دخول حالة نهارية على سرير محجوز بعدين — W-01</h2><button class="back" title="قفل">✕</button></header>
<div class="f"><label>المريض<span class="in">محمود حسن (P-2026-000402)</span></label><label>العملية<span class="in">منظار مثانة تشخيصي · متوسطة · إقامة نهارية</span></label>
<label>دخول<span class="in">النهارده 11:00</span></label><label>خروج متوقع<span class="in">17:00 (المدة المعتادة للعملية 6 ساعات)</span></label></div>
<div class="tl"><b>يوم السرير W-01</b>
<div class="track"><div class="seg" style="right:0.0%;width:14.29%;background:#fff;color:#5b6b82">فاضي</div><div class="seg" style="right:14.29%;width:42.85%;background:#E7EDFB;color:#0F369D">الحالة النهارية</div><div class="seg" style="right:57.14%;width:7.150000000000006%;background:#FFF1E0;color:#9a5200">تنظيف</div><div class="seg" style="right:64.29%;width:21.419999999999987%;background:#fff;color:#5b6b82">فاضي</div><div class="seg" style="right:85.71%;width:14.290000000000006%;background:#EEE9FB;color:#5b3fb0">حجز 21:00</div></div><div class="ax"><span style="right:0.0%">09:00</span><span style="right:14.29%">11:00</span><span style="right:57.14%">17:00</span><span style="right:64.29%">18:00</span><span style="right:85.71%">21:00</span><span style="right:100.0%">23:00</span></div></div>
<div class="ok">✓ الحالة تقدر تدخل: هتخرج 17:00، والسرير هيبقى نضيف ومستني 18:00، قبل الدخول المتوقع 21:00 بـ 3 ساعات.</div>
<div class="note">لو الحالة النهارية اتأخرت عن 19:00 السيستم هينبّه التمريض والاستقبال إن السرير محجوز الساعة 21:00 ويقترح سرير تاني فاضي لصاحب الحجز.</div>
<div class="act"><button class="btn pri">تأكيد الدخول</button><button class="btn">اختيار سرير تاني</button><button class="btn">إلغاء</button></div>
</div></div>"""
    return page("حالة نهارية على سرير محجوز — تصور", body, EXTRA_DAY)

for name, html in (("1-bed-board", board()), ("5-day-case", day_sheet()), ("2-case-file", case()), ("3-add-operation", op_sheet()), ("4-inpatient-invoice", invoice())):
    open(os.path.join(OUT, name + ".html"), "w", encoding="utf-8").write(html)
print("totals", T, "svc", svc, "pct", round(T[4] * 100 / APPROVAL))
