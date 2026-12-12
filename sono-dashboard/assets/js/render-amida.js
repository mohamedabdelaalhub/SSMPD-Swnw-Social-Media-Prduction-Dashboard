/* ============================================================
   render-amida.js — تاب «استثمار ألاميدا» (توزيع أرباح الأميدا)
   الشروط من أول يناير 2027 (قرار المالك 2026-12-12):
   - ألاميدا بتدّي نسبة سنوية (38%) على أي مبلغ بالدولار، بتُصرف كل
     4 شهور (3 مرات في السنة)، والصرف بالجنيه بسعر 86 جنيه للدولار.
   - كل شريك له مبلغه ونسبته وسعر صرفه (مثلاً 25% و75 جنيه).
     الفرق بين نسبة ألاميدا ونسبته = هامش ربح المالك، والفرق بين سعر
     ألاميدا وسعره = مكسب فرق الصرف للمالك.
   - وقت الصرف 4 حالات: الاتنين بالدولار، الاتنين بالجنيه، الشريك
     بالجنيه والمالك بالدولار، الشريك بالدولار والمالك بالجنيه.
   - الشروط القديمة (35% و75 جنيه) بتفضل في الأرشيف كسجل.
   البيانات في نفس جدول amida_settings (بدون تغيير في القاعدة):
   principal = مبلغ المالك نفسه، annual_rate = نسبة ألاميدا،
   exchange_rate = سعر صرف ألاميدا، partners = الشركاء بالشكل الجديد
   {id,name,amount,rate,fx,start,end,payouts:[…]}.

   ملحوظة تصميم مهمة: خانات الإدخال تُبنى مرة واحدة بس (عند التحميل
   أو إضافة/حذف شريك). الكتابة في خانة بتحدّث النتائج بس، وإلا المتصفح
   يفقد التركيز بعد كل حرف (مشكلة وقعت فعلاً وأُصلحت).
   ============================================================ */
(function (root) {
'use strict';
const C = root.SonoCharts;
const esc = C.esc;
const LOC = 'en-US';
const nf = (v, d) => (+v || 0).toLocaleString(LOC, { maximumFractionDigits: d == null ? 0 : d, minimumFractionDigits: 0 });
const fmt = v => nf(Math.round(+v || 0));
const usd = v => '$' + fmt(v);
const eg = v => fmt(v) + ' ج';
const pc = v => nf(v, 2) + '%';
const numS = s => `<span class="num">${esc(s)}</span>`;
const PS = () => root.SonoPartnersStore;
const AM = () => root.SonoAmidaStore;
const uid = () => (PS() && PS().uid) ? PS().uid() : 'p' + Date.now().toString(36) + Math.random().toString(36).slice(2, 7);

const NEW_TERMS = { rate: 38, fx: 86, start: '2027-01-01', end: '2027-12-31' };
const OLD_NOTE = 'الشروط القديمة (35% وسعر صرف 75 جنيه) قبل يناير 2027';
const CASES = [
  { k: 'uu', t: 'الاتنين بالدولار' },
  { k: 'ee', t: 'الاتنين بالجنيه' },
  { k: 'eu', t: 'هو بالجنيه وانت بالدولار' },
  { k: 'ue', t: 'هو بالدولار وانت بالجنيه' }
];
const caseName = k => (CASES.find(c => c.k === k) || {}).t || k;

let st = null;          /* { principal, annualRate, exchangeRate, deduction, partners:[…] } */
let saveTimer = null;
let ctxRef = null;      /* { sb, canWrite, isSuper } */
let legacy = false;     /* الإعداد المحفوظ لسه بالشكل القديم (نسبة من المبلغ الكلي) */
let subTab = 'partners';
let elRef = null;

/* ---------- تواريخ (نص yyyy-mm-dd، أرقام إنجليزي) ---------- */
function parseD(s) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(s || ''));
  return m ? new Date(Date.UTC(+m[1], +m[2] - 1, +m[3])) : null;
}
function isoD(d) { return d.toISOString().slice(0, 10); }
function showD(s) {
  const d = parseD(s);
  return d ? `${String(d.getUTCDate()).padStart(2, '0')}/${String(d.getUTCMonth() + 1).padStart(2, '0')}/${d.getUTCFullYear()}` : '—';
}
function addMonths(d, n) {
  const y = d.getUTCFullYear(), m = d.getUTCMonth() + n, day = d.getUTCDate();
  const last = new Date(Date.UTC(y, m + 1, 0)).getUTCDate();
  return new Date(Date.UTC(y, m, Math.min(day, last)));
}
/* مواعيد الصرف: كل 4 شهور من البداية، لحد يوم بعد نهاية العقد */
function schedule(p) {
  const s = parseD(p.start), e = parseD(p.end);
  if (!s || !e || e < s) return [];
  const limit = new Date(e.getTime() + 86400000);
  const out = [];
  for (let i = 1; i <= 60; i++) {
    const d = addMonths(s, 4 * i);
    if (d > limit) break;
    out.push(isoD(d));
  }
  return out;
}

/* ---------- الحساب ---------- */
const isNewP = p => p && Object.prototype.hasOwnProperty.call(p, 'amount');
const isOldP = p => p && Object.prototype.hasOwnProperty.call(p, 'pct') && !isNewP(p);

function terms() {
  return { R: +st.annualRate || 0, X: +st.exchangeRate || 0, own: +st.principal || 0 };
}
/* دفعة واحدة (كل 4 شهور) لشريك */
function payout(p, T) {
  T = T || terms();
  const a = +p.amount || 0, r = +p.rate || 0, x = +p.fx || 0;
  const alam = a * T.R / 100 / 3;
  const mine = a * r / 100 / 3;
  const spread = alam - mine;
  const fxGain = mine * (T.X - x);
  return {
    a, r, x, alam, mine, spread, fxGain,
    partnerEgp: mine * x, spreadEgp: spread * T.X,
    cases: {
      uu: { partnerUsd: mine, partnerEgp: 0, himUsd: spread, himEgp: 0 },
      ee: { partnerUsd: 0, partnerEgp: mine * x, himUsd: 0, himEgp: spread * T.X + fxGain },
      eu: { partnerUsd: 0, partnerEgp: mine * x, himUsd: spread, himEgp: fxGain },
      ue: { partnerUsd: mine, partnerEgp: 0, himUsd: 0, himEgp: spread * T.X }
    }
  };
}
function validP(p) { return p && String(p.name || '').trim() && (+p.amount > 0); }

function totals() {
  const T = terms();
  const ps = st.partners.filter(validP);
  const rows = ps.map(p => {
    const a = +p.amount, r = +p.rate || 0, x = +p.fx || 0;
    return {
      p, a, alamYear: a * T.R / 100, mineYear: a * r / 100, mineYearEgp: a * r / 100 * x,
      marginYear: a * (T.R - r) / 100, fxYear: a * r / 100 * (T.X - x)
    };
  });
  const ownYear = T.own * T.R / 100;
  const marginYear = rows.reduce((s, r) => s + r.marginYear, 0);
  const fxYear = rows.reduce((s, r) => s + r.fxYear, 0);
  const partnersAmt = rows.reduce((s, r) => s + r.a, 0);
  return {
    T, rows, ownYear, marginYear, fxYear, partnersAmt,
    totalIn: T.own + partnersAmt,
    alamYear: (T.own + partnersAmt) * T.R / 100,
    partnersYear: rows.reduce((s, r) => s + r.mineYear, 0),
    hisYearUsd: ownYear + marginYear
  };
}

