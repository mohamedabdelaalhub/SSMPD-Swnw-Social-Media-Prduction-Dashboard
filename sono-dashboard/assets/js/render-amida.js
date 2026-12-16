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
   البيانات في جدول amida_settings:
   principal = مبلغ المالك نفسه، annual_rate = نسبة ألاميدا،
   exchange_rate = سعر صرف ألاميدا، partners = الشركاء بالشكل الجديد
   {id,name,amount,rate,fx,start,end,payouts:[…],parts:[…]}.
   2026-12-15 (محمد «طبّقها»): عمود ledger جديد للعقود والتحويلات والاستلامات
   والشركاء اللي خرجوا والتعاقدات القديمة (التفاصيل عند normLedger تحت).
   الشروط الحالية: 40% وسعر 86 (محمد 2026-12-14)، وهبة 25% بسعر 70.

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

const NEW_TERMS = { rate: 40, fx: 86, start: '2027-01-01', end: '2027-12-31' };  /* شروط محمد 2026-12-14: 40% وسعر 86 */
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
let subTab = 'totals';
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
    syncCols();
    try { await AM().saveSettings(ctxRef.sb, st); } catch (e) { /* صامت أثناء الكتابة */ }
  }, 700);
}
async function saveNow() {
  clearTimeout(saveTimer);
  syncCols();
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
  ledgerOk = !loadErr && st.ledger !== null;
  const rawLedger = st.ledger;
  delete st.ledger;
  pickT = {}; flash = null;
  const hasNew = st.partners.some(isNewP);
  legacy = st.partners.some(isOldP) ||
    (!hasNew && !hasLedger(rawLedger) && !loadErr && (+st.principal > 0) && (+st.annualRate > 0) && +st.annualRate !== NEW_TERMS.rate);
  if (!legacy && !hasNew) {
    if (!(+st.annualRate)) st.annualRate = NEW_TERMS.rate;
    if (!(+st.exchangeRate) || (+st.exchangeRate === 75 && !(+st.principal))) st.exchangeRate = NEW_TERMS.fx;
  }
  lg = legacy ? null : normLedger(rawLedger);
  paint(el, loadErr);
}

function paint(el, loadErr) {
  closePartnerModal();
  closeLgModal();
  const { canWrite } = ctxRef;
  el.innerHTML = `
    ${loadErr ? `<div class="notice"><h3>تعذّر تحميل الإعداد المحفوظ</h3><ul><li><span>—</span><div>${esc(loadErr)}</div></li></ul></div>` : ''}
    ${legacy ? legacyHtml(canWrite) : mainHtml(canWrite)}
    ${archiveCardsHtml(canWrite)}`;
  if (legacy) wireLegacy(el); else { wireForm(el); drawLedger(el); }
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
      legacy = false;
      lg = normLedger({});
      await saveNow();
      paint(el, null);
    } catch (e) {
      if (msg) msg.innerHTML = `<p class="note" style="color:var(--clay)">${esc(e.message || String(e))}</p>`;
      btn.disabled = false;
    }
  });
}

/* ============================================================
   العقود والشركاء والتحويلات والاستلامات (طلب محمد 2026-12-15، «طبّقها» على العينة)
   كله محفوظ في عمود ledger (jsonb) في نفس صف amida_settings:
   { v, no, start, mine:[{id,l,usd,s,kids}], ret, transfers:[…], receipts:[…], exited:[…], old:[…], names:{} }
   - رأس مالك = مجموع mine، ورصيد كل شريك = مجموع parts بتاعته (جوه partners).
   - principal و partners[].amount بيفضلوا متزامنين (تاب الزكاة والأرشيف بيقروهم).
   - شروط العقد الحالي = annual_rate و exchange_rate (نفس الأعمدة).
   ============================================================ */
let lg = null;          /* الدفتر بعد التحميل */
let ledgerOk = true;    /* عمود ledger موجود في القاعدة */
let pickT = {};         /* تحويل مفتوح عليه اختيار «يتضاف لمين» (عرض بس، مش بيتحفظ) */
let flash = null;       /* { t, ok } رسالة فوق الإجماليات */

const r2 = v => Math.round((+v || 0) * 100) / 100;
const sumU = a => (a || []).reduce((s, p) => s + (+(p && p.usd) || 0), 0);
const m2 = v => (+v || 0).toLocaleString(LOC, { minimumFractionDigits: 2, maximumFractionDigits: 2 }) + '$';
const n2 = v => nf(v, 2);
function todayIso() {
  const t = new Date();
  return `${t.getFullYear()}-${String(t.getMonth() + 1).padStart(2, '0')}-${String(t.getDate()).padStart(2, '0')}`;
}
/* نهاية سنة العقد: يوم قبل نفس التاريخ السنة الجاية */
function yearEnd(s) {
  const d = parseD(s);
  return d ? isoD(new Date(addMonths(d, 12).getTime() - 86400000)) : '';
}
const activeP = () => st.partners.filter(isNewP);
const findP = id => st.partners.find(p => p && p.id === id);
const canL = () => !!(ctxRef && ctxRef.canWrite && ledgerOk);
const clone = o => JSON.parse(JSON.stringify(o));
const hasLedger = raw => !!(raw && typeof raw === 'object' && (+raw.no > 0 || (Array.isArray(raw.mine) && raw.mine.length)));

function normLedger(raw) {
  const L = raw && typeof raw === 'object' ? clone(raw) : {};
  ['mine', 'transfers', 'receipts', 'exited', 'old'].forEach(k => { L[k] = Array.isArray(L[k]) ? L[k] : []; });
  L.v = 1; L.no = +L.no > 0 ? +L.no : 1; L.start = L.start || '';
  L.names = L.names && typeof L.names === 'object' ? L.names : {};
  L.ret = L.ret && typeof L.ret === 'object' ? L.ret : null;
  L.transfers.forEach(t => { if (!t.id) t.id = uid(); });
  L.receipts.forEach(r => { if (!r.id) r.id = uid(); });
  if (!L.mine.length && +st.principal > 0) L.mine = [{ id: uid(), l: 'مبلغك', usd: +st.principal }];
  st.partners.forEach(p => {
    if (isNewP(p) && !Array.isArray(p.parts)) p.parts = +p.amount > 0 ? [{ id: uid(), l: 'المبلغ', usd: +p.amount }] : [];
  });
  return L;
}
/* الأعمدة القديمة بتفضل متزامنة مع الدفتر */
function syncCols() {
  if (!lg) return;
  st.principal = r2(sumU(lg.mine));
  activeP().forEach(p => { if (Array.isArray(p.parts)) p.amount = r2(sumU(p.parts)); });
  st.ledger = lg;
}

