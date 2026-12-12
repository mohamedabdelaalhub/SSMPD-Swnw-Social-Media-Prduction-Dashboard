// Meta page rate limit: one shared «slow down» flag per brand page (owner 2026-12-12, main chat: «عايز حل دايم للمشكلة دي»).
//
// What happened: on 2026-12-12 Facebook answered Dr. Dina's page with «(#80001) There have been too many calls to this Page account»
// (Business Use Case limit, call_count 114%, estimated_time_to_regain_access 167 min). The carousel scheduled for 15:00 Cairo went out
// on Instagram only. While the page was locked, the comments sync (every 5 minutes) kept re-reading ~85 posts that all failed, so they
// stayed «unread» and were tried again the next run, which kept the page locked.
//
// The flag lives in public.social_settings under key `meta_cooldown:<brand>` (no new table):
//   { hard_until, soft_until, reason, source, at }
//   hard_until = Meta refused with a rate-limit error: nothing should call the page until then (the publisher waits too).
//   soft_until = Meta's usage header says the page is close to its limit: background syncs pause, publishing still goes.
// meta-publish-process keeps its own small copy of the hard_until reader/writer (it is also built into the server publisher, which
// cannot import this file); tests/meta-page-rate-limit.cjs checks both copies use the same key and fields.

export const COOLDOWN_KEY_PREFIX = "meta_cooldown:";
export const cooldownKey = (brand: string) => COOLDOWN_KEY_PREFIX + brand;
export const DEFAULT_HARD_MIN = 30;   // Meta gave no estimate: wait 30 minutes
export const MAX_COOLDOWN_MIN = 360;  // never pause a page for more than 6 hours in one go
export const SOFT_USAGE_PCT = 80;     // usage header at/above this → background syncs pause
export const SOFT_PAUSE_MIN = 20;

// Rate-limit errors from the Graph API: #4 app, #17 user, #32 page, #613 call rate, #80001..#80014 Business Use Case (pages, IG, ads…).
const RATE_LIMIT_RE = /\(#(4|17|32|613|800\d\d)\)|too many calls|request limit reached|exceeded the rate limit|rate limit(ed)? (reached|exceeded)|calls to this api have exceeded/i;
export function isMetaRateLimit(err: unknown): boolean {
  return RATE_LIMIT_RE.test(String(err ?? ""));
}

// x-business-use-case-usage: {"<page id>":[{"type":"pages","call_count":114,"total_cputime":1,"total_time":54,"estimated_time_to_regain_access":167}]}
// (x-app-usage / x-page-usage carry the same percentages without the estimate.)
export function usageFromHeaders(h: { get(name: string): string | null } | null | undefined): { pct: number; regainMin: number } {
  let pct = 0, regainMin = 0;
  const num = (v: unknown) => (Number.isFinite(Number(v)) ? Number(v) : 0);
  try {
    const buc = h?.get("x-business-use-case-usage");
    if (buc) {
      const o = JSON.parse(buc);
      for (const k of Object.keys(o || {})) for (const u of o[k] || []) {
        pct = Math.max(pct, num(u.call_count), num(u.total_time), num(u.total_cputime));
        regainMin = Math.max(regainMin, num(u.estimated_time_to_regain_access));
      }
    }
    for (const name of ["x-page-usage", "x-app-usage"]) {
      const raw = h?.get(name);
      if (!raw) continue;
      const u = JSON.parse(raw);
      pct = Math.max(pct, num(u.call_count), num(u.total_time), num(u.total_cputime));
    }
  } catch { /* malformed header: ignore */ }
  return { pct, regainMin };
}

type Cooldown = { hard_until?: string | null; soft_until?: string | null; reason?: string; source?: string; at?: string };
const future = (iso: unknown, now: number) => { const t = Date.parse(String(iso || "")); return Number.isFinite(t) && t > now ? t : 0; };

// deno-lint-ignore no-explicit-any
async function read(db: any, brand: string): Promise<Cooldown> {
  try {
    const r = await db.from("social_settings").select("value").eq("key", cooldownKey(brand)).maybeSingle();
    return (r?.data?.value || {}) as Cooldown;
  } catch { return {}; }
}

// For background syncs: until when to leave this brand's page alone (hard or soft), 0 = go ahead.
// deno-lint-ignore no-explicit-any
export async function cooldownUntil(db: any, brand: string, now = Date.now()): Promise<number> {
  const v = await read(db, brand);
  return Math.max(future(v.hard_until, now), future(v.soft_until, now));
}

// Record a pause. Never shortens a pause already in place. Returns the pause end (ms).
// deno-lint-ignore no-explicit-any
export async function setCooldown(db: any, brand: string, opts: { hard: boolean; minutes?: number; reason: string; source: string }, now = Date.now()): Promise<number> {
  const minutes = Math.min(Math.max(Math.ceil(opts.minutes || (opts.hard ? DEFAULT_HARD_MIN : SOFT_PAUSE_MIN)), 5), MAX_COOLDOWN_MIN);
  const v = await read(db, brand);
  const field = opts.hard ? "hard_until" : "soft_until";
  const until = Math.max(now + minutes * 60_000, future(v[field], now));
  const value: Cooldown = { ...v, [field]: new Date(until).toISOString(), reason: String(opts.reason || "").slice(0, 200), source: opts.source, at: new Date(now).toISOString() };
  try {
    await db.from("social_settings").upsert({ key: cooldownKey(brand), value, updated_at: new Date(now).toISOString() }, { onConflict: "key" });
  } catch { /* the flag is best effort: never break a sync over it */ }
  return until;
}
