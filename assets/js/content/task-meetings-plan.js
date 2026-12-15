/* «الاجتماعات» الجزء التاني (owner 2026-12-15 «انت بعتلي شاشات وانا وافقت عليها مانزلتش ليه», the approved sample screens 1, 2, 3, 6;
   help 'meetings-schedule-invites'; server: supabase/migrations/20261215700000_meetings_schedule_invites.sql).
   - المدير (السوبر أدمن / المدير العام): «+ حدد اجتماع جديد» (العنوان، النوع، اليوم والساعة بتوقيت مصر، المدة، التكرار، لينك جوجل ميت أو
     يتعمل لوحده من حساب جوجل المربوط، المدعوين أو فرق كاملة، الأجندة اللي بتبدأ بـ«متابعة اللي فات»، ملخص جيميناي) → «احفظ وابعت الدعوات».
     بعدها يشوف مين هيحضر ومين معتذر وليه، مين دخل وإمتى واتأخر قد إيه، ويعدّل أو يلغي، وبعد الاجتماع يربط ملخصه.
   - كل موظف مدعو: كارت في الركن + الجرس 🔔 + تنبيه على الموبايل/الجهاز (طول ما اللوحة مفتوحة): الدعوة، قبلها بيوم، قبلها بربع ساعة.
     «هحضر» / «معتذر» (لازم سبب). أول ما يبدأ: رسالة كبيرة «الاجتماع بدأ دلوقتي» فيها «ادخل الاجتماع» (بيفتح جوجل ميت وبيتسجل وقت الدخول)،
     «هتأخر 5 دقايق» (ترجع بعد 5 دقايق) و«مش هقدر أحضر» (لازم سبب).
   - المتابعة (جوه ملخص الاجتماع): كل واحد خلّص كام من كام واتأخر في كام، «فكّر المتأخرين»، «افتح كل المهام»، والاجتماع الجاي.
   Rule 9: nothing shows unless the server answers. */
