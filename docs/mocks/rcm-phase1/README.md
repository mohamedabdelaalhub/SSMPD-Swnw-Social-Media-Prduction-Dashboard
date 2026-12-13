# RCM phase 1 — owner mock-ups (static, fake data)

Spec: `docs/RCM-PHASE1-MOCKS.md`. Pictures only — no app code, no backend, no real patients.
- Edit `src/*.html`, then `node build.cjs` (inlines `_head.txt` / `_icons.txt`).
- Open a state with `?s=<state>`; `?mk=0` hides the numbered markers. States per page: `states.txt`.
- PNGs: `node shot.cjs <page>.html <state>...` → `png/` (390×844 @2x, full page).
- QA: every state passes `docs/ui-references/tools/layout-check.cjs` at 390 and 1440, with and without markers.