function debSave() {
  if (!ctxRef || !ctxRef.canWrite) return;
  clearTimeout(saveTimer);
  saveTimer = setTimeout(async () => {
    try { await AM().saveSettings(ctxRef.sb, st); } catch (e) { /* صامت أثناء الكتابة */ }
  }, 700);
}
async function saveNow() {
  clearTimeout(saveTimer);
  await AM().saveSettings(ctxRef.sb, st);
}

/* ============================================================
   العرض
   ============================================================ */
async function render(el, ctx) {
  ctx = ctx || {};
  const sb = ctx.sb || null;
  const canWrite = ctx.canWrite !== false;
  const isSuper = !!ctx.isSuper;
  ctxRef = { sb, canWrite, isSuper };
  elRef = el;

  el.innerHTML = `<p class="note">جارٍ تحميل بيانات ألاميدا…</p>`;
  let loadErr = null;
  try {
    st = await AM().loadSettings(sb);
  } catch (e) {
    loadErr = e.message || String(e);
    st = { principal: 0, annualRate: 0, exchangeRate: 0, deduction: 0, partners: [] };
  }
  st.partners = Array.isArray(st.partners) ? st.partners : [];
  const hasNew = st.partners.some(isNewP);
  legacy = st.partners.some(isOldP) ||
    (!hasNew && !loadErr && (+st.principal > 0) && (+st.annualRate > 0) && +st.annualRate !== NEW_TERMS.rate);
  if (!legacy && !hasNew) {
    if (!(+st.annualRate)) st.annualRate = NEW_TERMS.rate;
    if (!(+st.exchangeRate) || (+st.exchangeRate === 75 && !(+st.principal))) st.exchangeRate = NEW_TERMS.fx;
  }
  paint(el, loadErr);
}

function paint(el, loadErr) {
  closePartnerModal();
  const { canWrite } = ctxRef;
  el.innerHTML = `
    ${loadErr ? `<div class="notice"><h3>تعذّر تحميل الإعداد المحفوظ</h3><ul><li><span>—</span><div>${esc(loadErr)}</div></li></ul></div>` : ''}
    ${legacy ? legacyHtml(canWrite) : mainHtml(canWrite)}
    ${archiveCardsHtml(canWrite)}`;
  if (legacy) wireLegacy(el); else { wireForm(el); renderResultsOnly(el); }
  wireArchiveCards(el);
  loadArchive(el);
}

/* ---------- الإعداد القديم: يتعرض زي ما هو + زرار بدء شروط 2027 ---------- */
function legacyHtml(canWrite) {
  const R = entryCompute(st.principal, st.annualRate, st.exchangeRate, st.deduction, st.partners);
  return `<div class="card" id="amLegacy">
    <h2>الإعداد الحالي بالشروط القديمة</h2>
    <div class="note">ده الحساب المحفوظ قبل شروط يناير 2027 (نسبة كل شريك من المبلغ الكلي). الشروط الجديدة: ${NEW_TERMS.rate}% سنوياً وسعر صرف ${NEW_TERMS.fx} جنيه، ولكل شريك مبلغه ونسبته وسعر صرفه.</div>
    ${oldTableHtml(R)}
    ${canWrite ? `<div class="frow" style="margin-top:14px">
      <button class="btn sm" id="btnAmStartNew" type="button">أرشفة الشروط القديمة وبدء شروط 2027</button></div>
      <div class="note">الزرار ده بيحفظ الإعداد القديم في «سجل التوزيعات السابقة»، وبعدين يفتح الشروط الجديدة بنفس أسماء الشركاء، وتكتب لكل واحد مبلغه ونسبته وسعر صرفه.</div>
      <div id="amLegacyMsg"></div>` : `<div class="note">لسه ما اتبدأتش شروط 2027.</div>`}
  </div>`;
}

function oldTableHtml(R) {
  if (!R.partners.length) return '<p class="note">مفيش شركاء في الإعداد القديم.</p>';
  return `<div class="tscroll"><table>
    <thead><tr><th>الشريك</th><th>نسبته</th><th>يستلم بـ</th><th>نصيبه (دولار)</th><th>الصافي بالجنيه</th></tr></thead>
    <tbody>${R.partners.map(p => `<tr>
      <td>${esc(p.name)}</td><td class="n">${pc(p.pct)}</td>
      <td>${p.currency === 'egp' ? 'جنيه مصري' : 'دولار'}</td>
      <td class="n">${usd(p.periodUsd)}</td>
      <td class="n">${p.currency === 'egp' ? eg(p.periodEgpNet) : '—'}</td></tr>`).join('')}
    </tbody></table></div>
    <div class="note">المبلغ الأساسي ${usd(R.principal)} · النسبة ${pc(R.rate)} · سعر الصرف ${nf(R.exRate, 2)} · الاستقطاع ${nf(R.ded, 2)}</div>`;
}

function wireLegacy(el) {
  const btn = el.querySelector('#btnAmStartNew');
  if (!btn) return;
  btn.addEventListener('click', async () => {
    const msg = el.querySelector('#amLegacyMsg');
    if (!root.confirm('هنحفظ الإعداد القديم في السجل ونبدأ شروط 2027. موافق؟')) return;
    btn.disabled = true;
    try {
      const R = entryCompute(st.principal, st.annualRate, st.exchangeRate, st.deduction, st.partners);
      const u = root.SonoAuth ? root.SonoAuth.user() : null;
      if (R.partners.length || R.principal) {
        await AM().addArchive(ctxRef.sb, {
          principal: R.principal, annualRate: R.rate, exchangeRate: R.exRate, deduction: R.ded,
          partners: R.partners.map(p => ({ name: p.name, pct: p.pct, currency: p.currency, annualUsd: p.annualUsd, periodUsd: p.periodUsd, periodEgpNet: p.periodEgpNet })),
          periodTotal: R.periodTotalUsd, annualTotal: R.annualTotalUsd,
          note: OLD_NOTE, createdBy: u ? (u.name || u.email) : ''
        });
      }
      st = {
        principal: +st.principal || 0, annualRate: NEW_TERMS.rate, exchangeRate: NEW_TERMS.fx, deduction: st.deduction,
        partners: st.partners.filter(p => p && String(p.name || '').trim()).map(p => ({
          id: p.id || uid(), name: String(p.name).trim(), amount: '', rate: '', fx: '',
          start: NEW_TERMS.start, end: NEW_TERMS.end, payouts: []
        }))
      };
      await saveNow();
      legacy = false;
      paint(el, null);
    } catch (e) {
      if (msg) msg.innerHTML = `<p class="note" style="color:var(--clay)">${esc(e.message || String(e))}</p>`;
      btn.disabled = false;
    }
  });
}

