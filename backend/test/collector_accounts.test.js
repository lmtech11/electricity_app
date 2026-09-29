// Tests for the receipt-attribution work: every collector gets their own account, money is
// credited to whoever CLOSES the receipt, the office books everything the admin closes, and
// "فواتير خاصة" can price an invoice independently of the settings table.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_collectors_test_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const usersRouter = require('../src/routes/users');
const invoicesRouter = require('../src/routes/invoices');
const paymentsRouter = require('../src/routes/payments');
const { getOfficeId } = require('../src/lib/collections');

const cases = [];
const testCase = (name, fn) => cases.push([name, fn]);

let server;
let adminToken;
let col1Token;   // collector 2
let col2Token;   // collector 3

const TABLES = [
  'receipt_payments', 'collector_settlements', 'collector_balances', 'client_operations',
  'reading_corrections', 'invoices', 'debts', 'debt_settlements', 'discounts', 'readings',
  'subscribers', 'pricing', 'client_op_ids', 'users', 'zones',
];

function request(method, urlPath, payload, token) {
  return new Promise((resolve, reject) => {
    const data = JSON.stringify(payload === undefined ? {} : payload);
    const req = http.request(
      {
        host: '127.0.0.1',
        port: server.address().port,
        path: urlPath,
        method,
        agent: false,
        headers: {
          'Content-Type': 'application/json',
          'Content-Length': Buffer.byteLength(data),
          Authorization: `Bearer ${token}`,
        },
      },
      res => {
        let raw = '';
        res.setEncoding('utf8');
        res.on('data', c => (raw += c));
        res.on('end', () => resolve({ status: res.statusCode, body: raw ? JSON.parse(raw) : {} }));
      }
    );
    req.on('error', reject);
    req.end(data);
  });
}

const get = (p, t = adminToken) => request('GET', p, undefined, t);
const post = (p, b, t = adminToken) => request('POST', p, b, t);
const del = (p, t = adminToken) => request('DELETE', p, undefined, t);

const ZONE = 'test-zone';

function seed() {
  const db = getDb();
  for (const t of TABLES) { try { db.run(`DELETE FROM ${t}`); } catch (e) { /* table absent */ } }
  db.run("INSERT INTO zones (id, name) VALUES (1, 'test-zone')");
  db.run("INSERT INTO zones (id, name) VALUES (2, 'other-zone')");
  db.run("INSERT INTO users (id, name, phone, role, password, zone) VALUES (1, 'Admin', '0000', 'admin', 'x', NULL)");
  db.run("INSERT INTO users (id, name, phone, role, password, zone) VALUES (2, 'Col One', '1111', 'collector', 'x', 'test-zone')");
  db.run("INSERT INTO users (id, name, phone, role, password, zone) VALUES (3, 'Col Two', '2222', 'collector', 'x', 'other-zone')");
  // 1000 subscription + 5/kWh
  db.run("INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES ('test-zone', '10A', 1000, 5)");
}