/* نصيبك المتوقع في الدفعة الجاية (كل 4 شهور) بالجنيه، لو الشركاء صرفوا بالجنيه */
function nextPay() {
  const Rr = +st.annualRate || 0, R = Rr / 100 / 3, X = +st.exchangeRate || 0, mine = sumU(lg.mine);
  const own = mine * R * X;
  const lines = [{ l: 'عائد مبلغك', v: own, s: `${m2(mine)} × ${n2(Rr)}% ÷ 3، بسعر ${n2(X)}` }];
  let tot = own;
  activeP().forEach(p => {
    const a = sumU(p.parts), r = +p.rate || 0, x = +p.fx || 0;
    const theirs = a * r / 100 / 3, rd = (a * R - theirs) * X, fd = theirs * (X - x);
    lines.push({ l: 'فرقك من ' + (p.name || 'شريك'), v: rd + fd,
      s: `نسبة: ${n2(Rr)}% بدل ${n2(r)}% = ${eg(rd)} · سعر: ${n2(X)} بدل ${n2(x)} = ${eg(fd)}` });
    tot += rd + fd;
  });
  return { tot, lines };
}

/* إقفال العقد الحالي وفتح عقد جديد (رصيدك وأرصدة الشركاء بيتنقلوا) */
function closeContract(o) {
  const no = lg.no;
  const parts = activeP();
  lg.old.unshift({
    no, start: lg.start, end: o.end, rate: +st.annualRate || 0, fx: +st.exchangeRate || 0,
    mine: clone(lg.mine), partners: clone(parts), ret: lg.ret ? clone(lg.ret) : null, exited: clone(lg.exited),
    receipts: lg.receipts.filter(r => (+r.no || 1) === no).length,
    total: r2(sumU(lg.mine) + parts.reduce((s, p) => s + sumU(p.parts), 0)), closedAt: new Date().toISOString()
  });
  const carry = usdV => [{ id: uid(), l: 'منقول من عقد رقم ' + no, usd: r2(usdV) }];
  lg.mine = carry(sumU(lg.mine));
  st.partners = st.partners.map(p => {
    if (!isNewP(p)) return p;
    const nv = (o.partners || {})[p.id] || {};
    return Object.assign({}, p, {
      rate: nv.rate != null && nv.rate !== '' ? +nv.rate : p.rate, fx: nv.fx != null && nv.fx !== '' ? +nv.fx : p.fx,
      start: o.start, end: yearEnd(o.start), payouts: [], parts: carry(sumU(p.parts))
    });
  });
  lg.no = no + 1; lg.start = o.start; lg.ret = null; lg.exited = [];
  st.annualRate = +o.rate; st.exchangeRate = +o.fx;
}
/* تصفية حساب شريك وإخراجه: رصيده بيتشال من الإجمالي وبيروح «شركاء خرجوا» */
function settlePartner(id, o) {
  const i = st.partners.findIndex(p => p && p.id === id);
  if (i < 0) throw new Error('الشريك مش موجود.');
  const p = st.partners[i];
  lg.names[p.id] = p.name;
  lg.exited.push({ id: p.id, name: p.name, rate: +p.rate || 0, fx: +p.fx || 0, balance: r2(sumU(p.parts)),
    paid: r2(o.paid), date: o.date, note: o.note || '', partner: clone(p) });
  st.partners.splice(i, 1);
  return p;
}
const ownerList = who => who === 'mine' ? lg.mine : ((findP(who) || {}).parts || null);
/* تحويل → مبلغ الاستثمار (مرة واحدة، ومعاه تراجع) */
function addTransfer(t, who) {
  const list = ownerList(who);
  if (!list) throw new Error('الشريك ده مش موجود.');
  if (t.st === 'added' || t.st === 'in' || t.st === 'base') throw new Error('التحويل ده محسوب قبل كده.');
  const on = todayIso();
  const part = { id: uid(), l: 'تحويل ' + (t.date ? showD(t.date) : (t.label || '')), usd: r2(t.usd), s: 'اتضاف ' + showD(on), tid: t.id };
  list.push(part);
  Object.assign(t, { st: 'added', who, on, partId: part.id });
}
function undoTransfer(t) {
  const list = ownerList(t.who);
  const k = list ? list.findIndex(x => x.id === t.partId) : -1;
  if (k < 0) throw new Error('مش هينفع التراجع: التحويل ده اتحسب في عقد اتقفل أو لشريك خرج.');
  list.splice(k, 1);
  t.st = 'new'; delete t.who; delete t.on; delete t.partId;
}

/* ---------- قطع العرض ---------- */
const rowH = (l, v, small, cls) => `<div class="r${cls ? ' ' + cls : ''}"><span>${l}${small ? `<small>${small}</small>` : ''}</span><b class="num">${v}</b></div>`;
const detH = (label, val, inner, open, id) => `<details class="tot"${id ? ` id="${id}"` : ''}${open ? ' open' : ''}><summary><span class="tl"><span>${label}</span><span class="tv num">${val}</span></span><span class="chev"><span class="o">التفاصيل ▾</span><span class="c">إخفاء ▴</span></span></summary><div class="parts">${inner}</div></details>`;
const partsH = arr => (arr || []).map(p => rowH(esc(p.l), m2(p.usd), p.s ? esc(p.s) : '') +
  (p.kids || []).map(k => rowH(esc(k.l), m2(k.usd), '', 'sub')).join('')).join('') + rowH('الإجمالي', m2(sumU(arr)), '', 'sum');
const retH = r => (r.parts || []).map(p => rowH(esc(p.l), eg(p.egp), esc(p.s || ''))).join('') +
  rowH('الإجمالي', eg(r.egp), r.usd ? '≈ ' + m2(r.usd) + (r.fx ? ' بسعر ' + n2(r.fx) : '') : '', 'sum');
const nameOf = w => w === 'mine' ? 'ليك' : 'لـ' + ((findP(w) || {}).name || lg.names[w] || 'شريك');
const ownerOpts = () => `<option value="mine">لمبلغي</option>` + activeP().map(p => `<option value="${esc(p.id)}">لمبلغ ${esc(p.name || 'شريك')}</option>`).join('');

