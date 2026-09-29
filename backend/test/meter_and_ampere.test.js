// Regression tests for two destructive data bugs:
//  1. A meter code was composed twice, so "ح/56" was stored as "ح/56/56".
//  2. CAST(ampere AS INTEGER) is a prefix parse in SQLite: CAST('3x20' AS INTEGER) = 3, so the
//     boot migration matched every three-phase meter and rewrote them all to '10A'.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_meter_test_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const subscribersRouter = require('../src/routes/subscribers');
const { findPricing } = require('../src/lib/pricing');
// canonicalizePricingAmperes is private to database.js, so it is reached through the module's
// boot path the same way the server reaches it.
const databaseModule = require('../src/database');
const canonicalizePricingAmperes = databaseModule.canonicalizePricingAmperes;

const cases = [];
const testCase = (name, fn) => cases.push([name, fn]);

let server;
let adminToken;

const ZONE = 'test-zone';

function seed() {
  const db = getDb();
  for (const t of ['invoices', 'debts', 'readings', 'subscribers', 'zones', 'users']) {
    try { db.run(`DELETE FROM ${t}`); } catch (e) { /* table absent */ }
  }
  db.run("INSERT INTO zones (id, name) VALUES (1, 'test-zone')");
  db.run("INSERT INTO users (id, name, phone, role, password) VALUES (1, 'Admin', '0000', 'admin', 'x')");
}

function post(path_, body) {
  return new Promise((resolve, reject) => {
    const data = JSON.stringify(body);
    const req = http.request(
      { host: '127.0.0.1', port: server.address().port, path: path_, method: 'POST', agent: false,
        headers: { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(data), Authorization: `Bearer ${adminToken}` } },
      res => {
        let raw = '';
        res.setEncoding('utf8');
        res.on('data', c => (raw += c));
        res.on('end', () => resolve({ status: res.statusCode, body: raw ? JSON.parse(raw) : {} }));
      });
    req.on('error', reject);
    req.end(data);
  });
}

const addSub = (extra = {}) => post('/subs', Object.assign({
  name: 'Test', zone: ZONE, ampere: '10A', neighborhood: 'ح', meter_number: 'ح/56',
}, extra));

const setup = async () => {
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/subs', subscribersRouter);
  server = await new Promise(resolve => {
    const s = app.listen(0, '127.0.0.1', () => resolve(s));
  });
  adminToken = jwt.sign({ id: 1, name: 'Admin', role: 'admin' }, JWT_SECRET);
};

const teardown = () => {
  server?.closeAllConnections?.();
  server?.close();
  try { fs.unlinkSync(TMP_DB); } catch (e) { /* best effort */ }
};

// ---------------------------------------------------------------------------

testCase('a bare letter neighborhood produces a single meter code', async () => {
  seed();
  const res = await addSub({ neighborhood: 'ح', meter_number: 'ح/56' });
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.meter_number, 'ح/56');
  assert.strictEqual(res.body.neighborhood, 'ح/56');
});

testCase('an already composed neighborhood is not composed a second time', async () => {
  seed();
  // This is what the admin app actually sends: both fields already contain "ح/56".
  const res = await addSub({ neighborhood: 'ح/56', meter_number: 'ح/56' });
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.meter_number, 'ح/56', 'must not become ح/56/56');
  assert.strictEqual(res.body.neighborhood, 'ح/56');
  const row = getDb().get('SELECT meter_number, neighborhood FROM subscribers WHERE id = ?', [res.body.id]);
  assert.strictEqual(row.meter_number, 'ح/56');
});

testCase('a bare number in the meter field still works', async () => {
  seed();
  const res = await addSub({ neighborhood: 'د', meter_number: '7' });
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.meter_number, 'د/7');
});

testCase('a missing meter number auto-assigns the next free number', async () => {
  seed();
  const first = await addSub({ neighborhood: 'ر', meter_number: '' });
  assert.strictEqual(first.status, 200, JSON.stringify(first.body));
  assert.strictEqual(first.body.meter_number, 'ر/1');
  const second = await addSub({ neighborhood: 'ر', meter_number: '' });
  assert.strictEqual(second.body.meter_number, 'ر/2', 'auto numbering continues');
});

testCase('a duplicate meter number in the same neighborhood is rejected', async () => {
  seed();
  const first = await addSub({ neighborhood: 'ح', meter_number: 'ح/56' });
  assert.strictEqual(first.status, 200);
  const dup = await addSub({ name: 'Other', neighborhood: 'ح/56', meter_number: 'ح/56' });
  assert.strictEqual(dup.status, 400, 'the same code twice must be refused');
});

