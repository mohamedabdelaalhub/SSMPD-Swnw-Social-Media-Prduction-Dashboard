/* «✦ مساعد الاستقبال» (owner 2026-12-07 «موافق على شكل المساعد»; mockup docs/ui-references/mockups/reception-assistant.html).
   The staff member writes (or says) what they want; the edge function reception-assistant answers with a PROPOSAL (nothing saved).
   «سجّل» → public.clinic_reception_assistant('hold_book' | 'hold_collect') with the member's own token: a held booking (slot taken 15 min)
   or a prepared collection (no money). «أكّد» (same member) makes it final; «إلغاء» drops it; 15 minutes without «أكّد» → released.
   Shown on EVERY tab (owner 2026-12-08 «خلي زرار المساعد يظهر في كل الشاشات» — it was on «الرئيسية», «الحجز والاستقبال» and «الخزنة والتحصيل»
   only) for reception / accountant / customer service / general manager / super admin — the roles did not change; the button sits in the
   floating shelf (floating-dock.js) with the other floating buttons, so it never covers them;
   what is offered follows clinic_reception_assistant('can') (no button the server would refuse). Every record carries
   «✦ أجراه Claude بالنيابة عن X — أكّده X». Pending bookings are marked on the day timeline (dashed purple). */
(function (w, d) {
  'use strict';
  if (w.SSMPDReceptionAssistant) return;
  var ROLES = ['reception', 'accountant', 'customer_service', 'general_manager', 'super_admin'];
  var fab = null, panel = null, log = null, input = null, ws = null, can = null, lastMessage = '', busy = false, pending = {}, timer = 0, forced = false;

  function esc(v) { return String(v == null ? '' : v).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function admin() { return w.SSMPDAuth && w.SSMPDAuth.currentAdmin; }
  function allowed() {
    var a = admin(), R = w.SSMPDRoles;
    if (!a) return false;
    if (R && R.hasAnyRole) return R.hasAnyRole(a, ROLES);
    return ROLES.indexOf(a.role) >= 0;
  }
  function currentTab() { var b = d.querySelector('.tab-btn.active'); return b ? b.getAttribute('data-tab') : null; }
  function client() { return w.SSMPDDb && w.SSMPDDb.client; }
  function uuid() { return (w.crypto && w.crypto.randomUUID) ? w.crypto.randomUUID() : 'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, function () { return (Math.random() * 16 | 0).toString(16); }); }
  function clock(iso) { return new Date(iso).toLocaleTimeString('ar-EG-u-nu-latn', { hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Cairo' }); }
  function left(iso) { var s = Math.max(0, Math.round((Date.parse(iso) - Date.now()) / 1000)); return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0'); }

  async function workspace() {
    if (ws) return ws;
    var list = w.SSMPDDb && w.SSMPDDb.receptionWorkspaces ? await w.SSMPDDb.receptionWorkspaces() : [];
    var live = (list || []).filter(function (x) { return x.mode === 'live'; })[0];
    if (!live) throw new Error('مساحة الاستقبال الفعلية مش متاحة لحسابك');
    ws = live.id; return ws;
  }
  async function rpc(action, payload) {
    var r = await client().rpc('clinic_reception_assistant', { p_workspace: await workspace(), p_action: action, p_payload: payload || {} });
    if (r.error) throw new Error(r.error.message || 'حصلت مشكلة');
    return r.data;
  }

  // ---------- shell ----------
  function sync() {
    var on = allowed();   // every tab (owner 2026-12-08); who sees it did not change
    if (on && !fab) {
      fab = d.createElement('button'); fab.type = 'button'; fab.className = 'rxa-fab'; fab.setAttribute('data-rxa-fab', '');
      // a circle in the floating shelf like its neighbours (owner 2026-12-08 «خليه زي اخواته»): a calendar with a small ✦ — not سيا's ✦;
      // the name is the tooltip / long press (floating-dock.js) and the aria-label
      fab.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3.5" y="5" width="17" height="15.5" rx="2.5"/><path d="M8 3v4M16 3v4M3.5 10h17"/><path d="M12 12.6l.85 1.95 1.95.85-1.95.85-.85 1.95-.85-1.95-1.95-.85 1.95-.85z"/></svg><span class="rxa-name">✦ مساعد الاستقبال</span>'; fab.setAttribute('aria-label', '✦ مساعد الاستقبال — حجز وتحصيل'); fab.onclick = open; d.body.appendChild(fab);
    }
    if (fab) fab.hidden = !on;
    if (!on && panel && !panel.hidden && !forced) close();   // opened from «اسأل المساعد» (handoff): stays until closed
  }
  function build() {
    panel = d.createElement('section'); panel.className = 'rxa-panel'; panel.hidden = true;
    panel.setAttribute('role', 'dialog'); panel.setAttribute('aria-label', 'مساعد الاستقبال'); panel.setAttribute('data-rxa-panel', '');
    panel.innerHTML = '<header class="rxa-head"><button type="button" class="rxa-back" data-rxa-back aria-label="رجوع">→</button><b><span aria-hidden="true">✦</span> مساعد الاستقبال</b>'
      + '<button type="button" class="rxa-x" data-rxa-close aria-label="قفل المساعد">✕</button></header>'
      + '<p class="rxa-budget" data-rxa-budget hidden></p>'
      + '<div class="rxa-log" data-rxa-log aria-live="polite"></div>'
      + '<form class="rxa-in" data-rxa-form><input type="text" data-rxa-input maxlength="600" autocomplete="off" aria-label="اكتب طلبك للمساعد" placeholder="اكتب طلبك… (مثلاً: احجز لمنى كشف بكرة 5)">'
      + '<button type="button" class="rxa-mic" data-rxa-mic aria-label="اتكلّم بدل الكتابة" hidden>🎤</button>'
      + '<button type="submit" class="btn btn-primary rxa-send" data-rxa-send>ابعت</button></form>';
    d.body.appendChild(panel);
    log = panel.querySelector('[data-rxa-log]'); input = panel.querySelector('[data-rxa-input]');
    panel.querySelector('[data-rxa-close]').onclick = close; panel.querySelector('[data-rxa-back]').onclick = close;
    panel.addEventListener('keydown', function (e) { if (e.key === 'Escape') { e.stopPropagation(); close(); } });
    panel.querySelector('[data-rxa-form]').onsubmit = function (e) { e.preventDefault(); send(input.value); };
    var SR = w.SpeechRecognition || w.webkitSpeechRecognition, mic = panel.querySelector('[data-rxa-mic]');
    if (SR) {
      mic.hidden = false;
      mic.onclick = function () {
        try {
          var r = new SR(); r.lang = 'ar-EG'; r.interimResults = false; mic.classList.add('on');
          r.onresult = function (ev) { input.value = (input.value ? input.value + ' ' : '') + ev.results[0][0].transcript; };
          r.onend = function () { mic.classList.remove('on'); input.focus(); };
          r.start();
        } catch (_) { mic.classList.remove('on'); }
      };
    }
  }
  async function open() {
    if (!panel) build();
    panel.hidden = false; if (fab) fab.hidden = true; input.focus();
    if (!log.childElementCount) {
      say('bot', '<p>اكتب أو قول طلبك، وأنا أجهّز التفاصيل قبل ما يتسجّل أي حاجة.</p>');
      try {
        can = await rpc('can', {});
        var ex = [can.book ? '«احجز لمنى تجربة كشف جلدية بكرة 5 مع د. أحمد، جاية من فيسبوك»' : null, can.collect ? '«حصّل من منى تجربة كاش»' : null,
          can.cancel ? '«ألغي حجز منى تجربة بكرة عشان اعتذرت»' : null, can.reschedule ? '«أجّل حجز منى تجربة بكرة للساعة 6»' : null,
          can.report ? '«في غلطة في سعر منى تجربة النهارده — خصم النقابة ناقص»' : null, can['void'] ? '«ألغي خدمة الصبغة من زيارة منى تجربة — ما اتعملتش»' : null,
          can.refund ? '«منى تجربة أخدت 200 جنيه النهارده الساعة 3 من درج ورديتي — شكوى من الخدمة، الأتعاب على المركز»' : null].filter(Boolean);
        say('bot', ex.length ? '<p class="rxa-note">مثلاً: ' + ex.map(esc).join(' أو ') + '</p>' : '<p class="rxa-note">حسابك مالوش صلاحية الحجز ولا التحصيل في الاستقبال.</p>');
        await loadPending();
        budget();
      } catch (e) { say('bot', '<p class="rxa-bad">' + esc(e.message) + '</p>'); }
    }
  }
  function close() { forced = false; if (panel) panel.hidden = true; if (fab) fab.hidden = !allowed(); if (fab && !fab.hidden) fab.focus(); }
  function say(who, html) { var m = d.createElement('div'); m.className = 'rxa-msg ' + (who === 'me' ? 'rxa-me' : 'rxa-bot'); m.innerHTML = html; log.appendChild(m); log.scrollTop = log.scrollHeight; return m; }

  // ---------- its own daily limit (owner «الحد 5 دولار»): shown to the super admin only (owner 2026-12-08), who changes it ----------
  async function budget(cap) {
    var el = panel.querySelector('[data-rxa-budget]');
    try {
      var r = await client().rpc('clinic_reception_assistant_budget', { p_cap: cap == null ? null : cap });
      if (r.error) throw new Error(r.error.message);
      var b = r.data || {}, spent = Number(b.spent_usd || 0), lim = Number(b.cap_usd || 0);
      /* owner 2026-12-08 «شيل حد الاستخدام من عند الموظف»: the line is for the super admin only (can_edit); the limit itself still works
         on the server and its message still shows when it is reached */
      if (!b.can_edit) { el.hidden = true; el.innerHTML = ''; return; }
      el.hidden = false;
      el.innerHTML = '<span>الحد اليومي: صرف <b dir="ltr">$' + spent.toFixed(2) + '</b> من <b dir="ltr">$' + lim.toFixed(2) + '</b></span>'
        + (b.can_edit ? '<label class="rxa-cap">الحد اليومي بالدولار<input type="number" min="0" max="1000" step="0.5" data-rxa-cap value="' + lim + '"></label><button type="button" class="btn" data-rxa-cap-save>حفظ الحد</button>' : '');
      el.classList.toggle('near', lim > 0 && spent >= 0.8 * lim);
      var save = el.querySelector('[data-rxa-cap-save]');
      if (save) save.onclick = function () { var v = Number(el.querySelector('[data-rxa-cap]').value); if (v >= 0 && v <= 1000) budget(v); };
    } catch (e) { el.hidden = true; el.textContent = ''; }
  }

  // ---------- conversation ----------
  /* owner 2026-12-08 «مش عايز الموظف يدوس على زراير كتير جوه الشات، يكتب الطلب والزرار المناسب يطلع له او الاجراء المناسب يتعمل اوتوماتيك»:
     - a complete request → ONE button «نفّذ» (hold + confirm in one tap: the same RPCs, checks, rights and ✦ mark); «عدّل» is a small link;
     - a pick that names the action («إلغاء» / «تعديل» / «بلاغ» / «استرداد») or a free time → runs at once when nothing is missing (auto);
     - something missing → ONE question; the answer typed in the input line is added to the same request, and it runs (auto).
     Approvals stay approvals (report / executed service / refund are SENT for approval, nothing is approved here). */
  async function send(text, silent, pick, auto) {
    text = String(text || '').trim();
    if (busy || (text.length < 3 && !followUp)) return;
    var draftIntent = null;
    if (followUp && followUp.sms && !silent && !pick) { smsAnswer(text); return; }   // the Vezeeta SMS: checked here, never sent to the model
    if (followUp && !silent && !pick) {   // the answer to the one question / anything typed while a request is open: the SAME request
      say('me', esc(text)); input.value = ''; input.placeholder = PLACEHOLDER;
      draftIntent = followUp.kind || null;
      pick = followUp.pick; auto = true; text = followUp.base + ' — ' + text; silent = true; followUp = null;
    }
    busy = true; if (!silent) { say('me', esc(text)); input.value = ''; }
    followUp = null; if (input) input.placeholder = PLACEHOLDER;
    lastMessage = text;
    var wait = say('bot', '<p class="rxa-note">بجهّز التفاصيل…</p>');
    try {
      var r = await client().functions.invoke('reception-assistant', { body: { workspace_id: await workspace(), message: text, pick: pick || undefined, draft_intent: draftIntent || undefined } });
      var p = r.data || {};
      if (r.error && !p.message) { try { p = await r.error.context.json(); } catch (_) { p = { ok: false, message: 'حصلت مشكلة — جرّب تاني' }; } }
      wait.remove(); budget();
      if (!p.ok) { say('bot', '<p class="rxa-bad">' + esc(p.message || 'حصلت مشكلة') + '</p>'); return; }
      proposal(p, auto, pick);
    } catch (e) { wait.remove(); say('bot', '<p class="rxa-bad">' + esc(e.message || 'حصلت مشكلة') + '</p>'); }
    finally { busy = false; }
  }
  var PLACEHOLDER = 'اكتب طلبك… (مثلاً: احجز لمنى كشف بكرة 5)';
  var followUp = null;   // the one question waiting for its answer: {base sentence, pick}
  /* «فيزيتا شامل» (owner 2026-12-08 «اشتغل على اللي ما بيعملوش ده وخليه يعمله»): the booking screen's «خصم ← فيزيتا شامل». The SMS is
     asked in the input line, checked with the screen's own rules and words (SSMPDVezeetaPaste + Shamel + Hadayek) and sent as
     discount_proof_text with the booking — the server checks it again (clinic_reception.vezeeta_sms_ok: + the patient's phone) in the
     same «نفّذ» (hold + confirm). It stays in the page: never sent to the model. */
  function smsCheck(t) {
    var P = w.SSMPDVezeetaPaste, r = null;
    if (P && typeof P.parse === 'function') { try { r = P.parse(t, new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date())); } catch (_) { r = null; } }
    if (t.length < 20) return { err: 'الصق رسالة فيزيتا كاملة' };
    if (!(r ? r.shamel : /shamel/i.test(t))) return { err: 'الرسالة دي مش «فيزيتا شامل» — رسالة الشامل فيها كلمة Shamel' };
    if (!/hadayek/i.test(t)) return { err: 'الرسالة دي لفرع تاني — مش بتتحجز هنا' };
    return { ok: true, r: r };
  }
  function smsAnswer(text) {
    var f = followUp, p = f.p;
    say('me', 'رسالة فيزيتا (SMS)');   // the patient's data stays out of the chat line input.value = '';
    var c = smsCheck(text);
    if (!c.ok) { say('bot', '<p class="rxa-bad" data-rxa-sms-err>' + esc(c.err) + '</p><p class="rxa-ask">الصق رسالة «فيزيتا شامل» كاملة في السطر تحت.</p>'); input.focus(); return; }
    followUp = null; input.placeholder = PLACEHOLDER;
    var q = Object.assign({}, p, { need_sms: false, payload: Object.assign({}, p.payload, { booking: Object.assign({}, p.payload.booking, { discount_proof_text: text }) }) });
    q.bullets = (p.bullets || []).map(function (b) { return b.label === 'الخصم' ? { label: 'الخصم', value: 'فيزيتا شامل \u206640%\u2069 — ✓ رسالة فيزيتا' + (c.r && c.r.patient ? ' — ' + c.r.patient : '') } : b; });
    proposal(q, false, f.pick);
  }
  function proposal(p, auto, pick) {
    if (p.payload && p.payload.new_patient) auto = false;   // a NEW file is made only on «نفّذ» (owner 2026-12-08), never by itself
    var needSms = !!(p.ready && p.need_sms && p.payload && p.payload.booking && !p.payload.booking.discount_proof_text), sp = p;
    if (needSms) { p = Object.assign({}, p, { ready: false }); auto = false; }
    var h = '<p>' + esc(p.reply) + '</p>';
    if (p.bullets && p.bullets.length) h += '<ul class="rxa-list">' + p.bullets.map(function (b) { return '<li><b>' + esc(b.label) + ':</b> ' + esc(b.value) + (b.assumed ? ' <span class="rxa-assume">(افتراضي — اتأكد)</span>' : '') + '</li>'; }).join('') + '</ul>';
    if (p.warnings && p.warnings.length) h += p.warnings.map(function (x) { return '<p class="rxa-warn">⚠ ' + esc(x) + '</p>'; }).join('');
    if (p.candidates && p.candidates.length) h += '<div class="rxa-pick">' + p.candidates.map(function (c, i) { return '<div><span><b>' + esc(c.name) + '</b><small>' + esc(c.file_no) + ' · <span dir="ltr">' + esc(c.phone) + '</span>' + (c.last_visit ? ' · آخر زيارة ' + esc(c.last_visit) : '') + '</small></span><button type="button" class="btn" data-rxa-cand="' + i + '">اختيار</button></div>'; }).join('') + '</div>';
    /* owner 2026-12-08: cancel / reschedule — the patient has more than one booking: pick it («ده» sends its id, never guessed) */
    /* owner 2026-12-08 «بدل دا حط استرداد مثلا»: the pick button says the action itself */
    var VERB = { cancel: 'إلغاء', reschedule: 'تعديل', report_error: 'بلاغ', void_service: 'إلغاء', refund: 'استرداد', collect: 'تحصيل' }, verb = VERB[p.kind] || 'اختيار';
    if (p.bookings && p.bookings.length) h += '<div class="rxa-pick">' + p.bookings.map(function (bk, i) { return '<div><span><b>' + esc(bk.label) + '</b></span><button type="button" class="btn" data-rxa-bk="' + i + '">' + verb + '</button></div>'; }).join('') + '</div>';
    if (p.alternatives && p.alternatives.length) h += '<div class="rxa-row">' + p.alternatives.map(function (a, i) { return '<button type="button" class="btn" data-rxa-alt="' + i + '">' + esc(a.label) + '</button>'; }).join('') + '</div>';
    var needRef = p.ready && p.action === 'hold_collect' && p.payload && p.payload.method && p.payload.method !== 'cash';
    if (p.ready && !auto) h += (needRef ? '<label class="rxa-ref">رقم المرجع / الإيصال<input type="text" data-rxa-ref maxlength="60" autocomplete="off" aria-label="رقم المرجع أو الإيصال للتحصيل"></label>' : '')
      + '<div class="rxa-row"><button type="button" class="btn btn-primary rxa-do" data-rxa-do>نفّذ</button><button type="button" class="rxa-link" data-rxa-edit>عدّل</button>'
      + '<button type="button" class="rxa-link" data-rxa-hold>سجّل لبعدين</button></div>';
    var asks = !p.ready && p.missing && p.missing.length && !(p.candidates && p.candidates.length) && !(p.bookings && p.bookings.length) && !(p.alternatives && p.alternatives.length) && p.bullets && p.bullets.length;
    if (needSms) h += '<p class="rxa-ask" data-rxa-ask-sms>الصق رسالة فيزيتا (SMS) هنا — في السطر تحت، وأنا أسجّل الحجز والخصم مع بعض في «نفّذ».</p>';
    else if (asks) h += '<p class="rxa-ask" data-rxa-ask>اكتب الناقص في السطر تحت وابعت — وأنا أكمّل على طول.</p>';
    /* owner report 2026-12-08 («المفروض انه بيفهم يعني»): a request with time buttons is still OPEN — what the member types next
       («مازن جي من فيزيتا شامل») completes it; the buttons stay the way to pick the time */
    var openDraft = !p.ready && p.kind && p.kind !== 'unknown' && p.bullets && p.bullets.length;
    if (openDraft && p.alternatives && p.alternatives.length) h += '<p class="rxa-ask" data-rxa-ask-time>اختار الميعاد من الزراير — أو اكتب ميعاد تاني، وأي حاجة تانية ناقصة اكتبها هنا وأنا أكمّل نفس الحجز.</p>';
    // a pick / an answer that completes the request runs at once: one short line, the done card then says everything (no duplicate list)
    var m = say('bot', p.ready && auto ? '<p class="rxa-note" data-rxa-running>بنفّذ…</p>' : h), base = lastMessage;
    if (p.ready && auto) m.__full = h;
    if (openDraft) { followUp = { base: base, pick: pick || null, kind: p.kind }; input.placeholder = 'اكتب الناقص هنا…'; if (asks) input.focus(); }
    if (needSms) { followUp = { sms: true, p: sp, base: base, pick: pick || null, kind: p.kind }; input.placeholder = 'الصق رسالة فيزيتا (SMS) هنا'; input.focus(); }
    m.querySelectorAll('[data-rxa-cand]').forEach(function (b) { b.onclick = function () { var c = p.candidates[+b.dataset.rxaCand]; m.querySelectorAll('button').forEach(function (x) { x.disabled = true; }); say('me', esc(c.name + ' — ' + c.file_no)); send(base + ' — ملف ' + c.file_no, true, pick, true); }; });   // owner 2026-12-08: the chosen file continues the booking at once
    m.querySelectorAll('[data-rxa-alt]').forEach(function (b) { b.onclick = function () { var a = p.alternatives[+b.dataset.rxaAlt], t = new Date(a.starts_at); m.querySelectorAll('button').forEach(function (x) { x.disabled = true; }); var day = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(t), hm = new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Cairo', hour: '2-digit', minute: '2-digit', hour12: false }).format(t); say('me', esc(a.label)); send(base + ' — يوم ' + day + ' الساعة ' + hm, true, pick, true); }; });
    m.querySelectorAll('[data-rxa-bk]').forEach(function (b) { b.onclick = function () { var bk = p.bookings[+b.dataset.rxaBk]; m.querySelectorAll('button').forEach(function (x) { x.disabled = true; }); say('me', esc(bk.label)); send(base, true, bk.pick === 'order' ? { order_id: bk.id } : bk.pick === 'invoice' ? { invoice_id: bk.id } : { appointment_id: bk.id }, true); }; });
    var edit = m.querySelector('[data-rxa-edit]'); if (edit) edit.onclick = function () { input.value = base; input.focus(); };
    var go = m.querySelector('[data-rxa-do]');
    if (go) go.onclick = function () { var ref = m.querySelector('[data-rxa-ref]'); run(p, m, ref ? ref.value.trim() : ''); };
    if (p.ready && auto) run(p, m, '');
    var hold = m.querySelector('[data-rxa-hold]');
    if (hold) hold.onclick = async function () {
      hold.disabled = true;
      try {
        var payload = Object.assign({}, p.payload, { token: uuid(), summary: { bullets: p.bullets, warnings: p.warnings } });
        var r = await rpc(p.action, payload);
        m.querySelectorAll('button,input').forEach(function (b) { b.disabled = true; });
        say('bot', '<p>اتسجّل — راجع التفاصيل قبل التأكيد.</p>');
        card(Object.assign({ summary: { bullets: p.bullets } }, r));
      } catch (e) { hold.disabled = false; say('bot', '<p class="rxa-bad">' + esc(e.message) + '</p>'); }
    };
  }

  // one tap: the hold and the confirm, one after the other, as this member (if the confirm is refused, the held card stays with
  // the server's message, «أكّد» and «تراجع» — nothing is lost and nothing is forced)
  async function run(p, m, ref) {
    m.querySelectorAll('button,input').forEach(function (b) { b.disabled = true; });
    var a;
    try {
      var payload = Object.assign({}, p.payload, { token: uuid(), summary: { bullets: p.bullets, warnings: p.warnings } });
      /* owner 2026-12-08: no file → «نفّذ» makes it first with the booking screen's own path (patients-create: name + mobile,
         same rights and phone checks), then the booking is held on that archive file (the server attaches it) and confirmed */
      if (payload.new_patient) {
        var made = w.SSMPDDb && w.SSMPDDb.createPatientArchive ? await w.SSMPDDb.createPatientArchive({ full_name: payload.new_patient.full_name, phone: payload.new_patient.phone }) : null;
        var np = made && (made.patient || made.data || made);
        if (!np || !np.id) throw new Error((made && made.error) || 'مقدرتش أعمل ملف المريض');
        payload.booking = Object.assign({}, payload.booking, { patient_id: null, archive_patient_id: np.id }); delete payload.new_patient;
        p.payload = Object.assign({}, p.payload, { booking: payload.booking, new_patient: undefined });   // a retry does not make a second file
      }
      a = await rpc(p.action, payload);
    }
    catch (e) { if (m.__full) { m.innerHTML = m.__full; m.querySelectorAll('[data-rxa-bk],[data-rxa-alt],[data-rxa-cand]').forEach(function (b) { b.disabled = true; }); } else m.querySelectorAll('button,input').forEach(function (b) { b.disabled = false; }); say('bot', '<p class="rxa-bad">' + esc(e.message) + '</p>'); return; }
    if (m.__full) m.remove();
    a = Object.assign({ summary: { bullets: p.bullets } }, a);
    try {
      var c = await rpc('confirm', { id: a.id, reference: ref || undefined });
      if (c && c.state === 'confirmed') { card(Object.assign(a, { state: 'confirmed', decided_at: new Date().toISOString(), decided_by_name: (admin() || {}).name, one_tap: !!m.__full })); return; }
      card(Object.assign(a, { state: (c && c.state) || a.state }));
    } catch (e) { var box = card(a), err = box.querySelector('[data-rxa-err]'); if (err) { err.hidden = false; err.textContent = e.message; } }
  }

  // ---------- pending / confirmed cards ----------
  function card(a) {
    var me = admin() || {}, bullets = (a.summary && a.summary.bullets) || [];
    var box = say('bot', ''); box.classList.add('rxa-card-wrap');
    function render() {
      var isBook = a.kind === 'book', isChange = a.kind === 'cancel' || a.kind === 'reschedule' || a.kind === 'report' || a.kind === 'void' || a.kind === 'refund';
      /* owner 2026-12-08: report / void — a report goes to the accounts and waits for the financial manager (said plainly) */
      var toAccounts = a.kind === 'report' || (a.kind === 'void' && a.mode === 'report');
      /* owner 2026-12-08: refund — the screen's «ابعت للاعتماد»: an ordinary credit-note request for the financial manager */
      var OKL = { book: 'أكّد الحجز', collect: 'أكّد التحصيل', cancel: 'أكّد الإلغاء', reschedule: 'أكّد التعديل', report: 'ابعت البلاغ', void: toAccounts ? 'ابعت طلب الإلغاء' : 'أكّد إلغاء الخدمة', refund: 'ابعت الاسترداد للاعتماد' },
        DONE = { book: 'حجز مؤكد', collect: 'تم التحصيل', cancel: 'الحجز اتلغى', reschedule: 'الميعاد اتغيّر', report: 'البلاغ اتبعت للحسابات — مستني الاعتماد', void: toAccounts ? 'طلب الإلغاء اتبعت للحسابات — مستني الاعتماد' : 'الخدمة اتلغت', refund: 'الاسترداد اتبعت للاعتماد — مستني المدير المالي' };
      if (a.state === 'pending') {
        box.innerHTML = '<div class="rxa-pend" data-rxa-pending="' + esc(a.id) + '"><p class="rxa-row"><span class="rxa-chip">✦ مستني تأكيد ' + esc(me.name || 'الموظف') + '</span>'
          + '<span class="rxa-note">' + (isBook ? 'الميعاد محجوز لحد ' + clock(a.expires_at) + ' (باقي <b data-rxa-left>' + left(a.expires_at) + '</b>) وبعدها يتفك لوحده' : isChange ? 'مفيش حاجة اتغيّرت لسه · باقي <b data-rxa-left>' + left(a.expires_at) + '</b>' : 'مفيش فلوس اتحركت لسه · باقي <b data-rxa-left>' + left(a.expires_at) + '</b>') + '</span></p>'
          + (bullets.length ? '<ul class="rxa-list">' + bullets.map(function (b) { return '<li><b>' + esc(b.label) + ':</b> ' + esc(b.value) + '</li>'; }).join('') + '</ul>' : '')
          + (isBook || isChange ? '' : '<label class="rxa-ref">رقم المرجع / الإيصال<input type="text" data-rxa-ref maxlength="60" autocomplete="off" aria-label="رقم المرجع أو الإيصال للتحصيل"></label>')
          + '<div class="rxa-row"><button type="button" class="btn btn-primary" data-rxa-confirm>' + (OKL[a.kind] || 'أكّد') + '</button>'
          + '<button type="button" class="btn rxa-danger" data-rxa-cancel>' + (isChange ? 'تراجع — سيبه زي ما هو' : 'إلغاء') + '</button></div><p class="rxa-bad" data-rxa-err hidden></p></div>';
        box.querySelector('[data-rxa-confirm]').onclick = function () { decide('confirm'); };
        box.querySelector('[data-rxa-cancel]').onclick = function () { decide('cancel'); };
      } else if (a.state === 'confirmed') {
        box.innerHTML = '<div class="rxa-done"><p class="rxa-row"><span class="rxa-chip ok">✓ ' + (DONE[a.kind] || 'تم') + '</span></p>'
          + (a.one_tap && bullets.length ? '<ul class="rxa-list">' + bullets.map(function (b) { return '<li><b>' + esc(b.label) + ':</b> ' + esc(b.value) + '</li>'; }).join('') + '</ul>' : '')
          + '<p class="rxa-sign">✦ أجراه Claude بالنيابة عن ' + esc(a.requested_by_name || me.name || '') + ' — أكّده ' + esc(a.decided_by_name || me.name || '') + ' · ' + clock(a.decided_at || new Date().toISOString()) + '</p></div>';
      } else {
        box.innerHTML = '<div class="rxa-done off"><p>' + (a.state === 'expired' ? 'المهلة خلصت (15 دقيقة) واتلغى — اطلبه تاني لو لسه محتاجه.' : 'اتلغى.') + '</p></div>';
      }
      pending[a.id] = a; mark();
    }
    async function decide(what) {
      var err = box.querySelector('[data-rxa-err]'), ref = box.querySelector('[data-rxa-ref]');
      box.querySelectorAll('button').forEach(function (b) { b.disabled = true; });
      try {
        var r = await rpc(what, { id: a.id, reference: ref ? ref.value.trim() : undefined });
        a.state = r.state; a.decided_at = new Date().toISOString(); a.decided_by_name = (admin() || {}).name;
        if (r.message && r.state !== 'confirmed') a.state = r.state;
        render();
      } catch (e) {
        box.querySelectorAll('button').forEach(function (b) { b.disabled = false; });
        if (err) { err.hidden = false; err.textContent = e.message; }
      }
    }
    render();
    return box;
  }
  async function loadPending() {
    var r = await rpc('list', {});
    (r.actions || []).filter(function (a) { return a.state === 'pending' && a.requested_by === (admin() || {}).id; }).forEach(card);
  }

  // ---------- the day timeline: a held booking is dashed purple «✦ Claude — مستني تأكيد X» ----------
  function mark() {
    var me = admin() || {};
    Object.keys(pending).forEach(function (id) {
      var a = pending[id]; if (!a.appointment_id) return;
      d.querySelectorAll('[data-tl-open="' + a.appointment_id + '"],[data-tl-card="' + a.appointment_id + '"]').forEach(function (el) {
        var on = a.state === 'pending';
        el.classList.toggle('rxa-held', on);
        var tag = el.querySelector(':scope > .rxa-held-tag');
        if (on && !tag) { tag = d.createElement('span'); tag.className = 'rxa-held-tag'; tag.textContent = '✦ Claude — مستني تأكيد ' + (a.requested_by_name || me.name || ''); el.appendChild(tag); }
        if (!on && tag) tag.remove();
      });
    });
  }
  function tick() {
    d.querySelectorAll('[data-rxa-left]').forEach(function (b) { var box = b.closest('[data-rxa-pending]'), a = box && pending[box.getAttribute('data-rxa-pending')]; if (a) b.textContent = left(a.expires_at); });
    mark();
  }

  function start() {
    sync(); timer = w.setInterval(tick, 1000);
    var raf = 0; new MutationObserver(function () { if (raf) return; raf = w.requestAnimationFrame(function () { raf = 0; sync(); mark(); }); }).observe(d.body, { subtree: true, childList: true, attributes: true, attributeFilter: ['class'] });
  }
  if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', start); else start();
  /* owner 2026-12-08 «اربط المساعدين … لما يطلب منه احجز، المفروض على طول يشتغل المساعد»: «اسأل المساعد» hands an action sentence
     over. intentOf = a plain word rule on the device (no model): an order (احجز / ألغي / أجّل / حصّل / رجّعت فلوس / في غلطة / ألغي الخدمة),
     never a «إزاي / ليه / فين» question. handoff = only when this member may do it (clinic_reception_assistant 'can', the same rule as the
     buttons here); then the panel opens and the SAME sentence is sent — the assistant itself reads it. Otherwise false (the explanation stays). */
  function foldText(v) { return String(v == null ? '' : v).toLowerCase().replace(/[ً-ٰٟـ]/g, '').replace(/[أإآٱ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي').replace(/[٠-٩]/g, function (c) { return '٠١٢٣٤٥٦٧٨٩'.indexOf(c); }).replace(/[؟?!.,،]/g, ' ').replace(/\s+/g, ' ').trim(); }
  function intentOf(text) {
    var t = ' ' + foldText(text) + ' ';
    if (/ (ازاي|ازاى|كيف|ليه|طريقه|خطوات|فين|ينفع|اقدر|يعني ايه|بيتعمل) /.test(t)) return null;
    if (/ (رجعت|رجعنا|رجعتله|رجعتلها|رجعناله|رجعنالها|استرداد|استرجع|استرجعت) /.test(t) || / (اخد|اخدت|خد|خدت) \S* ?(فلوسه|فلوسها|\d+ جنيه)/.test(t) && / (رجع|رجعت|درج|جيبي|جيب) /.test(t)) return 'refund';
    if (/ (في|فيه) غلطه | غلطه في | بلغ عن /.test(t)) return 'report';
    if (/ (الغي|الغيلي|الغاء|شيل|شيلي) (ال)?خدمه /.test(t)) return 'void';
    if (/ (الغي|الغيلي|الغيي|كنسل|كنسلي) /.test(t) || / الغاء (ال)?حجز /.test(t)) return 'cancel';
    if (/ (اجل|اجلي|اجلها|اجله|انقل|انقلي|غير|غيري|عدل|عدلي) /.test(t) && / (حجز|ميعاد|معاد|موعد|الساعه|لبكره|ليوم) /.test(t)) return 'reschedule';
    if (/ (حصل|حصلي|اقبض) (من|\d)/.test(t)) return 'collect';
    if (/ (احجز|احجزي|احجزلي|احجزيلي|احجزله|احجزلها) /.test(t) || / اعمل(ي|لي|يلي)? (حجز|ميعاد|معاد|موعد) /.test(t) || / (عايز|عاوز|محتاج|عايزه|عاوزه) احجز /.test(t) || / حجز (باسم|ل\S+) /.test(t)) return 'book';
    return null;
  }
  async function handoff(text, kind) {
    kind = kind || intentOf(text);
    if (!kind || !allowed() || !client()) return false;
    var c;
    try { c = await rpc('can', {}); } catch (_) { return false; }
    var ok = c && (c[kind] != null ? !!c[kind] : (kind === 'cancel' || kind === 'reschedule') ? !!c.book : false);
    if (!ok) return false;
    forced = true;
    await open();
    await send(text);
    return true;
  }
  w.SSMPDReceptionAssistant = { open: open, close: close, intentOf: intentOf, handoff: handoff, _proposal: function (p) { if (!panel) build(); proposal(p); }, _card: function (a) { if (!panel) build(); return card(a); } };
})(window, document);
