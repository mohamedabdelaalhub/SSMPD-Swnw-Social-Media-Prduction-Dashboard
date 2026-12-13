// Inline shared head/icons into the static mock pages: src/*.html -> ./*.html
const fs = require('fs'), path = require('path'), d = __dirname;
const head = fs.readFileSync(path.join(d, '_head.txt'), 'utf8'), icons = fs.readFileSync(path.join(d, '_icons.txt'), 'utf8');
for (const f of fs.readdirSync(path.join(d, 'src'))) fs.writeFileSync(path.join(d, f), fs.readFileSync(path.join(d, 'src', f), 'utf8').replace('@@HEAD@@', head).replace('@@ICONS@@', icons));
