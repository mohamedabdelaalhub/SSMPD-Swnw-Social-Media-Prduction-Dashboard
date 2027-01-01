// ci:fast
// Full screen check 2026-12-31: «المتابعة والتواصل» showed the staff the raw kind «queue_called». Every kind the outbox takes has Arabic words in both lists.
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict'), rd = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const KINDS = ['confirmation', 'reminder', 'cancellation', 'reschedule', 'journey_arrived', 'queue_called', 'doctor_delay', 'feedback_request', 'help_ack', 'followup_reminder', 'result_ready', 'followup_booking_offer', 'doctor_booking', 'doctor_arrival', 'money_returned'];
for (const [f, re] of [['assets/js/reception/reception-controls.js', /var MSG_KIND_AR=(\{.*?\});/], ['assets/js/today/today-booking-details.js', /var MSG=(\{.*?\});/]]) {
  const map = new Function('return ' + re.exec(rd(f))[1])(); for (const k of KINDS) assert.match(map[k] || '', /[\u0600-\u06FF]/, f + ' ' + k);
}
console.log('PASS every message kind is named in Arabic');
