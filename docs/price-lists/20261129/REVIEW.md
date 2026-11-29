# Price lists and contracts sheet of 2026-11-29: review and import plan

Nothing here writes to the live server. Every SQL file is BEGIN … ROLLBACK, and it is applied only after the owner says «انشر».

## 1. What arrived (the 16 PDFs + the sheet)

| file | what it really is | priced rows |
|---|---|---|
| syndicate-2023-outpatient | 2023 clinics / procedures | 233 |
| syndicate-2023-labs | 2023 labs | 373 |
| syndicate-2023-radiology | 2023 radiology | 301 |
| syndicate-2023-dental-radiology | 2023 dental + dental X-ray | 35 |
| syndicate-2023-consult | 2023 consultation by grade | (table) |
| syndicate-2024-outpatient | 2024 clinics | 230 |
| syndicate-2024-labs | 2024 labs | 373 |
| syndicate-2024-radiology | 2024 radiology | 302 |
| syndicate-2024-consult | 2024 consultation, 3 blocks | (table) |
| syndicate-2025-member-family | **2025 labs** (the name guessed from page 1 was wrong) | 369 |
| syndicate-2025-consult | 2025 consultation | (table) |
| syndicate-2026-a | **2026 clinics** | 245 |
| syndicate-2026-member-family | **2026 radiology** | 303 |
| syndicate-2026-part2 | **2026 labs** | 373 |
| syndicate-2026-consult | 2026 consultation | (table) |
| scanned-2026-368pages | the full Cairo 2026 booklet (images only, no text): prices + doctors directory | — |
| scanned-27pages | rules of «مشروع علاج الأعضاء» (coverage, shares, approvals); **no prices** | — |

How the rows were read (`scripts/syndicate-pdf-to-rows.py`):
- A line counts as a price row only if *member share + project share = total* (±1). The total («إجمالي التكلفة») is the list price; the shares go into «ملاحظة».
- Spot-checked against the scanned booklet: 2026 page 58 (4851 = 625, 4212 = 100) and page 88 (5428 = 539, 5804 = 407, 5847 = 259, 5821 = 317, 5849 = 327, 5822 = 1109, 5824 = 317, 5848 = 365). **All match.**
- The 2023/2024 PDFs have broken glyphs («العٌادة», «األشعة»). They are repaired to «العيادة», «الأشعة» so name matching works.
- Import-format files (كود الخدمة / اسم الخدمة / السعر / القسم / ملاحظة) are in `normalized/`.

## 2. What is missing or conflicting

### Lists (sheet «القوايم المطلوبة» is updated in `contracts-sheet-v3-reviewed.xlsx`)
- **Dental is missing for 2024, 2025 and 2026.** Only 2023 has a dental file. The sheet sends dental to 2024 for ميد شور / ميدنت, to 2025 for مصر هيلث كير, and to 2026 for نقابة الأطباء / عناية / الصحفيين. 2026 dental is probably in the scanned booklet; it needs a text file or manual entry.
- **2025 clinics are missing.** مصر هيلث كير uses them.
- **«المؤسسة العلاجية» 2021 is missing.** صحة وان lab = «سنة 21 + 10%». We only have 2023.
- **«نقابة المهندسين» has no list and no year.**
- 2024 outpatient code 4716 (inhalation session) is listed twice, at 50 and at 60.
- Consultation sheets come as grade tables, not codes:
  - 2024 has 3 blocks (200/175/150 …) and 2023 has 2 blocks.
  - Someone has to confirm which block is ours.
  - Grade → our services: أستاذ/استشاري → «كشف الاستشاري»; مدرس/أخصائي → «كشف الأخصائي»; «عيادة خارجية أو طوارئ» → «كشف الطوارئ».
  - 2026 (total): استشاري 260, أستاذ مساعد 230, أخصائي 200, عيادة/طوارئ 210.

### Contracts sheet (full detail in `CONTRACTS-REPORT.md`; 47 questions)
1. **Discount sign.** التجاريين 0.5 / 0.3, ميدكارد 0.25, selektiv 0.2 and ميدكونسلت 0.3 are written as positive fractions, which reads as an *increase* of 50/30/25/20/30%. The owner's decisions were discounts (−50 / −30 / −25 / −20 / −30). Needs confirmation; the converter flags them and does not flip the sign by itself.
2. **Duplicate spellings, merged** (please confirm they are the same company): «صحة وان» = «صحة وان Sehha One», «نقابة الاطباء» = «نقابة الأطباء», «ميدى كارد» = «ميدكارد», «ميدكونسلت» = «ميدي كونسلت MediConsult».
3. **Mednet consultation:** the sheet says a flat 170, but Mahmoud's photo reply (as relayed) says 300. The 300 / dental 30 pair in the sheet belongs to **مصر هيلث كير**, so the relayed message may have mixed up the two companies. The Mednet rows still carry «مثال — راجع».
4. **One group, several prices.** These are per-service prices, not group rules:
   - dental consultation: Mednet 30, صحة وان 50, مصر هيلث كير 30;
   - physio by number of limbs: Mednet 100 / 120, صحة وان 100 / 130 + shock wave 250, مصر هيلث كير 130 / 180 / >2 → list 2025;
   - they go in as fixed items in each company's own list (the existing «استثناء» path), mapped to the exact services.
5. **صحة وان** matches #995: consultations 200, dental 50.
6. Patient share is written as «من 5 الى 25» (a range, not a number) for most companies, and that has to be decided per service or per group. The admin fee is empty for everyone.
7. **«أسعار خاصة»:** 58 rows, all مصر لتأمينات الحياة, with free-text names («urine analsis», «creatinen», …). They need name-to-service linking (the batch editor).

## 3. Import plan (after the owner answers; each step: PR + rolled-back dry run + «انشر»)

| step | what | how | effect on live prices |
|---|---|---|---|
| A | One **reference** list per year: «لائحة نقابة الأطباء 2023 / 2024 / 2025 / 2026» | Price-lists screen → import the `normalized/*.xlsx` of that year (sections merged) → Dina links names in the batch editor (aliases from the earlier lists link most rows) → «خلّصت» → activate as reference | none: reference lists only feed rules |
| A0 | Clean-up first | The live empty drafts «لائحة نقابة الأطباء 2024/2025» must be renamed to one year or deleted. A combined «2024/2025» name makes the rule matcher ambiguous. | none |
| B | Contract group rules | `contracts-dry-run.sql` (generated by `scripts/contracts-template-to-sql.py` from the answered sheet), run as contract_manager, ROLLBACK until «انشر» | only the companies listed |
| C | Per-service exceptions (dental consultation, physio by limbs, مصر لتأمينات الحياة's 58 prices) | Fixed items in each company's own list (batch import, or one guarded migration per company with before/after) | those services only |
| D | صحة وان consultations | #995 (already prepared) | 4 items |
| E | Category → group mapping | #993 (prepared; awaiting the owner's approval of the split) | none for contracts without rules |

Order: A0 → A (years that are complete or needed first: 2026, 2024, 2023, then 2025) → E → B → C → D can go any time.

Each step's dry run must show:
- before/after for every affected service;
- that contracts without rules and cash prices are unchanged;
- that the rollback restores everything.
