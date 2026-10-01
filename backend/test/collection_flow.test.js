// Exercises the office flow the way the office runs it: this month's bill is taken first, then
// whatever is still owed from before, and what is left becomes the new debt.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_flow_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const invoicesRouter = require('../src/routes/invoices');
const paymentsRouter = require('../src/routes/payments');

const ZONE = 'الباروك';
const TABLES = ['receipt_payments', 'debt_settlements', 'discounts', 'debts',
  'collector_settlements', 'collector_balances', 'invoices', 'readings', 'subscribers', 'users'];

let server, adminToken, collectorToken, passed = 0, fail = 0;

function request(method, urlPath, token, body) {
  return new Promise((resolve, reject) => {
    const data = body ? JSON.stringify(body) : null;
    const req = http.request({
      host: '127.0.0.1', port: server.address().port, method, path: urlPath,
      headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    }, res => {
      let raw = '';
      res.on('data', c => (raw += c));
      res.on('end', () => { let json = null; try { json = JSON.parse(raw); } catch (e) { /* empty */ } resolve({ status: res.statusCode, body: json }); });
    });
    req.on('error', reject);
    if (data) req.write(data);
    req.end();
  });
}
const post = (p, t, b) => request('POST', p, t, b);
const get = (p, t) => request('GET', p, t);

async function check(name, fn) {
  try { await fn(); passed++; console.log(`  PASS  ${name}`); }
  catch (e) { fail++; console.log(`  FAIL  ${name}\n        ${e.message}`); }
}

const db = () => getDb();
const officeId = () => db().get('SELECT id FROM users WHERE is_office = 1').id;

