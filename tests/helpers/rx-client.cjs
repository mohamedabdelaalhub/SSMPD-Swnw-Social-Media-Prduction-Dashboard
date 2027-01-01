// A small supabase client that runs on PGlite as the signed-in user (under RLS): ctl = { user, broken, calls }.
module.exports = function rxClient({ db, as }, ctl) {
  let chain = Promise.resolve();
  const run = (label, fn) => (chain = chain.then(async () => {
    ctl.calls.push(label); if (ctl.broken) return { data: null, error: { message: ctl.broken } };
    try { await as(ctl.user); return { data: JSON.parse(JSON.stringify((await fn()).rows)), error: null }; } catch (e) { return { data: null, error: { message: e.message, code: e.code } }; } }));
  const val = v => v !== null && typeof v === 'object' ? JSON.stringify(v) : v;
  const client = {
    rpc: (n, a) => run('rpc ' + n, () => db.query(`select public.${n}(${Object.keys(a).map((k, i) => k + ' => $' + (i + 1)).join(',')}) v`, Object.values(a))).then(r => { if (r.error && /does not exist/.test(r.error.message)) r.error = { code: 'PGRST202', message: 'Could not find the function public.' + n }; return r.error ? r : { data: r.data[0].v, error: null }; }),
    from: t => { const s = { w: [], one: false }; const o = new Proxy({}, { get: (_, k) => {
      if (k === 'then') return (f, g) => run((s.op || 'select') + ' ' + t, () => {
        const args = [], p = v => { args.push(val(v)); return '$' + args.length; }; const ks = s.row && Object.keys(s.row);
        const set = s.op === 'insert' ? `insert into public.${t}(${ks}) values (${ks.map(x => p(s.row[x]))})` : s.op === 'update' ? `update public.${t} set ${ks.map(x => x + '=' + p(s.row[x]))}` : `select * from public.${t}`;
        const wh = s.w.length ? ' where ' + s.w.map(([a, b]) => `${a}=${p(b)}`).join(' and ') : ''; return db.query(set + wh + (s.op ? ' returning *, report_date::text' : ''), args); }).then(r => !r.error && s.one ? { data: r.data[0], error: r.data[0] ? null : { message: 'no rows' } } : r).then(f, g);
      return (...a) => { if (k === 'insert' || k === 'update') { s.op = k; s.row = JSON.parse(JSON.stringify(a[0])); } else if (k === 'eq') s.w.push(a); else if (k === 'single') s.one = true; return o; }; } }); return o; },
    auth: { onAuthStateChange: () => ({ data: { subscription: {} } }), getSession: async () => ({ data: { session: null } }) } };
  return client;
};
