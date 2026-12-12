// Graph API helpers with a hard timeout. Without one, a single hanging request (no answer from Meta) stalls the whole sync run until the
// edge runtime kills it: everything after that call in the run (other brands, messages, sending approved replies) never executes.
export const GRAPH = "https://graph.facebook.com/v26.0/";
// usage = Meta's own page usage % and its estimate of minutes until the page is open again (2026-12-12, see _shared/meta-rate-limit.ts).
export type GraphResult = { ok: boolean; data: any; error?: string; usage?: { pct: number; regainMin: number } };
// Same reading as usageFromHeaders in _shared/meta-rate-limit.ts (kept here so this file stays import-free; tests load it alone).
function usageFromHeaders(h: { get(name: string): string | null } | null | undefined): { pct: number; regainMin: number } {
  let pct = 0, regainMin = 0;
  const num = (v: unknown) => (Number.isFinite(Number(v)) ? Number(v) : 0);
  try {
    const buc = h?.get("x-business-use-case-usage");
    if (buc) { const o = JSON.parse(buc); for (const k of Object.keys(o || {})) for (const u of o[k] || []) { pct = Math.max(pct, num(u.call_count), num(u.total_time), num(u.total_cputime)); regainMin = Math.max(regainMin, num(u.estimated_time_to_regain_access)); } }
    for (const name of ["x-page-usage", "x-app-usage"]) { const raw = h?.get(name); if (raw) { const u = JSON.parse(raw); pct = Math.max(pct, num(u.call_count), num(u.total_time), num(u.total_cputime)); } }
  } catch { /* malformed header: ignore */ }
  return { pct, regainMin };
}

async function call(url: string, init: RequestInit | undefined, timeoutMs: number): Promise<GraphResult> {
  try {
    const r = await fetch(url, { ...init, signal: AbortSignal.timeout(timeoutMs) });
    const d = await r.json().catch(() => ({}));
    return { ok: r.ok && !d.error, data: d, error: d.error?.message as string | undefined, usage: usageFromHeaders(r.headers) };
  } catch (e) {
    const name = (e as any)?.name;
    return { ok: false, data: {}, error: name === "TimeoutError" || name === "AbortError" ? `Graph timeout after ${Math.round(timeoutMs / 1000)}s` : `Graph request failed: ${String((e as any)?.message || e).slice(0, 120)}` };
  }
}

export function gget(path: string, params: Record<string, string>, timeoutMs = 20000): Promise<GraphResult> {
  const u = new URL(GRAPH + path);
  for (const [k, v] of Object.entries(params)) u.searchParams.set(k, v);
  return call(u.toString(), undefined, timeoutMs);
}
export function gpost(path: string, params: Record<string, string>, timeoutMs = 30000): Promise<GraphResult> {
  return call(GRAPH + path, { method: "POST", body: new URLSearchParams(params) }, timeoutMs);
}
export function gpostJson(path: string, token: string, body: unknown, timeoutMs = 30000): Promise<GraphResult> {
  return call(`${GRAPH}${path}?access_token=${encodeURIComponent(token)}`, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) }, timeoutMs);
}
