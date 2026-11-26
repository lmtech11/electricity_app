// Exercises the office flow the way the office runs it: whatever is still owed from before is taken
// first, then this month's bill, then the installation value, and what is left becomes the new debt.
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
  await check('the old debt is taken first, then the bill, and 70 is left over', async () => {
    clear();
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [{ amount: 100 }] });
    const res = await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 80 });
    assert.strictEqual(res.status, 200, JSON.stringify(res.body));
    const b = res.body.breakdown;
    assert.strictEqual(b.debt_paid, 80, 'the old debt was not cleared first');
    assert.strictEqual(b.invoice_paid, 0, 'the bill should wait until the arrears are cleared');
    assert.strictEqual(b.total_due, 150, 'the total should be the old debt plus the invoice');
    assert.strictEqual(b.remaining_total, 70, 'what is left is not 70');
    const open = db().all('SELECT amount FROM debts WHERE subscriber_id = ? AND settled = 0', [subscriberId]);
    assert.strictEqual(open.length, 1, `expected one debt left: ${JSON.stringify(open)}`);
    assert.strictEqual(Number(open[0].amount), 20, 'the old debt is not 100 - 80 = 20');
    assert.strictEqual(db().get('SELECT status FROM invoices WHERE id = ?', [invoiceId]).status, 'debt');
  });

  await check('the receipt breakdown is the old debt and the invoice, not one blended figure', async () => {
    clear();
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [{ amount: 100 }] });
    const res = await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 80 });
    const b = res.body.breakdown;
    assert.strictEqual(b.total_due, 150, 'المجموع should be 150');
    assert.strictEqual(b.invoice_due, 50, 'فاتورة الشهر should be 50');
    assert.strictEqual(b.debt_due_before, 100, 'دين سابق should be 100');
    assert.strictEqual(b.total_paid, 80, 'المدفوع should be 80');
    assert.strictEqual(b.debt_remaining, 20, 'دين جديد should be 20');
    assert.strictEqual(b.debt_lines.length, 1, 'the old debt is not itemised by month');
    assert.strictEqual(b.debt_lines[0].amount, 80, 'the debt line is not the 80 that was taken');
  });

  await check('a payment smaller than the arrears leaves the bill alone', async () => {
    clear();
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [{ amount: 100 }] });
    await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 50 });
    const open = db().all('SELECT amount FROM debts WHERE subscriber_id = ? AND settled = 0', [subscriberId]);
    assert.strictEqual(open.length, 1, 'the arrears were not reduced');
    assert.strictEqual(Number(open[0].amount), 50, 'the 50 did not come off the arrears');
    const inv = db().get('SELECT paid, status FROM invoices WHERE id = ?', [invoiceId]);
    assert.strictEqual(inv.paid, 0, 'the bill was touched before the arrears were cleared');
    assert.strictEqual(inv.status, 'debt');
  });

  await check('once the arrears are cleared the rest comes off the invoice', async () => {
    clear();
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [{ amount: 100 }] });
    const res = await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 120 });
    const b = res.body.breakdown;
    assert.strictEqual(b.debt_paid, 100, 'the arrears are cleared first');
    assert.strictEqual(b.invoice_paid, 20, 'the rest goes on the bill');
    assert.strictEqual(b.remaining_total, 30, '30 should be left on the bill');
    const inv = db().get('SELECT paid, remaining, status FROM invoices WHERE id = ?', [invoiceId]);
    assert.strictEqual(inv.paid, 20);
    assert.strictEqual(inv.remaining, 30, 'the invoice still shows money owing');
    assert.strictEqual(inv.status, 'partial');
    const open = db().all('SELECT amount FROM debts WHERE subscriber_id = ? AND settled = 0', [subscriberId]);
    assert.strictEqual(open.length, 1, 'the bill remainder is the only thing left owing');
    assert.strictEqual(Number(open[0].amount), 30, 'the old debt is wrong after a split payment');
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
    // Clearing the arrears then part of the bill leaves a debt row linked to the invoice. That is
    // the bill's own remainder, and the card already shows it as المتبقي, so it must not be added
    // as old debt: the 100 clears the arrears and 20 goes on the bill, leaving 30 that is not arrears.
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [{ amount: 100, month: 6 }] });
    await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 120 });
    const res = await get(`/invoices?month=9&year=2026`, adminToken);
    const row = res.body.invoices.find(i => i.id === invoiceId);
    assert.strictEqual(row.remaining, 30, 'the invoice remainder itself');
    assert.strictEqual(row.old_debt_total, 0, 'the invoice remainder was counted as an old debt');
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
    await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 120 });
    // What the collector is told to ask for must match what the receipt prints, or the two
    // disagree in front of the customer. The old debt is already cleared, so only the 30 still owed
    // on the bill may be asked for — never the bill's own remainder again as arrears.
    const before = await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 1 });
    assert.strictEqual(before.body.breakdown.invoice_due, 30, 'the bill remainder shown to the collector is wrong');
    assert.strictEqual(before.body.breakdown.debt_due_before, 0, 'the bill remainder was shown again as old debt');
  });

  await check('the exact total on screen is accepted even when the sum is a hair under it', async () => {
    clear();
    // What the office reported: a 23.85 bill plus 20 of old debt reads 43.85 on screen, but in
    // binary floating point 23.85 is stored as 23.849999999999998, so the total came to
    // 43.849999999999998 and typing 43.85 was refused as an overpayment. The stored figures are the
    // ones the database really holds for that account, not tidy literals.
    db().run('UPDATE invoices SET total = ?, paid = ?, remaining = ? WHERE id = (SELECT MAX(id) FROM invoices)', [23.849999999999998, 0, 23.849999999999998]);
    const { subscriberId, invoiceId } = seed({ total: 23.849999999999998, debts: [{ amount: 20 }] });
    const res = await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 43.85 });
    assert.strictEqual(res.status, 200, `the total on screen was refused: ${JSON.stringify(res.body)}`);
    const b = res.body.breakdown;
    assert.strictEqual(b.total_due, 43.85, 'the total due is not the figure that was displayed');
    assert.strictEqual(b.debt_paid, 20, 'the arrears did not take their share first');
    assert.strictEqual(b.invoice_paid, 23.85, 'what was left did not clear the bill');
    assert.strictEqual(b.remaining_total, 0, 'something is left owing after paying the whole total');
  });

  await check('a real overpayment is still refused', async () => {
    clear();
    const { subscriberId, invoiceId } = seed({ total: 23.849999999999998, debts: [{ amount: 20 }] });
    const res = await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 43.86 });
    assert.strictEqual(res.status, 400, 'one cent over the total was let through');
    assert.match(res.body.error, /أكبر/);
  });

  await check('a partly paid bill leaves a debt the office can read to the cent', async () => {
    clear();
    // 33.85 clears the 20 of arrears and puts 13.85 on the 23.85 bill, leaving exactly 10.
    const { subscriberId, invoiceId } = seed({ total: 23.849999999999998, debts: [{ amount: 20 }] });
    await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 33.85 });
    const linked = db().get('SELECT amount FROM debts WHERE invoice_id = ? AND settled = 0', [invoiceId]);
    assert.ok(linked, 'the bill remainder did not raise a debt');
    assert.strictEqual(Number(linked.amount), 10, `the remainder is not a clean 10: ${linked.amount}`);
    assert.ok(!String(linked.amount).includes('000000000'), `the remainder kept a float tail: ${linked.amount}`);
  });

  await check('paying a bill does not overwrite an unrelated old debt of the same month', async () => {
    clear();
    // The worst version of the period-matching bug. An 80 debt row from the same month as the bill
    // used to be adopted as "this bill's remainder" and rewritten the moment part of the bill was
    // paid, so money the customer still owed simply stopped existing. Here the 80 is a real debt
    // that the money covers, so it is settled at its own amount, and only the rest touches the bill.
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [{ amount: 80, month: 9 }] });
    await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 100 });
    const paid = db().get('SELECT amount, settled FROM debts WHERE subscriber_id = ? AND invoice_id IS NULL', [subscriberId]);
    assert.ok(paid, 'the old debt row was consumed instead of kept');
    assert.strictEqual(Number(paid.amount), 80, 'the old debt was rewritten to this bill remainder');
    assert.strictEqual(paid.settled, 1, 'the old debt was cleared by the money taken for it');
    const linked = db().get('SELECT amount FROM debts WHERE invoice_id = ? AND settled = 0', [invoiceId]);
    assert.ok(linked, 'the bill remainder did not raise its own debt');
    assert.strictEqual(Number(linked.amount), 30, 'the bill remainder is wrong');
  });

  await check('a part-paid bill leaves one remainder row, not a duplicate', async () => {
    clear();
    // Money comes off the arrears first, so a bill with no arrears takes the payment directly. The
    // remainder must be raised once, tied to the bill, rather than leaving an unlinked row behind
    // that the collector would chase again as arrears.
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [] });
    await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 20 });
    const unlinked = db().get('SELECT COUNT(*) AS c FROM debts WHERE subscriber_id = ? AND invoice_id IS NULL AND settled = 0', [subscriberId]);
    assert.strictEqual(unlinked.c, 0, 'an unlinked remainder would show as old debt again');
    const linked = db().all('SELECT amount FROM debts WHERE invoice_id = ? AND settled = 0', [invoiceId]);
    assert.strictEqual(linked.length, 1, 'the bill remainder was duplicated');
    assert.strictEqual(Number(linked[0].amount), 30, 'the remainder does not carry the bill remainder');
  });

  await check('a repeated tap on the same payment is refused', async () => {
    clear();
    const { subscriberId, invoiceId } = seed({ total: 50, debts: [] });
    const first = await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 20 });
    assert.strictEqual(first.status, 200, JSON.stringify(first.body));
    const repeat = await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 20 });
    assert.strictEqual(repeat.status, 409, `the second tap went through: ${JSON.stringify(repeat.body)}`);
    assert.strictEqual(db().get('SELECT paid FROM invoices WHERE id = ?', [invoiceId]).paid, 20, 'the bill was charged twice');
    // A different amount in the same window is a real second payment, not a repeat.
    const other = await post('/payments/collect', collectorToken, { invoice_id: invoiceId, subscriber_id: subscriberId, amount: 5 });
    assert.strictEqual(other.status, 200, JSON.stringify(other.body));
  });

  server.close();
  console.log(`\n${passed} passed, ${fail} failed`);
  process.exit(fail > 0 ? 1 : 0);
}

main().catch(e => { console.error(e); process.exit(1); });