function clear() {
  for (const t of TABLES) { try { db().run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
  db().run("INSERT INTO users (name, phone, role, password, zone) VALUES (?, 'a', 'admin', 'x', ?)", ['مدير', ZONE]);
  db().run("INSERT INTO users (name, phone, role, password, zone) VALUES (?, 'c', 'collector', 'x', ?)", ['جابي', ZONE]);
  db().run("INSERT INTO users (name, phone, role, password, is_office) VALUES (?, 'o', 'collector', 'x', 1)", ['المكتب']);
}

/** A subscriber with one invoice for 9/2026, plus any old debts named in `debts`. */
function seed({ total = 50, debts = [], paid = 0 } = {}) {
  const d = db();
  const sid = d.insert("INSERT INTO subscribers (name, zone, ampere) VALUES ('عميل', ?, '6A')", [ZONE]);
  const rid = d.insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date)
     VALUES (?, 2, 0, 100, 100, ?, 9, 2026, '2026-09-01')`, [sid, total]);
  const iid = d.insert(
    `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, issued, original_amount)
     VALUES (?, ?, ?, ?, ?, ?, 1, 1, ?)`, [rid, sid, total, paid, total - paid, paid >= total ? 'paid' : 'debt']);
  for (const debt of debts) {
    d.insert('INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, ?, 0, ?, ?)',
      [sid, debt.amount, debt.month || 8, debt.year || 2026]);
  }
  return { subscriberId: sid, invoiceId: iid, total };
}

async function main() {
  try { fs.rmSync(TMP_DB, { force: true }); } catch (e) { /* first run */ }
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/invoices', invoicesRouter);
  app.use('/payments', paymentsRouter);
  await new Promise(r => { server = app.listen(0, r); });
  adminToken = jwt.sign({ id: 1, name: 'مدير', role: 'admin' }, JWT_SECRET);
  collectorToken = jwt.sign({ id: 2, name: 'جابي', role: 'collector', zone: ZONE }, JWT_SECRET);

  // The example from the office: a 50 invoice, 100 of old debt, 80 handed over.
  await check('the bill is taken first, then the old debt, and 70 is left over', async () => {
    clear();
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [{ amount: 100 }] });
    const res = await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 80 });
    assert.strictEqual(res.status, 200, JSON.stringify(res.body));
    const b = res.body.breakdown;
    assert.strictEqual(b.invoice_paid, 50, 'the current month was not cleared first');
    assert.strictEqual(b.debt_paid, 30, 'the rest did not come off the old debt');
    assert.strictEqual(b.total_due, 150, 'the total should be the invoice plus the old debt');
    assert.strictEqual(b.remaining_total, 70, 'what is left is not 70');
    const open = db().all('SELECT amount FROM debts WHERE subscriber_id = ? AND settled = 0', [subscriberId]);
    assert.strictEqual(open.length, 1, `expected one debt left: ${JSON.stringify(open)}`);
    assert.strictEqual(Number(open[0].amount), 70, 'the new debt is not 100 - 30 = 70');
    assert.strictEqual(db().get('SELECT status FROM invoices WHERE id = ?', [invoiceId]).status, 'paid');
  });

  await check('the receipt breakdown is the invoice and the old debt, not one blended figure', async () => {
    clear();
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [{ amount: 100 }] });
    const res = await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 80 });
    const b = res.body.breakdown;
    // What the paper prints: المجموع, then the two parts under it, then المدفوع, then دين جديد.
    assert.strictEqual(b.total_due, 150, 'المجموع should be 150');
    assert.strictEqual(b.invoice_due, 50, 'فاتورة الشهر should be 50');
    assert.strictEqual(b.debt_due_before, 100, 'دين سابق should be 100');
    assert.strictEqual(b.total_paid, 80, 'المدفوع should be 80');
    assert.strictEqual(b.debt_remaining, 70, 'دين جديد should be 70');
    assert.strictEqual(b.debt_lines.length, 1, 'the old debt is not itemised by month');
    assert.strictEqual(b.debt_lines[0].amount, 30, 'the debt line is not the 30 that was taken');
  });

  await check('paying only the invoice leaves the old debt alone', async () => {
    clear();
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [{ amount: 100 }] });
    await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 50 });
    const open = db().all('SELECT amount FROM debts WHERE subscriber_id = ? AND settled = 0', [subscriberId]);
    assert.strictEqual(open.length, 1, 'the old debt was touched by an invoice-only payment');
    assert.strictEqual(Number(open[0].amount), 100, 'the old debt changed on an invoice-only payment');
  });

  await check('a part payment splits across the invoice and the old debt', async () => {
    clear();
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [{ amount: 100 }] });
    const res = await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 70 });
    const b = res.body.breakdown;
    assert.strictEqual(b.invoice_paid, 50);
    assert.strictEqual(b.debt_paid, 20);
    assert.strictEqual(b.remaining_total, 80, '80 should be left: 30 on the bill, 50 on the old debt');
    const inv = db().get('SELECT paid, remaining, status FROM invoices WHERE id = ?', [invoiceId]);
    assert.strictEqual(inv.remaining, 0, 'the invoice still shows money owing');
    const open = db().all('SELECT amount FROM debts WHERE subscriber_id = ? AND settled = 0', [subscriberId]);
    assert.strictEqual(Number(open[0].amount), 80, 'the old debt is wrong after a split payment');
  });

  await check('the admin invoice list carries what the customer already owed', async () => {
    clear();
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [{ amount: 100, month: 6 }] });
    const res = await get(`/invoices?month=9&year=2026`, adminToken);
    assert.strictEqual(res.status, 200);
    const row = res.body.invoices.find(i => i.id === invoiceId);
    assert.ok(row, 'the invoice is missing from the list');
    assert.strictEqual(row.old_debt_total, 100, 'the card cannot show the old debt');
  });

  await check('the card does not count the invoice own remainder as old debt', async () => {
    clear();
    // Paying part of the bill leaves a debt row linked to the invoice. That is the bill's own
    // remainder, and the card already shows it as المتبقي, so it must not be added as old debt:
    // 20 of 50 goes to the invoice and none of it reaches the old debt, which must stay at 100.
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [{ amount: 100, month: 6 }] });
    await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 20 });
    const res = await get(`/invoices?month=9&year=2026`, adminToken);
    const row = res.body.invoices.find(i => i.id === invoiceId);
    assert.strictEqual(row.remaining, 30, 'the invoice remainder itself');
    assert.strictEqual(row.old_debt_total, 100, 'the invoice remainder was counted as an old debt');
  });

  await check('a customer with no old debt shows none, so the card stays quiet', async () => {
    clear();
    const { invoiceId } = seed({ total: 50 });
    const res = await get(`/invoices?month=9&year=2026`, adminToken);
    const row = res.body.invoices.find(i => i.id === invoiceId);
    assert.strictEqual(row.old_debt_total, 0);
  });

  await check('an invoice-linked debt is not offered as old debt to the collector either', async () => {
    clear();
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [{ amount: 100, month: 6 }] });
    await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 20 });
    // What the collector is told to ask for must match what the receipt prints, or the two
    // disagree in front of the customer.
    const before = await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 1 });
    // The breakdown is read before the money is taken, so it shows the 30 still owed on the bill
    // and the 100 untouched old debt. What the collector is asked for has to be the same pair the
    // receipt prints, not the bill counted again as arrears.
    assert.strictEqual(before.body.breakdown.invoice_due, 30, 'the bill remainder shown to the collector is wrong');
    assert.strictEqual(before.body.breakdown.debt_due_before, 100, 'the old debt shown to the collector is wrong');
  });

  server.close();
  console.log(`\n${passed} passed, ${fail} failed`);
  process.exit(fail > 0 ? 1 : 0);
}

main().catch(e => { console.error(e); process.exit(1); });