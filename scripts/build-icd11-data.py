#!/usr/bin/env python3
"""Build assets/data/icd11-mms-<release>.json from the WHO ICD-11 MMS «SimpleTabulation» Arabic file.

Yearly update (WHO publishes a new MMS release every January):
  1. Download https://icdcdn.who.int/static/releasefiles/<release>/SimpleTabulation-ICD-11-MMS-ar.zip
     (the Arabic file carries both TitleEN and the Arabic Title) and unzip it.
  2. python3 -I scripts/build-icd11-data.py <path/to/SimpleTabulation-ICD-11-MMS-ar.txt> <release, e.g. 2027-01>
  3. Point RELEASE / DATA_URL in assets/js/icd11-picker.js at the new file and bump its ?v=; keep the old JSON
     only if something still loads it. Saved rows keep the release they were coded with (diagnosis_icd_release).

Licence: ICD-11 is © WHO, CC BY-ND 3.0 IGO. Titles are copied unchanged; only the tabulation depth dashes
(«- - ») are stripped. Chapter X (extension codes, not standalone diagnoses) is left out.
"""
import csv, json, re, sys

def main(src, release):
    csv.field_size_limit(10**9)
    rows = [r for r in csv.DictReader(open(src, encoding='utf-8-sig'), delimiter='\t') if r['Code'] and r['ChapterNo'] != 'X']
    code_re = re.compile(r'^[0-9A-Z]{4}(\.[0-9A-Z]{1,2})?$')
    clean = lambda t: re.sub(r'^(?:-\s*)+', '', (t or '').strip().strip('"')).strip()
    items = []
    for r in rows:
        if not code_re.match(r['Code']):
            sys.exit('unexpected code format: ' + r['Code'])
        ar = clean(r['Title'])
        if not re.search('[؀-ۿ]', ar):
            ar = ''  # no Arabic translation yet: the picker shows the English title
        items.append([r['Code'], ar, clean(r['TitleEN'])])
    out = {
        "release": release, "linearization": "MMS",
        "source": "ICD-11 for Mortality and Morbidity Statistics (ICD-11 MMS) %s, World Health Organization — https://icd.who.int/" % release,
        "license": "CC BY-ND 3.0 IGO — https://creativecommons.org/licenses/by-nd/3.0/igo/ — titles reproduced unchanged; only the tabulation depth dashes were removed. Chapter X (extension codes) is not included.",
        "fields": ["code", "title_ar", "title_en"], "items": items,
    }
    dst = 'assets/data/icd11-mms-%s.json' % release
    open(dst, 'w', encoding='utf-8').write(json.dumps(out, ensure_ascii=False, separators=(',', ':')))
    print('%s: %d codes (%d without an Arabic title)' % (dst, len(items), sum(1 for i in items if not i[1])))

if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
