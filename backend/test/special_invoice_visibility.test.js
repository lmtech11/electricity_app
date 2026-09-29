// Tests for special invoices ("فواتير خاصة") being private to the admin.
//
// A special invoice is raised privately by the admin for an individual account. A collector must
// never be shown one, must not be able to open one by guessing its id, and must not be able to
// mark one as printed. Admins keep full visibility everywhere.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_special_invoice_test_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const invoicesRouter = require('../src/routes/invoices');

const cases = [];
const testCase = (name, fn) => cases.push([name, fn]);

let server;
let adminToken;
let collectorToken;

const ZONE = 'test-zone';
const M = 9;
const Y = 2026;
const TABLES = [
  'receipt_payments', 'collector_settlements', 'collector_balances', 'client_operations',
  'reading_corrections', 'discounts', 'invoices', 'debts', 'debt_settlements', 'readings',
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

const get = (p, t) => request('GET', p, t);
const post = (p, t) => request('POST', p, t);

/** Creates a reading plus an invoice. isSpecial mirrors the /api/invoices/special flow. */
function addInvoice(subId, total, { isSpecial = false, issued = 1, paid = 0 } = {}) {
  const db = getDb();
  const readingId = db.insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date)
     VALUES (?, 2, 0, 100, 100, ?, ?, ?, '2026-09-27')`, [subId, total, M, Y]);
  const id = db.insert(
    `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, issued, is_special)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
    [readingId, subId, total, paid, total - paid, paid >= total ? 'paid' : 'debt', issued, isSpecial ? 1 : 0]);
  return { id, readingId };
}

