// questions-db.cjs (the real migrations of «طلب تعديل» and «أسئلة الدعم الفني») plus the REAL branch functions on three invented branches, the read-only supervisor's change to three
// of the functions, and every later migration of these screens up to but not including 20261229710000. people([[n, role, branches…]]) adds invented accounts; pick(n, branch) = the top-bar picker.
// ids: other ids for the three (the page knows Zamzam's colours by its id). entity: true = branch_settings also needs entity_id, as in the draft of the entity level: whoever adds a branch must give it.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{open,mig,U}=require('./questions-db.cjs');
const R=f=>fs.readFileSync(path.resolve(__dirname,'..','..','supabase/migrations',f+'.sql'),'utf8'),cut=(f,re)=>{const m=R(f).match(re);assert(m,f+' '+re);return m[0];};
const A='0a000000-0000-4000-8000-00000000000a',B='0b000000-0000-4000-8000-00000000000b',G='0c000000-0000-4000-8000-00000000000c',NAMES={[A]:'سونو',[B]:'زمزم',[G]:'إدارة المجموعة'};
const LATER=['20261226120000_questions_decisions','20261226130000_item_people','20261227120000_claude_ask_push','20261227180000_claude_push_hours','20261227200000_support_questions_name','20261229600000_support_typing'];
async function openBranches({entity=false,names=NAMES,ids=[A,B,G]}={}){
 const D=await open(),{db,q,one,as}=D,base='20261204230000_branches_foundation',speed='20261224070000_branch_check_speed',wall='20261218610000_system_supervisor';
 await db.exec(`create schema clinic_finance;create function public.is_supervisor() returns boolean language sql stable security definer as $$select public.ro_is_sup_user()$$;create function clinic_finance.allowed(t text) returns boolean language sql as $$select false$$;
  create table public.inventory_branches(id uuid primary key default gen_random_uuid(),name text not null unique,active boolean not null default true);
  ${cut(base,/create table public\.branch_settings \([\s\S]*?\n\);\ncreate unique index[^\n]*\ncreate unique index[^\n]*/)}
  ${cut(base,/create view clinic_finance\.branch_list as[\s\S]*?;/)}
  ${cut(base,/create table public\.admin_branches [^\n]*\ncreate table public\.admin_active_branch [^\n]*/)}
  ${cut(base,/create function public\.default_branch_id\(\)[\s\S]*?\$\$;/)}
  ${cut('20261210120000_branch_visibility',/create or replace function public\.sees_all_branches\(\)[\s\S]*?\$\$;/)}
  ${['my_branch_ids','active_branch_id','branch_read_ids'].map(f=>cut(speed,new RegExp(`create or replace function public\\.${f}\\(\\)[\\s\\S]*?\\$fn\\$;`))).join('\n')}
  ${['can_see_branch','write_branch_id','branches_context','set_active_branch'].map(f=>cut(base,new RegExp(`create function public\\.${f}\\([\\s\\S]*?\\$\\$;`))).join('\n')}
  ${cut(wall,/create function modreq\.can_read_all\(\)[\s\S]*?end \$\$;/)}`);
 for(const [i,id] of ids.entries()){await q('insert into public.inventory_branches(id,name) values($1,$2)',[id,names[[A,B,G][i]]]);await q('insert into public.branch_settings(branch_id,kind,doc_prefix,is_default,sort) values($1,$2,$3,$4,$5)',[id,i===2?'group_office':'branch',['AA','BB','CC'][i],i===0,i+1]);}
 if(entity)await db.exec(`create table public.org_entities(id uuid primary key default gen_random_uuid(),name_ar text);alter table public.branch_settings add entity_id uuid references public.org_entities(id);
  do $$declare r record;e uuid;begin for r in select branch_id from public.branch_settings loop insert into public.org_entities(name_ar) values('كيان') returning id into e;update public.branch_settings set entity_id=e where branch_id=r.branch_id;end loop;end$$;alter table public.branch_settings alter entity_id set not null;`);
 for(const m of LATER)await db.exec(mig(m));
 const people=async l=>{for(const [n,role,name,...b] of l){await q('insert into public.admins(id,user_id,email,name,role) values($1,$1,$2,$3,$4)',[U(n),n+'@invalid.test',name,role]);for(const x of b)await q('insert into public.admin_branches values($1,$2)',[U(n),x]);}};
 const pick=(n,b)=>as(n,'select public.set_active_branch($1)',[b]);
 return{...D,people,pick,A,B,G};}
module.exports={openBranches,mig,U,A,B,G};
