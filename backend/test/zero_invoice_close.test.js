// A discount can forgive a whole bill. When it does, there is no money left to take, and closing
// the receipt used to be impossible: the close route rejected anything already at zero, and the
// amount box rejected zero as an invalid figure. So the invoice sat open with nothing owed and no
// way to settle it - the office could see the debt was gone but had no button that worked.
//
// These tests pin that a fully discounted invoice closes cleanly, and that closing it books no
// money: a forgiven bill is not income, so a zero receipt must not reach the collection ledger.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_zero_invoice_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const invoicesRouter = require('../src/routes/invoices');
const discountsRouter = require('../src/routes/discounts');
const { OFFICE_NAME } = require('../src/lib/collections');

const ZONE = 'الباروك';
const TABLES = ['discounts', 'invoices', 'readings', 'client_operations', 'receipt_payments',
  'debt_settlements', 'debts', 'collector_settlements', 'collector_balances', 'subscribers', 'users', 'zones'];

let server, adminToken, pass = 0, fail = 0;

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

async function check(name, fn) {
  try { await fn(); pass++; console.log(`  PASS  ${name}`); }
  catch (e) { fail++; console.log(`  FAIL  ${name}\n        ${e.message}`); }
}

const db = () => getDb();
const invoice = (id) => db().get('SELECT * FROM invoices WHERE id = ?', [id]);
const officeCollected = () =>
  db().get(
    `SELECT COALESCE(SUM(rp.amount), 0) as t FROM receipt_payments rp
     JOIN users u ON u.id = rp.collector_id WHERE u.name = ?`, [OFFICE_NAME]
  ).t;

