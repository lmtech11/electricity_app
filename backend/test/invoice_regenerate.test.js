// The office needs to be able to throw an invoice away and raise it again. Until now the only way
// to fix a bill priced against the wrong rate was to delete the row by hand, which left the
// discount, the debt and the reports out of step with each other.
//
// These tests pin the behaviour that makes the action safe to offer: money already taken blocks it,
// an already-replaced invoice blocks it, the reading is left alone, a discount granted for the
// period survives the reissue, and the reports stop counting the old invoice so the period is not
// billed twice.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_regen_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const invoicesRouter = require('../src/routes/invoices');
const { OFFICE_NAME } = require('../src/lib/collections');

const ZONE = 'الباروك';
const TABLES = ['receipt_payments', 'debt_settlements', 'discounts', 'debt_settlements', 'debts',
  'collector_settlements', 'collector_balances', 'client_operations', 'invoices', 'readings',
  'pricing', 'subscribers', 'users', 'zones'];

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
  try { await fn(); pass++; console.log(`  PASS  ${name}`); }
  catch (e) { fail++; console.log(`  FAIL  ${name}\n        ${e.message}`); }
}

const db = () => getDb();
const invoice = (id) => db().get('SELECT * FROM invoices WHERE id = ?', [id]);

/** A subscriber, a reading and one invoice for it, priced at `total`. */
function seed(total, opts = {}) {
  const d = db();
  const subscriberId = d.insert(
    "INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES ('عميل', ?, '10A', 10)",
    [ZONE]);
  const consumption = opts.consumption ?? 100;
  const readingId = d.insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date)
     VALUES (?, 2, 0, ?, ?, ?, 9, 2026, '2026-09-01')`,
    [subscriberId, consumption, consumption, opts.amountDue ?? total]);
  const invoiceId = d.insert(
    `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, issued, original_amount)
     VALUES (?, ?, ?, 0, ?, 'debt', ?, ?, ?)`,
    [readingId, subscriberId, total, total, opts.invoiceNumber ?? 1, opts.issued ?? 0, total]);
  return { invoiceId, subscriberId, readingId };
}

function clear() {
  for (const t of TABLES) { try { db().run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
  db().run("INSERT INTO users (name, phone, role, password, zone) VALUES (?, 'a', 'admin', 'x', ?)", ['مدير', ZONE]);
  db().run("INSERT INTO users (name, phone, role, password, zone) VALUES (?, 'c', 'collector', 'x', ?)", ['جابي', ZONE]);
  db().run("INSERT INTO users (name, phone, role, password, is_office) VALUES (?, 'o', 'admin', 'x', 1)", [OFFICE_NAME]);
  db().run("INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, '10A', 10, 1)", [ZONE]);
}

async function main() {
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/invoices', invoicesRouter);
  await new Promise(r => { server = app.listen(0, r); });
  adminToken = jwt.sign({ id: 1, name: 'مدير', role: 'admin' }, JWT_SECRET);
  collectorToken = jwt.sign({ id: 2, name: 'جابي', role: 'collector', zone: ZONE }, JWT_SECRET);

  await check('the invoice is replaced by a new one', async () => {
    clear();
    const { invoiceId, readingId } = seed(400);
    const res = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(res.status, 200, `regenerate failed: ${JSON.stringify(res.body)}`);
    assert.strictEqual(res.body.success, true);
    assert.notStrictEqual(res.body.invoice_id, invoiceId, 'it must raise a new invoice, not reuse the old');

    const fresh = invoice(res.body.invoice_id);
    assert.strictEqual(fresh.reading_id, readingId, 'the new invoice must sit on the same reading');
    assert.strictEqual(fresh.paid, 0);
    assert.strictEqual(fresh.status, 'debt');
  });

  await check('the new invoice is priced from today rates', async () => {
    clear();
    // Billed at 1100 before; the tier now says 10 monthly + 1/kwh over 100 kwh.
    const { invoiceId } = seed(1100, { consumption: 100, amountDue: 1100 });
    const res = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(res.body.original_amount, 110, `priced off the wrong tier: ${JSON.stringify(res.body)}`);
    assert.strictEqual(res.body.total, 110);
  });

  await check('the old invoice is retired so the period is not billed twice', async () => {
    clear();
    const { invoiceId } = seed(400);
    const res = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(invoice(invoiceId).superseded_by, res.body.invoice_id,
      'the old invoice is still visible, so the reports would count the month twice');

    // The reports filter on superseded_by, so this is the count they would see.
    const counted = db().get(
      'SELECT COUNT(*) as n FROM invoices i JOIN readings r ON i.reading_id = r.id WHERE r.month = 9 AND r.year = 2026 AND i.superseded_by IS NULL');
    assert.strictEqual(counted.n, 1, 'the reports still see both invoices');
  });

  await check('a paid invoice is refused', async () => {
    clear();
    const { invoiceId } = seed(400);
    db().run('UPDATE invoices SET paid = 50, remaining = 350, status = ? WHERE id = ?', ['partial', invoiceId]);
    const res = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(res.status, 400, 'a paid invoice was reissued, erasing the receipt');
    assert.match(res.body.error, /دفعة/);
    assert.strictEqual(invoice(invoiceId).superseded_by, null, 'the paid invoice was retired anyway');
  });

  await check('a fully paid invoice is refused', async () => {
    clear();
    const { invoiceId } = seed(400);
    db().run("UPDATE invoices SET paid = 400, remaining = 0, status = 'paid' WHERE id = ?", [invoiceId]);
    const res = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(res.status, 400);
  });

  await check('an invoice already replaced is refused', async () => {
    clear();
    const { invoiceId } = seed(400);
    db().run('UPDATE invoices SET superseded_by = 999 WHERE id = ?', [invoiceId]);
    const res = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(res.status, 400);
    assert.match(res.body.error, /مستبدلة/);
  });

  await check('a special invoice is refused, it has no reading to price from', async () => {
    clear();
    const { invoiceId } = seed(400);
    db().run('UPDATE invoices SET is_special = 1, reading_id = NULL WHERE id = ?', [invoiceId]);
    const res = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(res.status, 400);
    assert.match(res.body.error, /قراءة/);
  });

  await check('a collector cannot regenerate an invoice', async () => {
    clear();
    const { invoiceId } = seed(400);
    const res = await post(`/invoices/${invoiceId}/regenerate`, collectorToken);
    assert.strictEqual(res.status, 403, 'a collector was allowed to rewrite an invoice');
  });

  await check('nobody at all cannot regenerate an invoice', async () => {
    clear();
    const { invoiceId } = seed(400);
    const res = await post(`/invoices/${invoiceId}/regenerate`, null);
    assert.strictEqual(res.status, 401);
  });

  await check('the reading is left exactly as it was', async () => {
    clear();
    const { invoiceId, readingId } = seed(400, { consumption: 137 });
    const before = db().get('SELECT * FROM readings WHERE id = ?', [readingId]);
    await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    const after = db().get('SELECT * FROM readings WHERE id = ?', [readingId]);
    assert.deepStrictEqual(after, before, 'regenerating must not touch the meter reading');
  });

  await check('a discount on the old invoice moves onto the new one', async () => {
    clear();
    const { invoiceId, subscriberId } = seed(400);
    db().run("INSERT INTO discounts (subscriber_id, invoice_id, amount, reason, month, year, created_by) VALUES (?, ?, 50, 'خصم', 9, 2026, 1)",
      [subscriberId, invoiceId]);
    const res = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(res.body.discount, 50, `the discount was lost: ${JSON.stringify(res.body)}`);
    assert.strictEqual(res.body.total, 60, 'the new total ignored the discount');
    const moved = db().get('SELECT invoice_id FROM discounts WHERE subscriber_id = ?', [subscriberId]);
    assert.strictEqual(moved.invoice_id, res.body.invoice_id, 'the discount still points at the retired invoice');
  });

  await check('a discount waiting to be applied is picked up too', async () => {
    clear();
    const { invoiceId, subscriberId } = seed(400);
    db().run("INSERT INTO discounts (subscriber_id, invoice_id, amount, reason, month, year, created_by) VALUES (?, NULL, 25, 'خصم', 9, 2026, 1)",
      [subscriberId]);
    const res = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(res.body.discount, 25);
  });

  await check('a discount bigger than the new bill is capped, not written as a negative total', async () => {
    clear();
    // Repriced down to 110, but 400 of discount was granted against the old, larger bill.
    const { invoiceId, subscriberId } = seed(1100, { consumption: 100, amountDue: 1100 });
    db().run("INSERT INTO discounts (subscriber_id, invoice_id, amount, reason, month, year, created_by) VALUES (?, ?, 400, 'خصم', 9, 2026, 1)",
      [subscriberId, invoiceId]);
    const res = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(res.body.discount, 110, 'the discount was not capped to the bill');
    assert.strictEqual(res.body.discount_capped, 290);
    assert.strictEqual(res.body.total, 0, 'a total below zero was written');
    assert.strictEqual(invoice(res.body.invoice_id).remaining, 0);
  });

  await check('an open debt for the period is settled so it is not chased twice', async () => {
    clear();
    const { invoiceId, subscriberId } = seed(400);
    const debtId = db().insert(
      "INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, 400, 0, 9, 2026)",
      [subscriberId]);
    await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(db().get('SELECT settled FROM debts WHERE id = ?', [debtId]).settled, 1,
      'the old debt is still open against a retired invoice');
  });

  await check('regenerating a bill leaves an unrelated old debt of the period collectable', async () => {
    clear();
    const { invoiceId, subscriberId } = seed(400);
    // 120 is somebody else's money that happens to fall in the same month. Reissuing the 400 bill
    // used to settle every open debt of the period, so this 120 disappeared with nothing collected.
    const realDebt = db().insert(
      "INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, 120, 0, 9, 2026)",
      [subscriberId]);
    await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(db().get('SELECT settled FROM debts WHERE id = ?', [realDebt]).settled, 0,
      'an unrelated old debt was written off without taking any money');
  });

  await check('the new invoice is readable through the normal route', async () => {
    clear();
    const { invoiceId } = seed(400);
    const res = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    const read = await get(`/invoices/${res.body.invoice_id}`, adminToken);
    assert.strictEqual(read.status, 200);
    assert.strictEqual(read.body.id, res.body.invoice_id);
  });

  await check('an invoice number is not reused', async () => {
    clear();
    const first = seed(400, { invoiceNumber: 7 });
    const res = await post(`/invoices/${first.invoiceId}/regenerate`, adminToken);
    assert.ok(res.body.invoice_number > 7, `reused invoice number ${res.body.invoice_number}`);
  });

  await check('a missing invoice is a 404', async () => {
    clear();
    const res = await post('/invoices/999999/regenerate', adminToken);
    assert.strictEqual(res.status, 404);
  });

  await check('regenerating twice does not stack up bills', async () => {
    clear();
    const { invoiceId } = seed(400);
    const first = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(first.status, 200);
    // The old one is now retired, so it cannot be regenerated again.
    const second = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(second.status, 400);
    const live = db().get(
      'SELECT COUNT(*) as n FROM invoices i JOIN readings r ON i.reading_id = r.id WHERE r.month = 9 AND r.year = 2026 AND i.superseded_by IS NULL');
    assert.strictEqual(live.n, 1, 'more than one live invoice for the same period');
  });

  server.close();
  try { fs.unlinkSync(TMP_DB); } catch (e) { /* best effort */ }
  console.log(`\n${pass}/${pass + fail} passed`);
  process.exit(fail ? 1 : 0);
}

main().catch(e => { console.error(e); process.exit(1); });