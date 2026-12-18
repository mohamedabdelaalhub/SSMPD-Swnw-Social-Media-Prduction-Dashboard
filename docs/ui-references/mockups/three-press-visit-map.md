# Three-press visit — what each press maps to (mockup `three-press-visit.html`, 2026-12-18)

Owner's floor process: book → confirm → **arrive + pay** → seen and leaves (**«خلص»**) or leaves unseen (**«رجّع فلوسه»**). Nothing removed: today's buttons go under «خيارات أخرى». «كاش قبل الخدمة» is renamed «تحصيل قبل إجراء الخدمة» wherever it stays visible.

| Press | Today | Reuse | New | Server |
|---|---|---|---|---|
| «وصل وحصّل» | «وصل», then the arrival window (#1105 `clinic_reception_arrival`), money → patient credit 2150, used by itself at «تنفيذ» (20261204090000) | `arrive` + `collect` commands, arrival due amount, «هيدفع بعدين» + mandatory reason | one window doing both; card state «حضر ودفع» | none (two existing commands); optional later: one atomic command |
| «✓ خلص» (normal) | «تنفيذ» / «تنفيذ الكل» (`execute_many`, 20261127270000) then «إنهاء الزيارة» (`visit_close`); #1167 «✓ نفّذ وحصّل» chains them on the client | execute rules, BOM/stock, doctor fee, packages, supplies gate (`visit_missing_billable`), «تحصيل الفرق» (SSMPDOwed.afterClose) | one press, a defaults resolver per service (booked doctor, default performer, the only allowed store) | **yes**: `finish_visit` = execute every 'ordered' line with resolved defaults + close, ONE transaction, refuses with a list of what needs a human. `post_at_finish` (20261214210000, OFF) stays OFF — not needed |
| «خلص» asks | — | the «تنفيذ الكل» fields (device, minutes, meter before/after, store, actual supplies, extras approval) | only the lines that need a human (see below) | same function returns `needs` per line |
| «مشي من غير كشف — رجّع فلوسه» | refund request + manager approval (posts a refund); #1442 holds return = no entry | receipt / payment records, refund approval path for the escalated cases | same-shift cash void: receipt marked «ملغي — مشي من غير كشف», visit + appointment cancelled, WhatsApp «تم رد مبلغ …» queued | **yes** (Finance 6): void within bounds — same cashier + same open shift + same day, nothing executed, cash only, exact amount, once, reason; 3rd return or > 1,000 EGP in the shift → existing refund approval |
| Shift-close list | — | #1606 `clinic_reception_open_waiting_visits` + list window | criterion «paid but not خلص / رجّع» | small change to #1606's read (add «paid» and the paid amount) |
| FM review of returns | — | approvals inbox for escalated ones | list (file no., cashier, amount, reason, «لم تُنفَّذ أي خدمة ✓», «راجعت») + per-cashier returns / arrivals counter | **yes**: read + «راجعت» mark |

## Can «خلص» auto-execute every 'ordered' line?
Safe to run with no question (the server already computes them at «تنفيذ»): doctor fee accrual, package session deduction, insurance / contract share, prepaid-platform lines, single-store BOM consumption, discounts.

Must still ask (the «تنفيذ» window needs a human value today):
1. device services (device, run minutes, counter before / after; per-pulse pricing);
2. a BOM whose stock can come from more than one allowed store;
3. a billable supply missing / actual supplies or extras beyond the BOM (patient consent);
4. a line the doctor did not do → cancel with a reason;
5. the amount changed since arrival (more to collect → «خلص وحصّل X»; less → credit stays).
