// Tests for per-month freeze.
//
// Freezing used to be a single `subscribers.is_active = 0`, which has no month in it. That one
// flag was read by every screen that filtered on active/inactive, so a freeze taken out today
// also removed the subscriber from every month already published: the month picker on the
// subscribers screen showed ايلول's totals with today's freeze applied to them.
//
// A freeze is now recorded against the period it was applied to. subscribers.is_active survives
// only as a cache meaning "frozen in the period collectors are working in right now", so the
// collector roster and the zone dashboards keep behaving exactly as before.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_period_freeze_test_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const { billingPeriod } = require('../src/utils/period');
const subscribersRouter = require('../src/routes/subscribers');
const invoicesRouter = require('../src/routes/invoices');

const cases = [];
const testCase = (name, fn) => cases.push([name, fn]);

let server;
let adminToken;

const ZONE = 'test-zone';
const TABLES = [
  'subscriber_freezes', 'receipt_payments', 'collector_settlements', 'collector_balances',
  'client_operations', 'reading_corrections', 'invoices', 'debts', 'debt_settlements',
  'discounts', 'readings', 'subscribers', 'pricing', 'users', 'zones',
];

// The three periods the cases move between: the one collectors are working in, the one before it,
// and the one after. Derived from the clock rather than hard-coded, because "the current period"
// is exactly the thing the old flag could not tell apart from any other.
const CUR = billingPeriod();
const shiftPeriod = (p, delta) => {
  const d = new Date(p.year, p.month - 1 + delta, 1);
  return { month: d.getMonth() + 1, year: d.getFullYear() };
};
const PAST = shiftPeriod(CUR, -1);
const NEXT = shiftPeriod(CUR, 1);
const pq = (p) => `month=${p.month}&year=${p.year}`;

function request(method, urlPath, payload, token) {
  return new Promise((resolve, reject) => {
    const data = JSON.stringify(payload === undefined ? {} : payload);
    const req = http.request(
      {
        host: '127.0.0.1', port: server.address().port, path: urlPath, method, agent: false,
        headers: {
          'Content-Type': 'application/json',
          'Content-Length': Buffer.byteLength(data),
          Authorization: `Bearer ${token || adminToken}`,
        },
      },
      res => {
        let raw = '';
        res.setEncoding('utf8');
        res.on('data', c => (raw += c));
        res.on('end', () => {
          try {
            resolve({ status: res.statusCode, body: raw ? JSON.parse(raw) : {} });
          } catch (e) {
            reject(new Error(`non-JSON ${res.statusCode} from ${method} ${urlPath}: ${raw.slice(0, 400)}`));
          }
        });
      });
    req.on('error', reject);
    req.end(data);
  });
}

const get = (p) => request('GET', p).then(r => r.body);
const put = (p, body) => request('PUT', p, body).then(r => r.body);

