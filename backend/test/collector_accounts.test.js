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
// Several cases below deliberately record two identical part-payments back to back to exercise the
// invoice-remainder takeover, so the repeated-tap guard — which exists for a real double tap in the
// field — is switched off for this suite and covered on its own in collection_flow.test.js.
process.env.RECEIPT_DEDUP_SECONDS = '0';

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const usersRouter = require('../src/routes/users');
const invoicesRouter = require('../src/routes/invoices');
const paymentsRouter = require('../src/routes/payments');
const debtsRouter = require('../src/routes/debts');
const { getOfficeId } = require('../src/lib/collections');
const { collectionPeriod } = require('../src/utils/period');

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
  app.use('/api/debts', debtsRouter);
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

testCase('a debt cannot be added on top of an unpaid bill for the same money', async () => {
  // The office reported this twice: a subscriber with no old debt was shown an invoice of 14.50 and,
  // on the same card, an old debt of 14.50. Adding a debt while a bill is still open is how that
  // happens, so it is refused and the open bill is named instead.
  seed();
  const { subId, invoiceId, total } = makeInvoice('Ali', ZONE, 9, 2);

  const res = await post('/api/debts', { subscriber_id: subId, amount: total });
  assert.strictEqual(res.status, 400, `the debt was accepted: ${JSON.stringify(res.body)}`);
  assert.ok(res.body.open_invoices?.some(i => i.id === invoiceId),
    `the response does not point at the open bill: ${JSON.stringify(res.body)}`);
  assert.strictEqual(getDb().get('SELECT COUNT(*) as c FROM debts WHERE subscriber_id = ?', [subId]).c, 0,
    'the duplicate debt row was written anyway');
});

testCase('a debt is still allowed once the bill is settled', async () => {
  seed();
  const { subId, invoiceId, total } = makeInvoice('Ann', ZONE, 9, 2);
  await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: total });

  const res = await post('/api/debts', { subscriber_id: subId, amount: 25 });
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  const row = getDb().get('SELECT amount FROM debts WHERE id = ?', [res.body.id]);
  assert.strictEqual(row.amount, 25, 'the debt was not recorded at the amount entered');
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
  // Nor may one quietly undo an entry the office made: the balance is the office's record of cash.
  const undoRes = await del('/api/collectors-routes/collectors/2/settlements/1', col1Token);
  assert.strictEqual(undoRes.status, 403, 'collectors must not reverse a settlement either');
});

testCase('تسوية reduces the balance and can be reversed', async () => {
  seed();
  const { subId, invoiceId, total } = makeInvoice('Hal', ZONE, 9, 2);
  await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: total }, col1Token);

  const settle = await post('/api/collectors-routes/collectors/2/receive', { amount: 400, note: 'تسوية' }, adminToken);
  assert.strictEqual(settle.status, 200, JSON.stringify(settle.body));
  // The screen wires تراجع straight to the row that was just written, so the id has to come back
  // from the same request rather than being looked up afterwards — a second تسوية could land first.
  assert.ok(settle.body.id, `no settlement id returned: ${JSON.stringify(settle.body)}`);
  let stats = await get('/api/collectors-routes/collectors/2/stats', adminToken);
  assert.strictEqual(stats.body.balance, total - 400, 'balance drops after settlement');

  const list = await get('/api/collectors-routes/collectors/2/settlements', adminToken);
  assert.strictEqual(list.status, 200);
  assert.strictEqual(list.body.length, 1);
  assert.strictEqual(list.body[0].amount, 400);
  assert.strictEqual(list.body[0].id, settle.body.id, 'the id returned on the way in is the row on the way out');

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

/** Gives a subscriber an open debt of the given amount and returns its id. */
function makeDebt(subscriberId, amount, month = 9, year = 2026) {
  return getDb().insert(
    'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, ?, 0, ?, ?)',
    [subscriberId, amount, month, year]);
}

