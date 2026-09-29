// Tests for the zone "collected this month" figure.
//
// A month that collected nothing must not read as if it had collected every old debt that
// happened to be settled during it. Debt income is reported as settledDebtIncome on its own and
// is deliberately NOT folded into monthCollected. The debts themselves stay settled either way,
// so the open-debt total and the summary screen are unaffected by this rule.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_zone_collected_test_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const zonesRouter = require('../src/routes/zones');

const cases = [];
const testCase = (name, fn) => cases.push([name, fn]);

let server;
let adminToken;

const ZONE = 'test-zone';
const TABLES = [
  'receipt_payments', 'collector_settlements', 'collector_balances', 'client_operations',
  'reading_corrections', 'invoices', 'debts', 'debt_settlements', 'discounts', 'readings',
  'subscribers', 'pricing', 'users', 'zones',
];

function request(method, urlPath, payload, token) {
  return new Promise((resolve, reject) => {
    const data = JSON.stringify(payload === undefined ? {} : payload);
    const req = http.request(
      {
        host: '127.0.0.1', port: server.address().port, path: urlPath, method, agent: false,
        headers: {
          'Content-Type': 'application/json',
          'Content-Length': Buffer.byteLength(data),
          Authorization: `Bearer ${token || adminToken}`,
        },
      },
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

const get = (p) => request('GET', p).then(r => r.body);

const M = 9;
const Y = 2026;
const mq = String(M).padStart(2, '0');

function seed() {
  const db = getDb();
  for (const t of TABLES) { try { db.run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
  db.run("INSERT INTO zones (id, name) VALUES (1, 'test-zone')");
  db.run("INSERT INTO users (id, name, phone, role, password) VALUES (1, 'Admin', '0000', 'admin', 'x')");
  db.run("INSERT INTO users (id, name, phone, role, password) VALUES (2, 'Col', '1111', 'collector', 'x')");
  db.run("INSERT INTO subscribers (id, name, zone, ampere, is_active) VALUES (1, 'Sub', 'test-zone', '10A', 1)");
}

/** Adds an invoice for [month]/[year] via a reading, so the zone stats can see it. */
function addInvoice(id, subId, month, year, total, paid) {
  const db = getDb();
  const readingId = db.insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year)
     VALUES (?, 2, 0, 1, 1, ?, ?, ?)`, [subId, total, month, year]);
  return db.insert(
    `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status)
     VALUES (?, ?, ?, ?, ?, ?)`, [readingId, subId, total, paid, total - paid, paid >= total ? 'paid' : 'debt']);
}

/** Settles a debt in [month]/[year], which is what used to inflate the collected figure. */
function settleDebt(debtId, subId, amount, settledAt) {
  return getDb().insert(
    'INSERT INTO debt_settlements (debt_id, subscriber_id, amount, settled_at) VALUES (?, ?, ?, ?)',
    [debtId, subId, amount, settledAt]);
}

const setup = async () => {
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/zones', zonesRouter);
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

testCase('debt settled during a month is not counted as that month collecting it', async () => {
  seed();
  const db = getDb();
  const debtId = db.insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 500, 0, 3, 2026)`);
  db.run('UPDATE debts SET settled = 1 WHERE id = ?', [debtId]);
  // 66 settlements totalling 4946.19 in one month, the shape that produced the wrong figure.
  for (let i = 0; i < 66; i++) settleDebt(debtId, 1, 4946.19 / 66, `${Y}-${mq}-27 12:00:00`);

  const stats = await get(`/zones/stats?zone=${encodeURIComponent(ZONE)}&month=${M}&year=${Y}`);
  assert.strictEqual(stats.monthCollected, 0, 'no invoice was collected, so nothing was collected');
  assert.ok(Math.abs(stats.settledDebtIncome - 4946.19) < 0.01, 'the debt income is still reported, on its own');
  assert.strictEqual(Number(stats.settledDebtIncome).toFixed(2), '4946.19');
});

testCase('invoice money collected this month is still counted', async () => {
  seed();
  addInvoice(1, 1, M, Y, 300, 300);
  addInvoice(2, 1, M, Y, 200, 100); // partly paid
  const stats = await get(`/zones/stats?zone=${encodeURIComponent(ZONE)}&month=${M}&year=${Y}`);
  assert.strictEqual(stats.monthCollected, 400, '300 fully paid + 100 part paid');
  assert.strictEqual(stats.monthTotal, 500);
  assert.strictEqual(stats.settledDebtIncome, 0);
});

testCase('invoice money and debt settled in the same month do not add up into one figure', async () => {
  seed();
  addInvoice(1, 1, M, Y, 1000, 1000);
  const db = getDb();
  const debtId = db.insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 777, 1, 3, 2026)`);
  settleDebt(debtId, 1, 777, `${Y}-${mq}-28 09:00:00`);

  const stats = await get(`/zones/stats?zone=${encodeURIComponent(ZONE)}&month=${M}&year=${Y}`);
  assert.strictEqual(stats.monthCollected, 1000, 'only this month invoice money');
  assert.strictEqual(stats.settledDebtIncome, 777, 'debt income is separate');
  assert.notStrictEqual(stats.monthCollected, 1777, 'they must never be summed into one number');
});

testCase('the previous month is measured the same way, so the two figures are comparable', async () => {
  seed();
  addInvoice(1, 1, 8, Y, 500, 500);          // previous month, collected
  addInvoice(2, 1, M, Y, 100, 100);          // this month, collected
  const db = getDb();
  // debt settled in the previous month must not inflate the previous month either
  const debtId = db.insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 300, 1, 5, 2026)`);
  settleDebt(debtId, 1, 300, `${Y}-08-20 10:00:00`);

  const stats = await get(`/zones/stats?zone=${encodeURIComponent(ZONE)}&month=${M}&year=${Y}`);
  assert.strictEqual(stats.lastMonthCollected, 500, 'previous month counts its own invoices only');
  assert.strictEqual(stats.monthCollected, 100);
});

testCase('open debt is unchanged by this rule', async () => {
  seed();
  const db = getDb();
  const paidDebt = db.insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 600, 1, 3, 2026)`);
  db.run(`INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 1200, 0, 3, 2026)`);
  settleDebt(paidDebt, 1, 600, `${Y}-${mq}-27 12:00:00`);

  const stats = await get(`/zones/stats?zone=${encodeURIComponent(ZONE)}&month=${M}&year=${Y}`);
  assert.strictEqual(stats.openDebt, 1200, 'a settled debt is not open, regardless of the month it was settled in');
});

testCase('the dashboard endpoint applies the same rule as the stats endpoint', async () => {
  seed();
  const db = getDb();
  const debtId = db.insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 900, 1, 3, 2026)`);
  settleDebt(debtId, 1, 900, `${Y}-${mq}-27 12:00:00`);

  const stats = await get(`/zones/dashboard/stats?zone=${encodeURIComponent(ZONE)}&month=${M}&year=${Y}`);
  assert.strictEqual(stats.monthCollected, 0, 'the dashboard must not read as if the debt was collected');
  assert.strictEqual(stats.settledDebtIncome, 900, 'debt income is still available');
  assert.strictEqual(stats.openDebt, 0);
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