function seed() {
  const db = getDb();
  for (const t of TABLES) { try { db.run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
  db.run("INSERT INTO zones (id, name) VALUES (1, 'test-zone')");
  db.run("INSERT INTO users (id, name, phone, role, password) VALUES (1, 'Admin', '0000', 'admin', 'x')");
  db.run("INSERT INTO subscribers (id, name, zone, ampere, is_active) VALUES (1, 'A', 'test-zone', '10A', 1)");
  db.run("INSERT INTO subscribers (id, name, zone, ampere, is_active) VALUES (2, 'B', 'test-zone', '10A', 1)");
}

const freeze = (ids, period) =>
  put('/subscribers/bulk-status', { ids, is_active: false, month: period.month, year: period.year });

const unfreeze = (ids, period) =>
  put('/subscribers/bulk-status', { ids, is_active: true, month: period.month, year: period.year });

const activeCount = async (period, zone) =>
  (await get(`/subscribers/totals?zone=${encodeURIComponent(zone)}&${pq(period)}`)).counted;

const cachedFlag = (id) => getDb().get('SELECT is_active FROM subscribers WHERE id = ?', [id]).is_active;

const setup = async () => {
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/subscribers', subscribersRouter);
  app.use('/invoices', invoicesRouter);
  server = await new Promise(resolve => {
    const s = app.listen(0, '127.0.0.1', () => resolve(s));
  });
  adminToken = jwt.sign({ id: 1, name: 'Admin', role: 'admin' }, JWT_SECRET);
};

const teardown = () => {
  server?.closeAllConnections?.();
  server?.close();
  try { fs.unlinkSync(TMP_DB); } catch (e) { /* best effort */ }
};

// ---------------------------------------------------------------------------

testCase('a freeze taken for this month does not remove the subscriber from any other month', async () => {
  seed();
  await freeze([2], CUR);

  assert.strictEqual(await activeCount(PAST, ZONE), 2, 'the month before still counts them');
  assert.strictEqual(await activeCount(NEXT, ZONE), 2, 'the month after still counts them');
  assert.strictEqual(await activeCount(CUR, ZONE), 1, 'only the frozen month loses them');
});

testCase('freezing a past month leaves the subscriber on for the period being collected', async () => {
  seed();
  await freeze([2], PAST);

  assert.strictEqual(cachedFlag(2), 1, 'is_active still means "on right now" and was not touched');

  const activeNow = await get(`/subscribers?zone=${encodeURIComponent(ZONE)}&${pq(CUR)}&status=active`);
  assert.ok(activeNow.some(s => s.id === 2), 'they are still on the roster for the current period');

  const frozenThen = await get(`/subscribers?zone=${encodeURIComponent(ZONE)}&${pq(PAST)}&status=inactive`);
  assert.ok(frozenThen.some(s => s.id === 2), 'and frozen only for the month that was picked');
  assert.strictEqual(frozenThen.length, 1, 'the other subscriber is not frozen then');
});

testCase('unfreezing one month leaves the other month frozen', async () => {
  seed();
  await freeze([2], CUR);
  await freeze([2], PAST);
  assert.strictEqual(await activeCount(CUR, ZONE), 1);
  assert.strictEqual(await activeCount(PAST, ZONE), 1);

  await unfreeze([2], PAST);

  assert.strictEqual(await activeCount(PAST, ZONE), 2, 'the month that was unfrozen gives them back');
  assert.strictEqual(await activeCount(CUR, ZONE), 1, 'the other month is still frozen');
  assert.strictEqual(cachedFlag(2), 0, 'still frozen for the period being collected, so the cache stays off');
});

testCase('the list reports is_active for the month asked, and the status filter agrees with it', async () => {
  seed();
  await freeze([2], PAST);

  const forPast = await get(`/subscribers?zone=${encodeURIComponent(ZONE)}&${pq(PAST)}`);
  assert.strictEqual(forPast.find(s => s.id === 2).is_active, 0, 'frozen in the month shown');
  assert.strictEqual(forPast.find(s => s.id === 1).is_active, 1, 'the other one is not');

  const forCur = await get(`/subscribers?zone=${encodeURIComponent(ZONE)}&${pq(CUR)}`);
  assert.strictEqual(forCur.find(s => s.id === 2).is_active, 1, 'active again in the current period');

  const frozenThen = await get(`/subscribers?zone=${encodeURIComponent(ZONE)}&${pq(PAST)}&status=inactive`);
  const activeThen = await get(`/subscribers?zone=${encodeURIComponent(ZONE)}&${pq(PAST)}&status=active`);
  assert.strictEqual(frozenThen.length, 1, 'status=inactive agrees with the is_active field');
  assert.strictEqual(activeThen.length, 1, 'and so does status=active');
  assert.strictEqual(frozenThen[0].id, 2);
  assert.strictEqual(activeThen[0].id, 1);
});

testCase('the frozen tab only lists accounts frozen in the month being shown', async () => {
  seed();
  const db = getDb();
  db.run('INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 400, 0, ?, ?)', [PAST.month, PAST.year]);
  db.run('INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (2, 500, 0, ?, ?)', [PAST.month, PAST.year]);
  await freeze([2], PAST);
  await freeze([1], CUR);

  const past = await get(`/invoices?zone=${encodeURIComponent(ZONE)}&${pq(PAST)}&frozen=true`);
  assert.deepStrictEqual(past.invoices.map(i => i.subscriber_id), [2], 'only who was frozen in ايلول');
  assert.strictEqual(past.invoices[0].is_frozen, 1);

  const cur = await get(`/invoices?zone=${encodeURIComponent(ZONE)}&${pq(CUR)}&frozen=true`);
  assert.deepStrictEqual(cur.invoices.map(i => i.subscriber_id), [1], 'a different set for the current period');
});

testCase('a subscriber switched off before freezes were recorded still reads as frozen right now', async () => {
  seed();
  const db = getDb();
  // The legacy shape: the column says off, no freeze row exists for any month.
  db.run('UPDATE subscribers SET is_active = 0 WHERE id = 2');

  const cur = await get(`/subscribers?zone=${encodeURIComponent(ZONE)}&${pq(CUR)}&status=inactive`);
  assert.ok(cur.some(s => s.id === 2), 'the current period falls back to the column');

  const past = await get(`/subscribers?zone=${encodeURIComponent(ZONE)}&${pq(PAST)}&status=active`);
  assert.ok(past.some(s => s.id === 2), 'a past month does not, because nothing was ever recorded for it');
});

testCase('the boot migration records a period for every subscriber already switched off', async () => {
  seed();
  const db = getDb();
  db.run('UPDATE subscribers SET is_active = 0 WHERE id = 2');
  assert.strictEqual(
    db.all('SELECT id FROM subscriber_freezes WHERE subscriber_id = 2').length, 0, 'nothing recorded yet');

  await initDatabase();

  const row = db.get('SELECT month, year FROM subscriber_freezes WHERE subscriber_id = 2');
  assert.ok(row, 'the migration seeded a freeze row');
  assert.strictEqual(row.month, CUR.month, 'for the period being collected, which is what the flag meant');
  assert.strictEqual(row.year, CUR.year);
  assert.strictEqual(
    db.all('SELECT id FROM subscriber_freezes WHERE subscriber_id = 1').length, 0, 'an active subscriber is left alone');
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
