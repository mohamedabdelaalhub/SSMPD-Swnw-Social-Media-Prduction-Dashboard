#!/usr/bin/env python3
"""Doctors' Syndicate (مشروع علاج الأعضاء وأسرهم — القاهرة) price PDFs → rows for the price-list import.

usage: python3 -I scripts/syndicate-pdf-to-rows.py <out-dir> <file.pdf>...
Each priced row in these PDFs reads (pdftotext -layout, right-to-left): parents-project, parents-pay, member-project,
member-pay, TOTAL, English name, Arabic name, 4-digit procedure code. A row is accepted only when member-pay + member-project
equals TOTAL (±1 rounding) — that check is what tells a price row from headers, rules text and page numbers. TOTAL is the
list price («إجمالي التكلفة»); the shares are kept as columns for the patient-share rules. Output per file: <name>.csv
(كود الخدمة, اسم الخدمة, السعر, القسم, حصة العضو, حصة الوالدين, ملاحظة) + a summary on stdout. Consultation sheets
(«الدرجة العلمية» tables, no codes) are parsed separately into grade → total.
"""
import sys, re, csv, subprocess
from pathlib import Path

BIDI = dict.fromkeys(map(ord, '‎‏‪‫‬‭‮⁦⁧⁨⁩'), None)
def section_of(stem):
    # the section comes from the file (outpatient / labs / radiology / dental), not from guessing the code's digits
    for k, v in (('dental', 'أسنان'), ('outpatient', 'عيادات'), ('-a', 'عيادات'), ('labs', 'تحاليل'), ('part2', 'تحاليل'),
                 ('radiology', 'أشعة'), ('2026-member-family', 'أشعة'), ('2025-member-family', 'تحاليل')):
        if k in stem: return v
    return ''

def fix_ar(s):
    # 2023/2024 PDFs map «ي» to «ٌ»/«ً» and write «الأ» as «األ» / «اإل»
    s = s.replace('ٌ', 'ي')
    s = re.sub(r'(?<=[^\sا])ً(?=\s|$|[),.])', 'ي', s)
    s = s.replace('األ', 'الأ').replace('اإل', 'الإ').replace('اآل', 'الآ')
    return s

def text(pdf):
    return subprocess.run(['pdftotext', '-layout', str(pdf), '-'], capture_output=True, text=True).stdout.translate(BIDI)

def rows(t):
    out, seen = [], set()
    for line in t.splitlines():
        # a «-» in a share column means «not covered for parents»: keep its place so the TOTAL stays the 5th value
        toks = re.findall(r'(?<![0-9A-Za-z.%/])(\d{1,5}|-)(?![0-9A-Za-z.%/])', line)
        nums = [None if x == '-' else int(x) for x in toks]
        if len(nums) < 6 or any(v is None for v in nums[2:5]): continue
        p = nums[:5]
        if abs(p[2] + p[3] - p[4]) > 1 or p[4] <= 0: continue
        codes = [n for n in nums[5:] if n is not None and 1000 <= n <= 9999]
        if not codes: continue
        code = codes[-1]
        # drop only the five price cells and the code; numbers inside the name (25-OH, T3, B12) stay
        ms = list(re.finditer(r'(?<![0-9A-Za-z.%/])(\d{1,5}|-)(?![0-9A-Za-z.%/])', line))
        cut = ms[:5] + [m for m in ms[5:] if m.group(1) == str(code)][-1:]
        name = line
        for m in sorted(cut, key=lambda m: -m.start()): name = name[:m.start()] + ' ' + name[m.end():]
        name = fix_ar(re.sub(r'\s+', ' ', name).strip(' -‫‪‬'))
        key = (code, p[4])
        if key in seen: continue
        seen.add(key)
        out.append({'code': code, 'name': name, 'total': p[4], 'member_pay': p[3], 'parents_pay': p[1] if p[1] is not None else '', 'section': ''})
    return out

def consult(t):
    out = []
    for line in t.splitlines():
        if 'كشف' not in line and 'ستاذ' not in line and 'استشار' not in line and 'خصائ' not in line and 'ممارس' not in line: continue
        nums = [int(x) for x in re.findall(r'(?<![\w.%/+])(\d{2,4})(?![\w.%/])', line)]
        nums = [n for n in nums if n >= 20]
        if nums:
            out.append({'grade': re.sub(r'\s+', ' ', re.sub(r'\d+', ' ', line)).strip(' ‫‪‬'), 'numbers': nums})
    return out

def main(out, files):
    out = Path(out); out.mkdir(parents=True, exist_ok=True)
    for f in files:
        f = Path(f); t = text(f)
        if 'consult' in f.stem:
            c = consult(t); print(f'{f.stem}: consultation grades {len(c)}')
            for x in c: print('   ', x['numbers'], x['grade'][:90])
            continue
        r = rows(t)
        for x in r: x['section'] = section_of(f.stem)
        dup = len(r) - len({x['code'] for x in r})
        with open(out / (f.stem + '.csv'), 'w', newline='', encoding='utf-8') as fh:
            w = csv.writer(fh); w.writerow(['كود الخدمة', 'اسم الخدمة', 'السعر', 'القسم', 'حصة العضو', 'حصة الوالدين', 'ملاحظة'])
            for x in r: w.writerow([x['code'], x['name'], x['total'], x['section'], x['member_pay'], x['parents_pay'], ''])
        print(f'{f.stem}: {len(r)} priced rows, {dup} codes with two prices')

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2:])