testCase('settling a debt credits the collector, not just the ledger', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES (?, ?, 10, 0)', ['Zed', ZONE]);
  makeDebt(subId, 80);

  const res = await post(`/api/debts/subscriber/${subId}/settle`, { amount: 80 }, col1Token);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.remaining, 0);

  // The whole point: the cash a collector takes against a debt is money they are holding.
  const stats = await get('/api/collectors-routes/collectors/2/stats', adminToken);
  assert.strictEqual(stats.body.collectedTotal, 80, 'the collector holds the debt money');
  assert.strictEqual(stats.body.balance, 80, 'balance counts it like any other collection');

  const other = await get('/api/collectors-routes/collectors/3/stats', adminToken);
  assert.strictEqual(other.body.collectedTotal, 0, 'nobody else is credited');

  const settlement = db.get('SELECT * FROM debt_settlements WHERE subscriber_id = ?', [subId]);
  assert.strictEqual(settlement.collector_id, 2, 'the settlement records who took the money');
});

testCase('a debt settlement shows up in the collector receipt log', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES (?, ?, 10, 0)', ['Yan', ZONE]);
  makeDebt(subId, 45);
  await post(`/api/debts/subscriber/${subId}/settle`, { amount: 45 }, col1Token);

  const receipts = await get('/api/collectors-routes/collectors/2/receipts', adminToken);
  assert.strictEqual(receipts.status, 200);
  assert.strictEqual(receipts.body.length, 1, 'the payment is listed, not invisible');
  assert.strictEqual(receipts.body[0].subscriber_name, 'Yan');
  assert.strictEqual(receipts.body[0].amount, 45);
  assert.strictEqual(receipts.body[0].source, 'debt');
});

testCase('a partial debt settlement credits only what was paid and leaves the rest owed', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES (?, ?, 10, 0)', ['Ivy', ZONE]);
  makeDebt(subId, 100);

  const res = await post(`/api/debts/subscriber/${subId}/settle`, { amount: 40 }, col1Token);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.paid, 40);
  assert.strictEqual(res.body.remaining, 60);

  const stats = await get('/api/collectors-routes/collectors/2/stats', adminToken);
  assert.strictEqual(stats.body.collectedTotal, 40, 'only the part actually handed over');

  const stillOwed = db.all('SELECT amount FROM debts WHERE subscriber_id = ? AND settled = 0', [subId]);
  assert.strictEqual(stillOwed.length, 1, 'the remainder stays on the account');
  assert.strictEqual(stillOwed[0].amount, 60);
});

testCase('paying the same debt in two parts collects the right total', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES (?, ?, 10, 0)', ['Hal', ZONE]);
  makeDebt(subId, 100);

  await post(`/api/debts/subscriber/${subId}/settle`, { amount: 40 }, col1Token);
  await post(`/api/debts/subscriber/${subId}/settle`, { amount: 35 }, col1Token);

  // Two real cash handovers, so two receipts, and together they are the debt and not a bit more.
  const receipts = await get('/api/collectors-routes/collectors/2/receipts', adminToken);
  const sum = receipts.body.reduce((s, r) => s + r.amount, 0);
  assert.strictEqual(sum, 75, 'every part is counted once and only the part actually paid');
  const stats = await get('/api/collectors-routes/collectors/2/stats', adminToken);
  assert.strictEqual(stats.body.collectedTotal, 75);
  assert.strictEqual(stats.body.balance, 75);

  // 25 still owed.
  assert.strictEqual(
    db.get('SELECT COALESCE(SUM(amount), 0) as t FROM debts WHERE subscriber_id = ? AND settled = 0', [subId]).t,
    25);
});

testCase('settling the same request twice does not take the money twice', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES (?, ?, 10, 0)', ['Ira', ZONE]);
  makeDebt(subId, 60);
  const op = 'op-settle-1';

  const first = await post(`/api/debts/subscriber/${subId}/settle`, { amount: 60, client_op_id: op }, col1Token);
  assert.strictEqual(first.status, 200, JSON.stringify(first.body));
  const again = await post(`/api/debts/subscriber/${subId}/settle`, { amount: 60, client_op_id: op }, col1Token);
  assert.strictEqual(again.status, 200);
  assert.strictEqual(again.body.already_exists, true, 'the replay is recognised');

  const stats = await get('/api/collectors-routes/collectors/2/stats', adminToken);
  assert.strictEqual(stats.body.collectedTotal, 60, 'a retried request must not credit the collector twice');
});

