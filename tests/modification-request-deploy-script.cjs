// ci:fast
// scripts/deploy/modification-request-notify-edge.sh («طلب تعديل» e-mail function, self-hosted): the embedded copies are byte-for-byte the
// repo files (re-embed with scripts/deploy/embed-modification-request-notify.py); no secret value anywhere; and a run on a FAKE server
// (stub docker / curl, temp stack): --inspect writes nothing and prints NAMES only; deploy writes the function + the shared helper (only
// when missing), refuses to overwrite a different helper, skips env_file when the owner has not made modification-mail.env, adds it
// (0600) when he has — idempotent — and --rollback puts everything back. No e-mail, no real docker.
const assert=require('node:assert/strict'),fs=require('fs'),path=require('path'),os=require('os'),{execFileSync,spawnSync}=require('child_process'),crypto=require('crypto');
const SH='scripts/deploy/modification-request-notify-edge.sh',src=fs.readFileSync(SH,'utf8');
const md5=b=>crypto.createHash('md5').update(b).digest('hex');
const FILES={IDX:'supabase/functions/modification-request-notify/index.ts',CORE:'supabase/functions/modification-request-notify/core.mjs',SHARED:'supabase/functions/service-report-notify/core.mjs'};
for(const [k,p] of Object.entries(FILES)){
  const m=src.match(new RegExp(`base64 -d > "\\$TMP/${k}" <<'B64'\\n([\\s\\S]*?)\\nB64\\n\\[ "\\$\\(md5sum "\\$TMP/${k}" \\| cut -d' ' -f1\\)" = ([0-9a-f]{32})`));
  assert.ok(m,'embedded '+k);const raw=fs.readFileSync(p);
  assert.ok(Buffer.from(m[1].replace(/\n/g,''),'base64').equals(raw),k+' embedded copy = '+p+' (run python3 scripts/deploy/embed-modification-request-notify.py)');
  assert.equal(m[2],md5(raw));assert.ok(src.split(md5(raw)).length>=3,k+' md5 also used for the written-file check');
}
assert.equal(spawnSync('bash',['-n',SH]).status,0,'bash syntax');
assert.doesNotMatch(src,/re_[A-Za-z0-9]{16,}|SG\.[A-Za-z0-9_-]{10,}|xkeysib-/,'no key value');
assert.doesNotMatch(src,/printenv (RESEND_API_KEY|MODIFICATION_MAIL_FROM|CONTRACTING_EMAIL_FROM)/,'never prints a mail setting value');
assert.match(src,/rm -rf "\$\{DIR:\?\}\/\$\{FN:\?\}"/,'guarded rm');

// ---------- fake server ----------
const T=fs.mkdtempSync(path.join(os.tmpdir(),'mrdeploy-')),BIN=path.join(T,'bin'),STACK=path.join(T,'stack'),FD=path.join(STACK,'volumes/functions'),HOME=path.join(T,'home');
for(const d of [BIN,path.join(FD,'main'),HOME])fs.mkdirSync(d,{recursive:true});
fs.writeFileSync(path.join(FD,'main/index.ts'),'// main\n');fs.writeFileSync(path.join(STACK,'docker-compose.yml'),'services: {}\n');
const OVR='services:\n  functions:\n    image: supabase/edge-runtime\n    env_file:\n      - meetings-mail.env\n  db:\n    image: postgres\n';
fs.writeFileSync(path.join(STACK,'docker-compose.override.yml'),OVR);
fs.writeFileSync(path.join(BIN,'docker'),`#!/usr/bin/env bash
echo "docker $*" >> "${T}/docker.log"
case "$1" in
  ps) echo "supabase-edge-functions supabase/edge-runtime:v1";;
  inspect) echo functions;;
  compose) exit 0;;
  exec) shift; shift; if [ "$1" = true ]; then exit 0; elif [ "$1" = printenv ]; then [ "$2" = SUPABASE_ANON_KEY ] && echo anon-test; exit 0; else printf '%s\\n' \${FAKE_NAMES:-}; fi;;
esac
exit 0
`);
fs.writeFileSync(path.join(BIN,'curl'),`#!/usr/bin/env bash
echo "curl $*" >> "${T}/curl.log"
if printf '%s ' "$@" | grep -q 'Authorization: Bearer'; then echo '{"error":"NOT_ALLOWED_OR_NOT_FOUND"}'; else echo 401; fi
`);
fs.chmodSync(path.join(BIN,'docker'),0o755);fs.chmodSync(path.join(BIN,'curl'),0o755);
const run=(args,names)=>spawnSync('bash',[SH,...args],{encoding:'utf8',env:Object.assign({},process.env,{PATH:BIN+':'+process.env.PATH,FUNCTIONS_DIR:FD,STACK_DIR:STACK,SWNW_HOME:HOME,FAKE_NAMES:names||'',API:'https://api.test'})});
const ls=d=>fs.existsSync(d)?fs.readdirSync(d).sort():null;

