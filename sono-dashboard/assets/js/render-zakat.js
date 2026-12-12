/* ============================================================
   render-zakat.js — تاب «زكاة المال» (قرار المالك 2026-12-12، «طبّقها» بعد العينة)
   - الحول: رمضان كل سنة (هجري). المالك بيطلع الزكاة في رمضان أو مع العيد،
     وبيطلع دفعات خلال السنة؛ كل دفعة بتتخصم من المستحق (تعجيل زكاة).
   - المستحق = 2.5% من صافي أمواله يوم الحول، لو الصافي وصل النصاب
     (85 جرام دهب عيار 21 — دار الإفتاء المصرية، فتوى 21692).
   - أمواله: الكاش والبنك (فيه المرتب المتوفر)، أرباح سونو اللي استلمها ولسه معاه،
     عائد مستشفى زمزم، الدهب اللي شايله (جنيهات وجرامات)، الكريبتو بسعر السوق، ناقص الديون اللي عليه.
   - الدهب (قرار المالك 2026-12-12، «صحيح» على العينة): بيكتب عدد الجنيهات الدهب والجرامات عيار 21؛
     الجنيه الدهب = 8 جرام عيار 21، والقيمة = الجرامات × سعر الجرام اللي فوق (نفس سعر النصاب).
     مبنى العيادة وأجهزتها وفرشها مش بيتزكّى (فتوى 21759)، فمش موجودين هنا.
   - استثمار الأميدا بيتحسب تلقائي من تاب الأميدا: مبلغه هو بس (مش فلوس الشركاء)
     × سعر صرف ألاميدا.
   - كل الحسابات بالجنيه؛ الدولار والدرهم بيتحوّلوا بسعر اليوم اللي بيكتبه.
   خانات الإدخال بتتبني مرة واحدة؛ الكتابة بتحدّث النتائج بس (عشان التركيز ما يضيعش).
   ============================================================ */
(function (root) {
'use strict';
const C = root.SonoCharts;
const esc = C ? C.esc : (s => String(s == null ? '' : s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c])));
const LOC = 'en-US';
const nf = (v, d) => (+v || 0).toLocaleString(LOC, { maximumFractionDigits: d == null ? 0 : d, minimumFractionDigits: 0 });
const fmt = v => nf(Math.round(+v || 0));
const eg = v => fmt(v) + ' ج';
const numS = s => `<span class="num">${esc(s)}</span>`;
const ZS = () => root.SonoZakatStore;

const RATE = 2.5;           /* % */
const NISAB_GRAMS = 85;     /* جرام دهب عيار 21 */
const POUND_GRAMS = 8;      /* الجنيه الدهب = 8 جرام عيار 21 */
const CURS = [{ k: 'EGP', t: 'جنيه' }, { k: 'USD', t: 'دولار' }, { k: 'AED', t: 'درهم' }];
const curName = k => (CURS.find(c => c.k === k) || {}).t || k;
const ASSETS = [
  { k: 'cash', label: 'الكاش والبنك', hint: 'فيه مرتبك اللي متوفر معاك' },
  { k: 'sono', label: 'أرباح سونو اللي معاك', hint: 'الأرباح اللي استلمتها ولسه معاك. لو حطيتها في البنك ماتكتبهاش هنا تاني' },
  { k: 'zamzam', label: 'عائد مستشفى زمزم', hint: 'لما يبتدي يطلع' },
  { k: 'goldpcs', label: 'الدهب اللي شايله', hint: 'الجنيه الدهب = 8 جرام عيار 21، بسعر الجرام اللي فوق', pcs: true },
  /* المفتاح 'gold' فاضل زي ما هو عشان المتسجل ما يضيعش؛ كان «الدهب والكريبتو» */
  { k: 'gold', label: 'الكريبتو وأي استثمار تاني', hint: 'بسعر السوق يوم الحول' },
  { k: 'debts', label: 'ناقص: ديون عليك', hint: 'ديون مستحقة عليك دلوقتي', minus: true }
];
const DEFAULT_GOLD = { price: 5920, date: '2026-12-12' };

let st = null;        /* { goldPrice, goldDate, assets:[{k,amount,cur,fx} | {k:'goldpcs',pounds,grams}], includeAmida, amidaFx } */
let pays = [];
let amida = null;     /* { usd, fx, egp } أو null */
let ctxRef = null;
let elRef = null;
let selHawl = null;
let saveTimer = null;