testCase('clearing an old debt does not offset this month\'s billing', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES (?, ?, 10, 0)', ['Nad', ZONE]);
  makeDebt(subId, 60, 7, 2026);

  // A current-month invoice the collector has NOT paid: 100 owed, 0 collected.
  makeInvoice('Nad', ZONE, 9, 2);

  await post(`/api/debts/subscriber/${subId}/settle`, { amount: 60 }, col1Token);
  // Month 9 explicitly: the endpoint defaults to the current month, and these bills are for 9.
  const stats = await get('/api/collectors-routes/collectors/2/stats?month=9&year=2026', adminToken);

  assert.strictEqual(stats.body.monthTotal, 1250, 'the current bill is there');
  assert.strictEqual(stats.body.monthRemaining, 1250, 'the full current bill is still outstanding');
  assert.strictEqual(stats.body.collectedTotal, 60, 'but the cash is counted as collected');

  // Debt income follows the collection window (the 26th to the 25th) rather than the calendar
  // month, so it lands in the collection period that contains the day it was settled, not in the
  // month the debt came from. The period is resolved from today so the assertion does not depend on
  // the day the suite happens to run.
  const period = collectionPeriod();
  const own = await get(`/api/collectors-routes/collectors/2/stats?month=${period.month}&year=${period.year}`, adminToken);
  assert.strictEqual(own.body.settledDebtIncome, 60, 'a debt settled today is income of the collection period containing today');
  const elsewhere = await get('/api/collectors-routes/collectors/2/stats?month=1&year=2020', adminToken);
  assert.strictEqual(elsewhere.body.settledDebtIncome, 0, 'a period that cannot contain today reports no debt income');
});

testCase('paying part of this month\'s bill reduces what is still owed', async () => {
  seed();
  const { subId, invoiceId, total } = makeInvoice('Rae', ZONE, 9, 2);
  await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: total / 2 }, col1Token);
  const stats = await get('/api/collectors-routes/collectors/2/stats?month=9&year=2026', adminToken);
  assert.strictEqual(stats.body.monthRemaining, total / 2, 'invoice money does reduce the remainder');
  assert.strictEqual(stats.body.settledDebtIncome, 0, 'and it is not reported as debt income');
});

testCase('clearing an old debt never rewrites it into the bill remainder', async () => {
  seed();
  const db = getDb();
  const { subId, invoiceId, total } = makeInvoice('Rami', ZONE, 9, 2);
  // An older debt that happens to carry the same month as the invoice. Nothing ties the two
  // together, so it is a separate amount, cleared first when the customer pays.
  const debtId = makeDebt(subId, 100, 9, 2026);

  const res = await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: 700 }, col1Token);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));

  // The 100 of arrears is cleared out of the 700, and the remaining 600 comes off the bill.
  const debt = db.get('SELECT amount, settled FROM debts WHERE id = ?', [debtId]);
  assert.strictEqual(debt.settled, 1, 'the arrears were cleared by the money taken for them');
  assert.strictEqual(debt.amount, 100, 'and the row keeps its own amount');

  const invoice = db.get('SELECT paid, remaining, status FROM invoices WHERE id = ?', [invoiceId]);
  assert.strictEqual(invoice.status, 'partial');
  assert.strictEqual(invoice.remaining, total - 600, 'the rest came off the bill');
  // The bill's own remainder is tied to the bill, so it is not reported again as old debt.
  assert.strictEqual(res.body.debt_remaining, 0, 'the bill remainder is not double-counted as old debt');
  const linked = db.get('SELECT amount FROM debts WHERE invoice_id = ? AND settled = 0', [invoiceId]);
  assert.strictEqual(linked.amount, total - 600);
});

testCase('the whole combined amount clears both, when the customer actually pays it', async () => {
  seed();
  const db = getDb();
  const { subId, invoiceId, total } = makeInvoice('Sami', ZONE, 9, 2);
  makeDebt(subId, 100, 9, 2026);
  const combined = total + 100;

  const res = await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: combined }, col1Token);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));

  assert.strictEqual(db.get('SELECT status FROM invoices WHERE id = ?', [invoiceId]).status, 'paid');
  assert.strictEqual(res.body.debt_remaining, 0, 'the old debt is genuinely collected this time');
  // And it is recorded as collected, rather than merely flagged settled.
  assert.strictEqual(res.body.debt_paid, 100, 'the money is attributed to the old debt');
  assert.strictEqual(db.get('SELECT COUNT(*) as n FROM debt_settlements WHERE subscriber_id = ?', [subId]).n, 1,
    'with a settlement row behind it');
});

