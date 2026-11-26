// Isolated tests for the admin counter-correction endpoint, including the ability to correct
// "العداد الحالي قبل القراءة" (readings.old_reading). Runs against a throwaway database file so
// the real electricity.db is never touched.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_correction_test_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const readingsRouter = require('../src/routes/readings');

// --- minimal deterministic runner -------------------------------------------------
// node:test in this Node build never flushes its summary and never exits once a test
// server has been started, and --test-force-exit reports every test as failed. A tiny
// sequential runner with an explicit exit code is deterministic and dependency-free.
const cases = [];
const testCase = (name, fn) => cases.push([name, fn]);

let server;
let baseUrl;
let adminToken;
let collectorToken;
let adminId;

const TABLES = [
  'reading_corrections', 'invoices', 'debts', 'discounts', 'readings', 'subscribers',
  'pricing', 'users', 'zones',
];

// node:http instead of fetch: the global undici dispatcher keeps sockets (and therefore the
// event loop) alive after the server closes, so the runner would never exit.
function request(method, urlPath, payload, token) {
  return new Promise((resolve, reject) => {
    const data = JSON.stringify(payload);
    const req = http.request(
      {
        host: '127.0.0.1',
        port: server.address().port,
        path: urlPath,
        method,
        agent: false, // no keep-alive, no lingering socket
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

const put = (body, token = adminToken) =>
  request('PUT', `/readings/${body.id ?? ID}`, body, token);

// A subscriber with three consecutive months: Jan(1) -> Feb(2) -> Mar(3).
let ID;
function seed() {
  const db = getDb();
  for (const t of TABLES) db.run(`DELETE FROM ${t}`);
  db.run("INSERT INTO zones (id, name) VALUES (1, 'test-zone')");
  adminId = db.insert(
    "INSERT INTO users (id, name, phone, role, password) VALUES (1, 'Admin', '0000', 'admin', 'x')");
  db.insert("INSERT INTO users (id, name, phone, role, password) VALUES (2, 'Col', '1111', 'collector', 'x')");
  // pricing: 1000 base + 5 per kWh, so amount = 1000 + consumption*5
  db.run("INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES ('test-zone', '10A', 1000, 5)");
  const subId = db.insert(
    `INSERT INTO subscribers (id, name, zone, ampere, monthly_rate) VALUES (1, 'Sub', 'test-zone', 10, 0)`);
  const mk = (m, oldR, newR) => db.insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year)
     VALUES (?, 2, ?, ?, ?, ?, ?, 2026)`, [subId, oldR, newR, newR - oldR, 1000 + (newR - oldR) * 5, m]);
  mk(1, 100, 150); // Jan: consumption 50
  mk(2, 150, 220); // Feb: consumption 70
  ID = mk(3, 220, 300); // Mar: consumption 80
  return subId;
}

const readAt = m => getDb().get('SELECT * FROM readings WHERE month = ? AND year = 2026', [m]);
const invoiceAt = m => getDb().get(
  'SELECT i.* FROM invoices i JOIN readings r ON i.reading_id = r.id WHERE r.month = ? AND r.year = 2026', [m]);
const invoiceFor = id => getDb().get('SELECT * FROM invoices WHERE reading_id = ?', [id]);
const addInvoice = (id, total, paid = 0) => getDb().insert(
  'INSERT INTO invoices (reading_id, subscriber_id, total, original_amount, paid, remaining, status) VALUES (?, 1, ?, ?, ?, ?, ?)',
  [id, total, total, paid, total - paid, total - paid > 0 ? 'debt' : 'paid']);

const setup = async () => {
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/readings', readingsRouter);
  // keep the http.Server (not the express app) so address()/close() are available
  server = await new Promise(resolve => {
    const s = app.listen(0, '127.0.0.1', () => resolve(s));
  });
  baseUrl = `http://127.0.0.1:${server.address().port}`;
  adminToken = jwt.sign({ id: 1, name: 'Admin', role: 'admin' }, JWT_SECRET);
  collectorToken = jwt.sign({ id: 2, name: 'Col', role: 'collector' }, JWT_SECRET);
};

const teardown = () => {
  server?.closeAllConnections?.();
  server?.close();
  try { fs.unlinkSync(TMP_DB); } catch (e) { /* best effort */ }
};

testCase('correcting old_reading only keeps new_reading and recomputes consumption', async () => {
  seed();
  const res = await put({ old_reading: 230, new_reading: 300 });
  assert.strictEqual(res.status, 200);
  const mar = readAt(3);
  assert.strictEqual(mar.old_reading, 230);
  assert.strictEqual(mar.new_reading, 300, 'new_reading must be untouched');
  assert.strictEqual(mar.consumption, 70);
  assert.strictEqual(mar.amount_due, 1000 + 70 * 5);
  assert.strictEqual(res.body.old_reading_changed, true);
});

testCase('correcting old_reading cascades backward into the previous month', async () => {
  seed();
  const res = await put({ old_reading: 230, new_reading: 300 });
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.previous_reading.month, 2);
  const feb = readAt(2);
  assert.strictEqual(feb.new_reading, 230, 'Feb closing counter follows Mar opening counter');
  assert.strictEqual(feb.consumption, 80, '230 - 150');
  // January is untouched: nothing before the correction changed.
  assert.strictEqual(readAt(1).new_reading, 150);
});

testCase('previous month invoice and debt follow the backward cascade', async () => {
  seed();
  addInvoice(readAt(2).id, 1350, 0);
  const res = await put({ old_reading: 230, new_reading: 300 });
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.previous_invoice_adjusted, true);
  assert.strictEqual(invoiceFor(readAt(2).id).total, 1000 + 80 * 5);
  const debt = getDb().get(
    'SELECT * FROM debts WHERE subscriber_id = 1 AND original_month = 2 AND original_year = 2026 AND settled = 0');
  assert.ok(debt, 'debt row is kept in sync');
  assert.strictEqual(debt.amount, 1000 + 80 * 5);
});

testCase('corrected month invoice is recomputed too', async () => {
  seed();
  addInvoice(readAt(3).id, 1400, 0);
  const res = await put({ old_reading: 230, new_reading: 300 });
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.invoice_adjusted, true);
  assert.strictEqual(invoiceFor(readAt(3).id).total, 1000 + 70 * 5);
});

testCase('a correction does not turn a bill remainder into a second, standalone old debt', async () => {
  // The production report: subscriber 5076 was shown an invoice of 14.50 and, on the same card, an
  // old debt of 14.50, so the bill was charged twice. The correction wrote a fresh debt row for the
  // month and left it unlinked, and an unlinked row is what the card shows as دين سابق.
  seed();
  addInvoice(readAt(3).id, 14.5, 0);
  const res = await put({ old_reading: 230, new_reading: 300 });
  assert.strictEqual(res.status, 200);

  const invoice = invoiceFor(readAt(3).id);
  const rows = getDb().all(
    'SELECT amount, settled, invoice_id FROM debts WHERE subscriber_id = 1 AND original_month = 3 AND original_year = 2026');
  assert.strictEqual(rows.length, 1, `the bill's remainder produced ${rows.length} debt rows: ${JSON.stringify(rows)}`);
  assert.strictEqual(rows[0].amount, invoice.remaining, 'the debt does not match what the bill owes');
  assert.strictEqual(rows[0].invoice_id, invoice.id,
    'the remainder is unlinked, so it is also counted as an old debt and the bill is charged twice');
});

testCase('a correction leaves a genuine old debt of the same month alone', async () => {
  // Same month, different money: 300 was really owed from earlier and must still be chased as itself.
  seed();
  addInvoice(readAt(3).id, 1350, 0);
  const oldDebtId = getDb().insert(
    'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 300, 0, 3, 2026)');
  const res = await put({ old_reading: 230, new_reading: 300 });
  assert.strictEqual(res.status, 200);

  const oldDebt = getDb().get('SELECT amount, settled, invoice_id FROM debts WHERE id = ?', [oldDebtId]);
  assert.strictEqual(oldDebt.amount, 300, "an unrelated old debt was overwritten with the bill's remainder");
  assert.strictEqual(oldDebt.settled, 0, 'an unrelated old debt was settled by a correction');
  assert.strictEqual(oldDebt.invoice_id, null, 'an unrelated old debt was adopted by the bill');

  const own = getDb().get('SELECT amount, invoice_id FROM debts WHERE invoice_id = ?', [invoiceFor(readAt(3).id).id]);
  assert.ok(own, "the bill's own remainder has no debt row");
  assert.strictEqual(own.amount, invoiceFor(readAt(3).id).remaining);
});

testCase('audit records the before/after starting counter', async () => {
  seed();
  await put({ old_reading: 230, new_reading: 300, reason: 'خطأ في العداد السابق' });
  const a = getDb().get('SELECT * FROM reading_corrections ORDER BY id DESC LIMIT 1');
  assert.strictEqual(a.reading_id, ID);
  assert.strictEqual(a.was_old_reading, 220);
  assert.strictEqual(a.now_old_reading, 230);
  assert.strictEqual(a.old_reading, 300, 'legacy columns keep the new counter before/after');
  assert.strictEqual(a.new_reading, 300);
  assert.strictEqual(a.old_consumption, 80);
  assert.strictEqual(a.new_consumption, 70);
  assert.strictEqual(a.reason, 'خطأ في العداد السابق');
  assert.strictEqual(a.corrected_by, adminId);
});

testCase('omitting old_reading preserves the previous behaviour', async () => {
  seed();
  const res = await put({ new_reading: 310 });
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.old_reading_changed, false);
  assert.strictEqual(res.body.previous_reading, null, 'no backward cascade when nothing changed');
  const mar = readAt(3);
  assert.strictEqual(mar.old_reading, 220, 'old_reading untouched');
  assert.strictEqual(mar.new_reading, 310);
  assert.strictEqual(readAt(2).new_reading, 220, 'February is untouched when only Mar new changes');
});