/* ---------- الشكل الجديد ---------- */
function mainHtml(canWrite) {
  const dis = canWrite ? '' : 'disabled';
  const L = canL();
  const tab = (id, t, label) => `<button type="button" role="tab" id="${id}" class="btn sm${subTab === t ? '' : ' ghost'}" aria-selected="${subTab === t}">${label}</button>`;
  const hid = t => subTab === t ? '' : 'hidden';
  const v = x => x === '' || x == null ? '' : esc(x);
  return `${ledgerOk ? '' : `<div class="notice" id="amNoLedger"><h3>الخانات الجديدة لسه ما اتضافتش في القاعدة</h3><ul><li><span>—</span><div>الأرقام ظاهرة، لكن إضافة شريك وتصفيته والتحويلات والاستلامات وقفل العقد مش هتشتغل غير بعد تحديث القاعدة.</div></li></ul></div>`}
    <div class="frow" id="amSubTabs" role="tablist" style="margin:6px 0 12px;gap:8px">
      ${tab('amTabTotals', 'totals', 'الإجماليات')}${tab('amTabPartners', 'partners', 'الشركاء')}${tab('amTabTransfers', 'transfers', 'التحويلات')}${tab('amTabReceipts', 'receipts', 'الاستلامات')}
    </div>

    <div id="amTotalsPane" ${hid('totals')}>
      <div id="amFlash"></div>
      <div class="card amCtr" id="amidaBox">
        <div>
          <div class="note" style="margin:0">العقد الحالي</div>
          <b id="amCName" style="font-size:20px"></b>
          <div class="frow" style="margin:10px 0 0">
            <div class="fld narrow"><label for="amStart">بداية العقد</label><input type="date" id="amStart" value="${v(lg.start)}" ${dis}></div>
            <div class="fld narrow"><label for="amRate">عائد ألاميدا السنوي %</label><input type="number" id="amRate" min="0" max="100" step="0.01" inputmode="decimal" value="${v(st.annualRate)}" ${dis}></div>
            <div class="fld narrow"><label for="amExRate">سعر صرف ألاميدا</label><input type="number" id="amExRate" min="0" step="0.01" inputmode="decimal" value="${v(st.exchangeRate)}" ${dis}></div>
          </div>
          <div class="note" style="margin:6px 0 0">لو الشروط اتعدلت اكتبها هنا بنفسك، وبتتحفظ لوحدها. <span id="amSaved" role="status" style="color:var(--moss)"></span></div>
        </div>
        ${L ? '<button class="btn sm" id="amCloseBtn" type="button">قفل العقد وفتح عقد جديد</button>' : ''}
      </div>

      <details class="tot big" id="amGtBox" open><summary><span class="tl"><span>إجمالي المبلغ في ألاميدا</span><span class="tv num" id="amGt"></span></span><span class="chev"><span class="o">التفاصيل ▾</span><span class="c">إخفاء ▴</span></span></summary>
        <div class="parts"><div class="amGrid" id="amOwners"></div>
          ${L ? `<button class="btn ghost sm" id="amAddP" type="button" style="margin-top:12px">+ إضافة شريك</button>
          <form id="amFormP" class="frow" hidden style="margin:12px 0 0">
            <div class="fld"><label for="amPN">اسم الشريك</label><input type="text" id="amPN" required></div>
            <div class="fld narrow"><label for="amPA">المبلغ بالدولار</label><input type="number" id="amPA" min="0" step="0.01" inputmode="decimal" required></div>
            <div class="fld narrow"><label for="amPR">نسبته السنوية %</label><input type="number" id="amPR" min="0" max="100" step="0.01" inputmode="decimal" required></div>
            <div class="fld narrow"><label for="amPF">سعر الصرف بتاعه</label><input type="number" id="amPF" min="0" step="0.01" inputmode="decimal" required></div>
            <div class="fld narrow" style="flex:0 0 auto"><label>&nbsp;</label><button class="btn sm" type="submit">إضافة</button></div>
            <div class="fld narrow" style="flex:0 0 auto"><label>&nbsp;</label><button class="btn ghost sm" type="button" id="amPX">إلغاء</button></div>
          </form>` : ''}
        </div></details>

      <details class="tot" id="amNxBox"><summary><span class="tl"><span>نصيبك المتوقع في الدفعة الجاية</span><span class="tv num" id="amNx"></span></span><span class="chev"><span class="o">التفاصيل ▾</span><span class="c">إخفاء ▴</span></span></summary><div class="parts" id="amNxp"></div></details>
      <div id="amExBox"></div>
      <div id="amRetBox"></div>
      <details class="tot" id="amOldBox"><summary><span class="tl"><span>التعاقدات القديمة</span><span class="tv num" id="amOc"></span></span><span class="chev"><span class="o">افتح ▾</span><span class="c">إخفاء ▴</span></span></summary><div class="parts" id="amOl"></div></details>
      <details class="tot" id="amYearBox"><summary><span class="tl"><span>كل واحد بيطلع له إيه في السنة</span><span class="tv num" id="amYearTv"></span></span><span class="chev"><span class="o">التفاصيل ▾</span><span class="c">إخفاء ▴</span></span></summary><div class="parts" id="amYear"></div></details>
    </div>

    <div id="amPartnersPane" ${hid('partners')}>
      <div class="card">
        <h2>الشركاء</h2>
        <div class="note">لكل شريك نسبته السنوية وسعر الصرف بتاعه وبداية ونهاية العقد. مبلغه بيتحسب من رصيده في «الإجماليات» (إضافة شريك أو تحويل).</div>
        <div id="amRows"></div>
      </div>
      <div id="amidaResults"></div>
    </div>

    <div id="amTransfersPane" ${hid('transfers')}>
      <div class="card">
        <h2>التحويلات</h2>
        <div class="tscroll"><table>
          <thead><tr><th>التاريخ</th><th>الطريقة</th><th>بالدرهم</th><th>بالدولار</th><th>المستلم</th><th>رقم المرجع</th><th>اتصرف</th><th>الاستثمار</th></tr></thead>
          <tbody id="amTb"></tbody></table></div>
        ${L ? `<button class="btn ghost sm" id="amNewT" type="button" style="margin-top:12px">+ تحويل جديد</button>
        <form id="amFormT" class="frow" hidden style="margin:12px 0 0">
          <div class="fld narrow"><label for="amTD">التاريخ</label><input type="date" id="amTD" required></div>
          <div class="fld narrow"><label for="amTM">الطريقة</label><select id="amTM"><option>موني جرام</option><option>كاش</option><option>تحويل بنكي</option></select></div>
          <div class="fld narrow"><label for="amTA">بالدرهم (اختياري)</label><input type="number" id="amTA" min="0" step="0.01" inputmode="decimal"></div>
          <div class="fld narrow"><label for="amTU">بالدولار</label><input type="number" id="amTU" min="0" step="0.01" inputmode="decimal" required></div>
          <div class="fld"><label for="amTP">المستلم</label><input type="text" id="amTP"></div>
          <div class="fld narrow"><label for="amTR">رقم المرجع</label><input type="text" id="amTR"></div>
          <div class="fld narrow"><label for="amTC">تاريخ الصرف</label><input type="date" id="amTC"></div>
          <div class="fld narrow" style="flex:0 0 auto"><label>&nbsp;</label><button class="btn sm" type="submit">حفظ</button></div>
          <div class="fld narrow" style="flex:0 0 auto"><label>&nbsp;</label><button class="btn ghost sm" type="button" id="amTX">إلغاء</button></div>
        </form>` : ''}
        <div class="note">أي تحويل جديد بيظهر جنبه زرار «إضافة لمبلغ الاستثمار»، وبتختار يتضاف ليك ولا لشريك.</div>
      </div>
    </div>

    <div id="amReceiptsPane" ${hid('receipts')}>
      <div class="card">
        <h2>الاستلامات</h2>
        <div class="tscroll"><table>
          <thead><tr><th>تاريخ الاستلام</th><th>الدفعة</th><th>بالجنيه</th><th>بالدولار</th><th>ملاحظة</th></tr></thead>
          <tbody id="amRb"></tbody></table></div>
        ${L ? `<button class="btn ghost sm" id="amNewR" type="button" style="margin-top:12px">+ تسجيل استلام</button>
        <form id="amFormR" class="frow" hidden style="margin:12px 0 0">
          <div class="fld narrow"><label for="amRD">تاريخ الاستلام</label><input type="date" id="amRD" required></div>
          <div class="fld"><label for="amRS">الدفعة</label><input type="text" id="amRS" placeholder="مثلاً دفعة مايو 2027"></div>
          <div class="fld narrow"><label for="amRE">بالجنيه</label><input type="number" id="amRE" min="0" step="0.01" inputmode="decimal"></div>
          <div class="fld narrow"><label for="amRU">بالدولار</label><input type="number" id="amRU" min="0" step="0.01" inputmode="decimal"></div>
          <div class="fld"><label for="amRN">ملاحظة</label><input type="text" id="amRN"></div>
          <div class="fld narrow" style="flex:0 0 auto"><label>&nbsp;</label><button class="btn sm" type="submit">حفظ</button></div>
          <div class="fld narrow" style="flex:0 0 auto"><label>&nbsp;</label><button class="btn ghost sm" type="button" id="amRX">إلغاء</button></div>
        </form>` : ''}
      </div>
    </div>`;
}