testCase('an invoice pays off only the remainder it raised itself', async () => {
  seed();
  const db = getDb();
  const { subId, invoiceId, total } = makeInvoice('Sal', ZONE, 9, 2);

  // Half paid: the unpaid half becomes a debt that belongs to this invoice.
  await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: total / 2 }, col1Token);
  const own = db.get('SELECT id, amount, invoice_id FROM debts WHERE subscriber_id = ? AND settled = 0', [subId]);
  assert.ok(own, 'a debt was raised for the remainder');
  assert.strictEqual(own.invoice_id, invoiceId, 'and it is tied to the invoice that raised it');
  assert.strictEqual(own.amount, total / 2);

  // Paying the rest must close the invoice and that debt, and nothing else.
  const res = await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: total / 2 }, col1Token);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(db.get('SELECT status FROM invoices WHERE id = ?', [invoiceId]).status, 'paid');
  assert.strictEqual(db.get('SELECT settled FROM debts WHERE id = ?', [own.id]).settled, 1,
    'the debt this invoice raised is settled, because it was actually paid');
  assert.strictEqual(res.body.debt_remaining, 0);
});

testCase('the receipt is told what each part of the money was for', async () => {
  seed();
  const db = getDb();
  const { subId, invoiceId, total } = makeInvoice('Salwa', ZONE, 9, 2);
  makeDebt(subId, 100, 8, 2026);
  makeDebt(subId, 50, 7, 2026);

  const res = await post('/api/payments/collect',
    { invoice_id: invoiceId, subscriber_id: subId, amount: total + 150 }, col1Token);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));

  const b = res.body.breakdown;
  assert.ok(b, 'a breakdown is returned for the receipt to print');
  assert.strictEqual(b.invoice_due, total);
  assert.strictEqual(b.invoice_paid, total);
  assert.strictEqual(b.debt_due_before, 150);
  assert.strictEqual(b.debt_paid, 150);
  assert.strictEqual(b.total_due, total + 150);
  assert.strictEqual(b.total_paid, total + 150);
  assert.strictEqual(b.remaining_total, 0);
  assert.strictEqual(b.debt_lines.length, 2, 'one line per old debt, so each shows its own month');

  // Oldest debt is taken first.
  assert.strictEqual(b.debt_lines[0].original_month, 7);
  assert.strictEqual(b.debt_lines[0].amount, 50);
  assert.strictEqual(b.debt_lines[1].original_month, 8);
  assert.strictEqual(b.debt_lines[1].amount, 100);
});

testCase('a part payment still leaves the remainder as a new debt, as before', async () => {
  seed();
  const db = getDb();
  const { subId, invoiceId, total } = makeInvoice('Sami', ZONE, 9, 2);
  const res = await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: 20 }, col1Token);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));

  const invoice = db.get('SELECT paid, remaining, status FROM invoices WHERE id = ?', [invoiceId]);
  assert.strictEqual(invoice.status, 'partial');
  assert.strictEqual(invoice.remaining, total - 20);
  assert.strictEqual(res.body.breakdown.remaining_total, total - 20,
    'the receipt shows what is still owed under المتبقي');
  assert.strictEqual(db.get('SELECT amount FROM debts WHERE subscriber_id = ? AND settled = 0', [subId]).amount, total - 20);
});

testCase('an old debt left unlinked by an earlier version is cleared before the bill', async () => {
  seed();
  const db = getDb();
  const { subId, invoiceId, total } = makeInvoice('Mahmoud', ZONE, 9, 2);
  // Exactly the reported case: the debt is NULL-linked because it predates the invoice link, and
  // it carries the same month as the invoice. Nothing says they are the same amount.
  db.run('INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, ?, 0, 9, 2026)',
    [subId, 200]);

  const res = await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: 500 }, col1Token);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  const old = db.get('SELECT amount, settled FROM debts WHERE subscriber_id = ? AND invoice_id IS NULL', [subId]);
  assert.strictEqual(old.amount, 200, 'the old debt keeps its amount rather than being rewritten');
  assert.strictEqual(old.settled, 1, 'it was cleared first, out of the money handed over');
  assert.strictEqual(db.get('SELECT status FROM invoices WHERE id = ?', [invoiceId]).status, 'partial');
  assert.strictEqual(res.body.debt_remaining, 0, 'the bill remainder is not reported as old debt');
});