testCase('same old_reading value does not trigger a backward cascade', async () => {
  seed();
  const res = await put({ old_reading: 220, new_reading: 310 });
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.old_reading_changed, false);
  assert.strictEqual(res.body.previous_reading, null);
});

testCase('forward cascade still applies after an old_reading correction', async () => {
  seed();
  // a later month proves the forward chain still recomputes
  getDb().insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year)
     VALUES (1, 2, 300, 400, 100, 1500, 4, 2026)`);
  const res = await put({ old_reading: 230, new_reading: 300 });
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.cascaded_readings, 1);
  const apr = readAt(4);
  assert.strictEqual(apr.old_reading, 300);
  assert.strictEqual(apr.consumption, 100);
});

testCase('rejects new_reading below the corrected old_reading', async () => {
  seed();
  const res = await put({ old_reading: 350, new_reading: 300 });
  assert.strictEqual(res.status, 400);
  assert.strictEqual(readAt(3).old_reading, 220, 'nothing written');
});

testCase('rejects a negative old_reading', async () => {
  seed();
  const res = await put({ old_reading: -5, new_reading: 300 });
  assert.strictEqual(res.status, 400);
  assert.strictEqual(readAt(3).old_reading, 220);
});

testCase('rejects a backward cascade that would make the previous month negative', async () => {
  seed();
  // Jan consumed 50, so Mar's opening counter may not drop below Feb's opening counter (150).
  const res = await put({ old_reading: 140, new_reading: 300 });
  assert.strictEqual(res.status, 409);
  assert.strictEqual(res.body.conflicting_period, '2/2026');
  assert.strictEqual(readAt(3).old_reading, 220, 'nothing written');
  assert.strictEqual(readAt(2).new_reading, 220, 'nothing written');
});

testCase('rejects a later reading conflict even when old_reading is corrected', async () => {
  seed();
  getDb().insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year)
     VALUES (1, 2, 300, 320, 20, 1100, 4, 2026)`);
  const res = await put({ old_reading: 230, new_reading: 400 });
  assert.strictEqual(res.status, 409);
  assert.strictEqual(res.body.conflicting_period, '4/2026');
});

