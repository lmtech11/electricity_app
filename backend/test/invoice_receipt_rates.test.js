// The receipt shows two price lines: سعر الكيلو and اشتراك شهري. They are the prices actually
// charged for that invoice, and the office and the collector must be handed the same two numbers
// for the same bill, so they are resolved on the server rather than in each app.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_receipt_rates_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const invoicesRouter = require('../src/routes/invoices');
const readingsRouter = require('../src/routes/readings');

const ZONE = 'الباروك';
const OLD_READING = 1000;
const NEW_READING = 1200;
const M = 9;
const Y = 2026;

const TABLES = ['invoice_discounts', 'discounts', 'invoice_payments', 'payments', 'receipt_payments', 'invoices', 'readings', 'debts', 'collector_balances', 'pricing', 'subscribers', 'users', 'zones'];

let server, adminToken, collectorToken, pass = 0, fail = 0;

function request(method, urlPath, token, body) {
  return new Promise((resolve, reject) => {
    const data = body ? JSON.stringify(body) : null;
    const req = http.request({ host: '127.0.0.1', port: server.address().port, method, path: urlPath, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) } }, res => {
      let raw = '';
      res.on('data', c => (raw += c));
      res.on('end', () => { let json = null; try { json = JSON.parse(raw); } catch (e) { /* empty body */ } resolve({ status: res.statusCode, body: json }); });
    });
    req.on('error', reject);
    if (data) req.write(data);
    req.end();
  });
}

const get = (p, t) => request('GET', p, t);
const post = (p, t, b) => request('POST', p, t, b);

/** Runs one check and counts it, so a thrown assert does not stop the whole run. */
async function check(name, fn) {
  try {
    await fn();
    pass++;
    console.log(`  PASS  ${name}`);
  } catch (e) {
    fail++;
    console.log(`  FAIL  ${name}\n        ${e.message}`);
  }
}

