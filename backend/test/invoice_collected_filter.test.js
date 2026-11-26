// The فواتير filter must follow who took the money, not who read the meter.
//
// One collector can read a subscriber's meter while another closes the receipt, and the office
// filters the page on the man who collected. Filtering on readings.collector_id answered the wrong
// question and hid invoices the selected collector had actually collected (and showed ones he only
// read). These tests pin the collected_by filter to receipt_payments and check the collected summary
// that the page shows above the list.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_collected_filter_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const invoicesRouter = require('../src/routes/invoices');

const ZONE = 'الباروك';
const TABLES = ['receipt_payments', 'collector_settlements', 'collector_balances', 'client_operations',
  'debt_settlements', 'discounts', 'debts', 'invoices', 'readings', 'subscribers', 'users'];

let server, adminToken, passed = 0, fail = 0;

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
const db = () => getDb();

async function check(name, fn) {
  try { await fn(); passed++; console.log(`  PASS  ${name}`); }
  catch (e) { fail++; console.log(`  FAIL  ${name}\n        ${e.message}`); }
}

// Readers and collectors are separate accounts on purpose: the bug only appears when they differ.
const READER = 2;   // حسّان reads the meters
const COLLECTOR = 3; // وسام takes the money

function clear() {
  for (const t of TABLES) { try { db().run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
  db().run("INSERT INTO users (id, name, phone, role, password, zone) VALUES (1, 'مدير', 'a', 'admin', 'x', ?)", [ZONE]);
  db().run("INSERT INTO users (id, name, phone, role, password, zone) VALUES (?, 'حسّان', 'r', 'collector', 'x', ?)", [READER, ZONE]);
  db().run("INSERT INTO users (id, name, phone, role, password, zone) VALUES (?, 'وسام', 'c', 'collector', 'x', ?)", [COLLECTOR, ZONE]);
}

/** A subscriber with one 9/2026 invoice, read by [reader] and optionally collected by [collectedBy]. */
function seed({ name = 'عميل', total = 100, collectedBy = null, amount = 100 } = {}) {
  const d = db();
  const sid = d.insert('INSERT INTO subscribers (name, zone, ampere) VALUES (?, ?, ?)', [name, ZONE, '6A']);
  const rid = d.insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date)
     VALUES (?, ?, 0, 100, 100, ?, 9, 2026, '2026-09-01')`, [sid, READER, total]);
  const iid = d.insert(
    `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, issued, original_amount)
     VALUES (?, ?, ?, 0, ?, 'debt', 1, 1, ?)`, [rid, sid, total, total, total]);
  if (collectedBy != null) {
    d.insert(
      `INSERT INTO receipt_payments (invoice_id, subscriber_id, collector_id, amount, source, paid_at, invoice_amount, debt_amount)
       VALUES (?, ?, ?, ?, 'collector', '2026-09-10 10:00:00', ?, 0)`, [iid, sid, collectedBy, amount, amount]);
  }
  return { subscriberId: sid, invoiceId: iid };
}

const names = (body) => (body.invoices || []).map(i => i.subscriber_name).sort();

async function main() {
  try { fs.rmSync(TMP_DB, { force: true }); } catch (e) { /* first run */ }
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/invoices', invoicesRouter);
  await new Promise(r => { server = app.listen(0, r); });
  adminToken = jwt.sign({ id: 1, name: 'مدير', role: 'admin' }, JWT_SECRET);

  await check('collected_by returns only the invoices that account actually collected', async () => {
    clear();
    seed({ name: 'دفعها وسام', collectedBy: COLLECTOR });
    seed({ name: 'قرأها وسام فقط', collectedBy: null });
    const res = await get(`/invoices?month=9&year=2026&collected_by=${COLLECTOR}`, adminToken);
    assert.strictEqual(res.status, 200, JSON.stringify(res.body));
    assert.deepStrictEqual(names(res.body), ['دفعها وسام'], 'filter did not follow the receipt');
  });

  await check('an invoice read by the collector but collected by someone else is not listed for him', async () => {
    clear();
    seed({ name: 'قرأها حسّان', collectedBy: null });
    const res = await get(`/invoices?month=9&year=2026&collected_by=${COLLECTOR}`, adminToken);
    assert.deepStrictEqual(names(res.body), [], 'a reading is not a collection');
  });

  await check('the collected summary counts the selected collector receipts, not invoice status', async () => {
    clear();
    seed({ name: 'أ', collectedBy: COLLECTOR, amount: 40 });
    seed({ name: 'ب', collectedBy: COLLECTOR, amount: 25 });
    seed({ name: 'ج', collectedBy: null });
    const res = await get(`/invoices?month=9&year=2026&collected_by=${COLLECTOR}`, adminToken);
    assert.strictEqual(res.body.summary.collected.count, 2, 'two invoices were collected');
    assert.strictEqual(res.body.summary.collected.total, 65, '40 + 25 taken');
  });

  await check('the summary respects the month, so another month does not pad the total', async () => {
    clear();
    const d = db();
    // One collection this month, one in August.
    seed({ name: 'هذا الشهر', collectedBy: COLLECTOR, amount: 30 });
    const sid = d.insert("INSERT INTO subscribers (name, zone, ampere) VALUES ('الشهر الماضي', ?, '6A')", [ZONE]);
    const rid = d.insert(
      `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year)
       VALUES (?, ?, 0, 10, 10, 20, 8, 2026)`, [sid, READER]);
    const iid = d.insert(
      `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, issued, original_amount)
       VALUES (?, ?, 20, 20, 0, 'paid', 2, 1, 20)`, [rid, sid]);
    d.insert(
      `INSERT INTO receipt_payments (invoice_id, subscriber_id, collector_id, amount, source, paid_at, invoice_amount, debt_amount)
       VALUES (?, ?, ?, 20, 'collector', '2026-08-10 10:00:00', 20, 0)`, [iid, sid, COLLECTOR]);

    const res = await get(`/invoices?month=9&year=2026&collected_by=${COLLECTOR}`, adminToken);
    assert.strictEqual(res.body.summary.collected.count, 1);
    assert.strictEqual(res.body.summary.collected.total, 30, 'August money leaked into September');
  });

  await check('without collected_by the collected summary covers every account', async () => {
    clear();
    seed({ name: 'أ', collectedBy: COLLECTOR, amount: 40 });
    seed({ name: 'ب', collectedBy: READER, amount: 10 });
    const res = await get('/invoices?month=9&year=2026', adminToken);
    assert.strictEqual(res.body.summary.collected.count, 2);
    assert.strictEqual(res.body.summary.collected.total, 50);
  });

  await check('collector_id still filters on the reader, so the two filters stay independent', async () => {
    clear();
    seed({ name: 'قرأها حسّان', collectedBy: COLLECTOR });
    const res = await get(`/invoices?month=9&year=2026&collector_id=${READER}`, adminToken);
    assert.deepStrictEqual(names(res.body), ['قرأها حسّان'], 'the reader filter lost its meaning');
  });

  await check('the list carries who collected, so the card can label the two names apart', async () => {
    clear();
    seed({ name: 'عميل', collectedBy: COLLECTOR });
    const res = await get(`/invoices?month=9&year=2026`, adminToken);
    assert.strictEqual(res.body.invoices[0].collector_name, 'حسّان', 'reader name missing');
    assert.strictEqual(res.body.invoices[0].collected_by_name, 'وسام', 'collector name missing');
  });

  console.log(`\n${passed}/${passed + fail} passed`);
  server.close();
  try { fs.unlinkSync(TMP_DB); } catch (e) { /* best effort */ }
  process.exit(fail ? 1 : 0);
}
main().catch(err => { console.error(err); server?.close(); process.exit(1); });
