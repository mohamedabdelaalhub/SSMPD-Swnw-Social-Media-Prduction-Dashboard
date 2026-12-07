const {spawnSync}=require('node:child_process');
const run=spawnSync('python3',['-m','unittest','discover','-s','tests','-p','test_digital_team_*.py'],{encoding:'utf8',timeout:150000});  // ~15s alone; 30s was too tight with 4 test files at a time (scripts/run-tests.mjs, 2026-12-07); the runner's own cap is 180s
process.stdout.write(run.stdout||'');process.stderr.write(run.stderr||'');
if(run.error)console.error(run.error.message);
process.exit(run.status===0?0:1);