/* ---------- تواريخ ---------- */
function parseD(s) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(s || ''));
  return m ? new Date(Date.UTC(+m[1], +m[2] - 1, +m[3])) : null;
}
function isoD(d) { return d.toISOString().slice(0, 10); }
function showD(s) {
  const d = parseD(s);
  return d ? `${String(d.getUTCDate()).padStart(2, '0')}/${String(d.getUTCMonth() + 1).padStart(2, '0')}/${d.getUTCFullYear()}` : '—';
}
function todayIso() {
  const n = new Date();
  return isoD(new Date(Date.UTC(n.getFullYear(), n.getMonth(), n.getDate())));
}
/* التقويم الهجري الجدولي (احتياطي لو المتصفح مش بيدعم أم القرى) */
function tabularHijri(d) {
  const jd = Math.floor(d.getTime() / 86400000) + 2440588;
  let l = jd - 1948440 + 10632;
  const n = Math.floor((l - 1) / 10631);
  l = l - 10631 * n + 354;
  const j = Math.floor((10985 - l) / 5316) * Math.floor((50 * l) / 17719) + Math.floor(l / 5670) * Math.floor((43 * l) / 15238);
  l = l - Math.floor((30 - j) / 15) * Math.floor((17719 * j) / 50) - Math.floor(j / 16) * Math.floor((15238 * j) / 43) + 29;
  const m = Math.floor((24 * l) / 709);
  return { y: 30 * n + j - 30, m, d: l - Math.floor((709 * m) / 24) };
}
let hijriFmt;
function hijri(d) {
  try {
    if (hijriFmt === undefined) hijriFmt = new Intl.DateTimeFormat('en-u-ca-islamic-umalqura-nu-latn', { timeZone: 'UTC', year: 'numeric', month: 'numeric', day: 'numeric' });
    if (hijriFmt) {
      const parts = hijriFmt.formatToParts(d);
      const g = t => +String((parts.find(p => p.type === t) || {}).value || '').replace(/\D/g, '');
      const r = { y: g('year'), m: g('month'), d: g('day') };
      if (r.y > 1300 && r.m >= 1 && r.m <= 12 && r.d >= 1) return r;
    }
  } catch (e) { hijriFmt = null; }
  return tabularHijri(d);
}
/* الدفعة بتتحسب لرمضان أنهي سنة: لحد رمضان (والعيد: أول أسبوع شوال) = رمضان نفس السنة، بعده = رمضان السنة الجاية */
function hawlOf(iso) {
  const d = parseD(iso);
  if (!d) return null;
  const h = hijri(d);
  return (h.m <= 9 || (h.m === 10 && h.d <= 7)) ? h.y : h.y + 1;
}
/* أول يوم رمضان لسنة هجرية (تقريبي حسب تقويم أم القرى) */
function ramadanStart(hy) {
  const now = parseD(todayIso());
  for (let i = -400; i <= 800; i++) {
    const d = new Date(now.getTime() + i * 86400000);
    const h = hijri(d);
    if (h.y === hy && h.m === 9 && h.d === 1) return isoD(d);
  }
  return '';
}

/* ---------- الحساب ---------- */
function goldGrams(a) {
  return (+a.pounds || 0) * POUND_GRAMS + (+a.grams || 0);
}
function toEgp(a, goldPrice) {
  if (a.k === 'goldpcs') return goldGrams(a) * (+goldPrice || 0);
  const amt = +a.amount || 0;
  if (!amt) return 0;
  return a.cur && a.cur !== 'EGP' ? amt * (+a.fx || 0) : amt;
}
function calc(s, amidaEgp, paid) {
  let plus = 0, minus = 0;
  (s.assets || []).forEach(a => {
    const def = ASSETS.find(x => x.k === a.k);
    const v = toEgp(a, s.goldPrice);
    if (def && def.minus) minus += v; else plus += v;
  });
  const am = s.includeAmida !== false ? (+amidaEgp || 0) : 0;
  const net = plus + am - minus;
  const gold = +s.goldPrice || 0;
  const nisab = gold * NISAB_GRAMS;
  const reached = gold > 0 ? net >= nisab : null;
  const due = reached === false || net <= 0 ? 0 : net * RATE / 100;
  const p = +paid || 0;
  return {
    plus, minus, amida: am, net, nisab, reached, due, paid: p,
    remaining: Math.max(due - p, 0), extra: Math.max(p - due, 0),
    pct: due > 0 ? Math.min(100, p / due * 100) : 0
  };
}
/* سعر الأميدا الخاص بالزكاة (قرار المالك 2026-12-12 «نحسب الاميدا علي سعر البنك»): لو مكتوب بيتحسب بيه،
   ولو فاضي بيتحسب بسعر تاب الأميدا. تاب الأميدا وسعره مش بيتغيروا. بيتحفظ جوه assets كـ {k:'amidafx', fx}
   عشان ما يحتاجش عمود جديد في قاعدة البيانات. */
