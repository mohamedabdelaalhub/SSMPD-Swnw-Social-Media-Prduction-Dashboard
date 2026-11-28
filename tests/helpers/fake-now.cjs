// Reproduce clock-dependent test failures: node -r ./tests/helpers/fake-now.cjs tests/x.cjs with FAKE_NOW=2026-11-28T21:55:00Z.
// Shifts the JS clock — and so PGlite's now(), which reads it — to FAKE_NOW and keeps it ticking. Not used by CI itself.
const target=Date.parse(process.env.FAKE_NOW), off=target-Date.now(), R=Date;
class F extends R{constructor(...a){if(a.length)super(...a);else super(R.now()+off);} static now(){return R.now()+off;}}
global.Date=F;