function seed() {
  const db = getDb();
  for (const t of TABLES) { try { db.run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
  db.run('INSERT INTO zones (id, name) VALUES (1, ?)', [ZONE]);
  db.run("INSERT INTO users (id, name, phone, role, password) VALUES (1, 'Admin', '0000', 'admin', 'x')");
  db.run("INSERT INTO users (id, name, phone, role, password) VALUES (2, 'Col', '1111', 'collector', 'x')");
  // A single-phase client, a three-phase one, and one whose rating is spelled with a latin x while
  // its tier is saved with the Arabic multiplication sign, which is the mismatch the pricing
  // lookup exists to survive.
  db.run("INSERT INTO subscribers (id, name, zone, zone_id, ampere, is_active, initial_reading) VALUES (1, 'Single', ?, 1, '10A', 1, ?)", [ZONE, OLD_READING]);
  db.run("INSERT INTO subscribers (id, name, zone, zone_id, ampere, is_active, initial_reading) VALUES (2, 'Three', ?, 1, '3×50A', 1, 500)", [ZONE]);
  db.run("INSERT INTO subscribers (id, name, zone, zone_id, ampere, is_active, initial_reading) VALUES (3, 'Spelled', ?, 1, '3x20A', 1, 300)", [ZONE]);
  db.run('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, ?)', [ZONE, '10A', 12, 0.5]);
  db.run('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, ?)', [ZONE, '3×50A', 40, 0.42]);
  db.run('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, ?)', [ZONE, '3×20A', 25, 0.45]);
}

const setup = async () => {
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/invoices', invoicesRouter);
  app.use('/readings', readingsRouter);
  server = await new Promise(r => { const s = app.listen(0, '127.0.0.1', () => r(s)); });
  adminToken = jwt.sign({ id: 1, name: 'Admin', role: 'admin' }, JWT_SECRET);
  collectorToken = jwt.sign({ id: 2, name: 'Col', role: 'collector' }, JWT_SECRET);
};

const teardown = () => {
  server?.closeAllConnections?.();
  server?.close();
  try { fs.unlinkSync(TMP_DB); } catch (e) { /* best effort */ }
};

const listUrl = `?zone=${encodeURIComponent(ZONE)}&month=${M}&year=${Y}`;

/** The collector reads the meter for every client, which raises the ordinary statements. */
async function takeReadings() {
  const readings = { 1: [OLD_READING, NEW_READING], 2: [500, 620], 3: [300, 380] };
  for (const [subId, [oldR, newR]] of Object.entries(readings)) {
    const res = await post('/readings', collectorToken, {
      subscriber_id: Number(subId), old_reading: oldR, new_reading: newR, month: M, year: Y,
    });
    assert.strictEqual(res.status, 200, `reading for client ${subId} is accepted`);
  }
  await post('/invoices/generate-batch', adminToken, { zone: ZONE, month: M, year: Y });
  await post('/invoices/issue-batch', adminToken, { zone: ZONE, month: Y ? M : M, year: Y });
}

async function invoiceRows() {
  const res = await get(`/invoices${listUrl}`, adminToken);
  assert.strictEqual(res.status, 200, 'the invoice list loads');
  return res.body.invoices;
}

async function main() {
  await setup();
  seed();
  await takeReadings();

  const rows = await invoiceRows();
  const byId = id => rows.find(r => r.id === id);

  await check('an ordinary invoice is handed the tier price for its meter rating', () => {
    const inv = byId(1);
    assert.ok(inv, 'client 1 has an invoice for the period');
    assert.strictEqual(inv.kwh_rate, 0.5, 'kwh rate comes from the 10A tier');
    assert.strictEqual(inv.monthly_rate, 12, 'monthly rate comes from the 10A tier');
  });

  await check('a three-phase client is charged its own tier, not the single-phase one', () => {
    const inv = byId(2);
    assert.ok(inv, 'client 2 has an invoice for the period');
    assert.strictEqual(inv.kwh_rate, 0.42);
    assert.strictEqual(inv.monthly_rate, 40);
  });

  await check('a rating spelled 3x20A still finds the tier saved as 3×20A', () => {
    const inv = byId(3);
    assert.ok(inv, 'client 3 has an invoice for the period');
    assert.strictEqual(inv.kwh_rate, 0.45, 'the variant spelling does not lose the tier');
    assert.strictEqual(inv.monthly_rate, 25);
  });

  await check('a special invoice is handed its own prices, not the zone settings', async () => {
    const res = await post('/invoices/special', adminToken, {
      subscriber_id: 1, month: M, year: Y, old_reading: OLD_READING, new_reading: NEW_READING,
      subscription: 7.5, kwh_rate: 0.9, paid: true,
    });
    assert.strictEqual(res.status, 200, 'the special invoice is raised');
    const detail = await get(`/invoices/subscriber/1?month=${M}&year=${Y}`, adminToken);
    assert.strictEqual(detail.body.invoice.kwh_rate, 0.9, 'a special invoice ignores the 0.5 tier price');
    assert.strictEqual(detail.body.invoice.monthly_rate, 7.5, 'a special invoice ignores the 12 tier price');
  });

  await check('every read of the same invoice hands over the same two prices', async () => {
    const list = (await invoiceRows()).find(r => Number(r.is_special) === 1);
    assert.ok(list, 'the special invoice is in the list');
    // The list, the single-invoice read and the per-subscriber read all have to agree, otherwise the
    // office receipt and the collector receipt for one bill would print different prices.
    for (const [where, view] of [['list', list], ['single', (await get(`/invoices/${list.id}`, adminToken)).body]]) {
      assert.strictEqual(view.kwh_rate, 0.9, `${where} keeps the special kwh rate`);
      assert.strictEqual(view.monthly_rate, 7.5, `${where} keeps the special monthly rate`);
    }
    const specialList = await get(`/invoices/special/list?month=${M}&year=${Y}&zone=${encodeURIComponent(ZONE)}`, adminToken);
    assert.strictEqual(specialList.body[0].kwh_rate, 0.9, 'the special list keeps the special rate too');
  });

  await check('the collector is handed the same rates as the office', async () => {
    const collector = await get(`/invoices${listUrl}`, collectorToken);
    assert.strictEqual(collector.status, 200);
    // Client 2, because the special invoice above took over client 1 and client 1's normal invoice
    // is no longer there to collect.
    const theirs = collector.body.invoices.find(r => r.id === 2);
    const ours = byId(2);
    assert.ok(theirs, 'the collector sees the ordinary invoice for client 2');
    assert.strictEqual(theirs.kwh_rate, ours.kwh_rate, 'same kwh rate on both sides of the app');
    assert.strictEqual(theirs.monthly_rate, ours.monthly_rate, 'same monthly rate on both sides');
  });

  await check('a client with no tier at all is handed zero rather than a missing field', () => {
    getDb().run("INSERT INTO subscribers (id, name, zone, zone_id, ampere, is_active, initial_reading) VALUES (4, 'NoTier', ?, 1, '99A', 1, 10)", [ZONE]);
    const db = getDb();
    db.run("INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, month, year, amount_due) VALUES (4, 2, 10, 30, ?, ?, 0)", [M, Y]);
    db.run('INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, issued) VALUES ((SELECT id FROM readings WHERE subscriber_id = 4), 4, 20, 0, 20, ?, 9001, 1)', ['debt']);
    return get(`/invoices${listUrl}`, adminToken).then(res => {
      const inv = res.body.invoices.find(r => r.subscriber_name === 'NoTier');
      assert.ok(inv, 'the unrated client still has an invoice');
      assert.strictEqual(inv.kwh_rate, 0, 'no tier means no kwh rate, not a crash');
      assert.strictEqual(inv.monthly_rate, 0, 'no tier means no monthly rate either');
    });
  });

  console.log(`\n${pass}/${pass + fail} passed`);
  teardown();
  if (fail) process.exit(1);
}

main().catch(e => { console.error(e); teardown(); process.exit(1); });