function seed() {
  const db = getDb();
  for (const t of TABLES) { try { db.run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
  db.run("INSERT INTO zones (id, name) VALUES (1, ?)", [ZONE]);
  db.run("INSERT INTO users (id, name, phone, role, password) VALUES (1, 'Admin', '0000', 'admin', 'x')");
  db.run("INSERT INTO users (id, name, phone, role, password) VALUES (2, 'Col', '1111', 'collector', 'x')");
  db.run("INSERT INTO subscribers (id, name, zone, zone_id, ampere, is_active) VALUES (1, 'SubOne', ?, 1, '10A', 1)", [ZONE]);
  db.run("INSERT INTO subscribers (id, name, zone, zone_id, ampere, is_active) VALUES (2, 'SubTwo', ?, 1, '10A', 1)", [ZONE]);
}

const listUrl = `?zone=${encodeURIComponent(ZONE)}&month=${M}&year=${Y}`;

const setup = async () => {
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/invoices', invoicesRouter);
  server = await new Promise(resolve => {
    const s = app.listen(0, '127.0.0.1', () => resolve(s));
  });
  adminToken = jwt.sign({ id: 1, name: 'Admin', role: 'admin' }, JWT_SECRET);
  collectorToken = jwt.sign({ id: 2, name: 'Col', role: 'collector' }, JWT_SECRET);
};

const teardown = () => {
  server?.closeAllConnections?.();
  server?.close();
  try { fs.unlinkSync(TMP_DB); } catch (e) { /* best effort */ }
};

// ---------------------------------------------------------------------------

testCase('a special invoice is not in the collector list, but is in the admin list', async () => {
  seed();
  const normal = addInvoice(1, 100, { paid: 100 });
  const special = addInvoice(2, 900, { isSpecial: true, paid: 900 });

  const asCollector = (await get(`/invoices${listUrl}`, collectorToken)).body.invoices;
  const collectorIds = asCollector.map(i => i.id);
  assert.ok(collectorIds.includes(normal.id), 'the normal invoice is still listed');
  assert.ok(!collectorIds.includes(special.id), 'the special invoice must not be listed');
  assert.strictEqual(asCollector.length, 1);

  const asAdmin = (await get(`/invoices${listUrl}`, adminToken)).body.invoices;
  assert.ok(asAdmin.map(i => i.id).includes(special.id), 'the admin still sees it');
  assert.strictEqual(asAdmin.length, 2);
});

testCase('the collector totals exclude the special invoice', async () => {
  seed();
  addInvoice(1, 100, { paid: 100 });
  addInvoice(2, 900, { isSpecial: true, paid: 900 });

  const asCollector = (await get(`/invoices${listUrl}`, collectorToken)).body.summary;
  assert.strictEqual(asCollector.paid.count, 1, 'one paid invoice, not two');
  assert.strictEqual(asCollector.paid.total, 100, 'the special money is not in the collector total');

  const asAdmin = (await get(`/invoices${listUrl}`, adminToken)).body.summary;
  assert.strictEqual(asAdmin.paid.count, 2);
  assert.strictEqual(asAdmin.paid.total, 1000);
});

testCase('an unpaid special invoice is not in the collector debtor list either', async () => {
  seed();
  addInvoice(1, 100, { paid: 0 });
  addInvoice(2, 900, { isSpecial: true, paid: 0 });

  const asCollector = (await get(`/invoices${listUrl}&status=debt`, collectorToken)).body.invoices;
  assert.strictEqual(asCollector.length, 1, 'only the normal unpaid invoice');
  assert.strictEqual(asCollector[0].total, 100);

  const asAdmin = (await get(`/invoices${listUrl}&status=debt`, adminToken)).body.invoices;
  assert.strictEqual(asAdmin.length, 2);
});

testCase('a collector asking for a subscriber invoice gets nothing when it is special', async () => {
  seed();
  addInvoice(1, 100, { paid: 0 });
  addInvoice(2, 900, { isSpecial: true, paid: 0 });

  const normal = await get(`/invoices/subscriber/1?month=${M}&year=${Y}`, collectorToken);
  assert.strictEqual(normal.body.exists, true, 'the normal invoice is collectable');

  const special = await get(`/invoices/subscriber/2?month=${M}&year=${Y}`, collectorToken);
  assert.strictEqual(special.body.exists, false, 'a special invoice must read as if there is none');

  const asAdmin = await get(`/invoices/subscriber/2?month=${M}&year=${Y}`, adminToken);
  assert.strictEqual(asAdmin.body.exists, true, 'the admin can still open it');
});

testCase('a collector cannot open a special invoice by id', async () => {
  seed();
  const special = addInvoice(2, 900, { isSpecial: true });

  const res = await get(`/invoices/${special.id}`, collectorToken);
  assert.strictEqual(res.status, 404, 'a special invoice is not found for a collector');
  assert.ok(!JSON.stringify(res.body).includes('900'), 'no amount leaks through the error');

  const asAdmin = await get(`/invoices/${special.id}`, adminToken);
  assert.strictEqual(asAdmin.status, 200, 'the admin can open it');
  assert.strictEqual(Number(asAdmin.body.total), 900);
});

testCase('a collector cannot mark a special invoice as printed', async () => {
  seed();
  const special = addInvoice(2, 900, { isSpecial: true });

  const res = await post(`/invoices/${special.id}/mark-printed`, collectorToken);
  assert.strictEqual(res.status, 404, 'refused');
  const row = getDb().get('SELECT printed FROM invoices WHERE id = ?', [special.id]);
  assert.ok(!row.printed, 'it must not be marked printed by a collector');

  const asAdmin = await post(`/invoices/${special.id}/mark-printed`, adminToken);
  assert.strictEqual(asAdmin.status, 200, 'the admin can still print it');
  assert.strictEqual(getDb().get('SELECT printed FROM invoices WHERE id = ?', [special.id]).printed, 1);
});

testCase('the admin special-invoice list is unaffected', async () => {
  seed();
  addInvoice(2, 900, { isSpecial: true });
  const res = await get(`/invoices/special/list`, adminToken);
  assert.strictEqual(res.status, 200, 'the فواتير خاصة tab still works');
  const list = Array.isArray(res.body) ? res.body : (res.body.invoices || []);
  assert.strictEqual(list.length, 1, 'the admin still finds the special invoice there');
  assert.strictEqual(Number(list[0].total), 900);
});

testCase('an invoice row that predates the special flag is treated as normal', async () => {
  seed();
  const normal = addInvoice(1, 100, { paid: 100 });
  getDb().run('UPDATE invoices SET is_special = NULL WHERE id = ?', [normal.id]);

  const asCollector = (await get(`/invoices${listUrl}`, collectorToken)).body.invoices;
  assert.strictEqual(asCollector.length, 1, 'a NULL flag must not hide a normal invoice');
  assert.strictEqual(asCollector[0].id, normal.id);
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
