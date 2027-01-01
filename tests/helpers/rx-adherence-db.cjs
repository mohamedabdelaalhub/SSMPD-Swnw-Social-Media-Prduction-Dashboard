// Parts A and B's test database + what rx_adherence reads besides (the visit's date), then part C's migration. Invented rows only.
const B = require('./rx-form-db.cjs');
const MIG = 'supabase/migrations/20261222320000_rx_adherence.sql', RB = 'supabase/rollbacks/20261222320000_rx_adherence.rollback.sql';
async function makeAdherence(opts = {}) {
  const h = await B.makeForm(); await h.root();
  await h.db.exec(`alter table public.patient_visits add column visit_date date default '2026-12-10', add column created_at timestamptz default now()`);
  if (!opts.bare) await h.db.exec(B.read(MIG));
  return h;
}
module.exports = { ...B, makeAdherence, MIG, RB };
