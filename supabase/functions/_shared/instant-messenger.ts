// Instant Messenger replies (owner 2026-12-18 «زي واتساب»): the Meta webhook (meta-messenger-webhook) tells meta-comments «this customer just wrote» and the
// function answers THAT conversation at once, instead of waiting for the cron poll (which stays as the safety net).
// Rollout switch, read by BOTH functions (the webhook decides whether to call, meta-comments refuses again — defense in depth):
//   META_INSTANT_REPLIES = off (default; also anything else) | allowlist | on
//   META_INSTANT_PSIDS   = comma / space separated page-scoped ids (PSID) the instant path may answer while in «allowlist» mode (a test account the owner controls)
// «off» = the webhook behaves exactly as before (stores the ad referral only). Pure functions, testable in Node.
export function instantMode(raw: unknown): "off" | "allowlist" | "on" {
  const m = String(raw ?? "off").trim().toLowerCase();
  return m === "on" || m === "allowlist" ? m : "off";
}
export function instantPsids(raw: unknown): string[] {
  return String(raw ?? "").split(/[,\s]+/).map((s) => s.replace(/\D/g, "").slice(0, 40)).filter(Boolean);
}
export function instantAllowed(modeRaw: unknown, psidsRaw: unknown, psid: string): boolean {
  const mode = instantMode(modeRaw);
  if (mode === "on") return true;
  if (mode === "allowlist") return instantPsids(psidsRaw).includes(String(psid || "").replace(/\D/g, ""));
  return false;
}