function amidaFxUsed(s, a) {
  if (!a) return 0;
  return +s.amidaFx > 0 ? +s.amidaFx : (+a.fx || 0);
}
function amidaEgpOf(s, a) {
  return a ? (+a.usd || 0) * amidaFxUsed(s, a) : 0;
}
function toSave(s) {
  const extra = +s.amidaFx > 0 ? [{ k: 'amidafx', fx: +s.amidaFx }] : [];
  return { goldPrice: s.goldPrice, goldDate: s.goldDate, includeAmida: s.includeAmida, assets: s.assets.concat(extra) };
}
function paidFor(hy) {
  return pays.filter(p => +p.hawl_year === +hy).reduce((s, p) => s + (+p.amount_egp || 0), 0);
}

function normalize(saved) {
  const s = saved || {};
  const byK = {};
  (Array.isArray(s.assets) ? s.assets : []).forEach(a => { if (a && a.k) byK[a.k] = a; });
  return {
    goldPrice: s.goldPrice != null && s.goldPrice !== '' ? +s.goldPrice : DEFAULT_GOLD.price,
    goldDate: s.goldDate || (saved ? '' : DEFAULT_GOLD.date),
    includeAmida: s.includeAmida !== false,
    amidaFx: byK.amidafx && +byK.amidafx.fx > 0 ? +byK.amidafx.fx : '',
    assets: ASSETS.map(d => {
      const a = byK[d.k] || {};
      if (d.pcs) return { k: d.k, pounds: a.pounds === '' || a.pounds == null ? '' : +a.pounds, grams: a.grams === '' || a.grams == null ? '' : +a.grams };
      return { k: d.k, amount: a.amount === '' || a.amount == null ? '' : +a.amount, cur: CURS.some(c => c.k === a.cur) ? a.cur : 'EGP', fx: a.fx === '' || a.fx == null ? '' : +a.fx };
    })
  };
}

function debSave() {
  if (!ctxRef || !ctxRef.canWrite) return;
  clearTimeout(saveTimer);
  saveTimer = setTimeout(async () => {
    try { await ZS().saveSettings(ctxRef.sb, toSave(st)); say('#zkSaveMsg', ''); }
    catch (e) { say('#zkSaveMsg', e.message || String(e), false); }
  }, 700);
}
function say(sel, t, ok) {
  const x = root.document.querySelector(sel);
  if (x) x.innerHTML = t ? `<p class="note" style="color:${ok ? 'var(--moss)' : 'var(--clay)'}">${esc(t)}</p>` : '';
}

/* ============================================================
   العرض
   ============================================================ */
async function render(el, ctx) {
  ctx = ctx || {};
  ctxRef = { sb: ctx.sb || null, canWrite: !!ctx.isSuper && ctx.canWrite !== false, isSuper: !!ctx.isSuper };
  elRef = el;
  closePayModal();
  if (!ctxRef.isSuper) {
    el.innerHTML = '<div class="card"><h2>زكاة المال</h2><p class="note">التاب ده للمالك بس.</p></div>';
    return;
  }
  el.innerHTML = '<p class="note">جارٍ تحميل حساب الزكاة…</p>';
  const errs = [];
  let saved = null;
  try { saved = await ZS().loadSettings(ctxRef.sb); } catch (e) { errs.push(e.message || String(e)); }
  try { pays = await ZS().listPayments(ctxRef.sb); } catch (e) { pays = []; if (!errs.includes(e.message)) errs.push(e.message || String(e)); }
  amida = null;
  try {
    if (root.SonoAmidaStore) {
      const a = await root.SonoAmidaStore.loadSettings(ctxRef.sb);
      if (a && +a.principal > 0) amida = { usd: +a.principal, fx: +a.exchangeRate || 0, egp: +a.principal * (+a.exchangeRate || 0) };
    }
  } catch (e) { amida = null; }
  st = normalize(saved);
  const cur = hawlOf(todayIso());
  if (selHawl == null) selHawl = cur;
  paint(el, errs);
}