(function (w) {
  'use strict';
  var M = w.SSMPDMeetings; if (!M || !M._h) return;
  var H = M._h, S = H.S, X = M.ext, d = w.document, esc = H.esc, rpc = H.rpc, num = H.num;
  var KIND = { work: 'شغل', proposals: 'مقترحات', training: 'تدريب' };
  var REP = { none: 'مرة واحدة', weekly: 'كل أسبوع', biweekly: 'كل أسبوعين' };
  var P = { list: [], opt: null, f: null, cur: null, sure: '', absent: false, linkTo: '', reason: '', my: { notices: [], live: [] }, shown: {}, live: null, inv: null, poll: null };
  var MEET_RE = /^https:\/\/meet\.google\.com\/[a-z0-9-]{3,}(\?[^\s<>"]*)?$/i;

  function roleLabel(r) { return w.SSMPDRoles && w.SSMPDRoles.label ? w.SSMPDRoles.label(r) : r; }
  function cairoParts(iso) {
    var t = new Date(iso), o = {};
    try { new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false })
      .formatToParts(t).forEach(function (p) { o[p.type] = p.value; }); } catch (e) { return { day: '', time: '' }; }
    return { day: o.year + '-' + o.month + '-' + o.day, time: (o.hour === '24' ? '00' : o.hour) + ':' + o.minute };
  }
  /* «اليوم» + «الساعة (مصر)» → ISO; Egypt's offset is read from the browser's time zone data, so summer time is right */
  function fromCairo(day, time) {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(day || '') || !/^\d{2}:\d{2}$/.test(time || '')) return null;
    var guess = new Date(day + 'T' + time + ':00Z');
    for (var i = 0; i < 2; i++) {
      var p = cairoParts(guess.toISOString()); if (!p.day) return null;
      var shown = new Date(p.day + 'T' + p.time + ':00Z'), want = new Date(day + 'T' + time + ':00Z');
      guess = new Date(guess.getTime() + (want - shown));
    }
    return guess.toISOString();
  }
  function clock(iso) { try { return new Date(iso).toLocaleTimeString('ar-EG-u-nu-latn', { hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Cairo' }); } catch (e) { return ''; } }

  /* ============ the managers' panel (inside 📋 الاجتماعات) ============ */
  X.load = function () {
    return rpc('meeting_schedules').then(function (l) { P.list = l || []; }).catch(function () { P.list = []; });
  };
  function stateBadge(s) {
    if (s.status === 'cancelled') return '<em class="mtg-badge bad">اتلغى</em>';
    if (s.started && !s.ended) return '<em class="mtg-badge live">شغال دلوقتي · ' + num(s.joined) + ' جوه</em>';
    if (s.ended) return s.gemini && !s.summary_id ? '<em class="mtg-badge warn">خلص · اربط الملخص</em>' : '<em class="mtg-badge ok">خلص</em>';
    return '<em class="mtg-badge">' + num(s.yes) + ' من ' + num(s.invited) + ' هيحضروا</em>';
  }
  X.listTop = function () {
    var rows = P.list.map(function (s) {
      return '<button type="button" class="mtg-row mtg-plan-row" data-mtg-plan="' + esc(s.id) + '"><span class="mtg-row-t"><b>' + esc(s.title) + '</b><small>📅 ' + esc(s.when_txt) +
        ' · ' + esc(s.kind_txt) + (s.repeat !== 'none' ? ' · ' + esc(REP[s.repeat]) : '') + '</small></span><span class="mtg-row-p">' + stateBadge(s) + '</span></button>';
    }).join('');
    return '<h3>الاجتماعات الجاية</h3><button type="button" class="btn btn-primary mtg-wide" data-mtg-act="plan-new">+ حدد اجتماع جديد</button>' +
      (rows ? '<div class="mtg-list">' + rows + '</div>' : '<p class="mtg-empty">مفيش اجتماعات متحددة.</p>');
  };

  function blankForm(s) {
    var o = P.opt || {}, last = o.last || {}, now = Date.now(), soon = cairoParts(new Date(now + 2 * 864e5).toISOString());
    if (s) {
      var c = cairoParts(s.starts_at);
      return { id: s.id, title: s.title, kind: s.kind, day: c.day, time: c.time, duration: s.duration_min, repeat: s.repeat, meet: s.meet_url || '', event: s.calendar_event_id || '',
        agenda: (s.agenda || []).join('\n'), gemini: s.gemini !== false, who: (s.invites || []).map(function (v) { return v.admin_id; }), q: '', busy: false, carry: s.carry };
    }
    var who = (last.invitees || []).slice(); if (o.me && who.indexOf(o.me) < 0) who.push(o.me);
    return { id: null, title: '', kind: 'work', day: soon.day, time: '18:00', duration: last.duration_min || 60, repeat: 'none', meet: '', event: '', agenda: '', gemini: true,
      who: who.length ? who : (o.me ? [o.me] : []), q: '', busy: false, carry: o.carry };
  }
  function groups() {
    var g = {}; ((P.opt && P.opt.people) || []).forEach(function (p) { (p.roles || []).forEach(function (r) { (g[r] = g[r] || []).push(p.id); }); });
    return Object.keys(g).filter(function (r) { return g[r].length > 1 && r !== 'super_admin'; }).map(function (r) { return { role: r, ids: g[r] }; })
      .sort(function (a, b) { return b.ids.length - a.ids.length; }).slice(0, 8);
  }
  function nameOf(id) { var p = ((P.opt && P.opt.people) || []).filter(function (x) { return x.id === id; })[0]; return p ? p.name : ''; }
  function formHtml() {
    var f = P.f, people = (P.opt && P.opt.people) || [], q = H.clean(f.q).toLowerCase(), linked = S.g && S.g.linked;
    var chips = f.who.map(function (id) {
      var me = P.opt && id === P.opt.me;
      return '<span class="mtg-chip-p">' + esc(nameOf(id) || '—') + (me ? ' (إنت)' : '<button type="button" class="mtg-x" data-mtg-unwho="' + esc(id) + '" aria-label="شيل ' + esc(nameOf(id)) + '">✕</button>') + '</span>';
    }).join('');
    var gr = groups().map(function (g) {
      var all = g.ids.every(function (id) { return f.who.indexOf(id) >= 0; });
      return '<button type="button" class="mtg-group' + (all ? ' on' : '') + '" data-mtg-group="' + esc(g.role) + '" aria-pressed="' + all + '">' + esc('فريق ' + roleLabel(g.role)) + ' (' + num(g.ids.length) + ')</button>';
    }).join('');
    var hits = q ? people.filter(function (p) { return f.who.indexOf(p.id) < 0 && H.clean(p.name).toLowerCase().indexOf(q) >= 0; }).slice(0, 8) : [];
    var carry = f.carry && (f.carry.open || (f.carry.pending || []).length) ? '<li class="mtg-carry">1. متابعة اللي فات (' + num(f.carry.open) + ' لسه مفتوحة' +
      ((f.carry.pending || []).length ? '، و' + num(f.carry.pending.length) + ' محتاجة نقاش' : '') + ')</li>' : '';
    return H.top(f.id ? 'تعديل الاجتماع' : 'اجتماع جديد', true) + '<div class="mtg-body mtg-form">' + H.msg() +
      '<label class="mtg-lbl" for="mtgp-title">عنوان الاجتماع</label><input id="mtgp-title" class="mtg-input" data-mtgp="title" maxlength="200" placeholder="مثلاً: اجتماع المقترحات والمتابعة" value="' + esc(f.title) + '">' +
      '<div class="mtg-2"><div><label class="mtg-lbl" for="mtgp-kind">النوع</label><select id="mtgp-kind" class="mtg-input" data-mtgp="kind">' +
      Object.keys(KIND).map(function (k) { return '<option value="' + k + '"' + (f.kind === k ? ' selected' : '') + '>' + KIND[k] + '</option>'; }).join('') + '</select></div>' +
      '<div><label class="mtg-lbl" for="mtgp-rep">يتكرر</label><select id="mtgp-rep" class="mtg-input" data-mtgp="repeat">' +
      Object.keys(REP).map(function (k) { return '<option value="' + k + '"' + (f.repeat === k ? ' selected' : '') + '>' + REP[k] + '</option>'; }).join('') + '</select></div></div>' +
      '<div class="mtg-3"><div><label class="mtg-lbl" for="mtgp-day">اليوم</label><input id="mtgp-day" type="date" dir="ltr" class="mtg-input" data-mtgp="day" value="' + esc(f.day) + '"></div>' +
      '<div><label class="mtg-lbl" for="mtgp-time">الساعة (مصر)</label><input id="mtgp-time" type="time" dir="ltr" class="mtg-input" data-mtgp="time" value="' + esc(f.time) + '"></div>' +
      '<div><label class="mtg-lbl" for="mtgp-dur">المدة</label><select id="mtgp-dur" class="mtg-input" data-mtgp="duration">' +
      [[30, 'نص ساعة'], [45, '45 دقيقة'], [60, 'ساعة'], [90, 'ساعة ونص'], [120, 'ساعتين']].map(function (o) { return '<option value="' + o[0] + '"' + (+f.duration === o[0] ? ' selected' : '') + '>' + o[1] + '</option>'; }).join('') + '</select></div></div>' +
      '<label class="mtg-lbl" for="mtgp-q">المدعوين (' + num(f.who.length) + ')</label><div class="mtg-chips">' + chips + '</div>' +
      (gr ? '<div class="mtg-groups">' + gr + '</div>' : '') +
      '<input id="mtgp-q" type="search" class="mtg-input" data-mtgp-q placeholder="+ إضافة: اكتب اسم الموظف" value="' + esc(f.q) + '">' +
      (hits.length ? '<div class="mtg-hits">' + hits.map(function (p) { return '<button type="button" class="mtg-hit" data-mtg-who-add="' + esc(p.id) + '">+ ' + esc(p.name) + '</button>'; }).join('') + '</div>'
        : (q ? '<p class="mtg-hint">مفيش حد بالاسم ده.</p>' : '')) +
      '<label class="mtg-lbl" for="mtgp-agenda">الأجندة</label>' + (carry ? '<ol class="mtg-agenda">' + carry + '</ol>' : '') +
      '<textarea id="mtgp-agenda" class="mtg-input" rows="4" data-mtgp="agenda" placeholder="كل نقطة في سطر">' + esc(f.agenda) + '</textarea>' +
      '<label class="mtg-lbl" for="mtgp-meet">لينك جوجل ميت</label><input id="mtgp-meet" type="url" dir="ltr" class="mtg-input" data-mtgp="meet" placeholder="https://meet.google.com/…" value="' + esc(f.meet) + '">' +
      '<p class="mtg-hint">' + (linked ? 'سيبه فاضي ويتعمل لينك جوجل ميت لوحده ويتحط في تقويم كل مدعو.' : 'افتح meet.google.com ← «اجتماع جديد» ← انسخ اللينك والصقه هنا. لما المالك يربط حساب جوجل، اللينك هيتعمل لوحده.') + '</p>' +
      '<label class="mtg-switch"><input type="checkbox" data-mtgp-gemini' + (f.gemini ? ' checked' : '') + '><span><b>ملخص جيميناي</b> بعد الاجتماع يتحول لتشيك ليست</span></label>' +
      '<button type="button" class="btn btn-primary mtg-wide" data-mtg-act="plan-save"' + (f.busy ? ' disabled' : '') + '>' + (f.busy ? 'بحفظ…' : f.id ? 'احفظ التعديل' : 'احفظ وابعت الدعوات') + '</button>' +
      '<p class="mtg-hint">كل مدعو هيوصله إشعار دلوقتي، وتاني قبلها بيوم، وقبلها بربع ساعة، ولما تبدأ.</p></div>';
  }

  function rsvpTxt(v) {
    if (v.joined_at) return '<span class="ok">✓ دخل ' + esc(clock(v.joined_at)) + (v.late_min > 0 ? ' · اتأخر ' + num(v.late_min) + ' دقيقة' : '') + '</span>';
    if (v.absent_at) return '<span class="bad">✗ ما حضرش: ' + esc(v.absent_reason || '') + '</span>';
    if (v.rsvp === 'no') return '<span class="bad">✗ معتذر: ' + esc(v.rsvp_reason || '') + '</span>';
    if (v.late_note) return '<span class="warn">⏳ ' + esc(v.late_note) + '</span>';
    if (v.rsvp === 'yes') return '<span class="ok">✓ هيحضر</span>';
    return '<span class="muted">لسه ما ردّش</span>';
  }
  function planHtml() {
    var s = P.cur, live = s.started && !s.ended, done = s.ended, cancelled = s.status === 'cancelled';
    var h = H.top(s.title, true) + '<div class="mtg-body">' + H.msg() +
      '<p class="mtg-sub">📅 ' + esc(s.when_txt) + ' · ' + esc(s.kind_txt) + ' · ' + num(s.duration_min) + ' دقيقة' + (s.repeat !== 'none' ? ' · ' + esc(REP[s.repeat]) : '') +
      (s.created_by_name ? ' · من ' + esc(s.created_by_name) : '') + '</p>' + stateBadge(s) +
      (s.meet_url && !cancelled ? '<p><a class="btn btn-quiet" href="' + esc(s.meet_url) + '" target="_blank" rel="noopener" data-mtg-meet>افتح لينك الاجتماع</a></p>' : '');
    if ((s.agenda || []).length || (s.carry && s.carry.open)) h += '<h3>الأجندة</h3><ol class="mtg-agenda">' +
      (s.carry && (s.carry.open || (s.carry.pending || []).length) ? '<li class="mtg-carry">متابعة اللي فات (' + num(s.carry.open) + ' لسه مفتوحة)</li>' : '') +
      (s.agenda || []).map(function (a) { return '<li>' + esc(a) + '</li>'; }).join('') + '</ol>';
    h += '<h3>المدعوين (' + num(s.invited) + ') · ' + num(s.yes) + ' هيحضروا · ' + num(s.no) + ' معتذرين' + (s.joined ? ' · ' + num(s.joined) + ' دخلوا' : '') + '</h3>' +
      '<ul class="mtg-inv">' + (s.invites || []).map(function (v) { return '<li><b>' + esc(v.name) + (v.organizer ? ' <small>(اللي حدده)</small>' : '') + '</b>' + rsvpTxt(v) + '</li>'; }).join('') + '</ul>';
    if (done && !cancelled) {
      if (s.summary) h += '<div class="mtg-send"><p>ملخص الاجتماع: <b>' + esc(s.summary.title) + '</b>' + (s.summary.completed_at ? ' · اكتمل ✓' : '') + '</p>' +
        '<button type="button" class="btn btn-primary mtg-wide" data-mtg-open="' + esc(s.summary.id) + '">افتح التشيك ليست والمتابعة</button></div>';
      else {
        var opts = S.list.filter(function (m) { return !P.list.some(function (x) { return x.summary_id === m.id; }); }).slice(0, 20);
        h += '<div class="mtg-send"><p>بعد الاجتماع: ضيف ملخص جيميناي عشان يتحول لتشيك ليست.</p>' +
          '<button type="button" class="btn btn-primary mtg-wide" data-mtg-act="plan-add-summary">+ ضيف ملخص الاجتماع ده</button>' +
          (opts.length ? '<label class="mtg-lbl" for="mtgp-link">أو اربط ملخص متضاف</label><select id="mtgp-link" class="mtg-input" data-mtgp-link><option value="">اختار الملخص</option>' +
            opts.map(function (m) { return '<option value="' + esc(m.id) + '"' + (P.linkTo === m.id ? ' selected' : '') + '>' + esc(m.title) + '</option>'; }).join('') + '</select>' +
            '<button type="button" class="btn btn-quiet mtg-wide" data-mtg-act="plan-link">اربط الملخص</button>' : '') + '</div>';
      }
      if (s.next) h += '<p class="mtg-next">الاجتماع الجاي: <b>' + esc(s.next.when_txt) + '</b> <button type="button" class="mtg-link-btn" data-mtg-plan="' + esc(s.next.id) + '">افتحه</button></p>';
    }
    if (!done && !live && !cancelled) h += '<div class="mtg-foot"><button type="button" class="btn btn-quiet" data-mtg-act="plan-edit">عدّل</button>' +
      (P.sure === 'cancel' ? '<button type="button" class="mtg-link-btn danger" data-mtg-act="plan-cancel">أكيد؟ الغي الاجتماع وبلّغ المدعوين</button>'
        : '<button type="button" class="mtg-link-btn" data-mtg-act="plan-cancel">الغي الاجتماع</button>') + '</div>';
    return h + '</div>';
  }
  X.view = function (v) {
    if (v === 'plan-form' && P.f) return formHtml();
    if (v === 'plan' && P.cur) return planHtml();
    return '';
  };
  function openPlan(id) {
    S.err = ''; P.sure = ''; P.linkTo = '';
    return rpc('meeting_schedule_detail', { p_id: id }).then(function (s) { P.cur = s; S.view = 'plan'; H.draw(); }).catch(H.fail);
  }
  function newForm(src) {
    S.err = ''; S.note = '';
    return rpc('meeting_schedule_options').then(function (o) { P.opt = o; P.f = blankForm(src); S.view = 'plan-form'; H.draw(); }).catch(H.fail);
  }
  function formErr(m) { P.f.busy = false; S.err = m; H.draw(); }
  function saveForm() {
    var f = P.f; S.err = ''; S.note = '';
    var starts = fromCairo(f.day, f.time), agenda = String(f.agenda || '').split('\n').map(function (x) { return x.trim(); }).filter(Boolean);
    if (!H.clean(f.title)) return formErr('اكتب عنوان الاجتماع');
    if (!starts) return formErr('اختار اليوم والساعة');
    if (new Date(starts).getTime() < Date.now()) return formErr('الميعاد ده فات');
    if (f.who.length < 2) return formErr('اختار مين المدعوين');
    var meet = String(f.meet || '').trim();
    if (meet && !MEET_RE.test(meet)) return formErr('اللينك لازم يكون لينك جوجل ميت (https://meet.google.com/…)');
    if (!meet && !(S.g && S.g.linked)) return formErr('الصق لينك جوجل ميت (افتح meet.google.com ← «اجتماع جديد» ← انسخ اللينك)');
    f.busy = true; H.draw();
    var orig = P.cur && f.id === P.cur.id ? P.cur : null, google = S.g && S.g.linked;
    var needCal = google && (!meet || (f.event && orig && orig.meet_url === meet));
    var cal = needCal ? H.fn({ action: 'meet', event_id: f.event || null, title: f.title, starts_at: starts, duration_min: +f.duration, repeat: f.repeat, agenda: agenda, invitees: f.who })
      .catch(function (e) { if (!meet) throw e; return null; }) : Promise.resolve(null);
    var made = null;
    cal.then(function (c) {
      made = c && !f.event ? c : null;
      return rpc('meeting_schedule_save', { p: { id: f.id, title: f.title, kind: f.kind, starts_at: starts, duration_min: +f.duration, repeat: f.repeat,
        meet_url: (c && c.meet_url) || meet || null, calendar_event_id: (c && c.event_id) || f.event || null, agenda: agenda, gemini: !!f.gemini, invitees: f.who } });
    }).then(function (r) {
      S.note = f.id ? 'اتحفظ التعديل' + (r.moved ? ' واتبعت للمدعوين إن الميعاد اتغيّر' : '') + '.' : 'اتحدد الاجتماع واتبعتت الدعوات لـ ' + num(r.notified) + ' شخص.';
      P.f = null; return X.load().then(function () { return openPlan(r.id); });
    }).catch(function (e) {
      if (made) H.fn({ action: 'meet_cancel', event_id: made.event_id }).catch(function () {});
      formErr((e && e.message) || 'حصلت مشكلة');
    });
  }
  function cancelPlan() {
    if (P.sure !== 'cancel') { P.sure = 'cancel'; return H.draw(); }
    P.sure = '';
    rpc('meeting_schedule_cancel', { p_id: P.cur.id }).then(function (r) {
      if (r.calendar_event_id) H.fn({ action: 'meet_cancel', event_id: r.calendar_event_id }).catch(function () {});
      S.note = 'الاجتماع اتلغى واتبلّغ ' + num(r.notified) + ' شخص.'; return X.load().then(function () { return openPlan(P.cur.id); });
    }).catch(H.fail);
  }
  X.imported = function (meetingId) {
    var sid = P.linkAfter; P.linkAfter = '';
    return sid ? rpc('meeting_schedule_link', { p_schedule: sid, p_meeting: meetingId }).catch(function () {}) : null;
  };
  X.input = function (t) {
    if (!P.f) return;
    var k = t.getAttribute('data-mtgp');
    if (k) { P.f[k] = t.value; return; }
    if (t.hasAttribute('data-mtgp-q')) {
      P.f.q = t.value; H.draw();
      var q = H.panel().querySelector('[data-mtgp-q]'); if (q) { q.focus(); try { q.setSelectionRange(q.value.length, q.value.length); } catch (e) {} }
    }
  };
  X.change = function (t) {
    if (t.hasAttribute('data-mtgp-gemini') && P.f) P.f.gemini = t.checked;
    else if (t.hasAttribute('data-mtgp-link')) P.linkTo = t.value;
    else if (P.f && t.getAttribute('data-mtgp')) P.f[t.getAttribute('data-mtgp')] = t.value;
  };
  X.click = function (t) {
    if (t.hasAttribute('data-mtg-plan')) { S.note = ''; openPlan(t.getAttribute('data-mtg-plan')); return true; }
    if (t.hasAttribute('data-mtg-unwho') && P.f) { var u = t.getAttribute('data-mtg-unwho'); P.f.who = P.f.who.filter(function (x) { return x !== u; }); H.draw(); return true; }
    if (t.hasAttribute('data-mtg-who-add') && P.f) { P.f.who.push(t.getAttribute('data-mtg-who-add')); P.f.q = ''; H.draw(); return true; }
    if (t.hasAttribute('data-mtg-group') && P.f) {
      var g = groups().filter(function (x) { return x.role === t.getAttribute('data-mtg-group'); })[0]; if (!g) return true;
      var all = g.ids.every(function (id) { return P.f.who.indexOf(id) >= 0; }), me = P.opt && P.opt.me;
      P.f.who = all ? P.f.who.filter(function (id) { return g.ids.indexOf(id) < 0 || id === me; }) : P.f.who.concat(g.ids.filter(function (id) { return P.f.who.indexOf(id) < 0; }));
      H.draw(); return true;
    }
    if (t.hasAttribute('data-mtg-nudge')) { nudge(t.getAttribute('data-mtg-nudge')); return true; }
    if (t.hasAttribute('data-mtg-all-tasks')) { var id = t.getAttribute('data-mtg-all-tasks'); H.close(); if (w.SSMPDOpenTask) w.SSMPDOpenTask(id); return true; }
    var a = t.getAttribute('data-mtg-act');
    if (a === 'plan-new') { newForm(null); return true; }
    if (a === 'plan-edit') { newForm(P.cur); return true; }
    if (a === 'plan-save') { saveForm(); return true; }
    if (a === 'plan-cancel') { cancelPlan(); return true; }
    if (a === 'plan-add-summary') { P.linkAfter = P.cur.id; S.view = 'add'; S.err = ''; S.note = ''; H.draw(); return true; }
    if (a === 'plan-link') {
      if (!P.linkTo) { S.err = 'اختار الملخص الأول'; H.draw(); return true; }
      rpc('meeting_schedule_link', { p_schedule: P.cur.id, p_meeting: P.linkTo }).then(function () { S.note = 'اتربط الملخص.'; return X.load().then(function () { return openPlan(P.cur.id); }); }).catch(H.fail);
      return true;
    }
    return false;
  };

  /* ---------- screen 6: follow-up inside a summary ---------- */
  function isLate(s) { return !s.closed && s.task_due_at && new Date(s.task_due_at).getTime() < Date.now(); }
  X.detailExtra = function (m) {
    var st = (m.items || []).filter(function (i) { return i.kind === 'step' && i.task_id; });
    var h = '';
    if (st.length) {
      var by = {}, late = 0, doing = 0, done = 0;
      st.forEach(function (s) {
        var k = s.assignee_name || '—', b = by[k] = by[k] || { done: 0, all: 0, late: 0 }; b.all++;
        if (s.closed) { b.done++; done++; } else if (isLate(s)) { b.late++; late++; } else if (s.task_status === 'in_progress' || s.task_status === 'review') doing++;
      });
      h += '<h3>المتابعة</h3><div class="mtg-follow"><span class="ok">' + num(done) + ' خلصت</span><span>' + num(doing) + ' شغالة</span><span class="' + (late ? 'bad' : '') + '">' + num(late) + ' متأخرة</span></div>' +
        '<ul class="mtg-people">' + Object.keys(by).map(function (k) {
          var b = by[k], pct = Math.round(100 * b.done / b.all);
          return '<li><b>' + esc(k) + '</b><span>' + num(b.done) + ' من ' + num(b.all) + (b.late ? ' · <em class="bad">' + num(b.late) + ' متأخرة</em>' : '') + '</span><i class="mtg-bar"><i style="width:' + pct + '%"></i></i></li>';
        }).join('') + '</ul><div class="mtg-foot">' +
        (late ? '<button type="button" class="btn btn-quiet" data-mtg-nudge="' + esc(m.id) + '">فكّر المتأخرين (' + num(late) + ')</button>' : '') +
        '<button type="button" class="btn btn-quiet" data-mtg-all-tasks="' + esc(st[0].task_id) + '">افتح كل المهام</button></div>';
    }
    var nx = P.list.filter(function (s) { return s.status === 'scheduled' && !s.started && s.carry && s.carry.meeting_id === m.id; })[0];
    if (nx) h += '<p class="mtg-next">الاجتماع الجاي: <b>' + esc(nx.when_txt) + '</b> · أجندته بتبدأ بالخطوات المفتوحة والقرارات اللي محتاجة نقاش. <button type="button" class="mtg-link-btn" data-mtg-plan="' + esc(nx.id) + '">افتحه</button></p>';
    else if (!m.completed_at) h += '<p class="mtg-next"><button type="button" class="mtg-link-btn" data-mtg-act="plan-new">حدد الاجتماع الجاي</button> وأجندته هتبدأ لوحدها باللي لسه مفتوح هنا.</p>';
    return h;
  };
  function nudge(id) {
    S.err = '';
    rpc('meeting_nudge_late', { p_meeting: id }).then(function (r) {
      S.note = r.sent ? 'اتبعت تذكير لـ ' + num(r.sent) + ' مهمة متأخرة.' : 'كل المتأخرين اتفكّروا النهارده خلاص.'; H.draw();
    }).catch(H.fail);
  }

  /* ============ everyone: invites, reminders, «الاجتماع بدأ دلوقتي» ============ */
  function canNotify() { return 'Notification' in w && w.Notification.permission === 'granted'; }
  function osNote(title, body, tag) {
    if (!canNotify() || !d.hidden) return;
    try { var n = new w.Notification(title, { body: body, tag: tag, dir: 'rtl', lang: 'ar' }); n.onclick = function () { try { w.focus(); } catch (e) {} n.close(); }; } catch (e) {}
  }
  function corner(n) {
    if (P.shown[n.id]) return; P.shown[n.id] = 1;
    var box = d.querySelector('[data-mtgn-stack]');
    if (!box) { box = d.createElement('div'); box.className = 'mtgn-stack'; box.setAttribute('data-mtgn-stack', ''); box.dir = 'rtl'; d.body.appendChild(box); }
    var c = d.createElement('div'); c.className = 'mtgn'; c.setAttribute('role', 'status'); c.setAttribute('data-mtgn', n.id);
    var cta = n.kind === 'cancelled' ? '' : n.kind === 'no_summary' ? '<button type="button" class="btn btn-quiet" data-go>ضيف الملخص</button>'
      : '<button type="button" class="btn btn-quiet" data-go>' + (n.rsvp === 'none' ? 'رد على الدعوة' : 'شوف الاجتماع') + '</button>';
    c.innerHTML = '<span>📅 ' + esc(n.message) + '</span><div class="mtgn-a">' + cta + '<button type="button" class="mtg-icon" data-x aria-label="اقفل">✕</button></div>';
    box.appendChild(c);
    function done() { c.remove(); rpc('meeting_notice_done', { p_ids: [n.id] }).catch(function () {}); }
    c.querySelector('[data-x]').onclick = done;
    var go = c.querySelector('[data-go]');
    if (go) go.onclick = function () { done(); if (n.kind === 'no_summary') { M.open().then(function (ok) { if (ok) openPlan(n.schedule_id); }); } else openInvite(n.schedule_id); };
    osNote('اجتماع', n.message, 'mtg-' + n.id);
  }

  function modal(cls, html) {
    var m = d.querySelector('[data-' + cls + ']');
    if (!m) { m = d.createElement('div'); m.className = cls; m.setAttribute('data-' + cls, ''); m.dir = 'rtl'; d.body.appendChild(m); }
    m.innerHTML = html; m.hidden = false; return m;
  }
  function closeModal(cls) { var m = d.querySelector('[data-' + cls + ']'); if (m) m.hidden = true; }

  /* screen 2: the invite */
  function inviteHtml() {
    var s = P.inv, mine = s.mine || {}, live = s.started && !s.ended;
    var ans = mine.rsvp === 'yes' ? '<p class="mtgi-ans ok">✓ إنت قلت هتحضر</p>' : mine.rsvp === 'no' ? '<p class="mtgi-ans bad">✗ إنت معتذر: ' + esc(mine.rsvp_reason || '') + '</p>' : '';
    var perm = 'Notification' in w && w.Notification.permission === 'default'
      ? '<button type="button" class="mtg-link-btn" data-mtgi-perm>فعّل تنبيهات الجهاز (توصلك وإنت على تاب تاني)</button>' : '';
    return '<div class="mtg-dim" data-mtgi-x></div><section class="mtgi-card" role="dialog" aria-modal="true" aria-label="دعوة اجتماع">' +
      '<header class="mtg-top"><h2>عندك اجتماع مع الإدارة</h2><button type="button" class="mtg-icon" data-mtgi-x aria-label="اقفل">✕</button></header>' +
      '<div class="mtg-body"><p class="mtgi-title">' + esc(s.title) + '</p><p class="mtg-sub">📅 ' + esc(s.when_txt) + ' (' + num(s.duration_min) + ' دقيقة)</p>' +
      '<p class="mtg-sub">من ' + esc(s.created_by_name || 'الإدارة') + ' · ' + num(s.invited) + ' مدعوين</p>' +
      (s.status === 'cancelled' ? '<p class="mtgi-ans bad">الاجتماع ده اتلغى</p>' : ans) +
      ((s.agenda || []).length ? '<h3>الأجندة</h3><ol class="mtg-agenda">' + s.agenda.map(function (a) { return '<li>' + esc(a) + '</li>'; }).join('') + '</ol>' : '') +
      (P.err ? '<p class="mtg-err" role="alert">' + esc(P.err) + '</p>' : '') +
      (s.status !== 'cancelled' && s.invited_me && !s.ended ? (live && !mine.joined_at && mine.rsvp !== 'no' ? '<button type="button" class="btn btn-primary mtg-wide" data-mtgi-join>ادخل الاجتماع</button>' : '') +
        (P.absent ? '<label class="mtg-lbl" for="mtgi-why">سبب الاعتذار (الإدارة بتشوفه قبل الاجتماع)</label><textarea id="mtgi-why" class="mtg-input" rows="2" maxlength="300" data-mtgi-why placeholder="مثلاً: عندي كشف في نفس الوقت">' + esc(P.reason) + '</textarea>' +
          '<button type="button" class="btn btn-primary mtg-wide" data-mtgi-no-go>ابعت الاعتذار</button>'
          : (live ? '' : '<div class="mtgi-btns"><button type="button" class="btn btn-primary" data-mtgi-yes>هحضر</button><button type="button" class="btn btn-quiet" data-mtgi-no>معتذر</button></div>')) : '') +
      perm + '</div></section>';
  }
  function drawInvite() {
    var m = modal('mtgi', inviteHtml());
    if (!m.__on) {
      m.__on = 1;
      m.addEventListener('input', function (e) { if (e.target.matches('[data-mtgi-why]')) P.reason = e.target.value; });
      m.addEventListener('keydown', function (e) { if (e.key === 'Escape') closeModal('mtgi'); });
      m.addEventListener('click', function (e) {
        var t = e.target.closest('button,[data-mtgi-x]'); if (!t) return;
        if (t.hasAttribute('data-mtgi-x')) return closeModal('mtgi');
        var id = P.inv && P.inv.id;
        if (t.hasAttribute('data-mtgi-perm')) return askPermission().then(drawInvite);
        if (t.hasAttribute('data-mtgi-yes')) return answer(id, true);
        if (t.hasAttribute('data-mtgi-no')) { P.absent = true; P.err = ''; return drawInvite(); }
        if (t.hasAttribute('data-mtgi-no-go')) return answer(id, false);
        if (t.hasAttribute('data-mtgi-join')) return join(id).then(function () { closeModal('mtgi'); });
      });
    }
    var f = m.querySelector('[data-mtgi-why]') || m.querySelector('[data-mtgi-x].mtg-icon'); if (f && f.focus) try { f.focus({ preventScroll: true }); } catch (e) {}
  }
  function openInvite(id) {
    P.err = ''; P.absent = false; P.reason = '';
    return rpc('meeting_invite', { p_id: id }).then(function (s) { P.inv = s; drawInvite(); return true; })
      .catch(function (e) { H.toast(e.message || 'مقدرتش أفتح الاجتماع'); return false; });
  }
  function answer(id, yes) {
    P.err = '';
    if (!yes && H.clean(P.reason).length < 3) { P.err = 'اكتب سبب الاعتذار'; return drawInvite(); }
    rpc('meeting_rsvp', { p_id: id, p_yes: yes, p_reason: yes ? null : P.reason }).then(function () {
      H.toast(yes ? 'تمام، اتسجل إنك هتحضر' : 'اتبعت اعتذارك للإدارة'); P.absent = false; P.reason = '';
      dropCards(id); return openInvite(id);
    }).catch(function (e) { P.err = e.message; drawInvite(); });
  }
  function dropCards(id) {
    P.my.notices.filter(function (n) { return n.schedule_id === id; }).forEach(function (n) { var c = d.querySelector('[data-mtgn="' + n.id + '"]'); if (c) c.remove(); });
  }

  /* screen 3: «الاجتماع بدأ دلوقتي» stays until join / late / absent (✕ = back in 5 minutes) */
  function liveHtml(s) {
    var mgr = H.isMgr();
    return '<div class="mtg-dim"></div><section class="mtgl-card" role="alertdialog" aria-modal="true" aria-label="الاجتماع بدأ دلوقتي">' +
      '<button type="button" class="mtg-icon mtgl-x" data-mtgl-late aria-label="اقفل (هيرجع بعد 5 دقايق)">✕</button>' +
      '<p class="mtgl-dot">● الاجتماع بدأ دلوقتي</p><h2>' + esc(s.title) + '</h2><p class="mtg-sub">مع ' + esc(s.organizer_name || 'الإدارة') + ' · ' + esc(s.time_txt) + '</p>' +
      '<p class="mtgl-in">' + num(s.inside) + ' من ' + num(s.invited) + ' جوه دلوقتي</p>' +
      (P.err ? '<p class="mtg-err" role="alert">' + esc(P.err) + '</p>' : '') +
      (P.absent ? '<label class="mtg-lbl" for="mtgl-why">ليه مش هتقدر تحضر؟ (الإدارة بتشوفه)</label><textarea id="mtgl-why" class="mtg-input" rows="2" maxlength="300" data-mtgl-why placeholder="اكتب سبب الغياب">' + esc(P.reason) + '</textarea>' +
        '<button type="button" class="btn btn-primary mtg-wide" data-mtgl-absent-go>ابعت</button><button type="button" class="btn btn-quiet mtg-wide" data-mtgl-back>رجوع</button>'
        : (s.meet_url ? '<button type="button" class="btn btn-primary mtg-wide" data-mtgl-join>ادخل الاجتماع</button>' : '<p class="mtg-hint">لينك الاجتماع لسه ما اتحطش، اسأل الإدارة.</p>') +
          '<div class="mtgi-btns"><button type="button" class="btn btn-quiet" data-mtgl-late>هتأخر 5 دقايق</button><button type="button" class="btn btn-quiet" data-mtgl-absent>مش هقدر أحضر</button></div>') +
      (s.organizer || mgr ? '<p class="mtg-hint">لو جيميناي ما بدأش لوحده: جوه جوجل ميت دوس «Take notes for me».</p>' : '') + '</section>';
  }
  function drawLive() {
    var s = P.live; if (!s) return closeModal('mtgl');
    var m = modal('mtgl', liveHtml(s));
    if (!m.__on) {
      m.__on = 1;
      m.addEventListener('input', function (e) { if (e.target.matches('[data-mtgl-why]')) P.reason = e.target.value; });
      m.addEventListener('click', function (e) {
        var t = e.target.closest('button'); if (!t || !P.live) return;
        var id = P.live.id;
        if (t.hasAttribute('data-mtgl-join')) return join(id);
        if (t.hasAttribute('data-mtgl-late')) return rpc('meeting_late', { p_id: id }).then(function () { gone(id); H.toast('تمام، هفكّرك تاني بعد 5 دقايق'); }).catch(liveErr);
        if (t.hasAttribute('data-mtgl-absent')) { P.absent = true; P.err = ''; return drawLive(); }
        if (t.hasAttribute('data-mtgl-back')) { P.absent = false; return drawLive(); }
        if (t.hasAttribute('data-mtgl-absent-go')) {
          if (H.clean(P.reason).length < 3) { P.err = 'اكتب السبب'; return drawLive(); }
          return rpc('meeting_absent', { p_id: id, p_reason: P.reason }).then(function () { gone(id); H.toast('اتبعت للإدارة'); }).catch(liveErr);
        }
      });
    }
  }
  function liveErr(e) { P.err = (e && e.message) || 'حصلت مشكلة'; drawLive(); }
  function gone(id) { P.my.live = P.my.live.filter(function (s) { return s.id !== id; }); P.live = P.my.live[0] || null; P.absent = false; P.reason = ''; P.err = ''; drawLive(); }
  function join(id) {
    var tab = null; try { tab = w.open('about:blank', '_blank'); } catch (e) {}
    return rpc('meeting_join', { p_id: id }).then(function (r) {
      if (tab && !tab.closed) { try { tab.opener = null; tab.location.href = r.meet_url; } catch (e) { w.open(r.meet_url, '_blank', 'noopener'); } }
      else (w.SSMPDNavigate || function (u) { w.location.assign(u); })(r.meet_url);
      gone(id);
    }).catch(function (e) { if (tab) try { tab.close(); } catch (x) {} if (P.live) liveErr(e); else H.toast(e.message); });
  }

  function askPermission() {
    if (!('Notification' in w) || w.Notification.permission !== 'default') return Promise.resolve();
    try { var r = w.Notification.requestPermission(); return r && r.then ? r.then(function () {}) : Promise.resolve(); } catch (e) { return Promise.resolve(); }
  }
  function poll() {
    var a = H.admin(); if (!a || !a.id) return Promise.resolve();
    return rpc('meeting_my').then(function (r) {
      P.my = { notices: (r && r.notices) || [], live: (r && r.live) || [] };
      P.my.notices.slice(0, 4).forEach(corner);
      var cur = P.live && P.my.live.filter(function (s) { return s.id === P.live.id; })[0];
      var next = cur || P.my.live[0] || null;
      if (next && (!P.live || P.live.id !== next.id)) { P.absent = false; P.reason = ''; P.err = ''; osNote('الاجتماع بدأ دلوقتي', next.title + ' · ادخل الاجتماع', 'mtg-live-' + next.id); }
      if (next && P.live && P.live.id === next.id && P.absent) { P.live.inside = next.inside; return; }
      P.live = next; drawLive();
    }).catch(function () {});
  }
  function start(n) {
    var a = H.admin();
    if (!a || !a.id) { if ((n || 0) < 60) setTimeout(function () { start((n || 0) + 1); }, 1000); return; }
    poll();
    P.poll = setInterval(function () { if (!d.hidden || canNotify()) poll(); }, 60000);
    d.addEventListener('visibilitychange', function () { if (!d.hidden) poll(); });
  }
  M.openInvite = openInvite;
  M.openPlan = function (id) { return M.open().then(function (ok) { if (ok) return openPlan(id); }); };
  M.poll = poll;
  M._plan = { P: P, fromCairo: fromCairo, cairoParts: cairoParts };
  if (!w.__SSMPDMeetingsNoBoot) { if (d.readyState === 'loading') d.addEventListener('DOMContentLoaded', function () { start(0); }); else start(0); }
})(window);