testCase('the remainder of a part-paid invoice is taken over, not duplicated', async () => {
  seed();
  const db = getDb();
  const { subId, invoiceId, total } = makeInvoice('Nabil', ZONE, 9, 2);

  // Part pay, which raises the remainder as an unlinked debt the old way.
  await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: total / 2 }, col1Token);
  assert.strictEqual(db.get('SELECT COUNT(*) as n FROM debts WHERE subscriber_id = ? AND settled = 0', [subId]).n, 1);

  // Paying the rest must take that debt over rather than leave it behind and add a second one, or
  // the customer is billed for the same remainder twice.
  await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: total / 2 }, col1Token);
  assert.strictEqual(db.get('SELECT status FROM invoices WHERE id = ?', [invoiceId]).status, 'paid');
  const open = db.all('SELECT amount, invoice_id FROM debts WHERE subscriber_id = ? AND settled = 0', [subId]);
  assert.strictEqual(open.length, 0, 'the remainder is settled, with nothing left open and nothing duplicated');
});

testCase('the stored receipt records what each part of the payment paid for', async () => {
  seed();
  const db = getDb();
  const { subId, invoiceId, total } = makeInvoice('Wael', ZONE, 9, 2);
  makeDebt(subId, 100, 8, 2026);

  const res = await post('/api/payments/collect',
    { invoice_id: invoiceId, subscriber_id: subId, amount: total + 100 }, col1Token);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));

  // Without this split the ledger only holds one blended number, and neither the printed receipt
  // nor the admin's collector page can show what the invoice part and the debt part were.
  const receipt = db.get(
    'SELECT id, amount, invoice_amount, debt_amount FROM receipt_payments WHERE subscriber_id = ? ORDER BY id DESC',
    [subId]
  );
  assert.strictEqual(receipt.amount, total + 100, 'the total collected is preserved');
  assert.strictEqual(receipt.invoice_amount, total, 'the invoice part is recorded');
  assert.strictEqual(receipt.debt_amount, 100, 'the old-debt part is recorded');
  assert.strictEqual(receipt.invoice_amount + receipt.debt_amount, receipt.amount);

  // And the admin's collector page receives the same numbers.
  const page = await get('/api/collectors-routes/collectors/2/stats?month=9&year=2026', adminToken);
  assert.strictEqual(page.status, 200, JSON.stringify(page.body));
  const shown = page.body.receipts.find(r => r.id === receipt.id);
  assert.ok(shown, 'the receipt is listed under the collector');
  assert.strictEqual(shown.invoice_paid, total);
  assert.strictEqual(shown.debt_paid, 100);
});

testCase('money the office settles against a debt is booked to the office', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES (?, ?, 10, 0)', ['Ora', ZONE]);
  makeDebt(subId, 30);
  await post(`/api/debts/subscriber/${subId}/settle`, { amount: 30 }, adminToken);

  const office = await get(`/api/collectors-routes/collectors/${getOfficeId(db)}/stats`, adminToken);
  assert.strictEqual(office.body.collectedTotal, 30);
  const collector = await get('/api/collectors-routes/collectors/2/stats', adminToken);
  assert.strictEqual(collector.body.collectedTotal, 0, 'the collector did not take this one');
});

testCase('debt money shows in the month it was paid, and only then', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES (?, ?, 10, 0)', ['Wes', ZONE]);
  // A debt carried over from an earlier period: paying it this month is income for this month, but
  // it must not look like collection of the old period, whose figures are already published.
  makeDebt(subId, 70, 7, 2026);
  await post(`/api/debts/subscriber/${subId}/settle`, { amount: 70 }, col1Token);

  const now = new Date();
  const month = String(now.getMonth() + 1).padStart(2, '0');
  const year = String(now.getFullYear());
  const db2 = db;
  const paidThisMonth = db2.get(
    "SELECT COALESCE(SUM(amount), 0) as total FROM debt_settlements WHERE strftime('%m', settled_at) = ? AND strftime('%Y', settled_at) = ?",
    [month, year]).total;
  assert.strictEqual(paidThisMonth, 70, 'counted in the month it was settled');

  // And the year must be bound as text. Binding the JS number made this arm of the filter match
  // nothing, which is why debt collections were missing from the account page.
  const asNumber = db2.get(
    "SELECT COALESCE(SUM(amount), 0) as total FROM debt_settlements WHERE strftime('%m', settled_at) = ? AND strftime('%Y', settled_at) = ?",
    [month, parseInt(year, 10)]).total;
  assert.strictEqual(asNumber, 0, 'SQLite will not equate INTEGER to TEXT, which is the trap');
});

