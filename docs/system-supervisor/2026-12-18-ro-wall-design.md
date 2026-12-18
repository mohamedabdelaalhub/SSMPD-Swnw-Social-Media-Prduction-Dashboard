# `ro_wall` — design notes (DRAFT, not final; owner switches still open)

Goal: a user with the base role `system_supervisor` can never change live data. This holds whichever RPC or direct table call he uses, including every write path added later.

## 1. Who is walled
- `public.is_supervisor()` is true when the caller's active `admins` row has `role = 'system_supervisor'`.
  - The role is **base-only**. A trigger on `admin_extra_roles` refuses the key as an extra role, and refuses any extra role for such a user.
  - So `has_role` checks for other roles always fail for him, and the wall never blocks someone's real job.
- The answer is cached once per transaction in `set_config('ssmpd.ro', '0'|'1', true)`. That is safe with the pooler, because the setting is transaction-local.
- `auth.uid()` is null for cron, service_role and the edge workers. Those calls get `'0'` and never pay more than the cache read.

## 2. Trigger shape and cost (~800 tables)
| | Row-level BEFORE I/U/D | Statement-level BEFORE I/U/D |
|---|---|---|
| Fires inside SECURITY DEFINER RPCs | yes | yes |
| Sees the row (`workspace_id`) | yes | no (transition tables cost memory on every write for everybody, so they are rejected) |
| Fires on 0-row statements | no | **yes**: lazy-cleanup `UPDATE … WHERE` inside read RPCs would raise even when nothing changes |
| Cost for normal users | one plpgsql call per row, which reads a GUC and returns (~1–3 µs/row). The nightly training reset (~thousands of rows) adds ~tens of ms | one call per statement |

**Recommendation: row-level, with the GUC early exit as line 1.**
- It refuses only real writes, it can check `workspace_id`, and the cost is negligible next to the existing triggers on the hot tables.
- `pg_stat_user_functions` before/after on a live dry run measures the real cost (§6).

## 3. Exceptions: the only writes allowed for a supervisor
1. **Practice, tables that have `workspace_id`** (most `clinic_reception.*`): allowed only if the workspace is an active training space. That means `training AND training_archived_at IS NULL AND mode = 'trial'`, through `clinic_reception.ws_is_live` plus the training check. A personal trial space is **not** enough; only the shared training space qualifies.
2. **Practice, `clinic_reception.*` tables without `workspace_id`** (child rows keyed by `visit_id` / `appointment_id` …). The wall uses a transaction flag in place of the row:
   - `clinic_reception.access()` is called at the top of every reception RPC. A small patch to its top wrapper sets `ssmpd.ro_ws = 'training'` when a supervisor passes it on a training space.
   - The same patch sets `'live'` (sticky, it can't be cleared later in the transaction) when he touches any live workspace.
   - These tables are allowed only when `ro_ws = 'training'`, and never if `'live'` was seen in the same transaction.
   - An RPC that reads live and writes training is therefore refused. That is safe, though it could block a practice action, so the training read-sweep would show it.
3. **Edit request, own submit:**
   - `modreq.requests` INSERT with `created_by = me`.
   - `modreq.status_log` INSERT with `actor = me` and `to_status = 'new'` for his own request.
   - Storage `storage.objects` INSERT in bucket `modification-requests` under his own folder.
4. **Edit request reply**, only when the `sup_modreq_reply` switch is on:
   - `modreq.requests` UPDATE of `status` / `status_note` / `status_by`.
   - `modreq.status_log` INSERT with `actor = me`.
5. **Own-session logs:** `public.login_sessions` (insert/update, own `user_id`), `public.usage_activity_log` (own), `public.notification_reads` / `public.comment_reads` (own upsert).
   - Each entry is "a log of my own action" with an owner-column check.
   - The list grows **only** from read-sweep findings, and each addition goes back to the main chat.
6. Everything else raises `42501 «حسابك اطّلاع فقط — لا يمكن الحفظ على البيانات الحقيقية»`. That covers `clinic_finance.*` (no practice path there: trial postings already go to `clinic_reception.trial_post`), `clinic_people`, `clinic_prices`, every `public.*` table, `storage.objects` outside rule 3, and `net.http_request_queue` (pg_net: no outbound HTTP from his transaction).

## 4. Reads with side effects (must not break the screens)
- `clinic_reception_snapshot → sync_catalog()` gets a patch: `if public.is_supervisor() then skip`. The catalog sync runs anyway for the next staff load.
- Others will be found by the read sweep (§6). For each, the fix is either "skip for supervisor" or an owner-column log entry in §3.5. Never a blanket exemption.

## 5. Coverage of future tables
- An event trigger on `ddl_command_end` for `CREATE TABLE` / `CREATE TABLE AS` in the app schemas attaches `ro_wall` automatically.
- A ci:fast static test plus the live test (`pg_trigger` query) fail if any app table lacks the wall.
- Schemas: `public, clinic_reception, clinic_finance, clinic_people, clinic_prices, clinic_labs, modreq, meetings, training, psychcare, sia, staff_assistant, ops_private, private`, plus `storage.objects` and `net.http_request_queue`. The live inventory of schemas will be confirmed by read-only SQL before building.

## 6. Proof (live-rollback SQL, a supervisor fixture made inside the transaction)
- **S1 structural:** every app table has `ro_wall`, and the key appears in no edge-function allow-list (static test).
- **S2 refusals:** ~40 real write RPCs, given valid arguments from live rows of the test transaction, all raise 42501. They include reception command / arrival / collect, journey actions, booking command, treasury and peer_handover accept, corrections prepare, pricing direct insert, `admin_extra_roles` insert, and modreq `set_status` (switch off).
- **S3 practice:** the same reception calls in the training space succeed.
- **S4 read sweep:** every read RPC the phase-1 screens call returns with no error.
- **S5 cost:** `pg_stat_user_functions` calls and time for `ro_wall` over the run.