function hawlOptions() {
  const cur = hawlOf(todayIso());
  const set = new Set([cur]);
  pays.forEach(p => { if (+p.hawl_year) set.add(+p.hawl_year); });
  return [...set].sort((a, b) => b - a);
}

function paint(el, errs) {
  const cur = hawlOf(todayIso());
  const rs = ramadanStart(cur);
  const dis = ctxRef.canWrite ? '' : 'disabled';
  const hs = hawlOptions();
  el.innerHTML = `
    ${errs && errs.length ? `<div class="notice"><h3>حساب الزكاة لسه مش جاهز</h3><ul>${errs.map(e => `<li><span>—</span><div>${esc(e)}</div></li>`).join('')}</ul></div>` : ''}
    <div class="card" id="zkHead">
      <h2>زكاة المال</h2>
      <div class="note">الحول: رمضان كل سنة (الجاي رمضان ${numS(cur)} هـ${rs ? `، حوالي ${numS(showD(rs))}` : ''}) · كل الحسابات بالجنيه</div>
      ${hs.length > 1 ? `<div class="frow"><div class="fld narrow"><label for="zkHawl">الحول</label>
        <select id="zkHawl">${hs.map(h => `<option value="${h}"${h === selHawl ? ' selected' : ''}>رمضان ${h} هـ${h === cur ? ' (الحالي)' : ''}</option>`).join('')}</select></div></div>` : ''}
    </div>
    <div id="zkResults"></div>

    <div class="card" id="zkAssets">
      <h2>أموالك يوم الحول</h2>
      <div class="note">اكتب اللي معاك دلوقتي وعدّله كل ما يتغير، والمستحق بيتحسب لوحده. الدولار والدرهم بسعر الصرف اللي تكتبه.</div>
      <div class="frow">
        <div class="fld narrow"><label for="zkGold">سعر جرام الدهب عيار 21 (جنيه)</label>
          <input type="number" id="zkGold" min="0" step="10" value="${st.goldPrice || ''}" placeholder="5920" ${dis}></div>
        <div class="fld narrow"><label for="zkGoldDate">بتاريخ</label>
          <input type="date" id="zkGoldDate" value="${esc(st.goldDate || '')}" ${dis}></div>
      </div>
      <div class="tscroll"><table>
        <thead><tr><th>البند</th><th>المبلغ</th><th>العملة</th><th>سعر الصرف</th><th>بالجنيه</th></tr></thead>
        <tbody>
          ${st.assets.map((a, i) => assetRow(a, i, dis)).join('')}
          <tr id="zkAmidaRow"><td>استثمار الأميدا<div style="color:var(--muted);font-size:12px">رأس مالك من تاب الأميدا، بسعر الصرف اللي تكتبه هنا</div></td>
            <td colspan="3">${amida
              ? `<div style="display:flex;flex-wrap:wrap;gap:10px;align-items:center">
                   <label style="display:inline-flex;gap:6px;align-items:center"><input type="checkbox" id="zkAmidaOn" ${st.includeAmida ? 'checked' : ''} ${dis}> احسبه في الزكاة</label>
                   <label style="display:inline-flex;gap:6px;align-items:center">$${esc(fmt(amida.usd))} ×
                     <input type="number" id="zkAmidaFx" min="0" step="0.01" value="${st.amidaFx === '' ? '' : st.amidaFx}" placeholder="${esc(nf(amida.fx, 2))}" aria-label="سعر صرف الأميدا في الزكاة" style="width:90px" ${dis}></label>
                 </div>
                 <div id="zkAmidaFxNote" style="color:var(--muted);font-size:12px;margin-top:4px"></div>`
              : '<span class="note">مفيش مبلغ ليك مكتوب في تاب الأميدا.</span>'}</td>
            <td class="n" id="zkAmidaEgp"></td></tr>
          <tr style="font-weight:700"><td>صافي أموالك</td><td colspan="3"></td><td class="n" id="zkNet"></td></tr>
        </tbody></table></div>
      <div id="zkSaveMsg"></div>
    </div>

    <div class="card" id="zkPaysCard">
      <h2>دفعات الزكاة اللي طلعتها</h2>
      ${ctxRef.canWrite ? '<div class="frow"><button class="btn sm" id="zkAddPay" type="button">+ تسجيل دفعة زكاة</button></div>' : ''}
      <div id="zkPays"></div>
    </div>

    <div class="card" id="zkHow">
      <h2>إزاي بيتحسب</h2>
      <ul class="note" style="margin:0;padding-inline-start:18px;line-height:1.9">
        <li>المستحق = ${numS(nf(RATE, 1))}% من صافي أموالك يوم الحول، لو الصافي وصل النصاب (${numS(NISAB_GRAMS)} جرام دهب عيار 21).</li>
        <li>كل دفعة بتطلعها خلال السنة بتتخصم من المستحق، والباقي تطلعه في رمضان.</li>
        <li>مبنى العيادة وأجهزتها وفرشها مالهمش زكاة؛ اللي بيتحسب هو الفلوس والأرباح اللي معاك (دار الإفتاء المصرية).</li>
      </ul>
    </div>`;
  wire(el);
  renderResults(el);
  renderPays(el);
}