function partnerRow(p, i, canWrite, first) {
  const dis = canWrite ? '' : 'disabled';
  const lb = (t) => first ? t : '&nbsp;';
  const empty = !(sumU(p.parts) > 0) && !((p.payouts || []).length);
  return `<div class="frow prow" data-i="${i}">
    <div class="fld"><label>${lb('اسم الشريك')}</label>
      <input type="text" class="pName" value="${esc(p.name || '')}" placeholder="اسم الشريك" ${dis}></div>
    <div class="fld narrow"><label>${lb('رصيده (دولار)')}</label>
      <input type="text" class="pAmt num" value="${esc(m2(sumU(p.parts)))}" readonly tabindex="-1" aria-readonly="true"></div>
    <div class="fld narrow"><label>${lb('نسبته السنوية %')}</label>
      <input type="number" class="pRate" min="0" max="100" step="0.01" value="${p.rate === '' || p.rate == null ? '' : p.rate}" placeholder="25" ${dis}></div>
    <div class="fld narrow"><label>${lb('سعر صرفه')}</label>
      <input type="number" class="pFx" min="0" step="0.01" value="${p.fx === '' || p.fx == null ? '' : p.fx}" placeholder="70" ${dis}></div>
    <div class="fld narrow"><label>${lb('بداية العقد')}</label>
      <input type="date" class="pStart" value="${esc(p.start || '')}" ${dis}></div>
    <div class="fld narrow"><label>${lb('نهاية العقد')}</label>
      <input type="date" class="pEnd" value="${esc(p.end || '')}" ${dis}></div>
    ${canWrite && empty ? `<div class="fld narrow" style="flex:0 0 auto"><label>&nbsp;</label>
      <button class="btn ghost sm btnDelP" type="button" title="حذف">حذف</button></div>` : ''}
  </div>`;
}

function setSubTab(el, t) {
  subTab = t;
  const T = { totals: ['amTabTotals', 'amTotalsPane'], partners: ['amTabPartners', 'amPartnersPane'],
    transfers: ['amTabTransfers', 'amTransfersPane'], receipts: ['amTabReceipts', 'amReceiptsPane'] };
  Object.keys(T).forEach(k => {
    const b = el.querySelector('#' + T[k][0]), pane = el.querySelector('#' + T[k][1]);
    b.className = 'btn sm' + (k === t ? '' : ' ghost'); b.setAttribute('aria-selected', String(k === t));
    pane.hidden = k !== t;
  });
  /* الخانات بتتبني من جديد وقت فتح التاب بس (مش أثناء الكتابة) */
  if (t === 'partners') buildRows(el);
  if (t === 'totals') drawLedger(el);
}

function setFlash(t, ok) { flash = t ? { t, ok } : null; }
function drawFlash(el) {
  const f = el.querySelector('#amFlash');
  if (f) f.innerHTML = flash ? `<div class="amFlash${flash.ok ? '' : ' bad'}" role="status">${esc(flash.t)}</div>` : '';
}
let savedTimer = null;
function showSaved(el) {
  const s = el.querySelector('#amSaved');
  if (!s) return;
  s.textContent = 'اتحفظ';
  clearTimeout(savedTimer);
  savedTimer = setTimeout(() => { s.textContent = ''; }, 1500);
}

/* أي تغيير بيتحفظ فوراً، ولو الحفظ فشل الحال بيرجع زي ما كان */
async function commit(el, mutate, okMsg) {
  const before = clone({ st, lg });
  try { mutate(); } catch (e) { setFlash(e.message || String(e), false); drawLedger(el); return false; }
  syncCols();
  let ok = true;
  try { await saveNow(); setFlash(okMsg || null, true); }
  catch (e) { st = before.st; lg = before.lg; ok = false; setFlash(e.message || String(e), false); }
  drawLedger(el);
  return ok;
}