testCase('rejects a non-numeric old_reading', async () => {
  seed();
  const res = await put({ old_reading: 'abc', new_reading: 300 });
  assert.strictEqual(res.status, 400);
});

testCase('non-admin cannot correct readings', async () => {
  seed();
  const res = await put({ old_reading: 230, new_reading: 300 }, collectorToken);
  assert.strictEqual(res.status, 403);
  assert.strictEqual(readAt(3).old_reading, 220);
});

testCase('unknown reading returns 404', async () => {
  const res = await put({ id: 99999, old_reading: 10, new_reading: 20 });
  assert.strictEqual(res.status, 404);
});

// The reading window: a meter may only be read between day 25 and day 30 of the month.
const postReading = (body, token = collectorToken) => request('POST', '/readings', body, token);

testCase('a reading dated inside the 25-30 window is accepted', async () => {
  seed();
  const res = await postReading({
    subscriber_id: 1, old_reading: 300, new_reading: 350, month: 4, year: 2026, date: '2026-04-28',
  });
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  const row = getDb().get('SELECT date FROM readings WHERE subscriber_id = 1 AND month = 4 AND year = 2026');
  assert.strictEqual(row.date, '2026-04-28', 'the submitted reading day is kept as-is');
});

testCase('a reading dated before the 25th is refused with the allowed days', async () => {
  seed();
  const res = await postReading({
    subscriber_id: 1, old_reading: 300, new_reading: 350, month: 4, year: 2026, date: '2026-04-20',
  });
  assert.strictEqual(res.status, 400, JSON.stringify(res.body));
  assert.deepStrictEqual(res.body.allowed_days, [25, 26, 27, 28, 29, 30]);
  assert.ok(!getDb().get('SELECT * FROM readings WHERE month = 4 AND year = 2026'), 'nothing is stored');
});