function assetRow(a, i, dis) {
  const d = ASSETS[i];
  if (d.pcs) {
    return `<tr class="zkRow zkPcs" data-i="${i}">
    <td>${esc(d.label)}<div style="color:var(--muted);font-size:12px">${esc(d.hint)}</div></td>
    <td colspan="3"><div style="display:flex;flex-wrap:wrap;gap:8px;align-items:center">
      <label style="display:inline-flex;gap:6px;align-items:center"><input type="number" class="zkPounds" min="0" step="1" value="${a.pounds === '' ? '' : a.pounds}" placeholder="0" style="width:80px" ${dis}> جنيه دهب</label>
      <span>+</span>
      <label style="display:inline-flex;gap:6px;align-items:center"><input type="number" class="zkGrams" min="0" step="0.1" value="${a.grams === '' ? '' : a.grams}" placeholder="0" style="width:80px" ${dis}> جرام عيار 21</label>
    </div><div class="zkPcsNote" style="color:var(--muted);font-size:12px;margin-top:4px"></div></td>
    <td class="n zkEgp"></td></tr>`;
  }
  return `<tr class="zkRow" data-i="${i}">
    <td>${esc(d.label)}<div style="color:var(--muted);font-size:12px">${esc(d.hint)}</div></td>
    <td><input type="number" class="zkAmt" min="0" step="1000" value="${a.amount === '' ? '' : a.amount}" placeholder="0" aria-label="${esc(d.label)}" style="width:130px" ${dis}></td>
    <td><select class="zkCur" aria-label="العملة" ${dis}>${CURS.map(c => `<option value="${c.k}"${c.k === a.cur ? ' selected' : ''}>${c.t}</option>`).join('')}</select></td>
    <td><input type="number" class="zkFx" min="0" step="0.01" value="${a.fx === '' ? '' : a.fx}" placeholder="سعر اليوم" aria-label="سعر الصرف" style="width:100px" ${a.cur === 'EGP' ? 'disabled' : dis}></td>
    <td class="n zkEgp"></td></tr>`;
}

function wire(el) {
  const h = el.querySelector('#zkHawl');
  if (h) h.addEventListener('change', () => { selHawl = +h.value; renderResults(el); renderPays(el); });
  if (!ctxRef.canWrite) return;
  const g = el.querySelector('#zkGold'), gd = el.querySelector('#zkGoldDate');
  g.addEventListener('input', () => { st.goldPrice = g.value === '' ? '' : +g.value; debSave(); renderResults(el); });
  gd.addEventListener('change', () => { st.goldDate = gd.value; debSave(); });
  const am = el.querySelector('#zkAmidaOn');
  if (am) am.addEventListener('change', () => { st.includeAmida = am.checked; debSave(); renderResults(el); });
  const ax = el.querySelector('#zkAmidaFx');
  if (ax) ax.addEventListener('input', () => { st.amidaFx = ax.value === '' || !(+ax.value > 0) ? '' : +ax.value; debSave(); renderResults(el); });
  el.querySelectorAll('.zkRow').forEach(row => {
    const a = st.assets[+row.dataset.i];
    if (ASSETS[+row.dataset.i].pcs) {
      const pd = row.querySelector('.zkPounds'), gr = row.querySelector('.zkGrams');
      pd.addEventListener('input', () => { a.pounds = pd.value === '' ? '' : +pd.value; debSave(); renderResults(el); });
      gr.addEventListener('input', () => { a.grams = gr.value === '' ? '' : +gr.value; debSave(); renderResults(el); });
      return;
    }
    const amt = row.querySelector('.zkAmt'), cur = row.querySelector('.zkCur'), fx = row.querySelector('.zkFx');
    amt.addEventListener('input', () => { a.amount = amt.value === '' ? '' : +amt.value; debSave(); renderResults(el); });
    fx.addEventListener('input', () => { a.fx = fx.value === '' ? '' : +fx.value; debSave(); renderResults(el); });
    cur.addEventListener('change', () => {
      a.cur = cur.value;
      fx.disabled = a.cur === 'EGP';
      if (a.cur === 'EGP') { a.fx = ''; fx.value = ''; } else fx.focus();
      debSave(); renderResults(el);
    });
  });
  el.querySelector('#zkAddPay').addEventListener('click', openPayModal);
}