/* ---------- الشكل الجديد ---------- */
function mainHtml(canWrite) {
  const dis = canWrite ? '' : 'disabled';
  return `<div class="card" id="amidaBox">
      <h2>شروط ألاميدا</h2>
      <div class="note">من أول يناير 2027. النسبة السنوية بتُصرف على 3 دفعات (كل 4 شهور)، والصرف بالجنيه بسعر ألاميدا. الشروط القديمة (35% و75 جنيه) في سجل التوزيعات تحت.</div>
      <div class="frow">
        <div class="fld"><label for="amPrincipal">مبلغك أنت في ألاميدا (دولار)</label>
          <input type="number" id="amPrincipal" min="0" step="1000" value="${st.principal || ''}" placeholder="50000" ${dis}></div>
        <div class="fld narrow"><label for="amRate">نسبة ألاميدا السنوية %</label>
          <input type="number" id="amRate" min="0" max="100" step="0.5" value="${st.annualRate || ''}" placeholder="38" ${dis}></div>
        <div class="fld narrow"><label for="amExRate">سعر صرف ألاميدا (جنيه للدولار)</label>
          <input type="number" id="amExRate" min="0" step="0.5" value="${st.exchangeRate || ''}" placeholder="86" ${dis}></div>
      </div>
    </div>

    <div class="frow" id="amSubTabs" role="tablist" style="margin:6px 0 12px;gap:8px">
      <button type="button" role="tab" id="amTabPartners" class="btn sm${subTab === 'partners' ? '' : ' ghost'}" aria-selected="${subTab === 'partners'}">الشركاء</button>
      <button type="button" role="tab" id="amTabTotals" class="btn sm${subTab === 'totals' ? '' : ' ghost'}" aria-selected="${subTab === 'totals'}">الإجماليات</button>
    </div>

    <div id="amPartnersPane" ${subTab === 'partners' ? '' : 'hidden'}>
      <div class="card">
        <h2>الشركاء</h2>
        <div class="note">لكل شريك مبلغه بالدولار، نسبته السنوية، وسعر الصرف بتاعه. الفرق في النسبة وفي سعر الصرف ليك.</div>
        <div id="amRows">${st.partners.map((p, i) => partnerRow(p, i, canWrite)).join('')}</div>
        ${canWrite ? `<button class="btn ghost sm" id="btnAddAmPartner" type="button">+ إضافة شريك</button>` : ''}
      </div>
      <div id="amidaResults"></div>
    </div>

    <div id="amTotalsPane" ${subTab === 'totals' ? '' : 'hidden'}></div>`;
}

function partnerRow(p, i, canWrite) {
  const dis = canWrite ? '' : 'disabled';
  const lb = (t) => i === 0 ? t : '&nbsp;';
  return `<div class="frow prow" data-i="${i}">
    <div class="fld"><label>${lb('اسم الشريك')}</label>
      <input type="text" class="pName" value="${esc(p.name || '')}" placeholder="اسم الشريك" ${dis}></div>
    <div class="fld narrow"><label>${lb('المبلغ (دولار)')}</label>
      <input type="number" class="pAmt" min="0" step="1000" value="${p.amount === '' || p.amount == null ? '' : p.amount}" placeholder="10000" ${dis}></div>
    <div class="fld narrow"><label>${lb('نسبته السنوية %')}</label>
      <input type="number" class="pRate" min="0" max="100" step="0.5" value="${p.rate === '' || p.rate == null ? '' : p.rate}" placeholder="25" ${dis}></div>
    <div class="fld narrow"><label>${lb('سعر صرفه')}</label>
      <input type="number" class="pFx" min="0" step="0.5" value="${p.fx === '' || p.fx == null ? '' : p.fx}" placeholder="75" ${dis}></div>
    <div class="fld narrow"><label>${lb('بداية العقد')}</label>
      <input type="date" class="pStart" value="${esc(p.start || '')}" ${dis}></div>
    <div class="fld narrow"><label>${lb('نهاية العقد')}</label>
      <input type="date" class="pEnd" value="${esc(p.end || '')}" ${dis}></div>
    ${canWrite ? `<div class="fld narrow" style="flex:0 0 auto"><label>&nbsp;</label>
      <button class="btn ghost sm btnDelP" type="button" title="حذف">حذف</button></div>` : ''}
  </div>`;
}

function newPartner() {
  return { id: uid(), name: '', amount: '', rate: '', fx: '', start: NEW_TERMS.start, end: NEW_TERMS.end, payouts: [] };
}

function setSubTab(el, t) {
  subTab = t;
  const a = el.querySelector('#amTabPartners'), b = el.querySelector('#amTabTotals');
  a.className = 'btn sm' + (t === 'partners' ? '' : ' ghost'); a.setAttribute('aria-selected', String(t === 'partners'));
  b.className = 'btn sm' + (t === 'totals' ? '' : ' ghost'); b.setAttribute('aria-selected', String(t === 'totals'));
  el.querySelector('#amPartnersPane').hidden = t !== 'partners';
  el.querySelector('#amTotalsPane').hidden = t !== 'totals';
}

function wireForm(el) {
  const { canWrite } = ctxRef;
  el.querySelector('#amTabPartners').addEventListener('click', () => setSubTab(el, 'partners'));
  el.querySelector('#amTabTotals').addEventListener('click', () => setSubTab(el, 'totals'));
  if (!canWrite) return;

  const principalEl = el.querySelector('#amPrincipal'), rateEl = el.querySelector('#amRate'), exEl = el.querySelector('#amExRate');
  const onGlobal = () => {
    st.principal = principalEl.value === '' ? '' : +principalEl.value;
    st.annualRate = rateEl.value === '' ? '' : +rateEl.value;
    st.exchangeRate = exEl.value === '' ? '' : +exEl.value;
    debSave(); renderResultsOnly(el);
  };
  [principalEl, rateEl, exEl].forEach(i => i.addEventListener('input', onGlobal));

  el.querySelectorAll('.prow').forEach(row => {
    const i = +row.dataset.i;
    const bind = (sel, key, num, ev) => row.querySelector(sel).addEventListener(ev || 'input', e => {
      const v = e.target.value;
      st.partners[i][key] = num ? (v === '' ? '' : +v) : v;
      debSave(); renderResultsOnly(el);
    });
    bind('.pName', 'name'); bind('.pAmt', 'amount', true); bind('.pRate', 'rate', true); bind('.pFx', 'fx', true);
    bind('.pStart', 'start', false, 'change'); bind('.pEnd', 'end', false, 'change');
    const del = row.querySelector('.btnDelP');
    if (del) del.addEventListener('click', () => {
      const p = st.partners[i];
      if (p && (p.payouts || []).length && !root.confirm(`«${p.name}» له دفعات متسجلة. متأكد إنك عايز تحذفه؟`)) return;
      st.partners.splice(i, 1); debSave(); paint(el, null);
    });
  });

  const addBtn = el.querySelector('#btnAddAmPartner');
  if (addBtn) addBtn.addEventListener('click', () => { st.partners.push(newPartner()); debSave(); paint(el, null); });
}

function nextDue(p) {
  const paid = new Set((p.payouts || []).map(x => x.due));
  return schedule(p).find(d => !paid.has(d)) || null;
}