testCase('a reading dated on the 1st of the next month is refused', async () => {
  seed();
  const res = await postReading({
    subscriber_id: 1, old_reading: 300, new_reading: 350, month: 4, year: 2026, date: '2026-05-01',
  });
  assert.strictEqual(res.status, 400, JSON.stringify(res.body));
  assert.ok(!getDb().get('SELECT * FROM readings WHERE month = 4 AND year = 2026'));
});

testCase('a short month only allows the days it actually has', async () => {
  seed();
  // February 2026 has 28 days, so the 30th does not exist and must not be offered.
  const feb30 = await postReading({
    subscriber_id: 1, old_reading: 300, new_reading: 350, month: 2, year: 2026, date: '2026-02-30',
  });
  assert.strictEqual(feb30.status, 400, JSON.stringify(feb30.body));
  assert.deepStrictEqual(feb30.body.allowed_days, [25, 26, 27, 28]);

  const feb28 = await postReading({
    subscriber_id: 1, old_reading: 300, new_reading: 350, month: 2, year: 2026, date: '2026-02-28',
  });
  assert.strictEqual(feb28.status, 200, JSON.stringify(feb28.body));
});

testCase('a reading with no date still lands inside the window', async () => {
  seed();
  const res = await postReading({
    subscriber_id: 1, old_reading: 300, new_reading: 350, month: 4, year: 2026,
  });
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  const row = getDb().get('SELECT date FROM readings WHERE month = 4 AND year = 2026');
  assert.ok(/^2026-04-(2[5-9]|30)$/.test(row.date), 'got ' + row.date);
});

testCase('an admin override cannot bypass the reading window', async () => {
  seed();
  const res = await postReading({
    subscriber_id: 1, old_reading: 300, new_reading: 350, month: 4, year: 2026, date: '2026-04-12',
  }, adminToken);
  assert.strictEqual(res.status, 400, 'the window is a business rule, not a permission');
});

async function main() {
  await setup();
  let failed = 0;
  for (const [name, fn] of cases) {
    try {
      await fn();
      console.log('  PASS  ' + name);
    } catch (err) {
      failed++;
      console.log('  FAIL  ' + name);
      console.log('        ' + String(err && err.message).split('\n').join('\n        '));
    }
  }
  teardown();
  console.log('\n' + (cases.length - failed) + '/' + cases.length + ' passed');
  process.exit(failed ? 1 : 0);
}
main().catch(err => { console.error(err); process.exit(1); });