testCase('the collector stats carries the account list its screens read', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES (?, ?, 10, 0)', ['Pia', ZONE]);
  makeDebt(subId, 55);
  await post(`/api/debts/subscriber/${subId}/settle`, { amount: 55 }, col1Token);

  // The debt was settled today, so it belongs to the collection period that contains today rather
  // than to the bare calendar month. Asking for that period keeps this independent of the run date.
  const period = collectionPeriod();
  const stats = await get(`/api/collectors-routes/collectors/2/stats?month=${period.month}&year=${period.year}`, adminToken);
  // Both admin screens read `subscribers`; without it they render "لا يوجد" forever.
  assert.ok(Array.isArray(stats.body.subscribers), 'the account list is returned');
  assert.strictEqual(stats.body.subscribers.length, 1);
  assert.strictEqual(stats.body.subscribers[0].name, 'Pia');
  assert.strictEqual(stats.body.subscribers[0].amount_paid, 55, 'and it agrees with the receipt log');
});

testCase('a wrong invoice can be deleted, but only while no money is on it', async () => {
  seed();
  const db = getDb();
  const { invoiceId, total } = makeInvoice('Ula', ZONE, 9, 2);
  await post(`/api/invoices/${invoiceId}/close`, {}, adminToken);

  const refused = await del(`/api/invoices/${invoiceId}`, adminToken);
  assert.strictEqual(refused.status, 400, 'an invoice carrying money is not deletable');
  assert.ok(db.get('SELECT id FROM invoices WHERE id = ?', [invoiceId]), 'the invoice survives the refusal');

  const unpaid = makeInvoice('Uma', ZONE, 9, 2);
  const done = await del(`/api/invoices/${unpaid.invoiceId}`, adminToken);
  assert.strictEqual(done.status, 200, JSON.stringify(done.body));
  assert.strictEqual(done.body.total, unpaid.total);
  assert.ok(!db.get('SELECT id FROM invoices WHERE id = ?', [unpaid.invoiceId]), 'the invoice is gone');
});

testCase('a special invoice is deletable too', async () => {
  seed();
  const db = getDb();
  const subId = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate, initial_reading) VALUES (?, ?, 10, 0, 0)', ['Val', ZONE]);
  const created = await post('/api/invoices/special', {
    subscriber_id: subId, month: 9, year: 2026, old_reading: 0, new_reading: 100, subscription: 20, kwh_rate: 0.5, paid: false,
  }, adminToken);
  assert.strictEqual(created.status, 200, JSON.stringify(created.body));
  const specialId = created.body.invoice_id;

  // "فاتير خاصة" has no menu entry for regenerate, so without this the office could only ever
  // reissue it at today's rates and never remove the mistake outright.
  const res = await del(`/api/invoices/${specialId}`, adminToken);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.was_special, true);
  assert.ok(!db.get('SELECT id FROM invoices WHERE id = ?', [specialId]), 'the special invoice is gone');
});

testCase('deleting an invoice releases its discounts instead of destroying them', async () => {
  seed();
  const db = getDb();
  const { subId, invoiceId, total } = makeInvoice('Tia', ZONE, 9, 2);
  const discountId = db.insert('INSERT INTO discounts (subscriber_id, invoice_id, amount, month, year) VALUES (?, ?, 10, 9, 2026)', [subId, invoiceId]);

  const res = await del(`/api/invoices/${invoiceId}`, adminToken);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.discounts_released, 1);

  const kept = db.get('SELECT * FROM discounts WHERE id = ?', [discountId]);
  assert.ok(kept, 'the discount is not thrown away with the invoice');
  assert.ok(!kept.invoice_id, 'it is released so a reissue picks the same allowance up again');
});

testCase('a retired invoice is not deletable, so the original billing record survives', async () => {
  seed();
  const db = getDb();
  const { invoiceId } = makeInvoice('Uma', ZONE, 9, 2);
  db.run('UPDATE invoices SET superseded_by = 999 WHERE id = ?', [invoiceId]);
  const res = await del(`/api/invoices/${invoiceId}`, adminToken);
  assert.strictEqual(res.status, 400);
  assert.ok(db.get('SELECT id FROM invoices WHERE id = ?', [invoiceId]));
});

