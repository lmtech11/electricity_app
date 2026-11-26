// A month billed by mistake has to be removable as a whole, leaving nothing that still counts: no
// invoice, no debt, and no retired row quietly stopping the month from being billed again.
//
// These tests pin that, and pin the cases where wiping would lose somebody's money and must be
// refused instead.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_wipe_period_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const invoicesRouter = require('../src/routes/invoices');

const ZONE = 'الباروك';
const OTHER_ZONE = 'بيصور';
const TABLES = ['receipt_payments', 'debt_settlements', 'discounts', 'debts', 'invoices', 'readings', 'subscribers'];

let server, adminToken, collectorToken, passed = 0, fail = 0;

function post(urlPath, token, body) {
  return new Promise((resolve, reject) => {
    const data = JSON.stringify(body || {});
    const req = http.request({
      host: '127.0.0.1', port: server.address().port, method: 'POST', path: urlPath,
      headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    }, res => {
      let raw = '';
      res.on('data', c => (raw += c));
      res.on('end', () => { let json = null; try { json = JSON.parse(raw); } catch (e) { /* empty */ } resolve({ status: res.statusCode, body: json }); });
    });
    req.on('error', reject);
    req.write(data);
    req.end();
  });
}

async function check(name, fn) {
  try { clear(); await fn(); passed++; console.log(`  PASS  ${name}`); }
  catch (e) { fail++; console.log(`  FAIL  ${name}\n        ${e.message}`); }
}

const db = () => getDb();
const count = (table) => db().get(`SELECT COUNT(*) as c FROM ${table}`).c;
const wipe = (extra = {}, token = adminToken) =>
  post('/invoices/wipe-period', token, { zone: ZONE, month: 10, year: 2026, ...extra });