/* ---------- النتائج: تُعاد كتابتها بحرية أثناء الكتابة ---------- */
function renderResultsOnly(el) {
  const box = el.querySelector('#amidaResults');
  const T = terms();
  if (box) {
    const ps = st.partners.map((p, i) => ({ p, i })).filter(o => validP(o.p));
    box.innerHTML = `<div class="card">
      <h2>الدفعة كل 4 شهور</h2>
      ${ps.length ? `<div class="tscroll"><table>
        <thead><tr><th>الشريك</th><th>المبلغ</th><th>نسبته</th><th>سعر صرفه</th><th>دفعته</th><th>نصيبك</th><th>الدفعة الجاية</th><th>نهاية العقد</th></tr></thead>
        <tbody>${ps.map(({ p, i }) => {
          const P = payout(p, T), nd = nextDue(p);
          return `<tr>
            <td><button type="button" class="btn ghost sm amPOpen" data-i="${i}" title="تفاصيل الشريك">${esc(p.name)}</button></td>
            <td class="n">${usd(P.a)}</td><td class="n">${pc(P.r)}</td><td class="n">${nf(P.x, 2)}</td>
            <td class="n">${usd(P.mine)}<div style="color:var(--muted);font-size:12px">بسعر ${nf(P.x, 2)} = ${eg(P.partnerEgp)}</div></td>
            <td class="n">${usd(P.spread)}<div style="color:var(--muted);font-size:12px">+ فرق صرف لحد ${eg(P.fxGain)}</div></td>
            <td class="n">${nd ? showD(nd) : '—'}</td><td class="n">${showD(p.end)}</td></tr>`;
        }).join('')}</tbody></table></div>
        <div class="note">اضغط على اسم الشريك تشوف الحالات الأربعة ومواعيد الصرف والدفعات اللي اتصرفت.</div>`
        : '<p class="note">اكتب اسم الشريك ومبلغه عشان يظهر حسابه.</p>'}
    </div>`;
    box.querySelectorAll('.amPOpen').forEach(b => b.addEventListener('click', () => openPartnerModal(+b.dataset.i)));
  }
  renderTotals(el);
}

function renderTotals(el) {
  const box = el.querySelector('#amTotalsPane');
  if (!box) return;
  const S = totals(), T = S.T;
  box.innerHTML = `<div class="kpis">
      <div class="kpi"><div class="lbl">إجمالي المبلغ في ألاميدا</div><div class="val">${numS(fmt(S.totalIn))}<span class="unit">دولار</span></div><div class="foot">مبلغك ${usd(T.own)} + الشركاء ${usd(S.partnersAmt)}</div></div>
      <div class="kpi"><div class="lbl">عائد استثمارك لوحدك (سنوي)</div><div class="val">${numS(fmt(S.ownYear))}<span class="unit">دولار</span></div><div class="foot">${pc(T.R)} من ${usd(T.own)}</div></div>
      <div class="kpi k3"><div class="lbl">نصيبك من الشركاء (سنوي)</div><div class="val">${numS(fmt(S.marginYear))}<span class="unit">دولار</span></div><div class="foot">+ فرق صرف لحد ${eg(S.fxYear)}</div></div>
      <div class="kpi k4"><div class="lbl">إجماليك في السنة</div><div class="val">${numS(fmt(S.hisYearUsd))}<span class="unit">دولار</span></div><div class="foot">+ فرق صرف لحد ${eg(S.fxYear)} لو الشركاء صرفوا بالجنيه</div></div>
    </div>
    <div class="card">
      <h2>كل واحد بيطلع له إيه في السنة</h2>
      <div class="tscroll"><table>
        <thead><tr><th>الاسم</th><th>المبلغ</th><th>ألاميدا بتدّي</th><th>بياخد</th><th>هامشك</th><th>فرق الصرف ليك (لحد)</th></tr></thead>
        <tbody>
          <tr><td>أنت (استثمارك)</td><td class="n">${usd(T.own)}</td><td class="n">${usd(S.ownYear)}</td><td class="n">${usd(S.ownYear)}</td><td class="n">—</td><td class="n">—</td></tr>
          ${S.rows.map(r => `<tr><td>${esc(r.p.name)}</td><td class="n">${usd(r.a)}</td><td class="n">${usd(r.alamYear)}</td>
            <td class="n">${usd(r.mineYear)}<div style="color:var(--muted);font-size:12px">أو ${eg(r.mineYearEgp)}</div></td>
            <td class="n">${usd(r.marginYear)}</td><td class="n">${eg(r.fxYear)}</td></tr>`).join('')}
          <tr style="font-weight:700"><td>الإجمالي</td><td class="n">${usd(S.totalIn)}</td><td class="n">${usd(S.alamYear)}</td><td class="n">${usd(S.ownYear + S.partnersYear)}</td><td class="n">${usd(S.marginYear)}</td><td class="n">${eg(S.fxYear)}</td></tr>
        </tbody></table></div>
      <div class="note">فرق الصرف بيتحسب بس لما الشريك يصرف بالجنيه (${nf(T.X, 2)} ناقص سعره).</div>
    </div>`;
}

/* ============================================================
   بوب أب الشريك: بياناته، الحالات الأربعة، مواعيد الصرف والدفعات
   ============================================================ */
let pmState = { i: -1, cs: 'uu' };
function closePartnerModal() {
  const m = root.document.getElementById('amPartnerModal');
  if (m) m.remove();
  root.document.removeEventListener('keydown', onPmKey);
}
function onPmKey(e) { if (e.key === 'Escape') closePartnerModal(); }

function openPartnerModal(i, cs) {
  const p = st.partners[i];
  if (!p) return;
  closePartnerModal();
  pmState = { i, cs: cs || pmState.cs || 'uu' };
  const m = root.document.createElement('div');
  m.className = 'modal';
  m.id = 'amPartnerModal';
  m.innerHTML = partnerModalHtml(p);
  root.document.body.appendChild(m);
  m.addEventListener('click', e => { if (e.target === m) closePartnerModal(); });
  root.document.addEventListener('keydown', onPmKey);
  wirePartnerModal(m, p);
}

