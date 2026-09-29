// Tests for the annual-report income figures shown on the ملخص and الخلاصة screens.
//
// Settling an old debt in a month does not make that month income. When the settlement was added to
// income it inflated إجمالي الدخل, and because net is income minus expenses it also quietly
// shrank المصاريف by the same amount. Now the settlement is excluded from the totals: income reads
// as what was actually earned in the month, and net is the full expenses. The settlement is still
// reported on its own as debt_settlement_income and the debts stay settled.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_summary_income_test_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const annualReportRouter = require('../src/routes/annual_report');

const cases = [];
const testCase = (name, fn) => cases.push([name, fn]);

let server;
let adminToken;

const ZONE = 'test-zone';
const TABLES = [
  'receipt_payments', 'collector_settlements', 'collector_balances', 'client_operations',
  'reading_corrections', 'discounts', 'invoices', 'debts', 'debt_settlements', 'annual_entries',
  'general_expenses', 'general_expense_categories', 'generator_maintenance', 'oil_changes',
  'fuel_entries', 'generators', 'readings', 'annual_subscriber_payments', 'annual_subscribers',
  'subscribers', 'pricing', 'users', 'zones',
];

function request(method, urlPath, token) {
  return new Promise((resolve, reject) => {
    const req = http.request(
      {
        host: '127.0.0.1', port: server.address().port, path: urlPath, method, agent: false,
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token || adminToken}` },
      },
      res => {
        let raw = '';
        res.setEncoding('utf8');
        res.on('data', c => (raw += c));
        res.on('end', () => resolve({ status: res.statusCode, body: raw ? JSON.parse(raw) : {} }));
      });
    req.on('error', reject);
    req.end();
  });
}

const M = 9;
const Y = 2026;
const mq = String(M).padStart(2, '0');

function seed() {
  const db = getDb();
  for (const t of TABLES) { try { db.run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
  db.run("INSERT INTO zones (id, name) VALUES (1, ?)", [ZONE]);
  db.run("INSERT INTO users (id, name, phone, role, password) VALUES (1, 'Admin', '0000', 'admin', 'x')");
  db.run("INSERT INTO users (id, name, phone, role, password) VALUES (2, 'Col', '1111', 'collector', 'x')");
  db.run("INSERT INTO subscribers (id, name, zone, zone_id, ampere, is_active) VALUES (1, 'Sub', ?, 1, '10A', 1)", [ZONE]);
}

const monthAt = async (m) => {
  const res = await request('GET', `/annual-report/${encodeURIComponent(ZONE)}/${Y}?month=${m}`);
  assert.strictEqual(res.status, 200, 'annual report responds');
  return res.body.months.find(x => x.month === m);
};
const month = () => monthAt(M);

const totals = async () => (await request('GET', `/annual-report/${encodeURIComponent(ZONE)}/${Y}`)).body.totals;

/** Records a general expense, which needs a category row. */
function addGeneralExpense(amount, date) {
  const db = getDb();
  let cat = db.get('SELECT id FROM general_expense_categories LIMIT 1');
  if (!cat) cat = { id: db.insert('INSERT INTO general_expense_categories (zone_id, name) VALUES (1, ?)', ['عام']) };
  return db.insert('INSERT INTO general_expenses (zone_id, category_id, amount, date) VALUES (1, ?, ?, ?)', [cat.id, amount, date]);
}

/** Settles a debt dated in an earlier month, which is what inflated the month it was settled. */
function settleOldDebt(debtId, amount, settledAt) {
  const db = getDb();
  db.run('UPDATE debts SET settled = 1 WHERE id = ?', [debtId]);
  return db.insert(
    'INSERT INTO debt_settlements (debt_id, subscriber_id, amount, settled_at) VALUES (?, 1, ?, ?)',
    [debtId, amount, settledAt]);
}

const setup = async () => {
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/annual-report', annualReportRouter);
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

testCase('a month that settled an old debt reports no income', async () => {
  seed();
  const debtId = getDb().insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 4946.19, 0, 3, 2026)`);
  // The exact shape that produced the wrong figure: 66 settlements totalling 4946.19 in one month.
  for (let i = 0; i < 66; i++) settleOldDebt(debtId, 4946.19 / 66, `${Y}-${mq}-27 12:00:00`);

  const m = await month();
  assert.strictEqual(m.total_income, 0, 'إجمالي الدخل must be 0, not the settled debt');
  assert.strictEqual(m.invoice_income, 0);
  assert.ok(Math.abs(m.debt_settlement_income - 4946.19) < 0.01, 'the settlement is still reported on its own');
});

testCase('the net is the full expenses, not the expenses minus the settled debt', async () => {
  seed();
  addGeneralExpense(94723.22, `${Y}-${mq}-10`);
  const debtId = getDb().insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 4946.19, 0, 3, 2026)`);
  settleOldDebt(debtId, 4946.19, `${Y}-${mq}-27 12:00:00`);

  const m = await month();
  assert.strictEqual(m.total_income, 0);
  assert.ok(Math.abs(m.total_expenses - 94723.22) < 0.01, 'expenses are untouched');
  assert.ok(Math.abs(m.net - -94723.22) < 0.01, 'الصافي is the whole expense, nothing deducted');
  assert.notStrictEqual(Math.round(m.net), -89777.03, 'must not be the expenses reduced by 4946.19');
});

testCase('a zone that never settled a debt behaves identically', async () => {
  seed();
  addGeneralExpense(94723.22, `${Y}-${mq}-10`);
  const m = await month();
  assert.strictEqual(m.total_income, 0);
  assert.ok(Math.abs(m.net - -94723.22) < 0.01,
    'with or without a settlement, the net is the same full expense');
});

testCase('invoice money really collected in the month is still income', async () => {
  seed();
  addGeneralExpense(2000, `${Y}-${mq}-10`);
  const db = getDb();
  const readingId = db.insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year)
     VALUES (1, 2, 0, 1, 1, 3000, ?, ?)`, [M, Y]);
  db.insert(
    `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status) VALUES (?, 1, 3000, 3000, 0, 'paid')`,
    [readingId]);

  const m = await month();
  assert.strictEqual(m.total_income, 3000, 'this month invoice money is income');
  assert.ok(Math.abs(m.net - 1000) < 0.01, 'net is income minus expenses');
});

