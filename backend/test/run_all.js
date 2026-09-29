// Runs every *.test.js suite and reports one combined result.
//
// Each suite is a self-contained script against a throwaway database, so they are run as separate
// processes: they share no state, and a suite that crashes cannot hide the others' results.
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');

const dir = __dirname;
const suites = fs.readdirSync(dir)
  .filter(f => f.endsWith('.test.js'))
  .sort();

let total = 0;
let failedSuites = 0;

for (const file of suites) {
  const res = spawnSync(process.execPath, [path.join(dir, file)], { encoding: 'utf8' });
  const out = `${res.stdout || ''}${res.stderr || ''}`;
  process.stdout.write(out.replace(/^/gm, '  '));

  const match = out.match(/(\d+)\/(\d+) passed/);
  if (res.status !== 0 || !match) {
    failedSuites++;
    continue;
  }
  total += Number(match[1]);
}

console.log(`\n${total} passed across ${suites.length - failedSuites}/${suites.length} suites`);
process.exit(failedSuites ? 1 : 0);