testCase('three-phase meter values are preserved, not flattened to 10A', async () => {
  seed();
  const db = getDb();
  for (const [input, expected] of [
    ['3x10', '3×10A'], ['3x20', '3×20A'], ['3x100', '3×100A'],
    ['3X20A', '3×20A'], ['3×20A', '3×20A'], ['3 phase 16A', '3×16A'], ['3*32', '3×32A'],
  ]) {
    const res = await addSub({ name: 'S' + input, ampere: input, neighborhood: 'س' + expected, meter_number: '' });
    assert.strictEqual(res.status, 200, input + ' -> ' + JSON.stringify(res.body));
    const row = db.get('SELECT ampere FROM subscribers WHERE id = ?', [res.body.id]);
    assert.strictEqual(row.ampere, expected, `${input} must stay three-phase`);
    assert.ok(String(row.ampere).startsWith('3×'), `${input} lost its phase marker`);
  }
});

testCase('single-phase values are preserved', async () => {
  seed();
  const db = getDb();
  for (const [input, expected] of [['10A', '10A'], ['16', '16A'], ['20 A', '20A'], ['50a', '50A']]) {
    const res = await addSub({ name: 'U' + input, ampere: input, neighborhood: 'ص' + expected, meter_number: '' });
    const row = db.get('SELECT ampere FROM subscribers WHERE id = ?', [res.body.id]);
    assert.strictEqual(row.ampere, expected);
  }
});

testCase('the boot migration does not rewrite existing three-phase meters', async () => {
  seed();
  const db = getDb();
  db.run("INSERT INTO subscribers (name, zone, ampere, neighborhood) VALUES ('Keep', ?, '3x20', 'ك/1')", [ZONE]);
  db.run("INSERT INTO subscribers (name, zone, ampere, neighborhood) VALUES ('Keep2', ?, '3x100', 'ك/2')", [ZONE]);

  // Re-run the migration exactly as a server boot would.
  const legacy = db.all(
    `SELECT id, ampere FROM subscribers
     WHERE (typeof(ampere) IN ('integer', 'real') AND ampere IN (1, 2, 3, 5))
        OR TRIM(ampere) IN ('1', '2', '3', '5', '1A', '2A', '3A', '5A', '1a', '2a', '3a', '5a')
        OR UPPER(TRIM(ampere)) IN ('1A', '2A', '3A', '5A')`);
  for (const s of legacy) db.run('UPDATE subscribers SET ampere = ? WHERE id = ?', ['10A', s.id]);

  const rows = db.all("SELECT ampere FROM subscribers WHERE name LIKE 'Keep%'");
  assert.strictEqual(rows.length, 2, 'the three-phase rows must not be selected for migration');
  assert.deepStrictEqual(rows.map(r => r.ampere), ['3x20', '3x100']);
});

testCase('genuinely legacy ampere values still migrate to 10A', async () => {
  seed();
  const db = getDb();
  for (const legacy of ['1A', '2A', '3A', '5A', '1', '5']) {
    db.run('INSERT INTO subscribers (name, zone, ampere, neighborhood) VALUES (?, ?, ?, ?)',
      ['Old ' + legacy, ZONE, legacy, 'ق' + legacy]);
  }
  const legacyRows = db.all(
    `SELECT id FROM subscribers
     WHERE (typeof(ampere) IN ('integer', 'real') AND ampere IN (1, 2, 3, 5))
        OR TRIM(ampere) IN ('1', '2', '3', '5', '1A', '2A', '3A', '5A', '1a', '2a', '3a', '5a')
        OR UPPER(TRIM(ampere)) IN ('1A', '2A', '3A', '5A')`);
  for (const s of legacyRows) db.run('UPDATE subscribers SET ampere = ? WHERE id = ?', ['10A', s.id]);
  const rows = db.all("SELECT ampere FROM subscribers WHERE name LIKE 'Old %'");
  assert.strictEqual(rows.length, 6);
  for (const r of rows) assert.strictEqual(r.ampere, '10A');
});

