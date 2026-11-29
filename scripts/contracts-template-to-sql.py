#!/usr/bin/env python3
"""Read the contracts sheet Mahmoud fills (layout of docs/price-lists/20261128/contracts-sheet-sent-to-mahmoud.xlsx, v3:
sheets «الشركات», «قواعد المجموعات», «أسعار خاصة») and write a REVIEW report plus a dry-run SQL file of
public.contract_price_rules_command calls. Nothing is written anywhere live: the SQL is BEGIN … ROLLBACK; the main chat runs it
as the approving role and only after the owner's «انشر» swaps the final ROLLBACK for COMMIT.

usage: python3 -I scripts/contracts-template-to-sql.py <filled.xlsx> <out-dir> [discount-companies]
[discount-companies]: comma-separated company names whose positive Excel fractions are DISCOUNTS (Mahmoud 2026-11-29:
«التجاريين، ميدكارد، ميدي كونسلت خصم»): 0.3 → −30 %. Any other positive fraction stays a question.

Per company and group (7 outpatient groups):
  * a row in «قواعد المجموعات» wins: اللايحة = «سونو» / a reference list (+ سنة) with النسبة, «سعر ثابت» with the flat price,
    «لا تغطي» (no rule → «مش في العقد»), «لايحة خاصة بالشركة» (no rule; prices go in «أسعار خاصة» as list items);
  * otherwise the company's «اللايحة الأساسية» at 0%;
  * otherwise it is listed as a question for Mahmoud.
Company → contract: entity names are compared with spaces/hamza/taa-marbuta folded, on the full name or its Arabic part only
(«ميدنت MedNet» → «ميدنت»); exactly one entity with an active/negotiating contract must match — two live entities that fold to
the same name (e.g. «صحة وان» and «صحة وان Sehha One») make the statement skip with a NOTICE, never guess.
Sheet names are NOT merged with each other (Dina 2026-11-29): «صحة وان» and «صحة وان Sehha One» stay two entities, else the statement is skipped
(NOTICE). Lists: name contains the list name (hamza folded) and the year; exactly one must match. Nothing is guessed.
"""
import sys, re, openpyxl
from pathlib import Path

GROUPS = {'الكشف': 'consult', 'المعمل': 'lab', 'الأشعة': 'radiology', 'العيادات (إجراءات)': 'clinics', 'العيادات': 'clinics',
          'الأسنان': 'dental', 'الطوارئ': 'emergency', 'العلاج الطبيعي': 'physio'}
GROUP_ORDER = ['الكشف', 'المعمل', 'الأشعة', 'العيادات (إجراءات)', 'الأسنان', 'الطوارئ', 'العلاج الطبيعي']
UNKNOWN = {'', 'مش عارف', 'غير معروف', '؟', '?'}
NOT_COVERED = {'لا تغطي', 'لا يغطي', 'مش مغطى'}
OWN_LIST = {'لايحة خاصة بالشركة', 'لائحة خاصة بالشركة'}
FIXED = {'سعر ثابت'}
DIGITS = str.maketrans('٠١٢٣٤٥٦٧٨٩٫−', '0123456789.-')

def q(s): return "'" + str(s).replace("'", "''") + "'"
def txt(v): return str(v if v is not None else '').translate(DIGITS).strip()
def num(v):
    t = txt(v).replace('%', '').replace('+', '').strip()
    try: return float(t)
    except ValueError: return None
def norm(s): return re.sub(r'\s+', '', str(s).translate(str.maketrans('أإآةى', 'اااهي')).lower())
def key(s):
    k = norm(arabic_part(s)) or norm(s)
    return re.sub(r'(?<=[مد])ي(?=[كد])', '', k)  # ميدى كارد / ميدكارد, ميدي كونسلت / ميدكونسلت
def arabic_part(s): return re.sub(r'[A-Za-z][A-Za-z .&-]*', ' ', s).strip()

NORM_SQL = "regexp_replace(lower(translate(e.name, 'أإآة', 'اااه')), '\\s+', '', 'g')"

