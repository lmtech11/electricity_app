// A subscriber frozen (مجمد) for a month pays no monthly subscription for it. Electricity actually
// used is still charged; a frozen meter that did not move raises no bill and is not offered in the
// list of readings waiting for one. Their old debts are untouched.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_frozen_billing_test_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;
process.env.JWT_SECRET_FILE = path.join(os.tmpdir(), `electricity_frozen_billing_test_${process.pid}.secret`);

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const { billingPeriod } = require('../src/utils/period');
const invoicesRouter = require('../src/routes/invoices');

const ZONE = 'بيصور';
const MONTHLY = 6;      // subscription
const KWH_RATE = 0.5;   // per kWh
const cases = [];
const testCase = (name, fn) => cases.push([name, fn]);
let server;
let admin;

function request(method, urlPath, payload) {
  return new Promise((resolve, reject) => {
    const data = JSON.stringify(payload === undefined ? {} : payload);
    const req = http.request(
      { host: '127.0.0.1', port: server.address().port, path: urlPath, method, agent: false,
        headers: { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(data), Authorization: `Bearer ${admin}` } },
      res => {
        let raw = '';
        res.setEncoding('utf8');
        res.on('data', c => { raw += c; });
        res.on('end', () => resolve({ status: res.statusCode, body: raw ? JSON.parse(raw) : null }));
      });
    req.on('error', reject);
    req.end(data);
  });
}

function subscriberWithReading(name, { month, year, active = 1, consumption = 0 }) {
  const db = getDb();
  const id = db.insert('INSERT INTO subscribers (name, zone, ampere, monthly_rate, is_active) VALUES (?, ?, ?, ?, ?)', [name, ZONE, '6A', MONTHLY, active]);
  db.insert(
    'INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date) VALUES (?, NULL, 100, ?, ?, 0, ?, ?, ?)',
    [id, 100 + consumption, consumption, month, year, `${year}-${String(month).padStart(2, '0')}-26`]);
  return id;
}

const bills = (subId) => getDb().all('SELECT * FROM invoices WHERE subscriber_id = ? AND superseded_by IS NULL', [subId]);
const freeze = (subId, month, year) => getDb().run('INSERT INTO subscriber_freezes (subscriber_id, month, year) VALUES (?, ?, ?)', [subId, month, year]);

testCase('frozen and nothing used: no bill. Not frozen: subscription as before', async () => {
  const p = { month: 9, year: 2026 };
  const normal = subscriberWithReading('عادي', p);
  const frozen = subscriberWithReading('مجمد', p);
  const frozenElsewhere = subscriberWithReading('مجمد في شهر آخر', p);
  freeze(frozen, 9, 2026);
  freeze(frozenElsewhere, 8, 2026);

  const res = await request('POST', '/api/invoices/generate-batch', { zone: ZONE, ...p });
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(bills(normal)[0].total, MONTHLY);
  assert.strictEqual(bills(frozen).length, 0, 'no subscription for a frozen subscriber');
  assert.strictEqual(bills(frozenElsewhere)[0].total, MONTHLY, 'a freeze in another month does not count');
  assert.strictEqual(res.body.skipped_frozen, 1);
});

testCase('frozen but electricity used: billed the kWh only, no subscription', async () => {
  const p = { month: 8, year: 2026 };
  const frozenUsed = subscriberWithReading('مجمد واستهلك', { ...p, consumption: 40 });
  const normalUsed = subscriberWithReading('عادي واستهلك', { ...p, consumption: 40 });
  freeze(frozenUsed, 8, 2026);
  const res = await request('POST', '/api/invoices/generate-batch', { zone: ZONE, ...p });
  assert.strictEqual(res.status, 200);
  assert.strictEqual(bills(frozenUsed)[0].total, 40 * KWH_RATE);
  assert.strictEqual(bills(normalUsed)[0].total, MONTHLY + 40 * KWH_RATE);
});

