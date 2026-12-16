// Tiny PostgREST client with exactly the calls sync.ts makes (rpc, select/eq/maybeSingle, upsert, update/eq/lte).
// Replaces npm:@supabase/supabase-js here: whatsapp-sync is the busiest edge function (the agent polls it), and the
// supabase-js import made every worker heavy enough to push the self-hosted edge runtime into memory pressure
// (2026-12-16). Plain fetch keeps each worker small.
type Res = { data: any; error: { message: string; status: number } | null };

export function restClient(url: string, key: string, f: typeof fetch = fetch) {
  const base = url.replace(/\/+$/, "") + "/rest/v1";
  const headers = (extra: Record<string, string> = {}) =>
    ({ apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json", ...extra });
  async function call(path: string, init: RequestInit): Promise<Res> {
    try {
      const r = await f(base + path, init);
      const t = await r.text();
      if (!r.ok) return { data: null, error: { message: t.slice(0, 200), status: r.status } };
      return { data: t ? JSON.parse(t) : null, error: null };
    } catch (e) {
      return { data: null, error: { message: String((e as Error)?.name || "fetch"), status: 0 } };
    }
  }
  const enc = (v: unknown) => encodeURIComponent(String(v));
  function from(table: string) {
    const filters: string[] = [];
    let cols = "*";
    let patch: unknown = null;
    const qs = () => (filters.length ? "?" + filters.join("&") : "");
    const api: any = {
      select(c = "*") { cols = c; return api; },
      eq(k: string, v: unknown) { filters.push(`${enc(k)}=eq.${enc(v)}`); return api; },
      lte(k: string, v: unknown) { filters.push(`${enc(k)}=lte.${enc(v)}`); return api; },
      async maybeSingle(): Promise<Res> {
        const r = await call(`/${table}?select=${enc(cols)}&${filters.join("&")}&limit=1`, { method: "GET", headers: headers() });
        return r.error ? r : { data: Array.isArray(r.data) && r.data.length ? r.data[0] : null, error: null };
      },
      upsert(row: unknown, o: { onConflict?: string; ignoreDuplicates?: boolean } = {}): Promise<Res> {
        const q = o.onConflict ? `?on_conflict=${enc(o.onConflict)}` : "";
        const prefer = `resolution=${o.ignoreDuplicates ? "ignore" : "merge"}-duplicates,return=minimal`;
        return call(`/${table}${q}`, { method: "POST", headers: headers({ Prefer: prefer }), body: JSON.stringify(row) });
      },
      update(p: unknown) { patch = p; return api; },
      then(ok: (r: Res) => unknown, bad?: (e: unknown) => unknown) {
        const p = patch === null
          ? call(`/${table}?select=${enc(cols)}${filters.length ? "&" + filters.join("&") : ""}`, { method: "GET", headers: headers() })
          : call(`/${table}${qs()}`, { method: "PATCH", headers: headers({ Prefer: "return=minimal" }), body: JSON.stringify(patch) });
        return p.then(ok, bad);
      },
    };
    return api;
  }
  return {
    from,
    rpc: (name: string, args: unknown) =>
      call(`/rpc/${enc(name)}`, { method: "POST", headers: headers(), body: JSON.stringify(args ?? {}) }),
  };
}