testCase('a settlement in a later month does not touch an earlier month either', async () => {
  seed();
  addGeneralExpense(5000, `${Y}-08-10`);
  const debtId = getDb().insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 300, 0, 5, 2026)`);
  settleOldDebt(debtId, 300, `${Y}-${mq}-27 12:00:00`);

  const m = await monthAt(8);
  assert.strictEqual(m.total_income, 0, 'August earned nothing and settled nothing');
  assert.ok(Math.abs(m.net - -5000) < 0.01, 'August net is its full expenses');
  const sept = await month();
  assert.strictEqual(sept.total_income, 0, 'and the settling month is unaffected too');
});

testCase('the year totals use the same rule as the months', async () => {
  seed();
  addGeneralExpense(1000, `${Y}-01-10`);
  addGeneralExpense(2000, `${Y}-${mq}-10`);
  const debtId = getDb().insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 4946.19, 0, 3, 2026)`);
  settleOldDebt(debtId, 4946.19, `${Y}-${mq}-27 12:00:00`);

  const t = await totals();
  assert.strictEqual(t.total_income, 0, 'the year income is 0 too');
  assert.ok(Math.abs(t.total_expenses - 3000) < 0.01);
  assert.ok(Math.abs(t.net_profit - -3000) < 0.01, 'the year net is the full expenses');
});

testCase('manual income is still counted', async () => {
  seed();
  addGeneralExpense(100, `${Y}-${mq}-10`);
  getDb().insert(
    `INSERT INTO annual_entries (zone_id, kind, amount, month, year) VALUES (1, 'income', 750, ?, ?)`, [M, Y]);

  const m = await month();
  assert.strictEqual(m.total_income, 750, 'a manual income entry is real income');
  assert.ok(Math.abs(m.net - 650) < 0.01);
});

testCase('the month detail no longer carries the settlement as an income line', async () => {
  seed();
  const debtId = getDb().insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 4946.19, 0, 3, 2026)`);
  settleOldDebt(debtId, 4946.19, `${Y}-${mq}-27 12:00:00`);

  const res = await request('GET', `/annual-report/${encodeURIComponent(ZONE)}/${Y}?month=${M}`);
  const detail = res.body.month_detail;
  assert.ok(detail, 'month detail is returned');
  assert.strictEqual(detail.total_income, 0, 'the detail agrees with the month row');
  assert.ok(Math.abs(detail.debt_settlement_income - 4946.19) < 0.01,
    'it is still available as a separate informational figure, not folded into income');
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