def entity_where(company):
    company = LIVE_NAME.get(company, company)
    keys = sorted({norm(company), norm(arabic_part(company))} - {''})
    return (f"from public.contracting_entity_contracts k join public.contracting_entities e on e.id = k.entity_id "
            f"where k.status in ('active','negotiating') and {NORM_SQL} in ({', '.join(q(x) for x in keys)})")

def contract_sql(company):
    return f"(select k.id {entity_where(company)} order by (k.status = 'active') desc, k.start_date desc limit 1)"

def list_where(name, year):
    f = lambda x: f"translate({x}, 'أإآ', 'ااا')"
    return (f"from clinic_prices.lists where deleted_at is null and contract_id is null and {f('name')} ilike {f(q('%' + name + '%'))} "
            f"and name ~ {q('(^|[^0-9])' + str(year) + '([^0-9/]|$)')}")

DISCOUNT_KEYS = set()
OWNER_SAME = {'صحة وان': 'صحة وان Sehha One', 'ميدى كارد': 'ميدكارد', 'ميدي كارد': 'ميدكارد', 'ميد كارد': 'ميدكارد',
              'ميدكونسلت': 'ميدي كونسلت MediConsult', 'Mediconsult': 'ميدي كونسلت MediConsult',
              'نقابة الاطباء': 'نقابة الأطباء'}
# sheet name → the entity name on live (owner 2026-11-29: «مشروع علاج نقابة الأطباء», linked to the syndicate 2026 list)
LIVE_NAME = {'نقابة الأطباء': 'مشروع علاج نقابة الأطباء', 'ميدكارد': 'ميد كارد', 'ميدي كونسلت MediConsult': 'ميدي كونسلت', 'ميدنت MedNet': 'شركة ميد نت'}