function partnerModalHtml(p) {
  const T = terms(), P = payout(p, T), c = P.cases[pmState.cs];
  const nd = nextDue(p);
  const paidBy = {};
  (p.payouts || []).forEach(x => { paidBy[x.due] = x; });
  const sched = schedule(p);
  const { canWrite } = ctxRef;
  const extra = (p.payouts || []).filter(x => !sched.includes(x.due));
  const allDues = sched.concat(extra.map(x => x.due)).sort();
  const cell = (usdV, egV) => [usdV ? usd(usdV) : '', egV ? eg(egV) : ''].filter(Boolean).join(' + ') || '—';
  return `<div class="mbox">
    <div class="mhead"><h2>${esc(p.name)}</h2>
      <button class="btn ghost icon" id="amPModalClose" type="button" title="إغلاق" aria-label="إغلاق">×</button></div>
    <div class="mbody">
      <div class="kpis">
        <div class="kpi"><div class="lbl">المبلغ</div><div class="val">${numS(fmt(P.a))}<span class="unit">دولار</span></div></div>
        <div class="kpi"><div class="lbl">نسبته / سعر صرفه</div><div class="val">${numS(nf(P.r, 2))}<span class="unit">% · ${esc(nf(P.x, 2))}</span></div></div>
        <div class="kpi k3"><div class="lbl">بدأ معاك</div><div class="val">${numS(showD(p.start))}</div></div>
        <div class="kpi k4"><div class="lbl">العقد بينتهي</div><div class="val">${numS(showD(p.end))}</div></div>
      </div>

      <h2 style="margin-top:12px">الدفعة كل 4 شهور: اختار الحالة</h2>
      <div class="frow" role="group" aria-label="حالة الصرف" style="gap:8px">
        ${CASES.map(k => `<button type="button" class="btn sm amCase${k.k === pmState.cs ? '' : ' ghost'}" data-case="${k.k}" aria-pressed="${k.k === pmState.cs}">${k.t}</button>`).join('')}
      </div>
      <div class="kpis" id="amCaseResult" style="margin-top:10px">
        <div class="kpi"><div class="lbl">${esc(p.name)} ياخد</div><div class="val">${numS(cell(c.partnerUsd, c.partnerEgp))}</div>
          ${c.partnerUsd ? `<div class="foot">بسعر ${esc(nf(P.x, 2))} = ${esc(eg(P.partnerEgp))}</div>` : ''}</div>
        <div class="kpi k4"><div class="lbl">انت تاخد</div><div class="val">${numS(cell(c.himUsd, c.himEgp))}</div>
          <div class="foot">هامش ${esc(usd(P.spread))} (${esc(eg(P.spreadEgp))})${pmState.cs === 'ee' || pmState.cs === 'eu' ? ` · فرق صرف ${esc(eg(P.fxGain))}` : ''}</div></div>
      </div>
      <div class="note">لو سحب أصل المبلغ بالجنيه: ياخد ${esc(eg(P.a * P.x))}، وليك فرق صرف ${esc(eg(P.a * (T.X - P.x)))}.</div>
      ${canWrite && nd ? `<div class="frow"><button class="btn sm" id="amRecordPayout" type="button">سجّل دفعة ${esc(showD(nd))} بالحالة دي</button></div>` : ''}
      <div id="amPMsg"></div>

      <h2 style="margin-top:14px">مواعيد الصرف والدفعات</h2>
      ${allDues.length ? `<div class="tscroll"><table>
        <thead><tr><th>الميعاد</th><th>الحالة</th><th>هو أخد</th><th>انت أخدت</th>${canWrite ? '<th></th>' : ''}</tr></thead>
        <tbody>${allDues.map(d => {
          const x = paidBy[d];
          if (!x) return `<tr><td class="n">${showD(d)}</td><td>${d === nd ? 'الجاية' : 'لسه'}</td><td>—</td><td>—</td>${canWrite ? '<td></td>' : ''}</tr>`;
          return `<tr><td class="n">${showD(d)}</td><td>اتصرفت · ${esc(caseName(x.case))}</td>
            <td class="n">${cell(x.partnerUsd, x.partnerEgp)}</td><td class="n">${cell(x.himUsd, x.himEgp)}</td>
            ${canWrite ? `<td><button type="button" class="btn ghost sm amUndoPay" data-due="${esc(d)}">إلغاء التسجيل</button></td>` : ''}</tr>`;
        }).join('')}</tbody></table></div>` : '<p class="note">اكتب بداية ونهاية العقد عشان تظهر مواعيد الصرف.</p>'}
    </div>
  </div>`;
}

function wirePartnerModal(m, p) {
  const close = m.querySelector('#amPModalClose');
  if (close) close.addEventListener('click', closePartnerModal);
  m.querySelectorAll('.amCase').forEach(b => b.addEventListener('click', () => {
    pmState.cs = b.dataset.case;
    m.innerHTML = partnerModalHtml(p);
    wirePartnerModal(m, p);
  }));
  const say = (t, ok) => { const x = m.querySelector('#amPMsg'); if (x) x.innerHTML = `<p class="note" style="color:${ok ? 'var(--moss)' : 'var(--clay)'}">${esc(t)}</p>`; };
  const rec = m.querySelector('#amRecordPayout');
  if (rec) rec.addEventListener('click', async () => {
    const due = nextDue(p);
    if (!due) return;
    const c = payout(p).cases[pmState.cs];
    const u = root.SonoAuth ? root.SonoAuth.user() : null;
    const entry = {
      due, case: pmState.cs, at: new Date().toISOString(), by: u ? (u.name || u.email || '') : '',
      partnerUsd: Math.round(c.partnerUsd * 100) / 100, partnerEgp: Math.round(c.partnerEgp * 100) / 100,
      himUsd: Math.round(c.himUsd * 100) / 100, himEgp: Math.round(c.himEgp * 100) / 100
    };
    rec.disabled = true;
    p.payouts = (p.payouts || []).concat([entry]);
    try {
      await saveNow();
      m.innerHTML = partnerModalHtml(p); wirePartnerModal(m, p);
      say('اتسجلت الدفعة.', true);
      if (elRef) renderResultsOnly(elRef);
    } catch (e) {
      p.payouts = p.payouts.filter(x => x !== entry);
      say(e.message || String(e), false); rec.disabled = false;
    }
  });
  m.querySelectorAll('.amUndoPay').forEach(b => b.addEventListener('click', async () => {
    const due = b.dataset.due;
    if (!root.confirm(`إلغاء تسجيل دفعة ${showD(due)}؟`)) return;
    const before = p.payouts || [];
    p.payouts = before.filter(x => x.due !== due);
    b.disabled = true;
    try {
      await saveNow();
      m.innerHTML = partnerModalHtml(p); wirePartnerModal(m, p);
      if (elRef) renderResultsOnly(elRef);
    } catch (e) { p.payouts = before; say(e.message || String(e), false); b.disabled = false; }
  }));
}

/* ============================================================
   أرشفة وتصدير + سجل التوزيعات السابقة (القديم والجديد)
   ============================================================ */
function archiveCardsHtml(canWrite) {
  return `${canWrite && !legacy ? `<div class="card">
      <h2>أرشفة وتصدير</h2>
      <div class="note">أرشفة الحساب ده بتحفظه بتاريخ النهارده في سجل دائم مشترك بين كل اللي ليهم صلاحية التاب ده.</div>
      <div class="frow">
        <div class="fld"><label for="amNote">ملاحظة (اختياري)</label>
          <input type="text" id="amNote" placeholder="مثال: دفعة مايو 2027"></div>
        <div class="fld narrow" style="flex:0 0 auto"><label>&nbsp;</label>
          <button class="btn sm" id="btnAmArchive" type="button">أرشفة هذا التوزيع</button></div>
        <div class="fld narrow" style="flex:0 0 auto"><label>&nbsp;</label>
          <button class="btn ghost sm" id="btnAmPdf" type="button">تصدير PDF</button></div>
        <div class="fld narrow" style="flex:0 0 auto"><label>&nbsp;</label>
          <button class="btn ghost sm" id="btnAmXlsx" type="button">تصدير Excel</button></div>
      </div>
      <div id="amMsg"></div>
    </div>` : ''}

    <div class="card">
      <div class="chead">
        <div><h2>سجل التوزيعات السابقة</h2><div class="note">مشترك بين كل من لديه صلاحية الوصول لهذا التاب</div></div>
        <button class="btn ghost sm" id="btnAmRefresh" type="button">تحديث</button>
      </div>
      <div id="amArchiveList"><p class="note">جارٍ التحميل…</p></div>
    </div>`;
}

function archiveEntryNow() {
  const S = totals(), T = S.T;
  const ps = S.rows.map(r => {
    const P = payout(r.p, T);
    return { name: r.p.name, amount: P.a, rate: P.r, fx: P.x, start: r.p.start || '', end: r.p.end || '',
      periodUsd: P.mine, periodEgp: P.partnerEgp, spreadUsd: P.spread, fxEgp: P.fxGain };
  });
  return { S, T, ps };
}

