// ci:fast
// 20270104130000: «no allergy» is understood when every part of the text says so; one part that names anything keeps the warning. Real allergy_norm / allergy_none of the server, letter for letter.
const assert = require('node:assert/strict'), fs = require('fs'), path = require('path'), { PGlite } = require('@electric-sql/pglite'), read = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
(async () => {
  const src = read('supabase/migrations/20261224320000_allergy_notes_safety.sql'), db = await PGlite.create(), fn = n => src.slice(src.indexOf('create function public.' + n), src.indexOf('$$;', src.indexOf('create function public.' + n)) + 3);
  await db.exec('create role anon; create role authenticated;' + fn('allergy_norm') + fn('allergy_none'));
  const none = async t => (await db.query('select public.allergy_none($1) v', [t])).rows[0].v, body = async () => (await db.query(`select pg_get_functiondef('public.allergy_none(text)'::regprocedure) d`)).rows[0].d;
  assert.equal(await none('لا يوجد، مفيش'), false, 'the fault exists before the migration'); const before = await body(), M = read('supabase/migrations/20270104130000_allergy_none_words.sql');
  await db.exec(M); await assert.rejects(() => db.exec(M), /تم تطبيق/); await db.exec('rollback');
  for (const t of ['لا', 'لا يوجد', 'لا يوجد.', 'لا توجد حساسية', 'لا يوجد أي حساسية من الأدوية.', 'لا يوجد، مفيش', 'لا يوجد\nلا يوجد', 'لا توجد حساسية؛ لا', 'لا يعاني من حساسية', 'لا تعاني من أي حساسية', 'بدون حساسية', 'ليس لديه حساسية من الأدوية', 'ما عندوش حساسية', 'معندهاش', 'NKDA', 'None', 'no known drug allergies', 'no allergies']) assert.equal(await none(t), true, t);
  for (const t of ['لا يوجد، بنسلين', 'بنسلين، لا يوجد', 'لا توجد حساسية إلا من السلفا', 'لا يوجد غير البنسلين', 'بنسلين', 'لا يعاني من حساسية، أسبرين', 'لا يتحمل الأسبرين', 'لا يعرف', 'لا/نعم', 'نعم', 'حساسية', 'لا توجد حساسية من الطعام', 'no penicillin', '،', '', null]) assert.equal(await none(t), false, String(t));
  await db.exec(read('supabase/rollbacks/20270104130000_allergy_none_words.rollback.sql')); assert.equal(await body(), before, 'rollback letter for letter'); await db.close();
  console.log('PASS allergy «none»: every part must say so');
})().catch(e => { console.error(e); process.exit(1); });