// --inspect: nothing written, names only
let r=run(['--inspect'],'RESEND_API_KEY GMAIL_FROM GMAIL_CLIENT_ID');assert.equal(r.status,0,r.stdout+r.stderr);
assert.match(r.stdout,/mail setting NAMES in the container: GMAIL_CLIENT_ID GMAIL_FROM RESEND_API_KEY/);assert.match(r.stdout,/modification-mail.env does not exist yet/);
assert.equal(ls(path.join(FD,'modification-request-notify')),null);assert.equal(fs.readFileSync(path.join(STACK,'docker-compose.override.yml'),'utf8'),OVR);

// deploy without the owner's env file: function + helper written, env_file untouched, warns, checks pass, no e-mail
r=run([],'RESEND_API_KEY');assert.equal(r.status,0,r.stdout+r.stderr);
assert.ok(fs.readFileSync(path.join(FD,'modification-request-notify/index.ts')).equals(fs.readFileSync(FILES.IDX)));
assert.ok(fs.readFileSync(path.join(FD,'modification-request-notify/core.mjs')).equals(fs.readFileSync(FILES.CORE)));
assert.ok(fs.readFileSync(path.join(FD,'service-report-notify/core.mjs')).equals(fs.readFileSync(FILES.SHARED)));
assert.equal(ls(path.join(FD,'service-report-notify')).join(),'core.mjs','helper only, no index.ts');
assert.match(r.stdout,/WARN: .*modification-mail.env does not exist — skipped/);assert.match(r.stdout,/WARN: no provider configured/);
assert.match(r.stdout,/POST without a token → 401 ✓/);assert.match(r.stdout,/refused by the function itself ✓/);
assert.equal(fs.readFileSync(path.join(STACK,'docker-compose.override.yml'),'utf8'),OVR,'override untouched');
const bk1=r.stdout.match(/backup dir: (\S+)/)[1];assert.ok(fs.existsSync(path.join(bk1,'shared.written')));

// the owner made the file → added to env_file once (0600), Resend ready; running again changes nothing more
fs.writeFileSync(path.join(STACK,'modification-mail.env'),'MODIFICATION_MAIL_FROM=Swnw Dashboard <noreply@example.test>\n',{mode:0o644});
r=run([],'RESEND_API_KEY MODIFICATION_MAIL_FROM GMAIL_FROM GMAIL_CLIENT_ID');assert.equal(r.status,0,r.stdout+r.stderr);
assert.doesNotMatch(r.stdout+r.stderr,/noreply@example\.test/,'value never printed');assert.match(r.stdout,/has NAMES: MODIFICATION_MAIL_FROM/);
assert.match(r.stdout,/provider: Resend ready ✓/);assert.match(r.stdout,/shared mail helper .* already there \(same md5\)/);
assert.equal(fs.statSync(path.join(STACK,'modification-mail.env')).mode&0o777,0o600);
const ov2=fs.readFileSync(path.join(STACK,'docker-compose.override.yml'),'utf8');
assert.equal(ov2,'services:\n  functions:\n    image: supabase/edge-runtime\n    env_file:\n      - meetings-mail.env\n      - modification-mail.env\n  db:\n    image: postgres\n');
const bk2=r.stdout.match(/backup dir: (\S+)/)[1];
r=run([],'RESEND_API_KEY MODIFICATION_MAIL_FROM');assert.equal(r.status,0);assert.equal(fs.readFileSync(path.join(STACK,'docker-compose.override.yml'),'utf8'),ov2,'idempotent');

// a different helper on the server → STOP, nothing written
const fd2=fs.mkdtempSync(path.join(os.tmpdir(),'mrdeploy-fd-'));fs.mkdirSync(path.join(fd2,'main'));fs.mkdirSync(path.join(fd2,'service-report-notify'));
fs.writeFileSync(path.join(fd2,'main/index.ts'),'');fs.writeFileSync(path.join(fd2,'service-report-notify/core.mjs'),'// other version\n');
r=spawnSync('bash',[SH],{encoding:'utf8',env:Object.assign({},process.env,{PATH:BIN+':'+process.env.PATH,FUNCTIONS_DIR:fd2,STACK_DIR:STACK,SWNW_HOME:HOME,API:'https://api.test'})});
assert.notEqual(r.status,0);assert.match(r.stdout,/STOP: service-report-notify\/core.mjs on the server differs/);assert.equal(ls(path.join(fd2,'modification-request-notify')),null);

// rollback of the env_file deploy → override back to the original; rollback of the first deploy → function + helper removed
r=run(['--rollback',bk2]);assert.equal(r.status,0,r.stdout+r.stderr);assert.equal(fs.readFileSync(path.join(STACK,'docker-compose.override.yml'),'utf8'),OVR);
assert.ok(fs.existsSync(path.join(FD,'modification-request-notify/index.ts')),'previous version restored');
r=run(['--rollback',bk1]);assert.equal(r.status,0,r.stdout+r.stderr);
assert.equal(ls(path.join(FD,'modification-request-notify')),null);assert.equal(ls(path.join(FD,'service-report-notify')),null);
assert.ok(fs.existsSync(path.join(STACK,'modification-mail.env')),'the owner\'s file is kept');
assert.doesNotMatch(fs.readFileSync(path.join(T,'curl.log'),'utf8'),/resend\.com|gmail/,'no e-mail sent');
console.log('PASS modification-request-notify deploy script: embedded files = repo, no secret, fake-server inspect / deploy / env_file / idempotent / different helper refused / rollback');