testCase('a collector cannot delete an invoice', async () => {
  seed();
  const { invoiceId } = makeInvoice('Sid', ZONE, 9, 2);
  const res = await del(`/api/invoices/${invoiceId}`, col1Token);
  assert.strictEqual(res.status, 403, 'deleting is the office’s call, not a field one');
});

testCase('the office account is reported once per zone, not whole under each', async () => {
  seed();
  const db = getDb();
  const officeId = getOfficeId(db);

  // The office closes receipts in both zones, so it is listed in both zone screens. Reporting its
  // whole month under each one books the same money into Barouk and again into Baissour.
  const a = makeInvoice('ZoneA', 'test-zone', 9, officeId);
  const b = makeInvoice('ZoneB', 'other-zone', 9, officeId);
  await post(`/api/invoices/${a.invoiceId}/close`, {}, adminToken);
  await post(`/api/invoices/${b.invoiceId}/close`, {}, adminToken);

  const q = (zone) => zone
    ? `/api/collectors-routes/collectors/${officeId}/stats?month=9&year=2026&zone=${encodeURIComponent(zone)}`
    : `/api/collectors-routes/collectors/${officeId}/stats?month=9&year=2026`;

  const unscoped = await get(q(null), adminToken);
  assert.strictEqual(unscoped.body.monthCollected, a.total + b.total, 'the whole account, when no zone is named');
  assert.strictEqual(unscoped.body.receipts.length, 2);

  const one = await get(q('test-zone'), adminToken);
  assert.strictEqual(one.body.monthCollected, a.total, `test-zone must not carry other-zone's money: ${JSON.stringify(one.body.receipts)}`);
  assert.strictEqual(one.body.receipts.length, 1, 'and only its own closure is listed');
  assert.strictEqual(one.body.subscribers.length, 1);
  assert.strictEqual(one.body.subscribers[0].name, 'ZoneA');
  assert.strictEqual(one.body.monthTotal, a.total, 'the billed total is that zone only, so the remainder is right');

  const two = await get(q('other-zone'), adminToken);
  assert.strictEqual(two.body.monthCollected, b.total, 'the other zone reports its own share');
  assert.strictEqual(two.body.receipts.length, 1);

  // Adding the two zone figures must give the unscoped one: nothing counted twice, nothing lost.
  assert.strictEqual(one.body.monthCollected + two.body.monthCollected, unscoped.body.monthCollected,
    'the two zones add up to the account rather than double-counting it');
});

testCase('the office account is listed in every zone but its own figures stay whole', async () => {
  seed();
  const db = getDb();
  const officeId = getOfficeId(db);
  // The balance is one cash account. Scoping it by zone would make the same account show two
  // different balances depending on which screen asked.
  const a = makeInvoice('ZoneC', 'test-zone', 9, officeId);
  await post(`/api/invoices/${a.invoiceId}/close`, {}, adminToken);
  await post(`/api/collectors-routes/collectors/${officeId}/receive`, { amount: 100 }, adminToken);

  const unscoped = await get(`/api/collectors-routes/collectors/${officeId}/stats?month=9&year=2026`, adminToken);
  const scoped = await get(`/api/collectors-routes/collectors/${officeId}/stats?month=9&year=2026&zone=${encodeURIComponent('test-zone')}`, adminToken);
  assert.strictEqual(scoped.body.balance, unscoped.body.balance, 'the balance does not change with the zone');
  assert.strictEqual(scoped.body.balance, a.total - 100, 'opening + collected - settled, exactly');
});

testCase('a plain collector is unaffected by the zone scope', async () => {
  seed();
  const { subId, invoiceId, total } = makeInvoice('Plain', ZONE, 9, 2);
  await post('/api/payments/collect', { invoice_id: invoiceId, subscriber_id: subId, amount: total }, col1Token);
  const withZone = await get(`/api/collectors-routes/collectors/2/stats?month=9&year=2026&zone=${encodeURIComponent(ZONE)}`, adminToken);
  const without = await get('/api/collectors-routes/collectors/2/stats?month=9&year=2026', adminToken);
  assert.strictEqual(withZone.body.monthCollected, total, 'their own zone, so nothing changes');
  assert.strictEqual(withZone.body.monthCollected, without.body.monthCollected);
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
