# RCM — المرحلة 0: المعمارية (من غير تغيير سلوك)

> قرارات المالك 2026-12-12: `docs/owner-decisions/02-work-and-accounts/2026-12-12-rcm-*.md`. المراجعة الكاملة: `docs/module-chats/rcm-gap-review-2026-12-12.md` (فرع `claude/rcm-review`).
> المرحلة دي **مفيش فيها أي تغيير سلوك**: مواصفة + migration واحدة بتثبّت في الريبو حاجات موجودة حي أصلاً (no-op على القاعدة الحية) + rollback + اختبار.

## 1. نظام المطالبات الواحد (قرار أ)
**المالية هي النظام الوحيد:** `clinic_finance.entity_claim_batches` / `entity_claim_batch_lines` + `clinic_finance.insurance_claims` / `insurance_actions` + الـRPCs `entity_claim_batch_command` / `entity_claims_workspace` / `entity_claim_collect` / `entity_claim_adjust` / `entity_service_bill` (`20261029003626_entity_service_claims.sql`).
**الاستقبال بيغذّي بس:** `clinic_reception.claims` يبطل يكون نظام مستقل (التنفيذ في المرحلة 3 — مش هنا، ولا حاجة بتتشال قبل ما المسار الجديد يتثبّت ويتختبر — قاعدة 11).

> **مرحلة 3 — الربط (أمر المالك رقم 10، 2026-12-24، `20261224240000_desk_claims_entity_dues.sql`):** مطالبة الاستقبال بتبقى صف واحد في `clinic_finance.insurance_claims`
> (العمود `desk_claim_id`، و`invoice_id` فاضي) **من غير قيد جديد** — حصة الجهة على 1121 من ساعة «نفّذ». التحصيل والتسوية من المالية بس، وبيترجعوا على `clinic_reception.claims`
> بتريجرز. `entity_service_bill` مرفوضة لزيارة اتنفذت في الاستقبال. الإلغاء من الاستقبال بيلغي مطالبة المالية.

### خريطة الحقول: استقبال ← مالية (مبدئية — تتأكد في مرحلة 3)
| الاستقبال (`clinic_reception.*`) | المالية (`clinic_finance.*`) | ملاحظة |
|---|---|---|
| `claims.invoice_id` (unique، فاتورة `clinic_reception.invoices`) | `insurance_claims.invoice_id` (فاتورة `clinic_finance.invoices`) | **فاتورتين مختلفتين** — الجسر في `20261017044739_reception_system_bridge.sql`؛ لازم نتأكد من مفتاح الربط قبل مرحلة 3. |
| `claims.entity_id` → `entities.contracting_entity_id` | `insurance_claims.insurer` (نص) + `contract_id` + `entity_claim_batches.entity_id` → `contracting_entities` | المالية بتربط بالجهة الحقيقية؛ الاستقبال بنص/وسيط. |
| `claims.amount` (حصة الجهة) | `insurance_claims.amount` | نفس المعنى. |
| `claims.paid` | مجموع `insurance_claim_receipts` / إجراءات `payment` المعتمدة | المالية محسوبة (`claim_due`). |
| `claims.contractual` | إجراء `contractual` المعتمد (Dr 4153) | في الاستقبال Dr 4191 — الحساب ده **مش موجود حي**. |
| `claims.allowance` | إجراء `credit_loss` المعتمد + `claim_allowance` (Cr 1292) | في الاستقبال الخسارة على 1193 — **مش موجود حي**. |
| `claims.status` ready/correction/submitted/settled | حالة الدفعة draft/review/approved/submitted/returned/cancelled + رصيد المطالبة | مفيش 1:1؛ الحالة بتتحسب. |
| `claims.authorization_ref` (NOT NULL) | `insurance_claims.reference`/ملاحظات + مرفق | هتبقى اختيارية بعد إزالة البوابة (مرحلة 1). |
| `order_quotes.contract_id/snapshot` | `insurance_claims.contract_id`, `insurance_plan_id`, `center_price`, `contracted_price`, `contractual_discount`, `patient_copay` | اللقطة السعرية موجودة في المالية. |
| requests `claim_correction/submit/contractual/loss/payment` | `entity_claim_adjust('request'\|'review')` (correction/resubmit/contractual/credit_loss) + `entity_claim_collect` | نفس maker≠checker بصلاحية `review` للمالية. |