function wireForm(el) {
  const { canWrite } = ctxRef;
  [['#amTabTotals', 'totals'], ['#amTabPartners', 'partners'], ['#amTabTransfers', 'transfers'], ['#amTabReceipts', 'receipts']]
    .forEach(([s, t]) => el.querySelector(s).addEventListener('click', () => setSubTab(el, t)));
  buildRows(el);
  el.querySelector('#amOwners').addEventListener('click', e => {
    const pm = e.target.closest('[data-pm]');
    if (pm) { openPartnerModal(st.partners.findIndex(p => p && p.id === pm.dataset.pm)); return; }
    const sb = e.target.closest('[data-settle]');
    if (sb && canL()) openSettleModal(el, sb.dataset.settle);
  });
  if (!canWrite) return;

  /* شروط العقد الحالي: الكتابة بتحدّث الأرقام بس */
  const rateEl = el.querySelector('#amRate'), exEl = el.querySelector('#amExRate'), startEl = el.querySelector('#amStart');
  const onTerms = () => {
    st.annualRate = rateEl.value === '' ? '' : +rateEl.value;
    st.exchangeRate = exEl.value === '' ? '' : +exEl.value;
    debSave(); renderResultsOnly(el); showSaved(el);
  };
  [rateEl, exEl].forEach(i => i.addEventListener('input', onTerms));
  startEl.addEventListener('change', () => { if (!lg) return; lg.start = startEl.value; debSave(); showSaved(el); });

  /* نسبة وسعر الشريك من كارته */
  el.querySelector('#amOwners').addEventListener('input', e => {
    const t = e.target, p = t.dataset.p ? findP(t.dataset.p) : null;
    if (!p) return;
    p[t.dataset.k] = t.value === '' ? '' : +t.value;
    debSave(); renderResultsOnly(el); showSaved(el);
  });

  const q = s => el.querySelector(s);
  const show = (form, first, init) => { form.hidden = false; if (init) init(); const f = q(first); if (f) f.focus(); };
  const hide = form => { form.reset(); form.hidden = true; };

  /* إضافة شريك */
  const fP = q('#amFormP');
  if (fP) {
    q('#amAddP').addEventListener('click', () => show(fP, '#amPN', () => { q('#amPR').value = 25; q('#amPF').value = 70; }));
    q('#amPX').addEventListener('click', () => hide(fP));
    fP.addEventListener('submit', async e => {
      e.preventDefault();
      const name = q('#amPN').value.trim(), a = +q('#amPA').value;
      if (!name || !(a > 0)) { setFlash('اكتب اسم الشريك والمبلغ.', false); drawFlash(el); return; }
      const start = lg.start || todayIso();
      const ok = await commit(el, () => st.partners.push({
        id: uid(), name, amount: r2(a), rate: +q('#amPR').value, fx: +q('#amPF').value,
        start, end: yearEnd(start), payouts: [],
        parts: [{ id: uid(), l: 'المبلغ الأساسي', usd: r2(a), s: 'اتضاف ' + showD(todayIso()) }]
      }), `اتضاف ${name} بمبلغ ${m2(a)}.`);
      if (ok) hide(fP);
    });
  }

  const cb = q('#amCloseBtn');
  if (cb) cb.addEventListener('click', () => openCloseModal(el));

  /* التحويلات */
  q('#amTb').addEventListener('click', async e => {
    const b = e.target.closest('button');
    if (!b || !canL()) return;
    const k = b.dataset, i = +(k.add || k.cx || k.ok || k.un);
    const t = lg.transfers[i];
    if (!t) return;
    if (k.add != null) { pickT[t.id] = true; drawLedger(el); return; }
    if (k.cx != null) { delete pickT[t.id]; drawLedger(el); return; }
    if (k.ok != null) {
      const who = (q('#amW' + i) || {}).value || 'mine';
      delete pickT[t.id];
      await commit(el, () => addTransfer(t, who), `اتضاف ${m2(t.usd)} ${nameOf(who)}.`);
      return;
    }
    if (k.un != null) {
      if (!root.confirm(`تراجع عن إضافة ${m2(t.usd)} لمبلغ الاستثمار؟`)) return;
      await commit(el, () => undoTransfer(t), 'اتشال التحويل من مبلغ الاستثمار.');
    }
  });
  const fT = q('#amFormT');
  if (fT) {
    q('#amNewT').addEventListener('click', () => show(fT, '#amTD', () => { q('#amTD').value = todayIso(); }));
    q('#amTX').addEventListener('click', () => hide(fT));
    fT.addEventListener('submit', async e => {
      e.preventDefault();
      const u = +q('#amTU').value, d = q('#amTD').value;
      if (!d || !(u > 0)) { setFlash('اكتب تاريخ التحويل والمبلغ بالدولار.', false); drawFlash(el); return; }
      const ok = await commit(el, () => lg.transfers.push({
        id: uid(), date: d, m: q('#amTM').value, aed: +q('#amTA').value || null, usd: r2(u),
        to: q('#amTP').value.trim(), ref: q('#amTR').value.trim(), col: q('#amTC').value, st: 'new'
      }), null);
      if (ok) hide(fT);
    });
  }

  /* الاستلامات */
  const fR = q('#amFormR');
  if (fR) {
    q('#amNewR').addEventListener('click', () => show(fR, '#amRD', () => { q('#amRD').value = todayIso(); }));
    q('#amRX').addEventListener('click', () => hide(fR));
    fR.addEventListener('submit', async e => {
      e.preventDefault();
      const d = q('#amRD').value, egp = +q('#amRE').value || null, us = +q('#amRU').value || null;
      if (!d || !(egp || us)) { setFlash('اكتب تاريخ الاستلام والمبلغ.', false); drawFlash(el); return; }
      const ok = await commit(el, () => lg.receipts.push({
        id: uid(), date: d, pay: q('#amRS').value.trim(), egp, usd: us, note: q('#amRN').value.trim(), no: lg.no
      }), null);
      if (ok) hide(fR);
    });
  }
}

