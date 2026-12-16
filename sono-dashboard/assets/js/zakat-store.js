/* ============================================================
   zakat-store.js — تخزين تاب «زكاة المال» عبر Supabase (مخطط legacy_dashboard)
   - zakat_settings: صف واحد id = 1 (سعر جرام الدهب 21، أمواله، احسب الأميدا ولا لأ).
   - zakat_payments: كل دفعة زكاة اتطلعت.
   للسوبر أدمن/المالك بس (RLS: legacy_dashboard.is_super()). بلا نسخة محلية عمداً.
   ============================================================ */
(function (root) {
'use strict';

function migrationErr(msg, table) {
  if (new RegExp('relation .*' + table + '.* does not exist|schema cache|Could not find the table', 'i').test(msg))
    return new Error(`جدول ${table} لسه مش موجود في قاعدة البيانات. لازم يتعمل الأول (ملف supabase/migrations/20261212950000_sono_zakat.sql).`);
  if (/row-level security|permission/i.test(msg))
    return new Error('تاب «زكاة المال» للمالك بس.');
  return new Error(msg);
}
function need(sb) { if (!sb) throw new Error('يحتاج تفعيل Supabase.'); }

async function loadSettings(sb) {
  need(sb);
  const { data, error } = await sb.from('zakat_settings')
    .select('gold_price_g21,gold_price_date,assets,include_amida').eq('id', 1).maybeSingle();
  if (error) throw migrationErr(error.message, 'zakat_settings');
  if (!data) return null;
  return {
    goldPrice: +data.gold_price_g21 || 0, goldDate: data.gold_price_date || '',
    assets: Array.isArray(data.assets) ? data.assets : [],
    includeAmida: data.include_amida !== false
  };
}
async function saveSettings(sb, s) {
  need(sb);
  const { error } = await sb.from('zakat_settings').upsert({
    id: 1, gold_price_g21: +s.goldPrice || 0, gold_price_date: s.goldDate || null,
    assets: s.assets || [], include_amida: s.includeAmida !== false,
    updated_at: new Date().toISOString()
  }, { onConflict: 'id' });
  if (error) throw migrationErr(error.message, 'zakat_settings');
}

async function listPayments(sb) {
  need(sb);
  const { data, error } = await sb.from('zakat_payments').select('*').order('paid_on', { ascending: true });
  if (error) throw migrationErr(error.message, 'zakat_payments');
  return data || [];
}
async function addPayment(sb, p) {
  need(sb);
  const { error } = await sb.from('zakat_payments').insert({
    paid_on: p.paidOn, amount: p.amount, currency: p.currency, fx_rate: p.fx,
    amount_egp: p.amountEgp, hawl_year: p.hawl, note: p.note || null, created_by: p.createdBy || null
  });
  if (error) throw migrationErr(error.message, 'zakat_payments');
}
async function deletePayment(sb, id) {
  need(sb);
  const { error } = await sb.from('zakat_payments').delete().eq('id', id);
  if (error) throw migrationErr(error.message, 'zakat_payments');
}

root.SonoZakatStore = { loadSettings, saveSettings, listPayments, addPayment, deletePayment };
})(window);
