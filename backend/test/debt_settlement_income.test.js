// Tests for the annual-report income figures shown on the ملخص and الخلاصة screens.
//
// Settling a debt IS income for the zone in the month it is settled. That is the intended rule and
// it is what the totals are built on, so it is pinned here: a settlement raises إجمالي الدخل by
// its amount, and الصافي (income minus expenses) moves with it.
//
// The 4,946.19 of Baissour settlements that made a September figure wrong was removed from the
// data, not from the logic. The rule below is unchanged by that, which is exactly what this suite
// is here to prove.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_debt_income_test_${process.pid}.db`);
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
const M = 9;
const Y = 2026;
const mq = String(M).padStart(2, '0');
const TABLES = [
  'receipt_payments', 'collector_settlements', 'collector_balances', 'client_operations',
  'reading_corrections', 'discounts', 'invoices', 'debts', 'debt_settlements', 'annual_entries',
  'general_expenses', 'general_expense_categories', 'generator_maintenance', 'oil_changes',
  'fuel_entries', 'generators', 'readings', 'annual_subscriber_payments', 'annual_subscribers',
  'subscribers', 'pricing', 'users', 'zones',
];

function request(urlPath, token) {
  return new Promise((resolve, reject) => {
    const req = http.request(
      {
        host: '127.0.0.1', port: server.address().port, path: urlPath, method: 'GET', agent: false,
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

function seed() {
  const db = getDb();
  for (const t of TABLES) { try { db.run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
  db.run("INSERT INTO zones (id, name) VALUES (1, ?)", [ZONE]);
  db.run("INSERT INTO users (id, name, phone, role, password) VALUES (1, 'Admin', '0000', 'admin', 'x')");
  db.run("INSERT INTO subscribers (id, name, zone, zone_id, ampere, is_active) VALUES (1, 'Sub', ?, 1, '10A', 1)", [ZONE]);
}

const monthAt = async (m) => {
  const res = await request(`/annual-report/${encodeURIComponent(ZONE)}/${Y}?month=${m}`);
  assert.strictEqual(res.status, 200, 'annual report responds');
  return res.body.months.find(x => x.month === m);
};
const month = () => monthAt(M);
const totals = async () => (await request(`/annual-report/${encodeURIComponent(ZONE)}/${Y}`)).body.totals;

function addGeneralExpense(amount, date) {
  const db = getDb();
  let cat = db.get('SELECT id FROM general_expense_categories LIMIT 1');
  if (!cat) cat = { id: db.insert('INSERT INTO general_expense_categories (zone_id, name) VALUES (1, ?)', ['عام']) };
  return db.insert('INSERT INTO general_expenses (zone_id, category_id, amount, date) VALUES (1, ?, ?, ?)', [cat.id, amount, date]);
}

/** Settles an old debt, which is real income for the zone in the month it happens. */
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

testCase('settling a debt is income for the month it is settled', async () => {
  seed();
  const debtId = getDb().insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 4946.19, 0, 3, 2026)`);
  settleOldDebt(debtId, 4946.19, `${Y}-${mq}-27 12:00:00`);

  const m = await month();
  assert.strictEqual(m.debt_settlement_income, 4946.19, 'the settlement is reported');
  assert.strictEqual(m.total_income, 4946.19, 'إجمالي الدخل includes it - that is the rule');
  assert.ok(Math.abs(m.net - 4946.19) < 0.01, 'الصافي moves with it');
});

testCase('the net is income minus expenses, settlements included', async () => {
  seed();
  addGeneralExpense(94723.22, `${Y}-${mq}-10`);
  const debtId = getDb().insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 4946.19, 0, 3, 2026)`);
  settleOldDebt(debtId, 4946.19, `${Y}-${mq}-27 12:00:00`);

  const m = await month();
  assert.strictEqual(m.total_income, 4946.19);
  assert.ok(Math.abs(m.total_expenses - 94723.22) < 0.01);
  assert.ok(Math.abs(m.net - (4946.19 - 94723.22)) < 0.01, 'net is exactly income - expenses');
});

testCase('a month with no settlement reports no income', async () => {
  seed();
  addGeneralExpense(94723.22, `${Y}-${mq}-10`);
  const m = await month();
  assert.strictEqual(m.total_income, 0, 'nothing earned, nothing settled');
  assert.ok(Math.abs(m.net - -94723.22) < 0.01, 'the net is simply the expenses');
});

testCase('with the settlement records removed the totals fall to zero on their own', async () => {
  seed();
  addGeneralExpense(94723.22, `${Y}-${mq}-10`);
  // The debts stay settled; only the money records are gone, which is how the 4,946.19 was
  // taken out for now. Nothing about the calculation changed to achieve it.
  const debtId = getDb().insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 4946.19, 1, 3, 2026)`);

  const m = await month();
  assert.strictEqual(m.debt_settlement_income, 0, 'no settlement rows, no figure');
  assert.strictEqual(m.total_income, 0);
  assert.ok(Math.abs(m.net - -94723.22) < 0.01, 'the net is the full expenses');

  const open = getDb().get('SELECT settled FROM debts WHERE id = ?', [debtId]);
  assert.strictEqual(open.settled, 1, 'the debt is still closed, so the open-debt total is untouched');
});

testCase('invoice money collected in the month is income', async () => {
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
  assert.strictEqual(m.total_income, 3000);
  assert.ok(Math.abs(m.net - 1000) < 0.01, 'net is income minus expenses');
});

testCase('a settlement lands in the month it was made, not the month the debt came from', async () => {
  seed();
  addGeneralExpense(5000, `${Y}-08-10`);
  addGeneralExpense(7000, `${Y}-${mq}-10`);
  const debtId = getDb().insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 300, 0, 5, 2026)`);
  settleOldDebt(debtId, 300, `${Y}-${mq}-27 12:00:00`);

  const august = await monthAt(8);
  assert.strictEqual(august.total_income, 0, 'August had no settlement of its own');
  assert.ok(Math.abs(august.net - -5000) < 0.01);

  const sept = await month();
  assert.strictEqual(sept.total_income, 300, 'the settlement is counted in September');
});

testCase('the year totals use the same rule as the months', async () => {
  seed();
  addGeneralExpense(1000, `${Y}-01-10`);
  addGeneralExpense(2000, `${Y}-${mq}-10`);
  const debtId = getDb().insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 4946.19, 0, 3, 2026)`);
  settleOldDebt(debtId, 4946.19, `${Y}-${mq}-27 12:00:00`);

  const t = await totals();
  assert.strictEqual(t.total_income, 4946.19, 'the year includes the settlement too');
  assert.ok(Math.abs(t.total_expenses - 3000) < 0.01);
  assert.ok(Math.abs(t.net_profit - (4946.19 - 3000)) < 0.01);
});

testCase('manual income is income too', async () => {
  seed();
  addGeneralExpense(100, `${Y}-${mq}-10`);
  getDb().insert(
    `INSERT INTO annual_entries (zone_id, kind, amount, month, year) VALUES (1, 'income', 750, ?, ?)`, [M, Y]);

  const m = await month();
  assert.strictEqual(m.total_income, 750);
  assert.ok(Math.abs(m.net - 650) < 0.01);
});

testCase('the month detail still carries the settlement line the screens read', async () => {
  seed();
  const debtId = getDb().insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 900, 0, 3, 2026)`);
  settleOldDebt(debtId, 900, `${Y}-${mq}-27 12:00:00`);

  const res = await request(`/annual-report/${encodeURIComponent(ZONE)}/${Y}?month=${M}`);
  const detail = res.body.month_detail;
  assert.ok(detail, 'month detail is returned');
  assert.strictEqual(detail.debt_settlement_income, 900, 'the تسوية ديون row has a value to show');
  assert.strictEqual(detail.total_income, 900);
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