/* تاب «الشركاء»: صف لكل شريك (بيتبني وقت فتح التاب بس) */
function buildRows(el) {
  const box = el.querySelector('#amRows');
  if (!box) return;
  const { canWrite } = ctxRef;
  const idx = st.partners.map((p, i) => ({ p, i })).filter(o => isNewP(o.p));
  box.innerHTML = idx.length ? idx.map(({ p, i }, k) => partnerRow(p, i, canWrite, k === 0)).join('')
    : '<p class="note">مفيش شركاء. ضيف شريك من «الإجماليات».</p>';
  renderResultsOnly(el);
  if (!canWrite) return;
  box.querySelectorAll('.prow').forEach(row => {
    const p = st.partners[+row.dataset.i];
    const bind = (sel, key, num, ev) => row.querySelector(sel).addEventListener(ev || 'input', e => {
      const v = e.target.value;
      p[key] = num ? (v === '' ? '' : +v) : v;
      debSave(); renderResultsOnly(el);
    });
    bind('.pName', 'name'); bind('.pRate', 'rate', true); bind('.pFx', 'fx', true);
    bind('.pStart', 'start', false, 'change'); bind('.pEnd', 'end', false, 'change');
    const del = row.querySelector('.btnDelP');
    if (del) del.addEventListener('click', () => {
      const i = st.partners.indexOf(p);
      if (i < 0) return;
      st.partners.splice(i, 1); debSave(); buildRows(el);
    });
  });
}

function nextDue(p) {
  const paid = new Set((p.payouts || []).map(x => x.due));
  return schedule(p).find(d => !paid.has(d)) || null;
}

/* ---------- الإجماليات والتحويلات والاستلامات: بتتبني من جديد بعد أي إضافة ---------- */
function drawLedger(el) {
  if (!lg || !el.querySelector('#amOwners')) return;
  const L = canL();
  drawFlash(el);
  el.querySelector('#amCName').textContent = 'عقد رقم ' + lg.no;
  const mine = sumU(lg.mine);
  el.querySelector('#amOwners').innerHTML = detH('رأس مالك', m2(mine), partsH(lg.mine)) + activeP().map(p => {
    const dis = ctxRef.canWrite ? '' : 'disabled';
    return `<div class="amPCard">${detH('رصيد ' + esc(p.name || 'شريك'), m2(sumU(p.parts)),
      `<div class="frow" style="margin:6px 0 8px">
        <div class="fld narrow"><label>نسبته السنوية %</label><input type="number" min="0" max="100" step="0.01" inputmode="decimal" data-p="${esc(p.id)}" data-k="rate" value="${p.rate === '' || p.rate == null ? '' : p.rate}" ${dis}></div>
        <div class="fld narrow"><label>سعر الصرف بتاعه</label><input type="number" min="0" step="0.01" inputmode="decimal" data-p="${esc(p.id)}" data-k="fx" value="${p.fx === '' || p.fx == null ? '' : p.fx}" ${dis}></div>
      </div>` + partsH(p.parts) +
      `<div class="frow" style="margin:10px 0 0;gap:8px">
        <button type="button" class="btn ghost sm" data-pm="${esc(p.id)}">الدفعات والحالات الأربعة</button>
        ${L ? `<button type="button" class="btn ghost sm" data-settle="${esc(p.id)}">تصفية حساب ${esc(p.name || 'الشريك')} وإخراجه</button>` : ''}
      </div>`)}</div>`;
  }).join('');
  const ex = lg.exited;
  el.querySelector('#amExBox').innerHTML = ex.length ? detH('شركاء خرجوا', ex.length + (ex.length === 1 ? ' شريك' : ' شركاء'),
    ex.map(x => detH(esc(x.name) + ' · خرج ' + showD(x.date), m2(x.paid),
      rowH('رصيده وقت التصفية', m2(x.balance)) + rowH('اللي اتدفعله', m2(x.paid)) + rowH('شروطه', `${n2(x.rate)}% بسعر ${n2(x.fx)}`) +
      (x.note ? rowH('ملاحظة', esc(x.note)) : '') + '<div class="note">اتشال من إجمالي المبلغ في ألاميدا.</div>')).join(''), false, 'amExited') : '';
  el.querySelector('#amRetBox').innerHTML = lg.ret ? detH(esc(lg.ret.title || 'عائدك في الدفعة اللي فاتت'), eg(lg.ret.egp), retH(lg.ret)) : '';
  el.querySelector('#amOc').textContent = lg.old.length ? lg.old.length + (lg.old.length === 1 ? ' عقد' : ' عقود') : 'لسه مفيش';
  el.querySelector('#amOl').innerHTML = lg.old.length ? lg.old.map(c => detH(`عقد رقم ${c.no} · ${c.start ? showD(c.start) : '—'} لـ ${showD(c.end)}`, m2(c.total),
    rowH('الشروط', `ألاميدا ${n2(c.rate)}% بسعر ${n2(c.fx)}`) +
    (c.partners || []).map(p => rowH('شروط ' + esc(p.name), `${n2(p.rate)}% بسعر ${n2(p.fx)}`, '', 'sub')).join('') +
    detH('رأس مالك وقت القفل', m2(sumU(c.mine)), partsH(c.mine)) +
    (c.partners || []).map(p => detH('رصيد ' + esc(p.name) + ' وقت القفل', m2(sumU(p.parts)), partsH(p.parts))).join('') +
    (c.ret ? detH('العائد في العقد ده', eg(c.ret.egp), retH(c.ret)) : '') +
    ((c.exited || []).length ? detH('شركاء خرجوا في العقد ده', String(c.exited.length),
      c.exited.map(x => rowH(esc(x.name) + ' · ' + showD(x.date), m2(x.paid), 'رصيده ' + m2(x.balance))).join('')) : '') +
    rowH('الاستلامات المسجلة', String(c.receipts || 0)))).join('')
    : '<div class="note">لما تقفل عقد هيظهر هنا، ولما تدوس عليه يفتح تفاصيله.</div>';

  el.querySelector('#amTb').innerHTML = lg.transfers.length ? lg.transfers.map((t, i) => `<tr>
      <td class="n">${t.date ? showD(t.date) : esc(t.label || '')}</td><td>${esc(t.m || '')}</td>
      <td class="n">${t.aed ? n2(t.aed) : ''}</td><td class="n">${m2(t.usd)}</td><td>${esc(t.to || '')}</td>
      <td class="n">${esc(t.ref || '')}</td><td class="n">${t.col ? showD(t.col) : ''}</td><td>${tCell(t, i, L)}</td></tr>`).join('')
    : '<tr><td colspan="8" class="note">لسه مفيش تحويلات.</td></tr>';
  el.querySelector('#amRb').innerHTML = lg.receipts.length ? lg.receipts.map(r => `<tr>
      <td class="n">${r.date ? showD(r.date) : esc(r.label || '')}</td><td>${esc(r.pay || '')}</td>
      <td class="n">${r.egp ? eg(r.egp) : ''}</td><td class="n">${r.usd ? m2(r.usd) : ''}</td><td>${esc(r.note || '')}</td></tr>`).join('')
    : '<tr><td colspan="5" class="note">لسه مفيش استلامات.</td></tr>';
  renderResultsOnly(el);
}
function tCell(t, i, L) {
  if (t.st === 'base') return '<span class="tag area">رصيد قديم</span>';
  if (t.st === 'in') return `<span class="tag low">محسوب ${esc(nameOf(t.who))}</span>`;
  if (t.st === 'added') return `<span class="tag low">اتضاف ${esc(nameOf(t.who))} ${showD(t.on)}</span>` +
    (L ? ` <button type="button" class="btn ghost sm" data-un="${i}">تراجع</button>` : '');
  if (!L) return '<span class="note">لسه</span>';
  if (pickT[t.id]) return `<span class="amPick"><select id="amW${i}" aria-label="يتضاف لمين">${ownerOpts()}</select>
    <button type="button" class="btn sm" data-ok="${i}">تأكيد</button> <button type="button" class="btn ghost sm" data-cx="${i}">إلغاء</button></span>`;
  return `<button type="button" class="btn sm" data-add="${i}">إضافة لمبلغ الاستثمار</button>`;
}

