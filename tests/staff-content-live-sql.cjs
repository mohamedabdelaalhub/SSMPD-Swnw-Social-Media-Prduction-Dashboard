// ci:fast
// The two live dry-runs of the staff and publishing files hold every migration and rollback word for word, are one transaction that ends in ROLLBACK, and the
// list before applying only reads.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),root=path.resolve(__dirname,'..'),read=f=>fs.readFileSync(path.join(root,f),'utf8');
const cut=(x,w)=>{const a=x.indexOf('-- >>> '+w),b=x.indexOf('-- <<< '+w);assert(a>0&&b>a,w);return x.slice(a,b);},find=(d,n)=>read(d+'/'+fs.readdirSync(path.join(root,d)).find(f=>f.startsWith(n)));
for(const [file,own,also] of [['staff-check-fixes',['400','402','404','406','408','410'],[]],['publish-tasks-check-fixes',['412','414','416','418','420'],['400']]]){
 const s=read('tests/'+file+'-live-rollback.sql');
 for(const n of own.concat(also))assert(s.includes(cut(find('supabase/migrations','20270104'+n),'body')),file+' '+n+' body');
 for(const n of own)assert(s.includes(cut(find('supabase/rollbacks','20270104'+n),'rollback')),file+' '+n+' rollback');
 assert.equal(s.match(/^begin;$/gm).length,1);assert.match(s,/\nrollback;\s*$/);assert.doesNotMatch(s,/^commit;/m);assert.doesNotMatch(s,/set_config\('session_replication_role/);
}
const l=read('tests/staff-content-before-apply-lists.sql');assert.match(l,/^begin transaction read only;$/m);assert.match(l,/\nrollback;\s*$/);assert.doesNotMatch(l.replace(/--.*$/gm,'').replace(/'[^']*'/g,''),/\b(insert|update|delete|name|full_name|title)\b/i);
console.log('PASS the live dry-runs carry the files word for word; the list reads only.');