/** Creates a subscriber with one reading + invoice for the given month. */
function makeInvoice(name, zone, month, collectorId, oldR = 100, newR = 150) {
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES (?, ?, ?, 0)', [name, zone, 10]);
  const consumption = newR - oldR;
  const readingId = db.insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date)
     VALUES (?, ?, ?, ?, ?, ?, ?, 2026, ?)`,
    [subId, collectorId, oldR, newR, consumption, 1000 + consumption * 5, month, `2026-${String(month).padStart(2, '0')}-28`]);
  const total = 1000 + consumption * 5;
  const invoiceId = db.insert(
    `INSERT INTO invoices (reading_id, subscriber_id, total, original_amount, paid, remaining, status, issued)
     VALUES (?, ?, ?, ?, 0, ?, 'debt', 1)`,
    [readingId, subId, total, total, total]);
  return { subId, readingId, invoiceId, total };
}

const setup = async () => {
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/api/collectors-routes', usersRouter);   // mounted to exercise the same paths
  app.use('/api/invoices', invoicesRouter);
  app.use('/api/payments', paymentsRouter);
  server = await new Promise(resolve => {
    const s = app.listen(0, '127.0.0.1', () => resolve(s));
  });
  adminToken = jwt.sign({ id: 1, name: 'Admin', role: 'admin' }, JWT_SECRET);
  col1Token = jwt.sign({ id: 2, name: 'Col One', role: 'collector' }, JWT_SECRET);
  col2Token = jwt.sign({ id: 3, name: 'Col Two', role: 'collector' }, JWT_SECRET);
};

const teardown = () => {
  server?.closeAllConnections?.();
  server?.close();
  try { fs.unlinkSync(TMP_DB); } catch (e) { /* best effort */ }
};

// ---------------------------------------------------------------------------

testCase('the office account is created once and is not login-able', async () => {
  seed();
  const first = getOfficeId(getDb());
  const second = getOfficeId(getDb());
  assert.strictEqual(first, second, 'office id must be stable');
  const row = getDb().get('SELECT * FROM users WHERE id = ?', [first]);
  assert.strictEqual(row.is_office, 1);
  assert.strictEqual(row.role, 'collector');
  assert.ok(!/^office-internal/.test(row.password || ''), 'must not have a guessable password');
});

testCase('the collectors list includes every collector plus the office, with balances', async () => {
  seed();
  const res = await get('/api/collectors-routes/collectors');
  assert.strictEqual(res.status, 200);
  const names = res.body.map(c => c.name);
  assert.ok(names.includes('Col One'), 'collector 2 listed');
  assert.ok(names.includes('Col Two'), 'collector 3 listed');
  assert.ok(names.includes('المكتب'), 'office listed alongside the collectors');
  for (const c of res.body) {
    assert.strictEqual(typeof c.balance, 'number', `${c.name} exposes a balance`);
  }
});

testCase('a collector closing a receipt is credited in their own account', async () => {
  seed();
  const { subId, invoiceId, total } = makeInvoice('Ann', ZONE, 9, 2);
  const res = await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: total }, col1Token);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));

  const stats = await get('/api/collectors-routes/collectors/2/stats', adminToken);
  assert.strictEqual(stats.body.collectedTotal, total, 'collector 2 holds the money');
  assert.strictEqual(stats.body.balance, total, 'balance equals what they collected');

  // The other collector must be untouched, even though a different user took the reading.
  const other = await get('/api/collectors-routes/collectors/3/stats', adminToken);
  assert.strictEqual(other.body.collectedTotal, 0);
  assert.strictEqual(other.body.balance, 0);
});

testCase('a receipt closed by a different collector than the reader credits the closer', async () => {
  seed();
  // Collector 2 took the reading, but collector 3 is the one who takes the money.
  const { subId, invoiceId, total } = makeInvoice('Bob', ZONE, 9, 2);
  const res = await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: total }, col2Token);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));

  const reader = await get('/api/collectors-routes/collectors/2/stats', adminToken);
  const closer = await get('/api/collectors-routes/collectors/3/stats', adminToken);
  assert.strictEqual(reader.body.collectedTotal, 0, 'the reader is not credited for someone else’s cash');
  assert.strictEqual(closer.body.collectedTotal, total, 'the closer is credited');
});

testCase('money the admin closes is booked to the office account', async () => {
  seed();
  const { subId, invoiceId, total } = makeInvoice('Cid', ZONE, 9, 2);
  const res = await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: total }, adminToken);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));

  const officeId = getOfficeId(getDb());
  const office = await get(`/api/collectors-routes/collectors/${officeId}/stats`, adminToken);
  assert.strictEqual(office.body.collectedTotal, total, 'office holds the admin-closed receipt');
  assert.strictEqual(office.body.balance, total);

  // And the reader/collector must not get it.
  const reader = await get('/api/collectors-routes/collectors/2/stats', adminToken);
  assert.strictEqual(reader.body.collectedTotal, 0);
});

testCase('admin closing an invoice from the invoices screen books it to the office', async () => {
  seed();
  const { invoiceId, total } = makeInvoice('Dee', ZONE, 9, 2);
  const res = await post(`/api/invoices/${invoiceId}/close`, {}, adminToken);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.status, 'paid');
  assert.strictEqual(res.body.paid, total);

  const officeId = getOfficeId(getDb());
  const office = await get(`/api/collectors-routes/collectors/${officeId}/stats`, adminToken);
  assert.strictEqual(office.body.collectedTotal, total);
});

testCase('admin can close an invoice partially and the remainder becomes debt', async () => {
  seed();
  const { invoiceId, total } = makeInvoice('Eve', ZONE, 9, 2);
  const res = await post(`/api/invoices/${invoiceId}/close`, { amount: 500 }, adminToken);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.status, 'partial');
  assert.strictEqual(res.body.remaining, total - 500);
  const debt = getDb().get('SELECT amount, settled FROM debts WHERE original_month = 9');
  assert.ok(debt, 'remainder recorded as debt');
  assert.strictEqual(debt.amount, total - 500);
});

testCase('closing rejects an amount larger than the outstanding balance', async () => {
  seed();
  const { invoiceId, total } = makeInvoice('Fay', ZONE, 9, 2);
  const res = await post(`/api/invoices/${invoiceId}/close`, { amount: total + 1000 }, adminToken);
  assert.strictEqual(res.status, 400);
});

testCase('a collector cannot close an invoice or post a settlement', async () => {
  seed();
  const { invoiceId, total } = makeInvoice('Gus', ZONE, 9, 2);
  const closeRes = await post(`/api/invoices/${invoiceId}/close`, {}, col1Token);
  assert.strictEqual(closeRes.status, 403, 'collectors must not close invoices');
  const settleRes = await post('/api/collectors-routes/collectors/2/receive', { amount: 10 }, col1Token);
  assert.strictEqual(settleRes.status, 403, 'collectors must not settle their own balance');
});

testCase('تسوية reduces the balance and can be reversed', async () => {
  seed();
  const { subId, invoiceId, total } = makeInvoice('Hal', ZONE, 9, 2);
  await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: total }, col1Token);

  const settle = await post('/api/collectors-routes/collectors/2/receive', { amount: 400, note: 'تسوية' }, adminToken);
  assert.strictEqual(settle.status, 200, JSON.stringify(settle.body));
  let stats = await get('/api/collectors-routes/collectors/2/stats', adminToken);
  assert.strictEqual(stats.body.balance, total - 400, 'balance drops after settlement');

  const list = await get('/api/collectors-routes/collectors/2/settlements', adminToken);
  assert.strictEqual(list.status, 200);
  assert.strictEqual(list.body.length, 1);
  assert.strictEqual(list.body[0].amount, 400);

  const removed = await del(`/api/collectors-routes/collectors/2/settlements/${list.body[0].id}`, adminToken);
  assert.strictEqual(removed.status, 200);
  stats = await get('/api/collectors-routes/collectors/2/stats', adminToken);
  assert.strictEqual(stats.body.balance, total, 'reversing the settlement restores the balance');
});

testCase('special invoices ignore the pricing table and use the entered prices', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate, initial_reading) VALUES (?, ?, ?, 0, 100)', ['Ivy', ZONE, 10]);
  // The settings table says 1000 + 5/kWh. A special invoice must not use it.
  const res = await post('/api/invoices/special', {
    subscriber_id: subId, month: 9, year: 2026,
    old_reading: 100, new_reading: 200,
    subscription: 50, kwh_rate: 0.25, paid: false,
  }, adminToken);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.consumption, 100);
  assert.strictEqual(res.body.amount, 75, '50 + 100*0.25 = 75, not 1000 + 100*5');

  const inv = db.get('SELECT * FROM invoices WHERE id = ?', [res.body.invoice_id]);
  assert.strictEqual(inv.is_special, 1);
  assert.strictEqual(inv.total, 75);
  assert.strictEqual(inv.special_subscription, 50);
  assert.strictEqual(inv.special_kwh_rate, 0.25);
  assert.strictEqual(inv.status, 'debt', 'unpaid special invoice stays unpaid');
  assert.strictEqual(inv.paid, 0);
});

testCase('a paid special invoice is booked to the office like any other receipt', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate, initial_reading) VALUES (?, ?, ?, 0, 0)', ['Jan', ZONE, 10]);
  const res = await post('/api/invoices/special', {
    subscriber_id: subId, month: 9, year: 2026,
    old_reading: 0, new_reading: 100, subscription: 20, kwh_rate: 1, paid: true,
  }, adminToken);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.amount, 120);

  const officeId = getOfficeId(db);
  const office = await get(`/api/collectors-routes/collectors/${officeId}/stats`, adminToken);
  assert.strictEqual(office.body.collectedTotal, 120, 'special invoice shows in the office account');

  const list = await get('/api/invoices/special/list', adminToken);
  assert.strictEqual(list.status, 200);
  assert.strictEqual(list.body.length, 1);
  assert.strictEqual(list.body[0].subscriber_name, 'Jan');
});

testCase('a special invoice never overwrites a normal invoice for the same period', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate, initial_reading) VALUES (?, ?, ?, 0, 100)', ['Klaus', ZONE, 10]);
  // A normal, settings-priced invoice for the same subscriber and period.
  db.insert('INSERT INTO readings (subscriber_id, old_reading, new_reading, consumption, amount_due, month, year) VALUES (?, 100, 150, 50, 1250, 9, 2026)', [subId]);
  const readingId = db.get('SELECT id FROM readings WHERE subscriber_id = ?', [subId]).id;
  const normalId = db.insert('INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, original_amount) VALUES (?, ?, 1250, 0, 1250, ?, 1, 1250)', [readingId, subId, 'debt']);

  const res = await post('/api/invoices/special', {
    subscriber_id: subId, month: 9, year: 2026,
    old_reading: 100, new_reading: 200, subscription: 50, kwh_rate: 0.25, paid: false,
  }, adminToken);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.notStrictEqual(res.body.invoice_id, normalId, 'the special invoice is a separate row');

  const normal = db.get('SELECT * FROM invoices WHERE id = ?', [normalId]);
  assert.strictEqual(normal.total, 1250, 'the normal invoice keeps its settings price');
  assert.strictEqual(normal.is_special, 0);
  const special = db.get('SELECT * FROM invoices WHERE id = ?', [res.body.invoice_id]);
  assert.strictEqual(special.total, 75);
  assert.strictEqual(special.is_special, 1);
});

testCase('a special invoice updates the stored reading to the values the admin entered', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate, initial_reading) VALUES (?, ?, ?, 0, 0)', ['Lena', ZONE, 10]);
  db.insert('INSERT INTO readings (subscriber_id, old_reading, new_reading, consumption, amount_due, month, year) VALUES (?, 0, 40, 40, 400, 9, 2026)', [subId]);
  const res = await post('/api/invoices/special', {
    subscriber_id: subId, month: 9, year: 2026,
    old_reading: 0, new_reading: 80, subscription: 20, kwh_rate: 0.5, paid: false,
  }, adminToken);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  const r = db.get('SELECT * FROM readings WHERE id = ?', [res.body.reading_id]);
  assert.strictEqual(r.new_reading, 80, 'reading matches the invoice instead of staying stale');
  assert.strictEqual(r.consumption, 80);
  assert.strictEqual(r.amount_due, 60);
});

testCase('re-pricing a paid special invoice keeps the money already collected', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate, initial_reading) VALUES (?, ?, ?, 0, 0)', ['Mona', ZONE, 10]);
  const first = await post('/api/invoices/special', {
    subscriber_id: subId, month: 9, year: 2026,
    old_reading: 0, new_reading: 100, subscription: 20, kwh_rate: 1, paid: true,
  }, adminToken);
  assert.strictEqual(first.status, 200, JSON.stringify(first.body));
  assert.strictEqual(first.body.amount, 120);

  // Same period, cheaper deal, now unpaid.
  const second = await post('/api/invoices/special', {
    subscriber_id: subId, month: 9, year: 2026,
    old_reading: 0, new_reading: 100, subscription: 20, kwh_rate: 0.5, paid: false,
  }, adminToken);
  assert.strictEqual(second.status, 200, JSON.stringify(second.body));
  assert.strictEqual(second.body.invoice_id, first.body.invoice_id, 'reuses the special invoice row');

  const inv = db.get('SELECT * FROM invoices WHERE id = ?', [first.body.invoice_id]);
  assert.strictEqual(inv.total, 70, '20 + 100*0.5');
  assert.strictEqual(inv.paid, 120, 'the 120 already collected is never silently erased');
  assert.strictEqual(inv.remaining, 0);
  assert.strictEqual(inv.status, 'paid');
  const office = await get(`/api/collectors-routes/collectors/${getOfficeId(db)}/stats`, adminToken);
  assert.strictEqual(office.body.collectedTotal, 120, 'the ledger keeps a single 120 receipt');
});

testCase('special invoices reject a reversed reading and a zero price', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate, initial_reading) VALUES (?, ?, ?, 0, 500)', ['Kim', ZONE, 10]);
  const backwards = await post('/api/invoices/special', {
    subscriber_id: subId, month: 9, year: 2026, old_reading: 500, new_reading: 100, subscription: 10, kwh_rate: 0,
  }, adminToken);
  assert.strictEqual(backwards.status, 400, 'new reading below old reading is rejected');

  const noPrice = await post('/api/invoices/special', {
    subscriber_id: subId, month: 9, year: 2026, old_reading: 500, new_reading: 600, subscription: 0, kwh_rate: 0,
  }, adminToken);
  assert.strictEqual(noPrice.status, 400, 'both prices zero is rejected');
});

testCase('a special invoice can be a subscription-only deal', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate, initial_reading) VALUES (?, ?, ?, 0, 10)', ['Lee', ZONE, 10]);
  const res = await post('/api/invoices/special', {
    subscriber_id: subId, month: 9, year: 2026, old_reading: 10, new_reading: 500, subscription: 30, kwh_rate: 0, paid: false,
  }, adminToken);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.amount, 30, 'flat subscription, consumption ignored');
});

testCase('the office is never hidden by a zone filter', async () => {
  seed();
  const res = await get(`/api/collectors-routes/collectors?zone=${encodeURIComponent(ZONE)}`, adminToken);
  assert.strictEqual(res.status, 200);
  const names = res.body.map(c => c.name);
  assert.ok(names.includes('المكتب'), 'office visible when filtering by zone');
  assert.ok(names.includes('Col One'));
  assert.ok(!names.includes('Col Two'), 'other-zone collector is filtered out');
});

testCase('receipt history is listed per account with subscriber details', async () => {
  seed();
  const { subId, invoiceId, total } = makeInvoice('Moe', ZONE, 9, 2);
  await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: total }, col1Token);
  const res = await get('/api/collectors-routes/collectors/2/receipts', adminToken);
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.length, 1);
  assert.strictEqual(res.body[0].subscriber_name, 'Moe');
  assert.strictEqual(res.body[0].amount, total);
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
      console.log('        ' + String(err && err.stack ? err.stack.split('\n').slice(0, 3).join('\n        ') : err));
    }
  }
  teardown();
  console.log('\n' + (cases.length - failed) + '/' + cases.length + ' passed');
  process.exit(failed ? 1 : 0);
}
main().catch(err => { console.error(err); teardown(); process.exit(1); });
