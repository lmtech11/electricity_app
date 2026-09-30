// A discount that was applied by mistake used to be permanent: there was no route to take one back,
// so correcting the invoice meant opening the database file and editing it by hand. These tests
// pin the undo path - that it puts the money back on the invoice, that the invoice returns to
// exactly where it started, and that it refuses the cases where undoing would quietly break the
// books.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_discount_undo_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const discountsRouter = require('../src/routes/discounts');

const ZONE = 'الباروك';
const TABLES = ['discounts', 'invoices', 'readings', 'client_operations', 'collector_balances', 'receipt_payments', 'debt_settlements', 'debts', 'subscribers', 'users', 'zones'];

let server, adminToken, collectorToken, pass = 0, fail = 0;

function request(method, urlPath, token, body) {
  return new Promise((resolve, reject) => {
    const data = body ? JSON.stringify(body) : null;
    const req = http.request({
      host: '127.0.0.1', port: server.address().port, method, path: urlPath,
      headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    }, res => {
      let raw = '';
      res.on('data', c => (raw += c));
      res.on('end', () => { let json = null; try { json = JSON.parse(raw); } catch (e) { /* empty body */ } resolve({ status: res.statusCode, body: json }); });
    });
    req.on('error', reject);
    if (data) req.write(data);
    req.end();
  });
}

const get = (p, t) => request('GET', p, t);
const post = (p, t, b) => request('POST', p, t, b);
const del = (p, t) => request('DELETE', p, t);

async function check(name, fn) {
  try {
    await fn();
    pass++;
    console.log(`  PASS  ${name}`);
  } catch (e) {
    fail++;
    console.log(`  FAIL  ${name}\n        ${e.message}`);
  }
}

const db = () => getDb();
const invoice = (id) => db().get('SELECT * FROM invoices WHERE id = ?', [id]);
const discountRows = (invoiceId) => db().all('SELECT * FROM discounts WHERE invoice_id = ? ORDER BY id', [invoiceId]);
const sumDiscounts = (invoiceId) =>
  db().get('SELECT COALESCE(SUM(amount), 0) as t FROM discounts WHERE invoice_id = ?', [invoiceId]).t;

/** One unpaid invoice of 400, which every case undoes its way back to. */
function seedInvoice(total = 400) {
  const d = db();
  const subscriberId = d.insert("INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES (?, ?, '10A', 10)", ['عميل', ZONE]);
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
}

