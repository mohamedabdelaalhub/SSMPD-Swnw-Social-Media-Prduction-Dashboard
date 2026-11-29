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

## 4. Mahmoud's answers (2026-11-29, relayed by main 7) and what they mean for the system

| # | answer | done / needed |
|---|---|---|
| 1 | التجاريين، ميدكارد، ميدي كونسلت = **discounts** | The converter takes a third argument listing discount companies; their positive fractions become negative (0.5 → −50 %). `contracts-dry-run.sql` and `CONTRACTS-REPORT.md` were regenerated that way: التجاريين consult −50 / rest −30, ميدكارد −25, ميدي كونسلت −30. selektiv −20 % confirmed by the owner (main 7, 2026-11-29). Rounding: **1 EGP for every company** (owner confirmed 2026-11-29). |
| 2 | Mednet consultation = **170** | The sheet is right; nothing to change. 300 and dental 30 belong to مصر هيلث كير. |
| 3 | Patient share **differs by card** (5–25 %, some cards 0), for every insurer | **Already supported per booking**: reception has to type «نسبة تحمّل الجهة» (payer_coverage_percent, 0–100) from the card/approval on every contract booking (20261123070000 + 20261127210000), and the claim and patient share follow it. Nothing goes on the contract. Gap: it is not remembered per patient card, so reception re-types it. Proposal (small PR): keep the last card no. + coverage % per patient × contract and pre-fill them. |
| 4 | Admin fee | **Decided (owner 2026-11-29):** no fixed percent. Each contract has its own percent by agreement, and finance enters it from the contract screen («قواعد التسعير» → «حفظ المصاريف»). No migration or converter writes it. |
| 5 | Syndicate consultation **by the doctor's academic grade** | Today the grade comes **only from each doctor's fee agreement**: 0001371 أخصائي / 0001372 استشاري (20261117130000). A doctor with no graded agreement can take both. The syndicate has **4 grades**: أستاذ/استشاري, أستاذ مساعد, مدرس/أخصائي, and «عيادة خارجية/طوارئ». Needed: (a) a grade per doctor, either (i) a «الدرجة العلمية» field on the doctor (recommended: one place, shown on booking), or (ii) completing every doctor's graded agreement; (b) a third consultation service «كشف أستاذ مساعد» (the catalog has no such service, and no «أستاذ» either; أستاذ = استشاري in the syndicate tables); (c) the doctor list with grades from HR or the owner. Then the syndicate consultation prices go in as items (by grade → service) per year. |

Still missing: dental 2024/2025/2026, clinics 2025, المؤسسة العلاجية 2021, نقابة المهندسين (list + year).

## 5. Dr. Dina's notes (2026-11-29, relayed by main 7)

### 5.1 Names: owner's decisions (2026-11-29, relayed by main 7)
The converter merges only the pairs the owner confirmed (`OWNER_SAME`). Every other spelling stays a separate entity, per Dina's rule.

| company | decision | in the dry run |
|---|---|---|
| **ميد كارد** («ميدكارد» = «ميدى كارد») | **both conditions together**: Sono −25 % on every group **and** 10 % cashback; payment in cash; 2026-07-15 → 2027-07-14 | the −25 % rules are in the dry run. Cashback, payment method and dates are contract fields, set on the contract itself (contracts screen); the rules script does not write them |
| **ميدي كونسلت** («ميدكونسلت» = MediConsult) | payment **deferred**; the 30 % discount is **still being confirmed** with the owner | Sono −30 % stays in the dry run until the owner answers |
| **صحة وان** (= Sehha One) | one company | the «قواعد المجموعات» rows apply (consultation 200, dental 50, …). The contract dates in «الشركات» (2026-08-04 → 2026-08-03) are inverted and need fixing |
| **مشروع علاج نقابة الأطباء** («نقابة الأطباء» = «نقابة الاطباء») | **one entity**; the two rows were the yearly price lists, not two companies. Linked to **syndicate 2026**. The 2023 / 2024 / 2025 lists stay as **reference lists** and are not deleted | every group = syndicate 2026 (lab and dental come from the base list). On live it is matched to an entity named «مشروع علاج نقابة الأطباء» (`LIVE_NAME`). If none exists yet it must be created or renamed first; otherwise the statements skip with a NOTICE |

### 5.2 «المشروع العلاجي» for each union
Proposal: every union becomes its own contracting entity **«المشروع العلاجي لنقابة X»** (category `unions`) with its own contract, and one of two kinds:

| kind | when | price | patient share |
|---|---|---|---|
| A: union with a treatment project + its own list (doctors, engineers, …) | contract with the project | its reference list (e.g. نقابة الأطباء 2026) via the group rules | from **the list itself**: member / family vs parents (see 5.3) |
| B: union without a project («خصم لكل النقابات») | Sono's direct discount | Sono −N % (today the flat 30 % of «نقابات / نوادي» at booking) | the patient pays everything after the discount |

**Needed:** the list of unions (name → kind A or B → list or %). A small sheet is enough: النقابة | مشروع علاجي؟ | اللايحة + السنة أو نسبة الخصم | تاريخ التعاقد.

### 5.3 Patient share: unions from the list, companies from the card
- **Companies:** the share is on the card. This is done (#1002, applied).
- **Unions:** the share comes from the list, and it depends on the beneficiary (member / family, or parents) and on **each service**. The syndicate PDFs give amounts per item, for example 5804: total 407, member 285, parents 285. Plan:
  - (a) import the member and parents shares as amounts per item; they are already parsed and are in the «ملاحظة» column of `normalized/*.xlsx`;
  - (b) at booking with a union contract, reception picks «عضو / أسرة» or «والدين»;
  - (c) the coverage is computed from the item instead of being typed.
  - This needs a schema change (share columns on list items + a booking field). It is a separate PR after the share lists arrive («هنبعت ليك لوايح تحمّل النقابات»).

### 5.4 Grades: only consultant and specialist for now
- The syndicate consultation is priced by **two grades only**: استشاري → «كشف الاستشاري» (0001372), أخصائي → «كشف الأخصائي» (0001371).
- **«كشف أستاذ مساعد» is not needed**; it was never built.
- The grade screen (#1003, merged) still offers «أستاذ مساعد». Nothing is removed without the owner's order (rule 11). For syndicate pricing, a doctor marked «أستاذ مساعد» would have to be treated as consultant or specialist. Owner: should that option stay, or be hidden?