function wireArchiveCards(el) {
  const msg = el.querySelector('#amMsg');
  const say = (text, ok) => { if (msg) msg.innerHTML = `<p class="note" style="color:${ok ? 'var(--moss)' : 'var(--clay)'}">${esc(text)}</p>`; };

  const archBtn = el.querySelector('#btnAmArchive');
  if (archBtn) archBtn.addEventListener('click', async () => {
    const { S, T, ps } = archiveEntryNow();
    if (!ps.length && !T.own) { say('اكتب مبلغك أو شريك واحد على الأقل قبل الأرشفة.', false); return; }
    archBtn.disabled = true;
    try {
      const u = root.SonoAuth ? root.SonoAuth.user() : null;
      await AM().addArchive(ctxRef.sb, {
        principal: T.own, annualRate: T.R, exchangeRate: T.X, deduction: st.deduction,
        partners: ps, periodTotal: S.alamYear / 3, annualTotal: S.alamYear,
        note: el.querySelector('#amNote').value.trim(), createdBy: u ? (u.name || u.email) : ''
      });
      say('تمت الأرشفة بنجاح.', true);
      loadArchive(el);
    } catch (e) { say(e.message || String(e), false); }
    finally { archBtn.disabled = false; }
  });

  const pdfBtn = el.querySelector('#btnAmPdf');
  if (pdfBtn) pdfBtn.addEventListener('click', async () => {
    if (!root.SonoExport) { say('وحدة التصدير غير محمّلة.', false); return; }
    const T = terms();
    const tp = el.querySelector('#amTotalsPane'), pp = el.querySelector('#amPartnersPane');
    const wasT = tp.hidden, wasP = pp.hidden;
    tp.hidden = false; pp.hidden = false;
    pdfBtn.disabled = true;
    try {
      await root.SonoExport.toPdfFromNodes([el.querySelector('#amidaResults'), tp], {
        clinic: 'استثمار ألاميدا', branch: '',
        section: `${pc(T.R)} سنوياً · سعر صرف ${nf(T.X, 2)}`,
        range: 'مبلغك ' + usd(T.own),
        fileName: `استثمار-ألاميدا-${new Date().toISOString().slice(0, 10)}.pdf`
      });
    } catch (e) { say(e.message || String(e), false); }
    finally { tp.hidden = wasT; pp.hidden = wasP; pdfBtn.disabled = false; }
  });

  const xlsxBtn = el.querySelector('#btnAmXlsx');
  if (xlsxBtn) xlsxBtn.addEventListener('click', () => {
    try { exportXlsx(); } catch (e) { say(e.message || String(e), false); }
  });

  const refreshBtn = el.querySelector('#btnAmRefresh');
  if (refreshBtn) refreshBtn.addEventListener('click', () => loadArchive(el));
}

function exportXlsx() {
  if (!root.XLSX) throw new Error('مكتبة Excel غير محمّلة.');
  const XL = root.XLSX;
  const { S, T, ps } = archiveEntryNow();
  const wb = XL.utils.book_new();
  wb.Workbook = { Views: [{ RTL: true }] };
  const rows = [
    ['استثمار ألاميدا'],
    ['مبلغك (دولار)', T.own],
    ['نسبة ألاميدا السنوية %', T.R],
    ['سعر صرف ألاميدا (جنيه/دولار)', T.X],
    ['عائد استثمارك السنوي (دولار)', S.ownYear],
    ['نصيبك من الشركاء السنوي (دولار)', S.marginYear],
    ['فرق الصرف السنوي لحد (جنيه)', S.fxYear],
    ['إجماليك في السنة (دولار)', S.hisYearUsd],
    ['تاريخ التصدير', new Date().toLocaleString('ar-EG-u-nu-latn')], [],
    ['الشريك', 'المبلغ (دولار)', 'نسبته %', 'سعر صرفه', 'دفعته كل 4 شهور (دولار)', 'دفعته بالجنيه', 'هامشك (دولار)', 'فرق الصرف ليك (جنيه)', 'بداية العقد', 'نهاية العقد'],
    ...ps.map(p => [p.name, p.amount, p.rate, p.fx, p.periodUsd, p.periodEgp, p.spreadUsd, p.fxEgp, p.start, p.end])
  ];
  const ws = XL.utils.aoa_to_sheet(rows);
  ws['!cols'] = [26, 14, 10, 10, 18, 16, 14, 18, 12, 12].map(w => ({ wch: w }));
  XL.utils.book_append_sheet(wb, ws, 'ألاميدا');
  XL.writeFile(wb, `استثمار-ألاميدا-${new Date().toISOString().slice(0, 10)}.xlsx`, { compression: true });
}

let archiveRows = [];
const rowDate = r => esc(new Date(r.created_at).toLocaleDateString('ar-EG-u-nu-latn'));

async function loadArchive(el) {
  const { sb } = ctxRef;
  const box = el.querySelector('#amArchiveList');
  if (!box) return;
  try {
    archiveRows = await AM().listArchive(sb);
    if (!archiveRows.length) { box.innerHTML = '<p class="note">لا توجد توزيعات مؤرشفة بعد.</p>'; return; }
    box.innerHTML = `<div class="tscroll"><table>
      <thead><tr><th>التاريخ</th><th>المبلغ الأساسي</th><th>النسبة السنوية</th><th>سعر الصرف</th><th>إجمالي التوزيعة</th><th>ملاحظة</th><th>بواسطة</th></tr></thead>
      <tbody>${archiveRows.map(r => `<tr class="arow" data-id="${esc(r.id)}" style="cursor:pointer" tabindex="0" role="button">
        <td>${rowDate(r)}</td>
        <td class="n">${usd(r.principal)}</td><td class="n">${pc(r.annual_rate)}</td>
        <td class="n">${r.exchange_rate ? nf(r.exchange_rate, 2) : '—'}</td>
        <td class="n">${usd(r.period_total)}</td><td>${esc(r.note || '—')}</td><td>${esc(r.created_by || '—')}</td>
      </tr>`).join('')}</tbody></table></div>`;
    box.querySelectorAll('.arow').forEach(tr => {
      tr.addEventListener('click', () => openArchiveModal(tr.dataset.id));
      tr.addEventListener('keydown', e => { if (e.key === 'Enter') openArchiveModal(tr.dataset.id); });
    });
  } catch (e) {
    box.innerHTML = `<p class="note" style="color:var(--clay)">${esc(e.message || String(e))}</p>`;
  }
}

/* ============================================================
   مودال التوزيعة المؤرشفة — عرض + (سوبر أدمن بس) تعديل وحذف
   بيفهم الشكل القديم (نسبة من المبلغ الكلي) والجديد (مبلغ لكل شريك)
   ============================================================ */