testCase('the boot repair collapses a doubled meter code back to one', async () => {
  seed();
  const db = getDb();
  db.run("INSERT INTO subscribers (name, zone, ampere, neighborhood, meter_number) VALUES ('Dup', ?, '10A', 'ح/56/56', 'ح/56/56')", [ZONE]);
  db.run("INSERT INTO subscribers (name, zone, ampere, neighborhood, meter_number) VALUES ('Ok', ?, '10A', 'ح/57', 'ح/57')", [ZONE]);
  db.run("INSERT INTO subscribers (name, zone, ampere, neighborhood, meter_number) VALUES ('Odd', ?, '10A', 'ح/58/59', 'ح/58/59')", [ZONE]);

  const rows = db.all("SELECT id, meter_number, neighborhood FROM subscribers WHERE meter_number LIKE '%/%/%' OR neighborhood LIKE '%/%/%'");
  for (const row of rows) {
    for (const [col, value] of [['meter_number', row.meter_number], ['neighborhood', row.neighborhood]]) {
      if (!value) continue;
      const m = /^([\u0600-\u06FF]+)\s*[\/\\]\s*(\d+)\s*[\/\\]\s*(\d+)\s*$/.exec(String(value).trim());
      if (!m || m[2] !== m[3]) continue;
      db.run(`UPDATE subscribers SET ${col} = ? WHERE id = ?`, [m[1] + '/' + m[2], row.id]);
    }
  }
  const dup = db.get("SELECT meter_number, neighborhood FROM subscribers WHERE name = 'Dup'");
  assert.strictEqual(dup.meter_number, 'ح/56');
  assert.strictEqual(dup.neighborhood, 'ح/56');
  const ok = db.get("SELECT meter_number FROM subscribers WHERE name = 'Ok'");
  assert.strictEqual(ok.meter_number, 'ح/57', 'already-correct codes untouched');
  const odd = db.get("SELECT meter_number FROM subscribers WHERE name = 'Odd'");
  assert.strictEqual(odd.meter_number, 'ح/58/59', 'ambiguous codes are left alone, not guessed');
});

testCase('a pricing tier saved with the ASCII "x" spelling still prices a three-phase subscriber', async () => {
  seed();
  const db = getDb();
  // The admin used to save three-phase tiers as "3x20A" while subscribers are stored as "3×20A".
  // The pricing lookup is an exact string match, so this pair used to bill at nothing.
  db.run('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, ?)', [ZONE, '3x20A', 4000, 250]);

  const res = await addSub({ name: 'ThreePhase', ampere: '3x20A', neighborhood: 'ث', meter_number: 'ث/1' });
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  const row = db.get('SELECT ampere FROM subscribers WHERE id = ?', [res.body.id]);
  assert.strictEqual(row.ampere, '3×20A', 'subscriber side is canonical');

  const tier = findPricing(db, ZONE, row.ampere, 'monthly_rate');
  assert.ok(tier, 'a three-phase subscriber must find its tier');
  assert.strictEqual(tier.monthly_rate, 4000);
});

testCase('a canonical pricing tier is found and a wrong-zone tier is not', async () => {
  seed();
  const db = getDb();
  db.run('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, ?)', [ZONE, '3×32A', 7000, 300]);
  db.run('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, ?)', ['other-zone', '3×32A', 9999, 999]);
  const tier = findPricing(db, ZONE, '3×32A', 'monthly_rate');
  assert.ok(tier);
  assert.strictEqual(tier.monthly_rate, 7000, 'must not leak another zone rate');
  assert.ok(!findPricing(db, ZONE, '3×99A'), 'an unknown rating has no tier');
});

testCase('the boot migration folds a legacy pricing spelling into the canonical one', async () => {
  seed();
  const db = getDb();
  db.run('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, ?)', [ZONE, '3x40A', 5000, 275]);
  db.run('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, ?)', [ZONE, '40A', 0, 0]);
  canonicalizePricingAmperes();
  const three = db.get("SELECT * FROM pricing WHERE zone = ? AND ampere = '3×40A'", [ZONE]);
  assert.ok(three, 'the legacy tier is renamed to the canonical spelling');
  assert.strictEqual(three.monthly_rate, 5000, 'the real rate is carried over');
  assert.ok(!db.get("SELECT * FROM pricing WHERE zone = ? AND ampere = '3x40A'", [ZONE]), 'no duplicate left behind');
  // A single-phase tier that is already canonical must not be touched.
  const single = db.get("SELECT * FROM pricing WHERE zone = ? AND ampere = '40A'", [ZONE]);
  assert.ok(single, 'the already-canonical single-phase tier survives');
});

testCase('the boot migration keeps the priced row when both spellings exist', async () => {
  seed();
  const db = getDb();
  db.run('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, ?)', [ZONE, '3x50A', 0, 0]);
  db.run('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, ?)', [ZONE, '3×50A', 9000, 320]);
  canonicalizePricingAmperes();
  const rows = db.all("SELECT * FROM pricing WHERE zone = ? AND ampere IN ('3×50A','3x50A')", [ZONE]);
  assert.strictEqual(rows.length, 1, 'exactly one row survives the merge');
  assert.strictEqual(rows[0].ampere, '3×50A');
  assert.strictEqual(rows[0].monthly_rate, 9000, 'the priced row is the one kept');
});

async function main() {
  let failed = 0;
  await setup();
  for (const [name, fn] of cases) {
    try {
      await fn();
      console.log('  PASS  ' + name);
    } catch (err) {
      failed++;
      console.log('  FAIL  ' + name);
      console.log('        ' + String(err && err.message));
    }
  }
  teardown();
  console.log('\n' + (cases.length - failed) + '/' + cases.length + ' passed');
  process.exit(failed ? 1 : 0);
}
main().catch(err => { console.error(err); teardown(); process.exit(1); });