function seed({ zone = ZONE, month = 10, total = 120 } = {}) {
  const d = db();
  const subscriberId = d.insert("INSERT INTO subscribers (name, zone, ampere) VALUES ('منير', ?, '10A')", [zone]);
  const readingId = d.insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date)
     VALUES (?, 2, 0, 100, 100, ?, ?, 2026, '2026-10-01')`, [subscriberId, total, month]);
  const invoiceId = d.insert(
    `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, issued, original_amount)
     VALUES (?, ?, ?, 0, ?, 'debt', 1, 1, ?)`, [readingId, subscriberId, total, total, total]);
  return { subscriberId, readingId, invoiceId, month };
}

function addDebt({ subscriberId, invoiceId = null, amount, month = 10, settled = 0 }) {
  return db().insert(
    `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, invoice_id)
     VALUES (?, ?, ?, ?, 2026, ?)`, [subscriberId, amount, settled, month, invoiceId]);
}

function clear() {
  for (const t of TABLES) db().run(`DELETE FROM ${t}`);
}

async function main() {
  try { fs.rmSync(TMP_DB, { force: true }); } catch (e) { /* first run */ }
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/invoices', invoicesRouter);
  await new Promise(r => { server = app.listen(0, r); });
  adminToken = jwt.sign({ id: 1, name: 'مدير', role: 'admin' }, JWT_SECRET);
  collectorToken = jwt.sign({ id: 2, name: 'جابي', role: 'collector', zone: ZONE }, JWT_SECRET);

  await check('every invoice of the month goes, and its own debts with it', async () => {
    const a = seed();
    const b = seed();
    addDebt({ subscriberId: a.subscriberId, invoiceId: a.invoiceId, amount: 120 });
    addDebt({ subscriberId: b.subscriberId, invoiceId: b.invoiceId, amount: 120, settled: 1 });
    const res = await wipe();
    assert.strictEqual(res.status, 200, JSON.stringify(res.body));
    assert.strictEqual(res.body.invoices, 2);
    assert.strictEqual(count('invoices'), 0, 'an invoice survived');
    assert.strictEqual(count('debts'), 0, 'a debt survived and would still be chased');
  });

  await check('another month and another zone are not touched', async () => {
    seed();
    const september = seed({ month: 9 });
    const elsewhere = seed({ zone: OTHER_ZONE });
    addDebt({ subscriberId: september.subscriberId, invoiceId: september.invoiceId, amount: 120, month: 9 });
    await wipe();
    assert.strictEqual(count('invoices'), 2);
    assert.ok(db().get('SELECT id FROM invoices WHERE id = ?', [september.invoiceId]), 'September was wiped');
    assert.ok(db().get('SELECT id FROM invoices WHERE id = ?', [elsewhere.invoiceId]), 'the other zone was wiped');
    assert.strictEqual(count('debts'), 1, "September's debt was wiped");
  });

  await check('readings stay, and the month can be billed again', async () => {
    seed();
    await wipe();
    assert.strictEqual(count('readings'), 1, 'the reading was deleted');
    const res = await post('/invoices/generate-batch', adminToken, { zone: ZONE, month: 10, year: 2026 });
    assert.strictEqual(res.body.created, 1, 'the month could not be billed again');
  });

  await check('a retired invoice goes too, so it cannot block billing again', async () => {
    const { invoiceId } = seed();
    const regen = await post(`/invoices/${invoiceId}/regenerate`, adminToken);
    assert.strictEqual(regen.status, 200, JSON.stringify(regen.body));
    await wipe();
    assert.strictEqual(count('invoices'), 0, 'the retired row survived');
    const res = await post('/invoices/generate-batch', adminToken, { zone: ZONE, month: 10, year: 2026 });
    assert.strictEqual(res.body.created, 1, 'the retired row still holds the reading');
  });

  await check('a real old debt of the same month stays', async () => {
    const { subscriberId } = seed({ total: 120 });
    const real = addDebt({ subscriberId, amount: 75 });
    await wipe();
    assert.ok(db().get('SELECT id FROM debts WHERE id = ?', [real]), 'genuine arrears were erased');
  });

  await check("a bill's unlinked remainder from before debts carried their invoice goes", async () => {
    const { subscriberId } = seed({ total: 120 });
    addDebt({ subscriberId, amount: 120 });
    await wipe();
    assert.strictEqual(count('debts'), 0, 'the bill would be chased twice after billing again');
  });

  await check('a discount is released and picked up by the next bill', async () => {
    const { subscriberId, invoiceId } = seed({ total: 120 });
    db().run(`INSERT INTO discounts (subscriber_id, invoice_id, amount, reason, month, year, created_by)
              VALUES (?, ?, 20, 'خصم', 10, 2026, 1)`, [subscriberId, invoiceId]);
    const res = await wipe();
    assert.strictEqual(res.body.discounts_released, 1);
    assert.strictEqual(db().get('SELECT invoice_id FROM discounts').invoice_id, null);
  });

  await check('a month with a receipt is refused whole, and names the invoice', async () => {
    const paid = seed();
    seed();
    db().run("UPDATE invoices SET paid = 50, remaining = 70, status = 'partial' WHERE id = ?", [paid.invoiceId]);
    db().run(`INSERT INTO receipt_payments (invoice_id, subscriber_id, collector_id, amount, source)
              VALUES (?, ?, 2, 50, 'collector')`, [paid.invoiceId, paid.subscriberId]);
    const res = await wipe();
    assert.strictEqual(res.status, 400);
    assert.strictEqual(res.body.blocked.length, 1);
    assert.strictEqual(res.body.blocked[0].invoice_id, paid.invoiceId);
    assert.strictEqual(count('invoices'), 2, 'part of the month was wiped anyway');
    assert.strictEqual(count('receipt_payments'), 1, 'a receipt was erased');
  });

  await check('a settlement against one of its debts is refused too', async () => {
    const { subscriberId, invoiceId } = seed();
    const debtId = addDebt({ subscriberId, invoiceId, amount: 120, settled: 1 });
    db().run('INSERT INTO debt_settlements (debt_id, subscriber_id, amount) VALUES (?, ?, 120)', [debtId, subscriberId]);
    const res = await wipe();
    assert.strictEqual(res.status, 400);
    assert.strictEqual(count('debts'), 1);
  });

  await check('a dry run reports the month and changes nothing', async () => {
    const { subscriberId, invoiceId } = seed({ total: 120 });
    seed({ total: 80 });
    addDebt({ subscriberId, invoiceId, amount: 120 });
    const res = await wipe({ dry_run: true });
    assert.strictEqual(res.status, 200);
    assert.strictEqual(res.body.invoices, 2);
    assert.strictEqual(res.body.total, 200);
    assert.strictEqual(res.body.debts_removed, 1);
    assert.strictEqual(count('invoices'), 2, 'the dry run deleted invoices');
    assert.strictEqual(count('debts'), 1, 'the dry run deleted debts');
  });

  await check('a collector cannot wipe a month', async () => {
    seed();
    const res = await wipe({}, collectorToken);
    assert.strictEqual(res.status, 403, `status ${res.status}`);
    assert.strictEqual(count('invoices'), 1);
  });

  server.close();
  try { fs.rmSync(TMP_DB, { force: true }); } catch (e) { /* best effort */ }
  console.log(fail === 0 ? `\n${passed}/${passed} passed` : `\n${passed} passed, ${fail} failed`);
  process.exit(fail === 0 ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