function entryCompute(principal, rate, exRate, ded, partners) {
  principal = +principal || 0; rate = +rate || 0; exRate = +exRate || 0; ded = +ded || 0;
  const netRate = exRate - ded;
  const annualTotalUsd = principal * rate / 100;
  const periodTotalUsd = annualTotalUsd / 3;
  const outPartners = (partners || [])
    .filter(p => p && p.name && p.pct !== '' && p.pct !== null && p.pct !== undefined && isFinite(+p.pct))
    .map(p => {
      const pct = +p.pct;
      const annualUsd = principal * pct / 100;
      const periodUsd = annualUsd / 3;
      const currency = p.currency === 'egp' ? 'egp' : 'usd';
      return { name: p.name, pct, currency, annualUsd, periodUsd, periodEgpNet: periodUsd * netRate };
    });
  return { principal, rate, exRate, ded, netRate, annualTotalUsd, periodTotalUsd, partners: outPartners };
}
/* الشكل الجديد: يعيد حساب كل شريك من مبلغه ونسبته وسعر صرفه */
function entryComputeNew(principal, rate, exRate, partners) {
  const R = +rate || 0, X = +exRate || 0, own = +principal || 0;
  const ps = (partners || []).filter(p => p && p.name && +p.amount > 0).map(p => {
    const P = payout(p, { R, X, own });
    return { name: p.name, amount: P.a, rate: P.r, fx: P.x, start: p.start || '', end: p.end || '',
      periodUsd: P.mine, periodEgp: P.partnerEgp, spreadUsd: P.spread, fxEgp: P.fxGain };
  });
  const annualTotalUsd = (own + ps.reduce((s, p) => s + p.amount, 0)) * R / 100;
  return { principal: own, rate: R, exRate: X, annualTotalUsd, periodTotalUsd: annualTotalUsd / 3, partners: ps };
}
const isNewEntry = row => (row.partners || []).some(p => p && Object.prototype.hasOwnProperty.call(p, 'amount'));

function closeArchiveModal() {
  const m = root.document.getElementById('amArchiveModal');
  if (m) m.remove();
}

function openArchiveModal(id) {
  const row = archiveRows.find(r => String(r.id) === String(id));
  if (!row) return;
  closeArchiveModal();
  const { isSuper } = ctxRef;
  const m = root.document.createElement('div');
  m.className = 'modal';
  m.id = 'amArchiveModal';
  m.innerHTML = archiveViewHtml(row, isSuper);
  root.document.body.appendChild(m);
  wireArchiveModal(row, isSuper);
}

function archiveViewHtml(row, isSuper) {
  const nw = isNewEntry(row);
  const R = nw ? entryComputeNew(row.principal, row.annual_rate, row.exchange_rate, row.partners)
    : entryCompute(row.principal, row.annual_rate, row.exchange_rate, row.deduction, row.partners);
  const table = nw ? `<div class="tscroll" style="margin-top:12px"><table>
      <thead><tr><th>الشريك</th><th>المبلغ</th><th>نسبته</th><th>سعر صرفه</th><th>دفعته (دولار)</th><th>هامشك (دولار)</th><th>فرق الصرف (جنيه)</th></tr></thead>
      <tbody>${R.partners.map(p => `<tr><td>${esc(p.name)}</td><td class="n">${usd(p.amount)}</td><td class="n">${pc(p.rate)}</td>
        <td class="n">${nf(p.fx, 2)}</td><td class="n">${usd(p.periodUsd)}</td><td class="n">${usd(p.spreadUsd)}</td><td class="n">${eg(p.fxEgp)}</td></tr>`).join('')}
      </tbody></table></div>`
    : `<div class="tscroll" style="margin-top:12px"><table>
      <thead><tr><th>الشريك</th><th>نسبته</th><th>يستلم بـ</th><th>نصيبه (دولار)</th><th>الصافي بالجنيه</th></tr></thead>
      <tbody>${R.partners.map(p => `<tr>
        <td>${esc(p.name)}</td><td class="n">${pc(p.pct)}</td>
        <td>${p.currency === 'egp' ? 'جنيه مصري' : 'دولار'}</td>
        <td class="n">${usd(p.periodUsd)}</td>
        <td class="n">${p.currency === 'egp' ? eg(p.periodEgpNet) : '—'}</td></tr>`).join('')}
      </tbody></table></div>`;
  return `<div class="mbox">
    <div class="mhead"><h2>تفاصيل التوزيعة — ${rowDate(row)}</h2>
      <button class="btn ghost icon" id="amModalClose" type="button" title="إغلاق" aria-label="إغلاق">×</button></div>
    <div class="mbody" id="amModalBody">
      <div class="kpis">
        <div class="kpi"><div class="lbl">${nw ? 'مبلغك' : 'المبلغ الأساسي'}</div><div class="val">${numS(fmt(R.principal))}<span class="unit">دولار</span></div></div>
        <div class="kpi"><div class="lbl">النسبة السنوية</div><div class="val">${numS(nf(R.rate, 2))}<span class="unit">%</span></div></div>
        <div class="kpi k4"><div class="lbl">إجمالي التوزيعة (4 أشهر)</div><div class="val">${numS(fmt(R.periodTotalUsd))}<span class="unit">دولار</span></div></div>
      </div>
      <div class="note">سعر الصرف: <b>${row.exchange_rate ? nf(row.exchange_rate, 2) : '—'}</b>${nw ? '' : ` · الاستقطاع: <b>${row.deduction ? nf(row.deduction, 2) : '—'}</b>`} · ملاحظة: ${esc(row.note || '—')} · بواسطة: ${esc(row.created_by || '—')}</div>
      ${table}
      ${isSuper ? `<div class="frow" style="margin-top:18px">
        <button class="btn ghost sm" id="amModalEdit" type="button">تعديل</button>
        <button class="btn ghost sm" id="amModalDelete" type="button" style="color:var(--clay)">حذف</button>
      </div>` : ''}
    </div>
  </div>`;
}

function editRowHtml(p, i, nw) {
  const lb = t => i === 0 ? t : '&nbsp;';
  const v = x => (x === '' || x == null ? '' : x);
  if (nw) return `<div class="frow erow" data-i="${i}">
    <div class="fld"><label>${lb('اسم الشريك')}</label><input type="text" class="eName" value="${esc(p.name || '')}" placeholder="اسم الشريك"></div>
    <div class="fld narrow"><label>${lb('المبلغ')}</label><input type="number" class="eAmt" value="${v(p.amount)}" placeholder="المبلغ"></div>
    <div class="fld narrow"><label>${lb('نسبته %')}</label><input type="number" class="eRate" value="${v(p.rate)}" placeholder="نسبته"></div>
    <div class="fld narrow"><label>${lb('سعر صرفه')}</label><input type="number" class="eFx" value="${v(p.fx)}" placeholder="سعر صرفه"></div>
    <div class="fld narrow" style="flex:0 0 auto"><label>&nbsp;</label><button class="btn ghost sm btnEDelP" type="button">حذف</button></div>
  </div>`;
  return `<div class="frow erow" data-i="${i}">
    <div class="fld"><label>${lb('اسم الشريك')}</label><input type="text" class="eName" value="${esc(p.name || '')}" placeholder="اسم الشريك"></div>
    <div class="fld narrow"><label>${lb('نسبته %')}</label><input type="number" class="ePct" value="${v(p.pct)}" placeholder="نسبته"></div>
    <div class="fld narrow"><label>${lb('يستلم بـ')}</label><select class="eCur">
      <option value="usd" ${p.currency !== 'egp' ? 'selected' : ''}>دولار</option>
      <option value="egp" ${p.currency === 'egp' ? 'selected' : ''}>جنيه مصري</option></select></div>
    <div class="fld narrow" style="flex:0 0 auto"><label>&nbsp;</label><button class="btn ghost sm btnEDelP" type="button">حذف</button></div>
  </div>`;
}