/* ---------- الأرقام: بتتحدث أثناء الكتابة من غير ما الخانات تتبني ---------- */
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
        : '<p class="note">لسه مفيش شريك له رصيد.</p>'}
    </div>`;
    box.querySelectorAll('.amPOpen').forEach(b => b.addEventListener('click', () => openPartnerModal(+b.dataset.i)));
  }
  if (lg && el.querySelector('#amGt')) {
    syncCols();
    el.querySelector('#amGt').textContent = m2(sumU(lg.mine) + activeP().reduce((s, p) => s + sumU(p.parts), 0));
    const np = nextPay();
    el.querySelector('#amNx').textContent = eg(np.tot);
    el.querySelector('#amNxp').innerHTML = np.lines.map(l => rowH(esc(l.l), eg(l.v), esc(l.s))).join('') +
      rowH('الإجمالي', eg(np.tot), 'كل 4 شهور، لو الشركاء صرفوا بالجنيه', 'sum');
  }
  renderTotals(el);
}

/* «كل واحد بيطلع له إيه في السنة» (الحساب السنوي اللي كان في تاب الإجماليات) */
function renderTotals(el) {
  const box = el.querySelector('#amYear');
  if (!box) return;
  const S = totals(), T = S.T;
  const tv = el.querySelector('#amYearTv');
  if (tv) tv.textContent = usd(S.hisYearUsd);
  box.innerHTML = `<div class="kpis">
      <div class="kpi"><div class="lbl">إجمالي المبلغ في ألاميدا</div><div class="val">${numS(fmt(S.totalIn))}<span class="unit">دولار</span></div><div class="foot">مبلغك ${usd(T.own)} + الشركاء ${usd(S.partnersAmt)}</div></div>
      <div class="kpi"><div class="lbl">عائد استثمارك لوحدك (سنوي)</div><div class="val">${numS(fmt(S.ownYear))}<span class="unit">دولار</span></div><div class="foot">${pc(T.R)} من ${usd(T.own)}</div></div>
      <div class="kpi k3"><div class="lbl">نصيبك من الشركاء (سنوي)</div><div class="val">${numS(fmt(S.marginYear))}<span class="unit">دولار</span></div><div class="foot">+ فرق صرف لحد ${eg(S.fxYear)}</div></div>
      <div class="kpi k4"><div class="lbl">إجماليك في السنة</div><div class="val">${numS(fmt(S.hisYearUsd))}<span class="unit">دولار</span></div><div class="foot">+ فرق صرف لحد ${eg(S.fxYear)} لو الشركاء صرفوا بالجنيه</div></div>
    </div>
    <div class="tscroll"><table>
      <thead><tr><th>الاسم</th><th>المبلغ</th><th>ألاميدا بتدّي</th><th>بياخد</th><th>هامشك</th><th>فرق الصرف ليك (لحد)</th></tr></thead>
      <tbody>
        <tr><td>أنت (استثمارك)</td><td class="n">${usd(T.own)}</td><td class="n">${usd(S.ownYear)}</td><td class="n">${usd(S.ownYear)}</td><td class="n">—</td><td class="n">—</td></tr>
        ${S.rows.map(r => `<tr><td>${esc(r.p.name)}</td><td class="n">${usd(r.a)}</td><td class="n">${usd(r.alamYear)}</td>
          <td class="n">${usd(r.mineYear)}<div style="color:var(--muted);font-size:12px">أو ${eg(r.mineYearEgp)}</div></td>
          <td class="n">${usd(r.marginYear)}</td><td class="n">${eg(r.fxYear)}</td></tr>`).join('')}
        <tr style="font-weight:700"><td>الإجمالي</td><td class="n">${usd(S.totalIn)}</td><td class="n">${usd(S.alamYear)}</td><td class="n">${usd(S.ownYear + S.partnersYear)}</td><td class="n">${usd(S.marginYear)}</td><td class="n">${eg(S.fxYear)}</td></tr>
      </tbody></table></div>
    <div class="note">فرق الصرف بيتحسب بس لما الشريك يصرف بالجنيه (${nf(T.X, 2)} ناقص سعره).</div>`;
}

/* ============================================================
   نوافذ: قفل العقد وفتح جديد، وتصفية حساب شريك
   ============================================================ */
function closeLgModal() {
  const m = root.document.getElementById('amLgModal');
  if (m) m.remove();
  root.document.removeEventListener('keydown', onLgKey);
}
function onLgKey(e) { if (e.key === 'Escape') closeLgModal(); }
function openLgModal(title, inner) {
  closeLgModal();
  const m = root.document.createElement('div');
  m.className = 'modal';
  m.id = 'amLgModal';
  m.innerHTML = `<div class="mbox" role="dialog" aria-modal="true" aria-labelledby="amLgT" style="max-width:600px">
    <div class="mhead"><h2 id="amLgT">${title}</h2>
      <button class="btn ghost icon" id="amLgClose" type="button" title="إغلاق" aria-label="إغلاق">×</button></div>
    <div class="mbody">${inner}<div id="amLgMsg"></div></div></div>`;
  root.document.body.appendChild(m);
  m.addEventListener('click', e => { if (e.target === m) closeLgModal(); });
  root.document.addEventListener('keydown', onLgKey);
  m.querySelector('#amLgClose').addEventListener('click', closeLgModal);
  const c = m.querySelector('#amLgCancel');
  if (c) c.addEventListener('click', closeLgModal);
  return m;
}
const lgSay = (m, t) => { const x = m.querySelector('#amLgMsg'); if (x) x.innerHTML = `<p class="note" style="color:var(--clay)">${esc(t)}</p>`; };
const actH = ok => `<div class="frow" style="margin:6px 0 0"><button class="btn sm" id="amLgOk" type="submit">${ok}</button><button class="btn ghost sm" id="amLgCancel" type="button">إلغاء</button></div>`;

function openCloseModal(el) {
  const ps = activeP();
  const m = openLgModal('قفل العقد الحالي وفتح عقد جديد', `
    <p class="note" style="margin:0 0 10px">عقد رقم ${lg.no} هيتقفل ويروح «التعاقدات القديمة» بكل تفاصيله. رصيدك وأرصدة الشركاء بيتنقلوا للعقد الجديد.</p>
    <form id="amCloseForm"><div class="frow">
      <div class="fld narrow"><label for="amNEnd">تاريخ قفل العقد الحالي</label><input type="date" id="amNEnd" value="${todayIso()}" required></div>
      <div class="fld narrow"><label for="amNStart">تاريخ بداية العقد الجديد</label><input type="date" id="amNStart" value="${todayIso()}" required></div>
      <div class="fld narrow"><label for="amNRate">عائد ألاميدا السنوي %</label><input type="number" id="amNRate" min="0" max="100" step="0.01" value="${esc(st.annualRate)}" required></div>
      <div class="fld narrow"><label for="amNFx">سعر صرف ألاميدا</label><input type="number" id="amNFx" min="0" step="0.01" value="${esc(st.exchangeRate)}" required></div>
      ${ps.map(p => `<div class="fld narrow"><label>نسبة ${esc(p.name)} %</label><input type="number" min="0" max="100" step="0.01" data-np="${esc(p.id)}" data-k="rate" value="${esc(p.rate)}" required></div>
      <div class="fld narrow"><label>سعر صرف ${esc(p.name)}</label><input type="number" min="0" step="0.01" data-np="${esc(p.id)}" data-k="fx" value="${esc(p.fx)}" required></div>`).join('')}
    </div>${actH('قفل وفتح الجديد')}</form>`);
  m.querySelector('#amCloseForm').addEventListener('submit', async e => {
    e.preventDefault();
    const g = s => m.querySelector(s).value;
    const o = { end: g('#amNEnd'), start: g('#amNStart'), rate: g('#amNRate'), fx: g('#amNFx'), partners: {} };
    if (!o.end || !o.start || o.rate === '' || o.fx === '') { lgSay(m, 'اكتب التواريخ والنسبة وسعر الصرف.'); return; }
    m.querySelectorAll('[data-np]').forEach(i => { (o.partners[i.dataset.np] = o.partners[i.dataset.np] || {})[i.dataset.k] = i.value; });
    const no = lg.no;
    m.querySelector('#amLgOk').disabled = true;
    const before = clone({ st, lg });
    closeContract(o); syncCols();
    try { await saveNow(); }
    catch (err) { st = before.st; lg = before.lg; lgSay(m, err.message || String(err)); m.querySelector('#amLgOk').disabled = false; return; }
    setFlash(`اتقفل عقد رقم ${no} واتفتح عقد رقم ${no + 1}. القديم موجود في «التعاقدات القديمة».`, true);
    closeLgModal();
    paint(el, null);
  });
  m.querySelector('#amNEnd').focus();
}

function openSettleModal(el, id) {
  const p = findP(id);
  if (!p) return;
  const bal = r2(sumU(p.parts));
  const m = openLgModal('تصفية حساب الشريك وإخراجه', `
    <p class="note" style="margin:0 0 10px">رصيد ${esc(p.name)} دلوقتي ${m2(bal)}. بعد التصفية بيتشال من إجمالي المبلغ في ألاميدا، وبيروح «شركاء خرجوا» بتفاصيله.</p>
    <form id="amSettleForm"><div class="frow">
      <div class="fld narrow"><label for="amXD">تاريخ التصفية</label><input type="date" id="amXD" value="${todayIso()}" required></div>
      <div class="fld narrow"><label for="amXA">المبلغ اللي اتدفعله بالدولار</label><input type="number" id="amXA" min="0" step="0.01" value="${bal}" required></div>
      <div class="fld"><label for="amXN">ملاحظة</label><input type="text" id="amXN"></div>
    </div>${actH('تصفية وإخراج')}</form>`);
  m.querySelector('#amSettleForm').addEventListener('submit', async e => {
    e.preventDefault();
    const date = m.querySelector('#amXD').value, paid = m.querySelector('#amXA').value;
    if (!date || paid === '' || !(+paid >= 0)) { lgSay(m, 'اكتب تاريخ التصفية والمبلغ.'); return; }
    m.querySelector('#amLgOk').disabled = true;
    const ok = await commit(el, () => settlePartner(id, { date, paid: +paid, note: m.querySelector('#amXN').value.trim() }),
      `اتصفّى حساب ${p.name} واتشال ${m2(bal)} من الإجمالي.`);
    if (ok) closeLgModal(); else { lgSay(m, (flash && flash.t) || 'حصلت مشكلة.'); m.querySelector('#amLgOk').disabled = false; }
  });
  m.querySelector('#amXA').focus();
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
    const shut = [...tp.querySelectorAll('details:not([open])')];
    shut.forEach(d => { d.open = true; });
    pdfBtn.disabled = true;
    try {
      await root.SonoExport.toPdfFromNodes([el.querySelector('#amidaResults'), tp], {
        clinic: 'استثمار ألاميدا', branch: '',
        section: `${pc(T.R)} سنوياً · سعر صرف ${nf(T.X, 2)}`,
        range: (lg ? 'عقد رقم ' + lg.no + ' · ' : '') + 'مبلغك ' + usd(T.own),
        fileName: `استثمار-ألاميدا-${new Date().toISOString().slice(0, 10)}.pdf`
      });
    } catch (e) { say(e.message || String(e), false); }
    finally { shut.forEach(d => { d.open = false; }); tp.hidden = wasT; pp.hidden = wasP; pdfBtn.disabled = false; }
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

root.SonoRenderAmida = { render, _calc: { payout, schedule, CASES, sumU, yearEnd } };
})(window);