/* ---------- النتائج: بتتكتب من جديد مع كل حرف ---------- */
function renderResults(el) {
  const cur = hawlOf(todayIso());
  const R = calc(st, amidaEgpOf(st, amida), paidFor(selHawl));
  el.querySelectorAll('.zkRow').forEach(row => {
    const a = st.assets[+row.dataset.i], d = ASSETS[+row.dataset.i];
    const v = toEgp(a, st.goldPrice);
    if (d.pcs) {
      const gm = goldGrams(a);
      row.querySelector('.zkPcsNote').innerHTML = gm ? `${numS(nf(gm, 1))} جرام عيار 21${st.goldPrice > 0 ? ` × ${numS(fmt(st.goldPrice))}` : ''}` : '';
      row.querySelector('.zkEgp').innerHTML = gm && !(st.goldPrice > 0) ? '<span style="color:var(--clay);font-size:12px">اكتب سعر الجرام فوق</span>' : (v ? numS(eg(v)) : '—');
      return;
    }
    const missFx = a.cur !== 'EGP' && +a.amount > 0 && !(+a.fx > 0);
    row.querySelector('.zkEgp').innerHTML = missFx ? '<span style="color:var(--clay);font-size:12px">اكتب سعر الصرف</span>' : (v ? (d.minus ? '- ' : '') + numS(eg(v)) : '—');
  });
  const ae = el.querySelector('#zkAmidaEgp');
  if (ae) ae.innerHTML = amida ? (st.includeAmida ? numS(eg(amidaEgpOf(st, amida))) : '<span style="color:var(--muted)">مش محسوب</span>') : '—';
  const an = el.querySelector('#zkAmidaFxNote');
  if (an && amida) an.innerHTML = +st.amidaFx > 0
    ? `بسعر ${numS(nf(st.amidaFx, 2))} للزكاة بس · سعر تاب الأميدا ${numS(nf(amida.fx, 2))} زي ما هو`
    : `فاضي = بسعر تاب الأميدا ${numS(nf(amida.fx, 2))}`;
  const net = el.querySelector('#zkNet');
  if (net) net.innerHTML = numS(eg(R.net));

  const box = el.querySelector('#zkResults');
  if (!box) return;
  if (selHawl !== cur) {
    box.innerHTML = `<div class="kpis"><div class="kpi k4"><div class="lbl">اللي دفعته لزكاة رمضان ${esc(String(selHawl))}</div><div class="val">${numS(fmt(R.paid))}<span class="unit">جنيه</span></div>
      <div class="foot">المستحق والباقي بيتحسبوا للحول الحالي (رمضان ${esc(String(cur))}) بس.</div></div></div>`;
    return;
  }
  const nisabFoot = st.goldPrice > 0 ? `${NISAB_GRAMS} جرام × ${fmt(st.goldPrice)}` : 'اكتب سعر جرام الدهب تحت';
  const dueFoot = R.reached === false ? 'صافي أموالك أقل من النصاب، فمفيش زكاة' : `${nf(RATE, 1)}% من ${eg(R.net)}`;
  box.innerHTML = `<div class="kpis">
      <div class="kpi"><div class="lbl">المستحق عليك</div><div class="val">${numS(fmt(R.due))}<span class="unit">جنيه</span></div><div class="foot">${esc(dueFoot)}</div></div>
      <div class="kpi k3"><div class="lbl">اللي دفعته</div><div class="val">${numS(fmt(R.paid))}<span class="unit">جنيه</span></div><div class="foot">${numS(pays.filter(p => +p.hawl_year === +selHawl).length)} دفعة لزكاة رمضان ${numS(selHawl)}</div></div>
      <div class="kpi k4"><div class="lbl">الباقي</div><div class="val">${numS(fmt(R.remaining))}<span class="unit">جنيه</span></div><div class="foot">${R.extra > 0 ? `دفعت زيادة ${esc(eg(R.extra))}` : 'تطلعه في رمضان'}</div></div>
      <div class="kpi"><div class="lbl">النصاب</div><div class="val">${numS(fmt(R.nisab))}<span class="unit">جنيه</span></div><div class="foot">${esc(nisabFoot)}</div></div>
    </div>
    <div class="card" style="padding:12px 16px">
      <div style="display:flex;justify-content:space-between;font-size:13px;margin-bottom:6px"><span>طلعت ${numS(nf(R.pct, 0))}% من المستحق</span><span style="color:var(--muted)">${numS(eg(R.paid))} من ${numS(eg(R.due))}</span></div>
      <div id="zkBar" role="progressbar" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${Math.round(R.pct)}" style="height:10px;border-radius:6px;background:#E4E9F2;overflow:hidden">
        <div style="height:100%;width:${R.pct.toFixed(1)}%;background:#0F369D"></div></div>
    </div>`;
}