### كل مسار كود استقبال حالي هيبقى إيه (التنفيذ لاحقاً)
| المسار الحالي | بعد التوحيد |
|---|---|
| إنشاء `claims` وقت التنفيذ (`20261017043735_reception_contracts_controls.sql:263-270`، قيد `payer_ar` Dr 1123 / Cr 1122) | يتحوّل لتغذية `entity_service_bill`/`insurance_claims` (مرحلة 3). لحد ما يتحوّل: **زي ما هو**. |
| طلبات `claim_*` في `review_operation` (`20261129240000_finance_only_money_approvals.sql`) | تفضل شغالة للمطالبات القديمة؛ الجديدة بتروح `entity_claim_adjust`. |
| `claim_admin_fee()` (`20261210200000`) | يتنقل للتعامل مع مطالبات المالية (دفعات) — المنطق (العقد اللي اتسعّرت عليه) يتحفظ. |
| تقرير «المرفوضات والتسويات» (`20261119220000_reports_center_wave3.sql`) | يقرأ من المصدرين لحد ما القديم يخلص. |
| `movement_payer_name` (`20261205010000`) | يفضل. |

## 2. السؤال المحاسبي المفتوح (للمدير المالي/المحاسب — **مش بيتقرر هنا**)
حصة الجهة: تفضل على **1123** (استقبال) ولا تتنقل لـ**1121** (مالية، fallback `receivable_account_code`)؟
- **حقايق من الجسر الحي (2026-12-12، `clinic_finance.accounts`):** 1121 «مطالبات شركات التأمين» (أصل) · 1122 «مديونيات الخدمات» · **1123 «خزينة زينة» — درج كاش مش ذمم تأمين** · 1194 «مبالغ مستحقة من الأطباء» · 1292 «مخصص خسائر ائتمان التأمين» · 4153 «تخفيضات تعاقدية للتأمين» · 5230 «خسائر ائتمان التأمين» · 2150 «مقدمات حجوزات المرضى». **1193 و4191 مش موجودين.**
- ⚠ **عيب لازم يتصلّح قبل أي استخدام لمطالبات الاستقبال:** قيود `clinic_reception.claims` (`payer_ar` Dr **1123** / Cr 1122، `claim_payment` Dr 1112 / Cr **1123**) بتستهدف 1123 = **درج كاش**، والخسارة/التخفيض بيستهدفوا 1193/4191 الغايبين. حالياً **مفيش ضرر** (`clinic_reception.claims` فيها صفر صفوف) — وعشان كده القرار (أ) إن المالية هي النظام الوحيد، ونظام المالية بيرحّل على 1121/1292/4153/5230.
- القرار النهائي في تخطيط الحسابات للمدير المالي/المحاسب؛ ومرحلة 3 مش هتنقل أي مطالبة استقبال قبل ما يتقرر.
- لحد القرار: مفيش تغيير في الحسابات.

## 3. تثبيت الكائنات الحية في الريبو (الـmigration)
الكائنات دي موجودة حي ومالهاش `CREATE`/`ALTER` في `supabase/migrations/` (بعضها في `supabase/live-capture/` مرجع بس، وبعضها في سكريبت `supabase/contracting_entities.sql` اللي مش migration):
- `public.insurance_plans`، `public.insurance_plan_service_rules` (live-capture فقط).
- `public.contract_patient_links.insurance_plan_id`، `public.patient_visits.insurance_plan_id`.
- `public.contracting_entities.receivable_account_code`.
- `clinic_finance.insurance_claims.{contract_id, insurance_plan_id, service_id, center_price, contracted_price, contractual_discount, patient_copay, receivable_account_code}`.
- (جداول `contracting_entities`/`contract_patient_links` الأساسية في `supabase/contracting_entities.sql` — خارج الـmigrations.)

الـmigration (`supabase/migrations/20261212990000_rcm_pin_live_objects.sql`) = `create table if not exists` / `add column if not exists` / `create index if not exists` / سياسات RLS بحارس `pg_policies`: **no-op تمام على الحي**، وعلى قاعدة جديدة بتنشئ نفس الشكل. مفيش `drop`/`update`/`delete`/بيانات. الشكل مطابق للقاعدة الحية بعد قراءة `docs/module-chats/readonly/rcm-p0-live-shape.sql`.
- Rollback: `supabase/rollbacks/20261212990000_rcm_pin_live_objects.rollback.sql` — **مش بيمسح أي حاجة حية** (الكائنات حية قبل الـmigration)؛ بيعمل no-op موثّق، وعلى قاعدة تجريبية جديدة بس بيعمل drop لو متحدد بعلامة صريحة.
- الاختبار: `tests/rcm-pin-live-objects-guard.cjs` (ثابت: ممنوع أي `drop/update/delete/insert/truncate`) + `tests/rcm-pin-live-objects-live-rollback.sql` (بصمة المخطط قبل/بعد على الحي + ROLLBACK).
