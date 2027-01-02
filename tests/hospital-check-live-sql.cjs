// ci:fast
// The three live dry-runs of the hospital's check hold every migration and rollback of 20270104425000-505000 word for word, each is one transaction that ends in ROLLBACK, and no file changes the live psychology
// list, sends a refused implant to the patient, or deletes a meal (taken out on 2027-01-02).
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),root=path.resolve(__dirname,'..'),read=f=>fs.readFileSync(path.join(root,f),'utf8');
const cut=(x,w)=>{const a=x.indexOf('-- >>> '+w),b=x.indexOf('-- <<< '+w);assert(a>0&&b>a,w);return x.slice(a,b);},all=fs.readdirSync(path.join(root,'supabase/migrations')).filter(f=>f>='20270104425000_'&&f<'20270104510000_').sort();
const G={lab:['425','430','455','475'],ward:['425','435','440','445','450','460','465','495','505'],accounts:['425','470','480','485','490','500']};
assert.deepEqual([...new Set(Object.values(G).flat())].sort(),all.map(f=>f.slice(8,11)),'every file has its live dry-run');
for(const [k,own] of Object.entries(G)){const s=read('tests/hospital-check-'+k+'-live-rollback.sql');
 for(const n of own){const f=all.find(x=>x.startsWith('20270104'+n));assert(s.includes(cut(read('supabase/migrations/'+f),'body')),k+' '+f);assert(s.includes(cut(read('supabase/rollbacks/'+f.replace('.sql','.rollback.sql')),'rollback')),k+' back '+f);}
 assert.equal(s.match(/^begin;$/gm).length,1);assert.match(s,/\nrollback;\s*$/);assert.doesNotMatch(s,/^commit;/m);assert.doesNotMatch(s,/set_config\('session_replication_role/);}
for(const f of all){const s=cut(read('supabase/migrations/'+f),'body');assert.doesNotMatch(s,/psychology|psychcare/,f);assert.doesNotMatch(s,/رفضت الجهة/,f);assert.doesNotMatch(s.replace(/\$a\$[\s\S]*?\$a\$|\$b\$[\s\S]*?\$b\$/g,''),/delete from hospital\.meal_lines/,f);}
console.log('PASS the live dry-runs of the hospital check carry their files word for word.');