async function main() {
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/api/discounts', discountsRouter);
  await new Promise(r => { server = app.listen(0, r); });

  adminToken = jwt.sign({ id: 1, name: 'مدير', role: 'admin' }, JWT_SECRET);
  collectorToken = jwt.sign({ id: 2, name: 'جابي', role: 'collector' }, JWT_SECRET);

  clear();

  await check('applying a discount then undoing it returns the invoice to where it started', async () => {
    clear();
    const { invoiceId: invId } = seedInvoice(400);
    const before = invoice(invId);

    const created = await post('/api/discounts', adminToken, { invoice_id: invId, amount: 50, reason: 'خطأ' });
    assert.strictEqual(created.status, 200, `apply failed: ${JSON.stringify(created.body)}`);
    assert.strictEqual(created.body.invoice.total, 350);
    assert.strictEqual(created.body.invoice.discount, 50);
    const discountId = created.body.discount_id;

    const undone = await del(`/api/discounts/${discountId}`, adminToken);
    assert.strictEqual(undone.status, 200, `undo failed: ${JSON.stringify(undone.body)}`);
    assert.strictEqual(undone.body.invoice.total, 400, 'total was not restored');
    assert.strictEqual(undone.body.invoice.remaining, 400, 'remaining was not restored');
    assert.strictEqual(undone.body.invoice.discount, 0, 'the discount is still counted');
    assert.strictEqual(undone.body.invoice.original_amount, 400, 'original_amount is wrong');
    assert.deepStrictEqual(discountRows(invId), [], 'the discount row was left behind');
    assert.strictEqual(invoice(invId).total, before.total);
  });

  await check('undoing one of two discounts leaves the other one standing', async () => {
    clear();
    const { invoiceId: invId } = seedInvoice(400);
    await post('/api/discounts', adminToken, { invoice_id: invId, amount: 50 });
    const second = await post('/api/discounts', adminToken, { invoice_id: invId, amount: 30 });

    await del(`/api/discounts/${second.body.discount_id}`, adminToken);

    assert.strictEqual(sumDiscounts(invId), 50, 'both discounts still count');
    assert.strictEqual(invoice(invId).total, 350);
    assert.strictEqual(invoice(invId).remaining, 350);
  });

  await check("the subscriber's discount log no longer lists a reversed discount", async () => {
    clear();
    const { invoiceId: invId, subscriberId: subId } = seedInvoice(400);
    const created = await post('/api/discounts', adminToken, { invoice_id: invId, amount: 25, reason: 'تراجع عنه' });
    await del(`/api/discounts/${created.body.discount_id}`, adminToken);

    const list = await get('/api/discounts/subscriber/' + subId, adminToken);
    assert.strictEqual(list.status, 200);
    assert.strictEqual(list.body.length, 0, 'the reversed discount is still in the history');
  });

  await check('a discount cannot be undone twice', async () => {
    clear();
    const { invoiceId: invId } = seedInvoice(400);
    const created = await post('/api/discounts', adminToken, { invoice_id: invId, amount: 60 });
    const first = await del(`/api/discounts/${created.body.discount_id}`, adminToken);
    const second = await del(`/api/discounts/${created.body.discount_id}`, adminToken);

    assert.strictEqual(first.status, 200);
    assert.strictEqual(second.status, 404, 'the same discount was undone again');
    assert.strictEqual(invoice(invId).total, 400, 'the total was credited twice');
  });

  await check('undoing is refused once the invoice has been paid', async () => {
    clear();
    const { invoiceId: invId } = seedInvoice(400);
    const created = await post('/api/discounts', adminToken, { invoice_id: invId, amount: 100 });
    // The client pays the discounted figure; undoing afterwards would mean clawing back money
    // that has already been taken, so the route must refuse rather than guess.
    db().run("UPDATE invoices SET paid = 350, remaining = 0, status = 'paid' WHERE id = ?", [invId]);

    const undone = await del(`/api/discounts/${created.body.discount_id}`, adminToken);
    assert.strictEqual(undone.status, 400, `expected a refusal, got ${undone.status}`);
    assert.strictEqual(invoice(invId).total, 300, 'the total moved even though the undo was refused');
    assert.strictEqual(sumDiscounts(invId), 100, 'the discount was removed even though the undo was refused');
  });

  await check('a collector cannot undo a discount', async () => {
    clear();
    const { invoiceId: invId } = seedInvoice(400);
    const created = await post('/api/discounts', adminToken, { invoice_id: invId, amount: 20 });

    const undone = await del(`/api/discounts/${created.body.discount_id}`, collectorToken);
    assert.strictEqual(undone.status, 403, `expected 403, got ${undone.status}`);
    assert.strictEqual(sumDiscounts(invId), 20, 'a collector reversed a discount');
  });

  await check('undoing needs a sign-in', async () => {
    clear();
    const { invoiceId: invId } = seedInvoice(400);
    const created = await post('/api/discounts', adminToken, { invoice_id: invId, amount: 20 });
    const undone = await del(`/api/discounts/${created.body.discount_id}`, null);
    assert.strictEqual(undone.status, 401);
  });

  await check('the same discount cannot be applied twice by a retried request', async () => {
    clear();
    const { invoiceId: invId } = seedInvoice(400);
    const body = { invoice_id: invId, amount: 50, reason: 'خصم واحد', client_op_id: 'op-retry-1' };

    const first = await post('/api/discounts', adminToken, body);
    // The office worker never saw the answer, so the app sends the very same request again.
    const second = await post('/api/discounts', adminToken, body);

    assert.strictEqual(first.status, 200);
    assert.strictEqual(second.status, 200);
    assert.strictEqual(second.body.already_exists, true, 'the repeat was not recognised');
    assert.strictEqual(second.body.discount_id, first.body.discount_id, 'a second discount row was written');
    assert.strictEqual(sumDiscounts(invId), 50, 'the client was discounted twice');
    assert.strictEqual(invoice(invId).total, 350, 'the invoice was reduced twice');
  });

  await check('two deliberate discounts of the same amount are both kept', async () => {
    clear();
    const { invoiceId: invId } = seedInvoice(400);
    // Genuinely separate requests carry separate ids, so a real second discount is not swallowed.
    await post('/api/discounts', adminToken, { invoice_id: invId, amount: 20, client_op_id: 'op-a' });
    await post('/api/discounts', adminToken, { invoice_id: invId, amount: 20, client_op_id: 'op-b' });
    assert.strictEqual(sumDiscounts(invId), 40, 'a deliberate second discount was refused');
  });

  await check('an unknown discount is reported as missing', async () => {
    const res = await del('/api/discounts/999999', adminToken);
    assert.strictEqual(res.status, 404);
  });
  await check('a discount id that is not a number is rejected', async () => {
    const res = await del('/api/discounts/not-a-number', adminToken);
    assert.strictEqual(res.status, 400, `expected 400, got ${res.status}`);
  });

  server.close();
  try { fs.unlinkSync(TMP_DB); } catch (e) { /* best effort */ }
  console.log(`\n${pass}/${pass + fail} passed`);
  process.exit(fail ? 1 : 0);
}

main().catch(e => { console.error(e); process.exit(1); });
