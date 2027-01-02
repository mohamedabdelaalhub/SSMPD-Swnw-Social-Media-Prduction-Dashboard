// ci:fast
// The readers of a receipt taken before its service is posted: each live dry-run carries its migration and its way back word for word and ends in rollback; every changed line goes back exactly.
const fs=require('fs'),assert=require('node:assert/strict'),rd=p=>fs.readFileSync(p,'utf8');
const part=(s,k,f)=>{const a=s.split(`-- >>> ${k} >>>\n`);assert.equal(a.length,2,f+' '+k);return a[1].split(`\n-- <<< ${k} <<<`)[0];};
const pairs=s=>[...s.matchAll(/\('([a-z_.]+\([a-z,]*\))', \$q\$([\s\S]*?)\$q\$,\n {5}\$q\$([\s\S]*?)\$q\$\)/g)].map(m=>[m[1],m[2],m[3]]);
let n=0;for(const t of fs.readdirSync('tests').filter(x=>/^prepaid-readers.*-live-rollback\.sql$/.test(x))){const live=rd('tests/'+t),N=live.match(/^-- LIVE dry-run of (\d{14}_[a-z_]+):/)[1];
 const mig=rd(`supabase/migrations/${N}.sql`),back=rd(`supabase/rollbacks/${N}.rollback.sql`);
 assert.equal(part(live,'body',t),part(mig,'body',N));assert.equal(part(live,'rollback',t),part(back,'rollback',N));assert.match(live.trim(),/\nrollback;$/);assert.match(live,/\nbegin;\n/);assert.ok(!/\ncommit;/.test(live),t);
 const a=pairs(part(mig,'body',N)),b=pairs(part(back,'rollback',N));assert.ok(a.length);assert.deepEqual(b.reverse(),a.map(([f,x,y])=>[f,y,x]),N+' goes back line for line');
 assert.match(part(mig,'body',N),/ro_wall_attach\(\)/);assert.ok(!/insert into clinic|update clinic|delete from clinic/.test(part(mig,'body',N)),N+' posts nothing and changes no row');n++;}
const list=part(rd('supabase/migrations/20270104600000_prepaid_receipt_readers.sql'),'body','list');
assert.match(list,/where a\.payment_id is not null\n  union all\n/,'directly');assert.match(list,/from clinic_reception\.credit_uses u join clinic_reception\.allocations a on a\.id = u\.allocation_id/,'through the credit');assert.match(list,/revoke all on clinic_reception\.receipt_pays from public, anon, authenticated;/);
// the second file's dry-run carries the first while the server does not have it, word for word
assert.equal(rd('tests/prepaid-readers-more-live-rollback.sql').split('$file$')[1].trimEnd(),list.trimEnd());
console.log(`PASS prepaid receipt readers: ${n} migrations, dry-runs and ways back match.`);
