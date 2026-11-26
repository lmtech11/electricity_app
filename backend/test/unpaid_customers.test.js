// The collector needs a list of who has not paid, with a number to send the receipt to.
//
// Two things are pinned here, both found the hard way. First, a customer whose bill is unpaid and
// who has no arrears row at all must still be on the list: the office's own debtors screen is built
// from open debts and leaves those people out, which is most of the unpaid customers. Second, the
// list must not count a bill's own remainder twice, since it is already the invoice figure, or the
// collector asks for money that was already counted.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_unpaid_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const debtsRouter = require('../src/routes/debts');

const ZONE = 'الباروك';
const OTHER_ZONE = 'طرابلس';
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
const get = (p, t) => request('GET', p, t);

async function check(name, fn) {
  try { await fn(); passed++; console.log(`  PASS  ${name}`); }
  catch (e) { fail++; console.log(`  FAIL  ${name}\n        ${e.message}`); }
}

const db = () => getDb();

function clear() {
  for (const t of TABLES) { try { db().run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
  db().run("INSERT INTO users (name, phone, role, password, zone) VALUES ('مدير', 'a', 'admin', 'x', ?)", [ZONE]);
  db().run("INSERT INTO users (name, phone, role, password, zone) VALUES ('جابي', 'c', 'collector', 'x', ?)", [ZONE]);
  db().run("INSERT INTO users (name, phone, role, password, zone) VALUES ('جابي آخر', 'd', 'collector', 'x', ?)", [OTHER_ZONE]);
}

/**
 * A subscriber with one bill for 9/2026.
 *
 * opts.total is the bill, opts.paid what has been taken on it. The bill's own debt row is created
 * the way the app creates it, with invoice_id pointing at the bill, so the test sees the same shape
 * of data the server writes in anger.
 */
function seed({ name = 'عميل', zone = ZONE, phone = '', total = 0, paid = 0, debts = [], install = 0, installPaid = 1, hood = null } = {}) {
  const d = db();
  const sid = d.insert(
    "INSERT INTO subscribers (name, zone, ampere, phone, neighborhood, installation_value, installation_paid) VALUES (?, ?, '6A', ?, ?, ?, ?)",
    [name, zone, phone, hood, install, installPaid]);
  let invoiceId = null;
  if (total > 0) {
    const rid = d.insert(
      `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date)
       VALUES (?, 2, 0, 100, 100, ?, 9, 2026, '2026-09-01')`, [sid, total]);
    invoiceId = d.insert(
      `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, issued, original_amount)
       VALUES (?, ?, ?, ?, ?, ?, 1, 1, ?)`, [rid, sid, total, paid, total - paid, paid >= total ? 'paid' : 'debt']);
    if (total - paid > 0.005) {
      d.insert(
        'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, invoice_id) VALUES (?, ?, 0, 9, 2026, ?)',
        [sid, total - paid, invoiceId]);
    }
  }
  for (const debt of debts) {
    d.insert('INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, ?, 0, ?, ?)',
      [sid, debt.amount, debt.month || 8, debt.year || 2026]);
  }
  return { subscriberId: sid, invoiceId };
}

async function main() {
  try { fs.rmSync(TMP_DB, { force: true }); } catch (e) { /* first run */ }
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/debts', debtsRouter);
  await new Promise(r => { server = app.listen(0, r); });
  adminToken = jwt.sign({ id: 1, name: 'مدير', role: 'admin', zone: ZONE }, JWT_SECRET);
  collectorToken = jwt.sign({ id: 2, name: 'جابي', role: 'collector', zone: ZONE }, JWT_SECRET);

  await check('a customer who only has an unpaid bill is on the list', async () => {
    // The case the office screen misses: 50 of bill, nothing paid, no arrears row at all.
    clear();
    const { subscriberId } = seed({ name: 'مدين بفاتورة فقط', total: 50, paid: 0 });
    const res = await get('/debts/unpaid-customers', collectorToken);
    assert.strictEqual(res.status, 200);
    const row = res.body.customers.find(c => c.subscriber_id === subscriberId);
    assert.ok(row, 'a customer owing only their bill is missing from the list');
    assert.strictEqual(row.invoice.remaining, 50);
    assert.strictEqual(row.old_debt_total, 0);
    assert.strictEqual(row.total_due, 50);
  });

  await check('the bill own remainder is not added again as old debt', async () => {
    // seed() creates the linked debt row the way the server does, so a naive sum of every open debt
    // would report 100 here for a 50 bill. The collector would ask for double.
    clear();
    seed({ name: 'مدين واحد', total: 50, paid: 0, debts: [{ amount: 30 }] });
    const res = await get('/debts/unpaid-customers', collectorToken);
    const row = res.body.customers[0];
    assert.strictEqual(row.invoice.remaining, 50, 'the bill remainder');
    assert.strictEqual(row.old_debt_total, 30, 'only the unlinked arrears count as old debt');
    assert.strictEqual(row.total_due, 80, 'the figure the collector asks for');
  });

  await check('an unpaid installation value counts towards the total', async () => {
    clear();
    seed({ name: 'بدون توصيل', total: 40, paid: 0, install: 25, installPaid: 0 });
    const res = await get('/debts/unpaid-customers', collectorToken);
    assert.strictEqual(res.body.customers[0].total_due, 65);
  });

  await check('a fully paid customer is left off the list', async () => {
    clear();
    seed({ name: 'مدفع', total: 50, paid: 50 });
    const res = await get('/debts/unpaid-customers', collectorToken);
    assert.strictEqual(res.body.customers.length, 0, 'a paid customer is still being chased');
  });

  await check('the phone number the office has on file travels with the row', async () => {
    clear();
    seed({ name: 'لديه رقم', total: 30, paid: 0, phone: '03 123 456' });
    const res = await get('/debts/unpaid-customers', collectorToken);
    assert.strictEqual(res.body.customers[0].phone, '03 123 456');
    assert.strictEqual(res.body.without_phone, 0);
  });

  await check('a customer with no number is counted rather than silently sent to', async () => {
    clear();
    seed({ name: 'بلا رقم', total: 30, paid: 0, phone: '' });
    const res = await get('/debts/unpaid-customers', collectorToken);
    assert.strictEqual(res.body.customers[0].phone, '');
    assert.strictEqual(res.body.without_phone, 1, 'the office is not told a receipt cannot be sent');
  });

  await check('the newest open bill is the one reported', async () => {
    clear();
    const { subscriberId } = seed({ name: 'له فاتورتان', total: 60, paid: 0 });
    // An older bill left open alongside it. Reporting the older one would chase the wrong figure.
    const d = db();
    const rid = d.insert(
      `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date)
       VALUES (?, 2, 0, 100, 100, 20, 8, 2026, '2026-08-01')`, [subscriberId]);
    d.insert(
      `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, issued, original_amount)
       VALUES (?, ?, 20, 0, 20, 'debt', 2, 1, 20)`, [rid, subscriberId]);
    const res = await get('/debts/unpaid-customers', collectorToken);
    assert.strictEqual(res.body.customers[0].invoice.month, 9, 'the wrong bill is reported');
    assert.strictEqual(res.body.customers[0].invoice.remaining, 60);
  });

  await check('searching by phone ignores the punctuation the office saved it with', async () => {
    // The collector reads "03/123/456" off a card and types 03123456. Matching the raw string would
    // find nobody.
    clear();
    seed({ name: 'رقمه مقطع', total: 30, paid: 0, phone: '03/123/456' });
    const hit = await get('/debts/unpaid-customers?search=03123456', collectorToken);
    assert.strictEqual(hit.body.customers.length, 1, 'the number typed without separators found nobody');
    const miss = await get('/debts/unpaid-customers?search=031111111', collectorToken);
    assert.strictEqual(miss.body.customers.length, 0);
  });

  await check('searching by name works too', async () => {
    clear();
    seed({ name: 'حسين Julius', total: 30, paid: 0 });
    const res = await get('/debts/unpaid-customers?search=julius', collectorToken);
    assert.strictEqual(res.body.customers.length, 1);
  });

  await check('a collector cannot read another zone by asking for it', async () => {
    // The zone comes from the token, so a collector who edits the url still only sees their own.
    clear();
    seed({ name: 'من منطقتي', zone: ZONE, total: 30, paid: 0 });
    seed({ name: 'من منطقة أخرى', zone: OTHER_ZONE, total: 30, paid: 0 });
    const res = await get(`/debts/unpaid-customers?zone=${encodeURIComponent(OTHER_ZONE)}`, collectorToken);
    assert.strictEqual(res.body.customers.length, 1, 'a collector read outside their zone');
    assert.strictEqual(res.body.customers[0].subscriber_name, 'من منطقتي');
  });

  await check('a collector is limited to their own neighborhoods', async () => {
    clear();
    seed({ name: 'حي أ', total: 30, paid: 0, hood: 'أ/1' });
    seed({ name: 'حي ب', total: 30, paid: 0, hood: 'ب/2' });
    const scoped = jwt.sign({ id: 22, name: 'جابي', role: 'collector', zone: ZONE, neighborhood: 'أ' }, JWT_SECRET);
    const res = await get('/debts/unpaid-customers', scoped);
    assert.strictEqual(res.body.customers.length, 1, 'a collector was shown a neighborhood they do not cover');
    assert.strictEqual(res.body.customers[0].subscriber_name, 'حي أ');
  });

  await check('the list is ordered by what is owed, biggest first', async () => {
    clear();
    seed({ name: 'صغير', total: 10, paid: 0 });
    seed({ name: 'كبير', total: 300, paid: 0 });
    const res = await get('/debts/unpaid-customers', collectorToken);
    assert.strictEqual(res.body.customers[0].subscriber_name, 'كبير');
    assert.strictEqual(res.body.total, 310, 'the summary total does not match the rows');
  });

  await check('nobody at all is refused', async () => {
    clear();
    const res = await get('/debts/unpaid-customers', null);
    assert.strictEqual(res.status, 401);
  });

  await check('a bill replaced by a newer one is not chased twice', async () => {
    clear();
    const { subscriberId, invoiceId } = seed({ name: 'فاتورة مستبدلة', total: 50, paid: 0 });
    db().run('UPDATE invoices SET superseded_by = ? WHERE id = ?', [invoiceId, invoiceId]);
    const res = await get('/debts/unpaid-customers', collectorToken);
    assert.strictEqual(res.body.customers.length, 0, 'a retired bill is still being chased');
  });

  server.close();
  console.log(`\n${passed} passed, ${fail} failed`);
  process.exit(fail > 0 ? 1 : 0);
}

main().catch(e => { console.error(e); process.exit(1); });