function archiveEditHtml(row) {
  const nw = isNewEntry(row);
  const partners = row.partners || [];
  return `<div class="mbox">
    <div class="mhead"><h2>تعديل التوزيعة — ${rowDate(row)}</h2>
      <button class="btn ghost icon" id="amModalClose" type="button" title="إغلاق" aria-label="إغلاق">×</button></div>
    <div class="mbody" id="amModalBody">
      <div class="frow">
        <div class="fld"><label for="amEPrincipal">${nw ? 'مبلغك (دولار)' : 'المبلغ الأساسي (دولار)'}</label>
          <input type="number" id="amEPrincipal" value="${row.principal || ''}"></div>
        <div class="fld narrow"><label for="amERate">النسبة السنوية %</label>
          <input type="number" id="amERate" value="${row.annual_rate || ''}"></div>
      </div>
      <div class="frow">
        <div class="fld narrow"><label for="amEEx">سعر الصرف</label>
          <input type="number" id="amEEx" value="${row.exchange_rate || ''}"></div>
        ${nw ? '' : `<div class="fld narrow"><label for="amEDed">الاستقطاع</label>
          <input type="number" id="amEDed" value="${row.deduction || ''}"></div>`}
        <div class="fld"><label for="amENote">ملاحظة</label>
          <input type="text" id="amENote" value="${esc(row.note || '')}"></div>
      </div>
      <div id="amERows">${partners.map((p, i) => editRowHtml(p, i, nw)).join('')}</div>
      <button class="btn ghost sm" id="btnEAddPartner" type="button">+ إضافة شريك</button>
      <div id="amEMsg" style="margin-top:10px"></div>
      <div class="frow" style="margin-top:14px">
        <button class="btn sm" id="amModalSave" type="button">حفظ التعديلات</button>
        <button class="btn ghost sm" id="amModalCancel" type="button">إلغاء</button>
      </div>
    </div>
  </div>`;
}

function collectEditRows(m, nw) {
  const num = (r, s) => r.querySelector(s).value === '' ? '' : +r.querySelector(s).value;
  return [...m.querySelectorAll('.erow')].map(r => nw ? ({
    name: r.querySelector('.eName').value.trim(), amount: num(r, '.eAmt'), rate: num(r, '.eRate'), fx: num(r, '.eFx')
  }) : ({
    name: r.querySelector('.eName').value.trim(), pct: num(r, '.ePct'), currency: r.querySelector('.eCur').value
  }));
}

function wireArchiveModal(row, isSuper) {
  const m = root.document.getElementById('amArchiveModal');
  if (!m) return;
  m.addEventListener('click', e => { if (e.target === m) closeArchiveModal(); });
  const closeBtn = m.querySelector('#amModalClose');
  if (closeBtn) closeBtn.addEventListener('click', closeArchiveModal);

  if (!isSuper) return;
  const editBtn = m.querySelector('#amModalEdit');
  if (editBtn) editBtn.addEventListener('click', () => {
    m.querySelector('.mbox').outerHTML = archiveEditHtml(row);
    wireEditForm(m, row);
  });
  const delBtn = m.querySelector('#amModalDelete');
  if (delBtn) delBtn.addEventListener('click', async () => {
    if (!root.confirm('متأكد إنك عايز تحذف هذه التوزيعة نهائياً؟')) return;
    delBtn.disabled = true;
    try {
      await AM().deleteArchive(ctxRef.sb, row.id);
      closeArchiveModal();
      refreshArchiveInPlace();
    } catch (e) {
      root.alert(e.message || String(e));
      delBtn.disabled = false;
    }
  });
}

function wireEditForm(m, row) {
  const nw = isNewEntry(row);
  const closeBtn = m.querySelector('#amModalClose');
  if (closeBtn) closeBtn.addEventListener('click', closeArchiveModal);
  const cancelBtn = m.querySelector('#amModalCancel');
  if (cancelBtn) cancelBtn.addEventListener('click', () => openArchiveModal(row.id));

  const addBtn = m.querySelector('#btnEAddPartner');
  if (addBtn) addBtn.addEventListener('click', () => {
    const rowsBox = m.querySelector('#amERows');
    const i = rowsBox.querySelectorAll('.erow').length;
    rowsBox.insertAdjacentHTML('beforeend', editRowHtml(nw ? { name: '', amount: '', rate: '', fx: '' } : { name: '', pct: '', currency: 'usd' }, i || 1, nw));
    wireDelButtons(m);
  });
  wireDelButtons(m);

  const saveBtn = m.querySelector('#amModalSave');
  if (saveBtn) saveBtn.addEventListener('click', async () => {
    const msg = m.querySelector('#amEMsg');
    const say = (t, ok) => { if (msg) msg.innerHTML = `<p class="note" style="color:${ok ? 'var(--moss)' : 'var(--clay)'}">${esc(t)}</p>`; };
    const principal = +m.querySelector('#amEPrincipal').value || 0;
    const rate = +m.querySelector('#amERate').value || 0;
    const exRate = +m.querySelector('#amEEx').value || 0;
    const dedEl = m.querySelector('#amEDed');
    const ded = dedEl ? (+dedEl.value || 0) : (row.deduction || 0);
    const note = m.querySelector('#amENote').value.trim();
    const rows = collectEditRows(m, nw);
    let entry;
    if (nw) {
      const keep = {};
      (row.partners || []).forEach(p => { if (p && p.name) keep[p.name] = p; });
      const R = entryComputeNew(principal, rate, exRate,
        rows.filter(p => p.name && +p.amount > 0).map(p => Object.assign({ start: (keep[p.name] || {}).start || '', end: (keep[p.name] || {}).end || '' }, p)));
      if (!R.partners.length && !principal) { say('اكتب مبلغك أو شريك واحد على الأقل.', false); return; }
      entry = { principal: R.principal, annualRate: R.rate, exchangeRate: R.exRate, deduction: ded,
        partners: R.partners, periodTotal: R.periodTotalUsd, annualTotal: R.annualTotalUsd, note };
    } else {
      const partners = rows.filter(p => p.name && p.pct !== '');
      if (!partners.length) { say('أضف شريكاً واحداً على الأقل.', false); return; }
      const R = entryCompute(principal, rate, exRate, ded, partners);
      entry = { principal: R.principal, annualRate: R.rate, exchangeRate: R.exRate, deduction: R.ded,
        partners: R.partners.map(p => ({ name: p.name, pct: p.pct, currency: p.currency, annualUsd: p.annualUsd, periodUsd: p.periodUsd, periodEgpNet: p.periodEgpNet })),
        periodTotal: R.periodTotalUsd, annualTotal: R.annualTotalUsd, note };
    }
    saveBtn.disabled = true;
    try {
      await AM().updateArchive(ctxRef.sb, row.id, entry);
      closeArchiveModal();
      refreshArchiveInPlace();
    } catch (e) { say(e.message || String(e), false); saveBtn.disabled = false; }
  });
}

function wireDelButtons(m) {
  m.querySelectorAll('.btnEDelP').forEach(b => {
    b.onclick = () => { b.closest('.erow').remove(); };
  });
}

function refreshArchiveInPlace() {
  const box = root.document.getElementById('amArchiveList');
  if (!box) return;
  if (elRef && elRef.contains(box)) { loadArchive(elRef); return; }
  const container = box.closest('.card') && box.closest('.card').parentElement;
  if (container) loadArchive(container);
}

root.SonoRenderAmida = { render, _calc: { payout, schedule, CASES } };
})(window);