testCase('frozen right now (is_active = 0) pays no subscription for the current period', async () => {
  const now = billingPeriod();
  const frozenNow = subscriberWithReading('مجمد الآن', { ...now, active: 0 });
  const res = await request('POST', '/api/invoices/generate-batch', { zone: ZONE, ...now });
  assert.strictEqual(res.status, 200);
  assert.strictEqual(bills(frozenNow).length, 0);
});

testCase('naming a frozen subscriber with nothing used raises nothing', async () => {
  const p = { month: 7, year: 2026 };
  const frozen = subscriberWithReading('مجمد مباشر', p);
  freeze(frozen, 7, 2026);
  const res = await request('POST', '/api/invoices/generate-batch', { zone: ZONE, ...p, subscriber_id: frozen });
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.created, 0);
  assert.strictEqual(bills(frozen).length, 0);
});

testCase('the waiting-for-a-bill list leaves out frozen meters that did not move', async () => {
  const p = { month: 6, year: 2026 };
  const normal = subscriberWithReading('عادي ٢', p);
  const frozen = subscriberWithReading('مجمد ٢', p);
  const frozenUsed = subscriberWithReading('مجمد ٢ واستهلك', { ...p, consumption: 10 });
  freeze(frozen, 6, 2026);
  freeze(frozenUsed, 6, 2026);
  const res = await request('GET', `/api/invoices/missing?zone=${encodeURIComponent(ZONE)}&month=6&year=2026`);
  assert.strictEqual(res.status, 200);
  const ids = res.body.map(r => r.subscriber_id);
  assert.ok(ids.includes(normal));
  assert.ok(!ids.includes(frozen));
  assert.ok(ids.includes(frozenUsed), 'electricity used is still billable');
});

testCase('regenerating a frozen subscriber\'s bill drops the subscription', async () => {
  const p = { month: 5, year: 2026 };
  const sub = subscriberWithReading('فاتورة ثم تجميد', { ...p, consumption: 20 });
  await request('POST', '/api/invoices/generate-batch', { zone: ZONE, ...p });
  const before = bills(sub)[0];
  assert.strictEqual(before.total, MONTHLY + 20 * KWH_RATE);
  freeze(sub, 5, 2026);
  const res = await request('POST', `/api/invoices/${before.id}/regenerate`, {});
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.total, 20 * KWH_RATE);
});

testCase('a frozen subscriber keeps their old debts', async () => {
  const p = { month: 4, year: 2026 };
  const sub = subscriberWithReading('مجمد عليه دين', p);
  getDb().run('INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, 25, 0, 3, 2026)', [sub]);
  freeze(sub, 4, 2026);
  await request('POST', '/api/invoices/generate-batch', { zone: ZONE, ...p });
  assert.strictEqual(bills(sub).length, 0);
  assert.strictEqual(getDb().get('SELECT SUM(amount) AS t FROM debts WHERE subscriber_id = ? AND settled = 0', [sub]).t, 25);
});

(async () => {
  await initDatabase();
  const db = getDb();
  db.run('DELETE FROM pricing WHERE zone = ? AND ampere = ?', [ZONE, '6A']);
  db.run('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, ?)', [ZONE, '6A', MONTHLY, KWH_RATE]);
  const adminId = db.insert("INSERT INTO users (name, phone, role, password) VALUES ('مدير', '03200000', 'admin', 'x')");
  admin = jwt.sign({ id: adminId, role: 'admin', name: 'مدير' }, JWT_SECRET, { expiresIn: '1h' });
  const app = express();
  app.use(express.json());
  app.use('/api/invoices', invoicesRouter);
  server = app.listen(0, '127.0.0.1');
  await new Promise(r => server.once('listening', r));

  let passed = 0;
  for (const [name, fn] of cases) {
    try {
      await fn();
      passed++;
      console.log(`  PASS  ${name}`);
    } catch (e) {
      console.log(`  FAIL  ${name}\n        ${e.message}`);
    }
  }
  server.close();
  for (const f of [TMP_DB, process.env.JWT_SECRET_FILE]) { try { fs.unlinkSync(f); } catch (e) {} }
  console.log(`\n${passed}/${cases.length} passed`);
  process.exit(passed === cases.length ? 0 : 1);
})();
