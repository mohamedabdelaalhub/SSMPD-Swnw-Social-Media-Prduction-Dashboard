# الاختبارات الحية (`tests/*-live-rollback.sql`)

الاختبار الحي بيتبعت كله stdin لجسر السيرفر، وبيشتغل جوه transaction وبيتراجع في الآخر. عشان كده `\i` مش بيشتغل:
أي حاجة مشتركة **بتتنسخ حرفياً** جوه الاختبار.

## اختيار مستخدم «عادي» من دور معيّن

الحساب اللي `role` بتاعه `reception` (أو أي دور مش إداري) ممكن يكون عنده دور إضافي إداري في `admin_extra_roles`
(super_admin أو general_manager…). لو الاختبار اختاره، هيشتغل بصلاحيات الإداري، والاختبار مش هيختبر اللي المفروض يختبره
(اتكرر يوم 2026-12-05). انسخ ده، وغيّر الدور وأسماء المتغيرات بس:

```sql
-- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
select xr_a.id, xr_a.user_id into rec_admin, rec_uid
  from public.admins xr_a
 where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
   and not exists (select 1 from public.admin_extra_roles xr_e
                    where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
 order by xr_a.created_at, xr_a.id
 limit 1;
if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
```

- الأسماء `xr_a` و`xr_e` مقصودة: مستحيل تتصادم مع متغيّر plpgsql. لو المتغيّر `r record` والـalias جوه الاستعلام اسمه `r` كمان،
  `r.id` بيبقى ambiguous والاختبار بيقع.
- لما الدور نفسه إداري (`super_admin`، `general_manager`، `financial_manager`، `head_nursing`، `accountant`، `owner`)
  الاستبعاد مش مطلوب.

## الحارس

`tests/live-rollback-fixtures.mjs` (ci:fast) بيلف على كل `tests/*-live-rollback.sql`:

1. أي اختيار لحساب واحد (`into` / `limit 1`) من `admins` بدور مش إداري (`role = 'reception'` …) **من غير** `admin_extra_roles`
   ← بيقع. الملفات القديمة اللي كانت كده يوم 2026-12-05 متسجّلة في الحارس، فبتطلع **تحذير بس** بعددها. أي اختيار جديد
   أو ملف جديد بيقع. لما ملف قديم يتصلّح، رقمه بينزل لوحده.
2. alias في استعلام اسمه زي متغيّر `record` أو `%rowtype` في نفس الـblock ← بيقع.
