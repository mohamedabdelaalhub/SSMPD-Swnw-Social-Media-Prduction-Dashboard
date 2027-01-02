// ci:fast
// The reception money repairs of the full check: each live dry-run carries its migration and its way back word for word and ends in rollback; every changed line is put back exactly.
const fs=require('fs'),assert=require('node:assert/strict'),rd=p=>fs.readFileSync(p,'utf8');
const part=(s,k,f)=>{const a=s.split(`-- >>> ${k} >>>\n`);assert.equal(a.length,2,f+' '+k);return a[1].split(`\n-- <<< ${k} <<<`)[0];};
const pairs=s=>[...s.matchAll(/\('([a-z_.]+\([a-z,]*\))', \$q\$([\s\S]*?)\$q\$,\s+\$q\$([\s\S]*?)\$q\$\)/g)].map(m=>[m[1],m[2],m[3]]);
let n=0;for(const t of fs.readdirSync('tests').filter(x=>/^desk-fix-.*-live-rollback\.sql$/.test(x))){const live=rd('tests/'+t),N=(live.match(/^-- LIVE dry-run of (\d{14}_[a-z_]+):/)||[])[1];if(!N)continue;
 const mig=rd(`supabase/migrations/${N}.sql`),back=rd(`supabase/rollbacks/${N}.rollback.sql`);
 assert.equal(part(live,'body',t),part(mig,'body',N));assert.equal(part(live,'rollback',t),part(back,'rollback',N));assert.match(live.trim(),/\nrollback;$/);assert.match(live,/\nbegin;\n/);assert.ok(!/\ncommit;/.test(live),t);
 const a=pairs(part(mig,'body',N)),b=pairs(part(back,'rollback',N));assert.deepEqual(b.reverse(),a.map(([f,x,y])=>[f,y,x]),N+' goes back line for line');for(const [f,x,y] of a)assert.ok(x&&y&&x!==y,f);n++;}
// the waiting-money test carries the file it needs while the server does not have it, word for word
{const M=rd('supabase/migrations/20270104303000_external_extra_at_arrival.sql'),L=rd('tests/desk-fix-waiting-money-live-rollback.sql');assert.equal(L.split('$file$')[1].trimEnd(),part(M,'body','303000').trimEnd());}
assert.ok(n>=1);console.log(`PASS reception money repairs: ${n} migrations, dry-runs and ways back match.`);