/** An unpaid invoice of `total`, with its reading, so a discount can be applied to it. */
function seedInvoice(total) {
  const d = db();
  const subscriberId = d.insert("INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES ('عميل', ?, '10A', 10)", [ZONE]);
  const readingId = d.insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date)
     VALUES (?, 2, 0, 100, 100, ?, 9, 2026, '2026-09-01')`, [subscriberId, total]);
  const invoiceId = d.insert(
    `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number)
     VALUES (?, ?, ?, 0, ?, 'debt', 1)`, [readingId, subscriberId, total, total]);
  return { invoiceId, subscriberId };
}

function clear() {
  for (const t of TABLES) { try { db().run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
  db().run("INSERT INTO users (name, phone, role, password, zone) VALUES (?, 'a', 'admin', 'x', ?)", ['مدير', ZONE]);
  db().run("INSERT INTO users (name, phone, role, password, zone) VALUES (?, 'c', 'collector', 'x', ?)", ['جابي', ZONE]);
  db().run("INSERT INTO users (name, phone, role, password, is_office) VALUES (?, 'o', 'admin', 'x', 1)", [OFFICE_NAME]);
}

async function main() {
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/invoices', invoicesRouter);
  app.use('/discounts', discountsRouter);
  await new Promise(r => { server = app.listen(0, r); });
  adminToken = jwt.sign({ id: 1, name: 'مدير', role: 'admin' }, JWT_SECRET);

  await check('a discount covering the whole bill leaves the invoice open to close', async () => {
    clear();
    const { invoiceId } = seedInvoice(400);
    const res = await post('/discounts', adminToken, { invoice_id: invoiceId, amount: 400, reason: 'إعفاء كامل' });
    assert.strictEqual(res.status, 200, `discount failed: ${JSON.stringify(res.body)}`);

    const inv = invoice(invoiceId);
    assert.strictEqual(inv.total, 0, 'total should be zero');
    assert.strictEqual(inv.remaining, 0, 'remaining should be zero');
    // Still open on purpose: the office closes the receipt, and the close button is only offered on
    // an open invoice, so settling it here would hide that button and strand the receipt.
    assert.notStrictEqual(inv.status, 'paid', 'a forgiven bill was settled before anyone closed it');
  });

  await check('the fully discounted invoice can then be closed', async () => {
    clear();
    const { invoiceId } = seedInvoice(400);
    await post('/discounts', adminToken, { invoice_id: invoiceId, amount: 400 });

    const res = await post(`/invoices/${invoiceId}/close`, adminToken, { amount: 0 });
    assert.strictEqual(res.status, 200, `close was refused: ${JSON.stringify(res.body)}`);
    assert.strictEqual(res.body.success, true);
    assert.strictEqual(res.body.remaining, 0);
    assert.strictEqual(res.body.status, 'paid');
  });

  await check('closing a fully discounted invoice is what settles it', async () => {
    clear();
    const { invoiceId } = seedInvoice(400);
    await post('/discounts', adminToken, { invoice_id: invoiceId, amount: 400 });
    assert.notStrictEqual(invoice(invoiceId).status, 'paid', 'should still be open before closing');

    await post(`/invoices/${invoiceId}/close`, adminToken, { amount: 0 });

    assert.strictEqual(invoice(invoiceId).status, 'paid', 'closing did not settle the invoice');
    assert.strictEqual(invoice(invoiceId).remaining, 0);
  });

  await check('closing a fully discounted invoice books no money', async () => {
    clear();
    const { invoiceId } = seedInvoice(400);
    await post('/discounts', adminToken, { invoice_id: invoiceId, amount: 400 });
    const before = officeCollected();

    await post(`/invoices/${invoiceId}/close`, adminToken, { amount: 0 });

    assert.strictEqual(officeCollected(), before, 'a forgiven bill was booked as income');
    const rows = db().all('SELECT * FROM receipt_payments WHERE invoice_id = ?', [invoiceId]);
    assert.strictEqual(rows.length, 0, 'a zero receipt was written to the collection ledger');
  });

  await check('closing without naming an amount also works on a forgiven bill', async () => {
    clear();
    const { invoiceId } = seedInvoice(400);
    await post('/discounts', adminToken, { invoice_id: invoiceId, amount: 400 });

    // The app sends the remaining balance, which is zero here; omitting it must behave the same.
    const res = await post(`/invoices/${invoiceId}/close`, adminToken, {});
    assert.strictEqual(res.status, 200, `close was refused: ${JSON.stringify(res.body)}`);
    assert.strictEqual(invoice(invoiceId).status, 'paid');
  });

  await check('a debt raised by an earlier partial payment is cleared when the bill is forgiven', async () => {
    clear();
    const { invoiceId } = seedInvoice(400);
    // Part paid, leaving the rest as this bill's own remainder. A partial payment records it against
    // the invoice, so forgiving the bill clears that row.
    db().run("UPDATE invoices SET paid = 100, remaining = 300 WHERE id = ?", [invoiceId]);
    const debtId = db().insert(
      "INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, invoice_id) VALUES (?, 300, 0, 9, 2026, ?)",
      [db().get('SELECT subscriber_id FROM invoices WHERE id = ?', [invoiceId]).subscriber_id, invoiceId]);

    db().run("UPDATE invoices SET paid = 0, remaining = 0, status = 'paid' WHERE id = ?", [invoiceId]);
    const res = await post(`/invoices/${invoiceId}/close`, adminToken, { amount: 0 });

    assert.strictEqual(res.status, 200);
    assert.strictEqual(db().get('SELECT settled FROM debts WHERE id = ?', [debtId]).settled, 1,
      'the debt is still open after the bill was forgiven');
  });

  await check('forgiving a bill leaves a genuine old debt of the same month open', async () => {
    clear();
    const { invoiceId, subscriberId } = seedInvoice(400);
    // This is the bug that duplicated bills: an old debt that merely shares the month was settled
    // along with the bill, so money nobody had collected was quietly written off.
    const oldDebtId = db().insert(
      "INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, 75, 0, 9, 2026)",
      [subscriberId]);

    db().run("UPDATE invoices SET paid = 0, remaining = 0, status = 'paid' WHERE id = ?", [invoiceId]);
    const res = await post(`/invoices/${invoiceId}/close`, adminToken, { amount: 0 });

    assert.strictEqual(res.status, 200);
    assert.strictEqual(db().get('SELECT settled FROM debts WHERE id = ?', [oldDebtId]).settled, 0,
      "an old debt nobody had paid was settled by forgiving a different bill");
  });

  await check('an ordinary invoice still closes and still books the money', async () => {
    clear();
    const { invoiceId } = seedInvoice(400);
    const before = officeCollected();

    const res = await post(`/invoices/${invoiceId}/close`, adminToken, {});
    assert.strictEqual(res.status, 200);
    assert.strictEqual(res.body.amount, 400, 'the full balance should have been taken');
    assert.strictEqual(res.body.status, 'paid');
    assert.strictEqual(officeCollected() - before, 400, 'the collection was not booked');
    assert.strictEqual(db().all('SELECT * FROM receipt_payments WHERE invoice_id = ?', [invoiceId]).length, 1);
  });

  await check('a real zero total is still not mistaken for a discount', async () => {
    clear();
    const { invoiceId } = seedInvoice(0);
    const res = await post(`/invoices/${invoiceId}/close`, adminToken, {});
    assert.strictEqual(res.status, 200);
    assert.strictEqual(res.body.amount, 0);
    assert.strictEqual(invoice(invoiceId).status, 'paid');
  });

  await check('a payment larger than the balance is still refused', async () => {
    clear();
    const { invoiceId } = seedInvoice(400);
    const res = await post(`/invoices/${invoiceId}/close`, adminToken, { amount: 500 });
    assert.strictEqual(res.status, 400, 'an over-payment was accepted');
  });

  server.close();
  try { fs.unlinkSync(TMP_DB); } catch (e) { /* best effort */ }
  console.log(`\n${pass}/${pass + fail} passed`);
  process.exit(fail ? 1 : 0);
}

main().catch(e => { console.error(e); process.exit(1); });