function renderPays(el) {
  const box = el.querySelector('#zkPays');
  if (!box) return;
  const rows = pays.filter(p => +p.hawl_year === +selHawl).sort((a, b) => String(a.paid_on).localeCompare(String(b.paid_on)));
  const total = rows.reduce((s, p) => s + (+p.amount_egp || 0), 0);
  const cw = ctxRef.canWrite;
  box.innerHTML = rows.length ? `<div class="tscroll"><table>
      <thead><tr><th>التاريخ</th><th>المبلغ كما دفعته</th><th>بالجنيه بسعر اليوم ده</th><th>ملاحظة</th>${cw ? '<th></th>' : ''}</tr></thead>
      <tbody>${rows.map(p => `<tr>
        <td class="n">${numS(showD(p.paid_on))}</td>
        <td class="n">${numS(fmt(p.amount))} ${esc(curName(p.currency))}${p.currency !== 'EGP' ? `<div style="color:var(--muted);font-size:12px">بسعر ${numS(nf(p.fx_rate, 2))}</div>` : ''}</td>
        <td class="n">${numS(eg(p.amount_egp))}</td>
        <td>${esc(p.note || '')}</td>
        ${cw ? `<td><button type="button" class="btn ghost sm zkDelPay" data-id="${esc(p.id)}">حذف</button></td>` : ''}</tr>`).join('')}
        <tr style="font-weight:700"><td>الإجمالي</td><td></td><td class="n">${numS(eg(total))}</td><td></td>${cw ? '<td></td>' : ''}</tr>
      </tbody></table></div>`
    : `<p class="note">لسه مفيش دفعات متسجلة لزكاة رمضان ${numS(selHawl)}.</p>`;
  box.querySelectorAll('.zkDelPay').forEach(b => b.addEventListener('click', async () => {
    const p = pays.find(x => String(x.id) === b.dataset.id);
    if (!p || !root.confirm(`حذف دفعة ${showD(p.paid_on)} (${eg(p.amount_egp)})؟`)) return;
    b.disabled = true;
    try {
      await ZS().deletePayment(ctxRef.sb, p.id);
      pays = pays.filter(x => x !== p);
      renderResults(el); renderPays(el);
    } catch (e) { b.disabled = false; root.alert(e.message || String(e)); }
  }));
}

/* ============================================================
   نافذة تسجيل دفعة
   ============================================================ */
function closePayModal() {
  const m = root.document.getElementById('zkPayModal');
  if (m) m.remove();
  root.document.removeEventListener('keydown', onKey);
}
function onKey(e) { if (e.key === 'Escape') closePayModal(); }