def main(src, out, discounts=''):
    DISCOUNT_KEYS.update(key(x) for x in discounts.split(',') if x.strip())
    out = Path(out); out.mkdir(parents=True, exist_ok=True)
    wb = openpyxl.load_workbook(src, data_only=True)
    def sheet(name):
        if name not in wb.sheetnames: return [], []
        rows = list(wb[name].iter_rows(values_only=True)); head = [txt(h) for h in rows[0]]
        return head, rows[1:]
    def col(head, *names):
        for n in names:
            for i, h in enumerate(head):
                if h == n or h.startswith(n): return i
        return None
    questions = []
    ch, crows = sheet('الشركات'); rh, rrows = sheet('قواعد المجموعات')
    i_name = col(ch, 'اسم الشركة'); i_base = col(ch, 'اللايحة الأساسية', 'اللايحة المرجعية'); i_year = col(ch, 'سنة اللايحة')
    i_fee = col(ch, 'المصاريف الإدارية (مبلغ'); i_fee_on = col(ch, 'المصاريف الإدارية بتتحسب'); i_round = col(ch, 'التقريب')
    get = lambda r, i: r[i] if i is not None and i < len(r) else None
    companies = {}
    for r in crows:
        name = txt(get(r, i_name))
        if name: companies[name] = r
    import difflib
    merged = []
    def canon(name):
        # Different spellings are different entities (Dina 2026-11-29), EXCEPT the pairs the owner confirmed are one company
        # (2026-11-29, via main 7) — OWNER_SAME maps a sheet spelling to the «الشركات» row it belongs to.
        name = re.sub(r'\s+', ' ', name).strip()
        if name in OWNER_SAME and OWNER_SAME[name] != name: merged.append((name, OWNER_SAME[name])); name = OWNER_SAME[name]
        for c in companies:
            if re.sub(r'\s+', ' ', c).strip() == name: return c
        return name
    rules = {}
    j = {k: col(rh, k) for k in ('اسم الشركة', 'المجموعة', 'اللايحة', 'سنة اللايحة', 'النسبة', 'سعر ثابت', 'ملاحظات')}
    last = ''
    for r in rrows:
        name, grp = txt(get(r, j['اسم الشركة'])) or last, txt(get(r, j['المجموعة']))
        last = name
        if not name or not grp: continue
        c = canon(name)
        if (c, grp) in rules: questions.append(f'{c}: {grp} مكتوبة مرتين في «قواعد المجموعات» (آخر سطر هو اللي اتاخد)')
        rules[(c, grp)] = r
        companies.setdefault(c, None)

    sql = ['begin;', f'-- generated from {Path(src).name} — read REPORT.md first']
    rep = ['# جدول التعاقدات — مراجعة قبل التنفيذ', '', '| الشركة | المجموعة | المصدر | النسبة / السعر | ملاحظة |', '|---|---|---|---|---|']
    for company, crow in companies.items():
        base, year = (txt(get(crow, i_base)), txt(get(crow, i_year))) if crow else ('', '')
        has_rules = any(k[0] == company for k in rules)
        fee = txt(get(crow, i_fee)) if crow else ''
        if not has_rules and base in UNKNOWN and fee in UNKNOWN: continue  # untouched row
        rounding = (num(get(crow, i_round)) if crow else None) or 1
        k = contract_sql(company)
        guard = lambda body: (f"do $$ begin if (select count(distinct e.id) {entity_where(company)}) <> 1 then raise notice 'skip: «%» — not exactly one entity with a contract', {q(company)}; "
                              f"else {body} end if; end $$;")
        if fee not in UNKNOWN:
            if '%' in fee and num(fee) is not None:
                sql.append(guard(f"perform public.contract_price_rules_command('set_admin_fee', jsonb_build_object('contract_id', {k}, 'admin_fee_percent', {num(fee)}));"))
                rep.append(f'| {company} | المصاريف الإدارية | — | {num(fee):g}% | على: {txt(get(crow, i_fee_on)) or "؟"} |')
            else: questions.append(f'{company}: المصاريف الإدارية «{fee}» — مبلغ ولا نسبة؟ وبتتحسب على إيه؟')
        for g_ar in GROUP_ORDER:
            g = GROUPS[g_ar]; rr = rules.get((company, g_ar)) or rules.get((company, g_ar.split(' (')[0]))
            if rr is not None:
                s_name, s_year = txt(get(rr, j['اللايحة'])), txt(get(rr, j['سنة اللايحة'])) or year
                pct, flat, note = num(get(rr, j['النسبة'])), num(get(rr, j['سعر ثابت'])), txt(get(rr, j['ملاحظات']))
                if txt(get(rr, j['النسبة'])) in UNKNOWN: pct = 0.0
                if pct is not None and 0 < abs(pct) < 1:  # Excel fraction: 0.3 means 30 %
                    if pct > 0 and key(company) in DISCOUNT_KEYS:
                        pct = -pct * 100; note = (note + ' — ' if note else '') + 'خصم (محمود 2026-11-29)'
                    else:
                        questions.append(f'{company}: {g_ar} النسبة مكتوبة {pct:g} — اتقرت {pct*100:+g}%' + (' (موجبة = زيادة على المصدر؛ لو المقصود خصم لازم تبقى بالسالب)' if pct > 0 else ''))
                        pct = pct * 100
            elif base not in UNKNOWN:
                s_name, s_year, pct, flat, note = base, year, 0.0, None, 'من اللايحة الأساسية'
            else:
                questions.append(f'{company}: {g_ar} — مفيش سطر في «قواعد المجموعات» ولا لايحة أساسية'); continue
            if s_name in NOT_COVERED: rep.append(f'| {company} | {g_ar} | — | — | لا تغطي → «مش في العقد» |'); continue
            if s_name in OWN_LIST: rep.append(f'| {company} | {g_ar} | لايحة خاصة | — | الأسعار من «أسعار خاصة» كبنود ثابتة، والباقي «مش في العقد» |'); continue
            if s_name in FIXED:
                if not flat or flat <= 0: questions.append(f'{company}: {g_ar} «سعر ثابت» من غير رقم'); continue
                payload = f"jsonb_build_object('contract_id', {k}, 'group_code', {q(g)}, 'source', 'fixed', 'fixed_price', {flat}, 'notes', {q(note)})"
                sql.append(guard(f"perform public.contract_price_rules_command('set_rule', {payload});"))
                rep.append(f'| {company} | {g_ar} | سعر ثابت | {flat:g} ج | كل خدمات المجموعة (إلا اللي ليها سعر خاص) |'); continue
            if pct is None: questions.append(f'{company}: {g_ar} — النسبة مش رقم'); continue
            if s_name == 'سونو':
                payload = f"jsonb_build_object('contract_id', {k}, 'group_code', {q(g)}, 'source', 'center', 'adjust_percent', {pct}, 'rounding', {rounding}, 'notes', {q(note)})"
                body = f"perform public.contract_price_rules_command('set_rule', {payload});"; shown = 'سونو'
            else:
                if not s_year: questions.append(f'{company}: {g_ar} — سنة لايحة «{s_name}» ناقصة'); continue
                lw = list_where(s_name, s_year)
                payload = f"jsonb_build_object('contract_id', {k}, 'group_code', {q(g)}, 'source', 'list', 'source_list_id', (select id {lw}), 'adjust_percent', {pct}, 'rounding', {rounding}, 'notes', {q(note)})"
                body = (f"if (select count(*) {lw}) <> 1 then raise notice 'skip: list «% %» — not exactly one match', {q(s_name)}, {q(s_year)}; "
                        f"else perform public.contract_price_rules_command('set_rule', {payload}); end if;")
                shown = f'{s_name} {s_year}'
            sql.append(guard(body))
            rep.append(f'| {company} | {g_ar} | {shown} | {pct:+g}% | تقريب {rounding:g}{" — " + note if note else ""} |')
        if crow:
            for extra in ('الكاش باك', 'آجل/نقدي', 'نسبة تحمّل المريض', 'نسبة تحمّل الوالدين', 'شرايح', 'موافقة مسبقة', 'حد أقصى'):
                v = txt(get(crow, col(ch, extra)))
                if v and v not in UNKNOWN: rep.append(f'| {company} | {extra} | — | {v} | يتسجل على العقد (مش من السكريبت ده) |')
    ph, prows = sheet('أسعار خاصة'); n = 0; last = ''; per = {}
    for r in prows:
        comp = txt(get(r, col(ph, 'اسم الشركة'))) or last; last = comp
        if comp and txt(get(r, col(ph, 'اسم الخدمة'))) and num(get(r, col(ph, 'السعر الخاص'))) is not None:
            comp = canon(comp); per[comp] = per.get(comp, 0) + 1
            n += 1; rep.append(f'| {comp} | سعر خاص | {txt(get(r, col(ph, "كود الخدمة"))) or "—"} {txt(get(r, col(ph, "اسم الخدمة")))} | {num(get(r, col(ph, "السعر الخاص"))):g} ج | بند ثابت في لايحة الجهة (استيراد اللوايح) |')
    rep.append('\n' + ' · '.join(f'{k}: {v}' for k, v in per.items()))
    rep.append(f'\nأسعار خاصة: {n} سطر')
    rep += ['', '## أسماء اتدمجت بأمر المالك', ''] + [f'- «{a}» ← «{b}»' for a, b in dict(merged).items()] + ['', '## أسئلة لمحمود', ''] + [f'- {x}' for x in questions or ['مفيش']]
    sql.append("rollback;  -- swap for COMMIT only after the owner's «انشر»")
    (out / 'contracts-dry-run.sql').write_text('\n'.join(sql) + '\n', encoding='utf-8')
    (out / 'REPORT.md').write_text('\n'.join(rep) + '\n', encoding='utf-8')
    print(f'{out}/contracts-dry-run.sql  {out}/REPORT.md  ({len(sql) - 3} statements, {len(questions)} questions)')

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else '')
