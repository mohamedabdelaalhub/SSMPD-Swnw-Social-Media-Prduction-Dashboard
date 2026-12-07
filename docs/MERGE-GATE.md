# الدمج التلقائي — بوابة `merge-gate` (المالك 2026-12-07 «فعّل الدمج التلقائي»)

## الفكرة
الشات الرئيسي بيراجع الـPR زي ما بيعمل دلوقتي، وبعدين بيعلّمه. GitHub بيدمجه لوحده أول ما الفحوصات تخضر.
**محدش بيدمج PR الشات الرئيسي ماعلّموش**، وأي تعديل بعد التعليم بيوقّف الدمج لحد ما يتراجع تاني.

- `scripts/merge-gate.mjs` بيحط على آخر commit في الـPR حالة (commit status) اسمها `merge-gate`: أخضر أو مستني أو أحمر.
- `.github/workflows/merge-gate.yml` بيشغّله في الحالات دي: مع كل label، ومع كل push على الـPR، ولما `Tests` أو `Fast lane` يخلص، ولما issue عليه `main-red` يتفتح أو يتقفل.
- **الـworkflow ده عمره ما بيدمج.** الدمج بيعمله GitHub (auto-merge) باسم الشات الرئيسي، مش بـ`GITHUB_TOKEN`، فـ«Stamp versions» بيشتغل بعد الدمج عادي.

## `merge-gate` بيخضر إمتى؟ (نفس قواعد «طابور الدمج» في `docs/FAST-LANE.md`)
على **الـhead الحالي** للـPR، والشروط كلها لازم تتحقق:
1. فيه label اسمه `automerge-<أول 7 حروف من الـsha>`، والشات الرئيسي بيحطه بعد المراجعة. أي push جديد معناه sha جديد، فالـlabel القديم مابقاش يطابق والحالة بترجع «مستني».
2. لو الـPR بيغيّر القاعدة (`supabase/**/*.sql` أو أي فولدر `migrations/`)، لازم كمان label اسمه `migration-applied-<sha7>`، وده بيتحط بعد ما الشات الرئيسي يطبّق الـmigration على السيرفر الحي.
3. الفحوصات: `feature-syntax` أخضر، وكمان واحد من الاتنين دول:
   - `fast-lane-tests` أخضر، ومفيش issue `main-red` مفتوح.
   - أو `tests` أخضر.

   ولو check لسه شغال، الحالة «مستني». ولو check وقع، الحالة أحمر، إلا لو المسار التاني لسه ممكن يخضر.

## الأمان
- الـworkflow بيشتغل بـ`workflow_run` و`issues` بس، وده معناه إن النسخة اللي بتشتغل هي اللي على `main` دايماً، مش النسخة اللي جوه الـPR. الـlabel والـpush بيوصلوله عن طريق `merge-gate-trigger.yml`، وده workflow فاضي على `pull_request` مابيعملش حاجة غير إنه يخلص. اتعمل كده لإن GitHub بيقفل `pull_request_target` على الريبوهات الـpublic من الأول (startup_failure يوم 2026-12-07). وكمان بيعمل checkout لـ`main` بس، ومابيشغّلش كود من الـPR خالص. فالـPR مايقدرش يغيّر طريقة الحكم عليه.
- الـruleset (`docs/merge-gate-ruleset.json`) بيطلب `merge-gate` قبل أي دمج على `main`، ومابيغيّرش أي حاجة تانية.
  - **bypass للـadmin** (المالك والشات الرئيسي) للطوارئ، **من خلال PR بس** (`pull_request`).
  - **bypass لـGitHub Actions** (التطبيق 15368)، عشان «Stamp versions» يقدر يعمل push للـcommit بتاعه على `main`.
- اختبار `tests/merge-gate.mjs` بيحرس الحاجات دي: القرار، وإن الـworkflow مابيدمجش ومابيشغّلش كود PR، وإن الكتابة الوحيدة هي الـstatus، وشكل الـruleset.

## التفعيل (الشات الرئيسي بيعمله بعد دمج الـPR ده، الشات الفرعي لأ)
```
R=repos/mohamedabdelaalhub/SSMPD-Swnw-Social-Media-Prduction-Dashboard
gh api -X PATCH $R -F allow_auto_merge=true
gh api -X POST $R/rulesets --input docs/merge-gate-ruleset.json
```
- قبل ما تفعّل الـruleset، اتأكد إن أي PR مفتوح ظهر عليه status اسمه `merge-gate`. لو مفيش، شغّله يدوي من Actions ← Merge gate ← Run workflow، أو ادفع أي label.
- **جرّب على PR تجريبي الأول:** علّمه وفعّل auto-merge، واتأكد إنه بيستنى الـstatus. لو GitHub قال «clean status» علطول لإن عندك bypass، يبقى الـbypass بتاع الـadmin بيفوّت البوابة. الحل وقتها: نشيل الـbypass بتاع الـadmin، والطوارئ تبقى بإن الـruleset يتعطّل مؤقتاً (`enforcement: disabled`).
- **إيقاف كل حاجة فوراً:** `gh api -X PUT $R/rulesets/<id> -f enforcement=disabled`، أو `allow_auto_merge=false`.

## طريقة الشغل اليومية (الشات الرئيسي)
1. راجع الـPR زي العادة: القواعد 9–12، وقسم «اللي اتشال»، والـdiff.
2. لو فيه migration: طبّقها على السيرفر الحي، وبعدين حط `migration-applied-<sha7>`.
3. حط `automerge-<sha7>`، وبعدين:
   `gh api -X PUT $R/pulls/<n>/ccr/auto_merge -f merge_method=merge`
4. GitHub هيدمج لوحده أول ما `merge-gate` يخضر. وبعدها «Stamp versions»، وبعدها النشر.

**اللي اتشال:** مفيش حاجة. الدمج اليدوي بالطابور لسه شغال زي ما هو، بس بعد تفعيل الـruleset لازم `merge-gate` يكون أخضر الأول، أو تستخدم الـbypass بتاع الطوارئ.