function openPayModal() {
  closePayModal();
  const t = todayIso(), cur = hawlOf(t);
  const m = root.document.createElement('div');
  m.className = 'modal';
  m.id = 'zkPayModal';
  m.innerHTML = `<div class="mbox" role="dialog" aria-modal="true" aria-labelledby="zkPayTitle">
    <div class="mhead"><h2 id="zkPayTitle">تسجيل دفعة زكاة</h2>
      <button class="btn ghost icon" id="zkPayClose" type="button" title="إغلاق" aria-label="إغلاق">×</button></div>
    <div class="mbody">
      <div class="frow">
        <div class="fld narrow"><label for="zkPDate">تاريخ الدفع</label><input type="date" id="zkPDate" value="${t}"></div>
        <div class="fld narrow"><label for="zkPAmt">المبلغ</label><input type="number" id="zkPAmt" min="0" step="100" placeholder="10000"></div>
        <div class="fld narrow"><label for="zkPCur">العملة</label><select id="zkPCur">${CURS.map(c => `<option value="${c.k}">${c.t}</option>`).join('')}</select></div>
        <div class="fld narrow"><label for="zkPFx">سعر الصرف يومها</label><input type="number" id="zkPFx" min="0" step="0.01" placeholder="سعر اليوم" disabled></div>
      </div>
      <div class="frow">
        <div class="fld narrow"><label for="zkPHawl">بتتحسب لزكاة</label>
          <select id="zkPHawl">${[cur + 1, cur, cur - 1].map(h => `<option value="${h}"${h === cur ? ' selected' : ''}>رمضان ${h} هـ</option>`).join('')}</select></div>
        <div class="fld"><label for="zkPNote">ملاحظة (اختياري)</label><input type="text" id="zkPNote" placeholder="مثلاً: لأسرة محتاجة"></div>
      </div>
      <p class="note" id="zkPPreview"></p>
      <div class="frow" style="gap:8px">
        <button class="btn sm" id="zkPaySave" type="button">حفظ الدفعة</button>
        <button class="btn ghost sm" id="zkPayCancel" type="button">إلغاء</button>
      </div>
      <div id="zkPMsg"></div>
    </div></div>`;
  root.document.body.appendChild(m);
  m.addEventListener('click', e => { if (e.target === m) closePayModal(); });
  root.document.addEventListener('keydown', onKey);

  const q = s => m.querySelector(s);
  const dEl = q('#zkPDate'), aEl = q('#zkPAmt'), cEl = q('#zkPCur'), fEl = q('#zkPFx'), hEl = q('#zkPHawl');
  let hawlTouched = false;
  const read = () => {
    const amount = +aEl.value || 0, currency = cEl.value, fx = currency === 'EGP' ? 1 : (+fEl.value || 0);
    return { paidOn: dEl.value, amount, currency, fx, amountEgp: amount * fx, hawl: +hEl.value, note: q('#zkPNote').value.trim() };
  };
  const preview = () => {
    const p = read();
    q('#zkPPreview').innerHTML = p.amount > 0 && p.fx > 0
      ? `= ${numS(eg(p.amountEgp))} بتتخصم من زكاة رمضان ${numS(p.hawl)} هـ`
      : '';
  };
  dEl.addEventListener('change', () => {
    const h = hawlOf(dEl.value);
    if (h && !hawlTouched) {
      if (![...hEl.options].some(o => +o.value === h)) hEl.insertAdjacentHTML('beforeend', `<option value="${h}">رمضان ${h} هـ</option>`);
      hEl.value = String(h);
    }
    preview();
  });
  hEl.addEventListener('change', () => { hawlTouched = true; preview(); });
  aEl.addEventListener('input', preview);
  fEl.addEventListener('input', preview);
  cEl.addEventListener('change', () => { fEl.disabled = cEl.value === 'EGP'; if (fEl.disabled) fEl.value = ''; else fEl.focus(); preview(); });
  q('#zkPayClose').addEventListener('click', closePayModal);
  q('#zkPayCancel').addEventListener('click', closePayModal);
  q('#zkPaySave').addEventListener('click', async () => {
    const p = read();
    const bad = !parseD(p.paidOn) ? 'اكتب تاريخ الدفع.'
      : !(p.amount > 0) ? 'اكتب المبلغ.'
      : !(p.fx > 0) ? 'اكتب سعر الصرف يوم ما دفعت.' : '';
    if (bad) { say('#zkPMsg', bad, false); return; }
    const u = root.SonoAuth ? root.SonoAuth.user() : null;
    p.amountEgp = Math.round(p.amountEgp * 100) / 100;
    p.createdBy = u ? (u.name || u.email || '') : '';
    const btn = q('#zkPaySave');
    btn.disabled = true;
    try {
      await ZS().addPayment(ctxRef.sb, p);
      pays = await ZS().listPayments(ctxRef.sb);
      closePayModal();
      if (elRef) {
        if (p.hawl !== selHawl) { selHawl = p.hawl; paint(elRef, null); }
        else { renderResults(elRef); renderPays(elRef); }
      }
    } catch (e) { btn.disabled = false; say('#zkPMsg', e.message || String(e), false); }
  });
  aEl.focus();
}

root.SonoRenderZakat = { render, _calc: { calc, hawlOf, hijri, tabularHijri, toEgp, goldGrams, normalize, amidaEgpOf, toSave, RATE, NISAB_GRAMS, POUND_GRAMS } };
})(window);
