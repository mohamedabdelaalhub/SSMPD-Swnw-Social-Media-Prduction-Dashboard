// WhatsApp agent handover per page (social_settings key 'agent_owns' = {"sono":bool,"dr_dina":bool} since 20261209100000 — it was
// 'agent_messages' in #1252; agreed with the WhatsApp agent chat 2026-12-07 / 2026-12-09, GM / super admin flip it, logged).
// Default false for both = no change. When a page is handed to the agent:
//  - Messenger/Instagram DMs of that page still sync into social_messages (inbox + manual dashboard reply keep working),
//    but the dashboard sends NO autopilot replies, runs NO booking flow, NO flow reminders and NO handoff review there;
//  - the comment autopilot of that page answers with one fixed line that sends people to the DMs.
// Pure functions only (testable in Node, imported by index.ts and messages.ts).
export const AGENT_BRANDS = ["sono", "dr_dina"];
export const AGENT_COMMENT_REPLY = "أهلاً بحضرتك 🌷 كلّمنا في الرسايل وهنحجزلك على طول";

// value = social_settings.value for key 'agent_owns' (may be null/undefined/garbage) → true only when explicitly true.
export function agentOn(value, brand) {
  return !!(value && typeof value === "object" && !Array.isArray(value) && value[brand] === true);
}
// Dashboard's own message autopilot for a brand: the old global switch AND the page not handed to the agent.
export function messagesAutopilot(autopilotMessages, agentValue, brand) {
  return autopilotMessages !== false && !agentOn(agentValue, brand);
}
// Comment autopilot decision for a page handed to the agent: spam stays ignored, complaints/emergencies keep the
// safety reply + red alert from decideReply, everything else gets the fixed «كلّمنا في الرسايل» line.
export function agentCommentDecision(d) {
  if (!d || !d.ok) return d;
  if (d.category === "spam" || !d.reply) return d;
  if (d.category === "complaint" || d.category === "emergency") return d;
  return { ...d, reply: AGENT_COMMENT_REPLY, agent: true };
}
