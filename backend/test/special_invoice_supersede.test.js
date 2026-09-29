// Tests that a special invoice takes over a period from the normal statement the collector's
// reading produced.
//
// The real sequence is: the collector takes the reading, the admin then raises a private special
// invoice for that same client and closes it. Before this was handled, the normal invoice stayed
// issued and unpaid, so the collector was still chasing a client the admin had already billed and
// taken the money for. A special invoice now retires the normal one for the period.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_special_supersede_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const invoicesRouter = require('../src/routes/invoices');
const readingsRouter = require('../src/routes/readings');
const debtsRouter = require('../src/routes/debts');

const cases = [];
const testCase = (name, fn) => cases.push([name, fn]);

const ZONE = 'test-zone', M = 9, Y = 2026;
const OLD_READING = 1000, NEW_READING = 1120;
const TABLES = [
  'receipt_payments', 'collector_settlements', 'collector_balances', 'client_operations',
  'reading_corrections', 'discounts', 'invoices', 'debts', 'debt_settlements', 'readings',
  'subscribers', 'pricing', 'users', 'zones',
];

let server, adminToken, collectorToken;

function request(method, urlPath, token, body) {
  return new Promise((resolve, reject) => {
    const payload = body === undefined ? null : JSON.stringify(body);
    const headers = { Authorization: `Bearer ${token}` };
    if (payload) { headers['Content-Type'] = 'application/json'; headers['Content-Length'] = Buffer.byteLength(payload); }
    const req = http.request({ host: '127.0.0.1', port: server.address().port, path: urlPath, method, agent: false, headers },
      res => { let raw = ''; res.setEncoding('utf8'); res.on('data', d => (raw += d)); res.on('end', () => resolve({ status: res.statusCode, body: raw ? JSON.parse(raw) : {} })); });
    req.on('error', reject);
    if (payload) req.write(payload);
    req.end();
  });
}

const get = (p, t) => request('GET', p, t);
const post = (p, t, b) => request('POST', p, t, b);

function seed() {
  const db = getDb();
  for (const t of TABLES) { try { db.run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
  db.run("INSERT INTO zones (id, name) VALUES (1, ?)", [ZONE]);
  db.run("INSERT INTO users (id, name, phone, role, password) VALUES (1, 'Admin', '0000', 'admin', 'x')");
  db.run("INSERT INTO users (id, name, phone, role, password) VALUES (2, 'Col', '1111', 'collector', 'x')");
  db.run("INSERT INTO subscribers (id, name, zone, zone_id, ampere, is_active, initial_reading) VALUES (1, 'Client', ?, 1, '10A', 1, ?)", [ZONE, OLD_READING]);
  db.run("INSERT INTO subscribers (id, name, zone, zone_id, ampere, is_active, initial_reading) VALUES (2, 'Other', ?, 1, '10A', 1, 500)", [ZONE]);
  db.run("INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, '10A', 0, 0.5)", [ZONE]);
}

const setup = async () => {
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/invoices', invoicesRouter);
  app.use('/readings', readingsRouter);
  app.use('/debts', debtsRouter);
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

/** The collector takes the reading, which raises the normal statement for the period. */
async function takeReading(subId = 1) {
  return post('/readings', collectorToken, {
    subscriber_id: subId, old_reading: OLD_READING, new_reading: NEW_READING, month: M, year: Y,
  });
}

async function issueNormalInvoices() {
  await post('/invoices/generate-batch', adminToken, { zone: ZONE, month: M, year: Y });
  return post('/invoices/issue-batch', adminToken, { zone: ZONE, month: M, year: Y });
}

/** The admin raises the private invoice for the same period and closes it. */
const raiseSpecial = (opts = {}) => post('/invoices/special', adminToken, {
  subscriber_id: 1, month: M, year: Y, old_reading: OLD_READING, new_reading: NEW_READING,
  subscription: 0, kwh_rate: 0.25, paid: true, ...opts,
});

/**
 * Raises the period debt the way the app does: the admin takes a partial payment on the normal
 * invoice, which leaves the rest outstanding and puts the client in the collector's debtor list.
 */
async function closeNormalInvoicePartially() {
  const normal = invoiceRows().find(r => !r.is_special);
  const res = await post(`/invoices/${normal.id}/close`, adminToken, { amount: 20 });
  assert.strictEqual(res.status, 200, 'the partial payment is accepted');
  return normal.id;
}

const invoiceRows = () => getDb().all('SELECT id, total, paid, remaining, status, issued, is_special, superseded_by FROM invoices ORDER BY id');
const debtRows = () => getDb().all('SELECT id, subscriber_id, amount, settled, original_month, original_year FROM debts ORDER BY id');

// ---------------------------------------------------------------------------

testCase('the collector is not left holding the normal invoice after a special one is closed', async () => {
  seed();
  await takeReading();
  await issueNormalInvoices();

  const before = (await get(`/invoices${listUrl}`, collectorToken)).body.invoices;
  assert.strictEqual(before.length, 1, 'the collector starts out holding the normal invoice');
  assert.ok(Number(before[0].remaining) > 0, 'and it is unpaid');

  await raiseSpecial();

  const after = (await get(`/invoices${listUrl}`, collectorToken)).body;
  assert.strictEqual(after.invoices.length, 0, 'the collector is left with nothing to chase');
  assert.strictEqual(after.summary.unpaid.count, 0, 'and nothing outstanding in their totals');
});

testCase('the retired invoice is kept as a record, not deleted', async () => {
  seed();
  await takeReading();
  await issueNormalInvoices();
  const beforeRows = invoiceRows();
  const normalId = beforeRows.find(r => !r.is_special).id;

  const res = await raiseSpecial();
  assert.deepStrictEqual(res.body.superseded_invoices, [normalId], 'the response names what it replaced');

  const rows = invoiceRows();
  const normal = rows.find(r => r.id === normalId);
  assert.ok(normal, 'the normal invoice row still exists');
  assert.strictEqual(normal.superseded_by, res.body.invoice_id, 'pointing at the special invoice');
  assert.strictEqual(rows.length, 2, 'nothing was deleted');
});

testCase('money the collector really collected is preserved', async () => {
  seed();
  await takeReading();
  await issueNormalInvoices();
  const normalId = invoiceRows().find(r => !r.is_special).id;
  // The collector takes 20 of the 60 before the admin steps in.
  getDb().run("UPDATE invoices SET paid = 20, remaining = 40, status = 'partial' WHERE id = ?", [normalId]);
  getDb().run("INSERT INTO receipt_payments (collector_id, subscriber_id, invoice_id, amount) VALUES (2, 1, ?, 20)", [normalId]);
  getDb().run("INSERT INTO collector_balances (collector_id, opening_balance) VALUES (2, 20)");

  await raiseSpecial();

  const normal = invoiceRows().find(r => r.id === normalId);
  assert.strictEqual(normal.paid, 20, 'the amount the collector took is left alone');
  const balance = getDb().get('SELECT opening_balance FROM collector_balances WHERE collector_id = 2');
  assert.strictEqual(balance.opening_balance, 20, 'and stays in the collector balance');
  const receipt = getDb().get('SELECT amount FROM receipt_payments WHERE invoice_id = ?', [normalId]);
  assert.strictEqual(receipt.amount, 20, 'the receipt itself is untouched');
});

testCase('the collector cannot open the retired invoice by id', async () => {
  seed();
  await takeReading();
  await issueNormalInvoices();
  const normalId = invoiceRows().find(r => !r.is_special).id;
  await raiseSpecial();

  assert.strictEqual((await get(`/invoices/${normalId}`, collectorToken)).status, 404);
  assert.strictEqual((await get(`/invoices/${normalId}`, adminToken)).status, 200, 'the admin can still audit it');
});

testCase('asking a subscriber for their invoice does not hand the collector the retired one', async () => {
  seed();
  await takeReading();
  await issueNormalInvoices();
  await raiseSpecial();

  const asCollector = await get(`/invoices/subscriber/1?month=${M}&year=${Y}`, collectorToken);
  assert.strictEqual(asCollector.body.exists, false, 'the collector is told there is no invoice');
  const asAdmin = await get(`/invoices/subscriber/1?month=${M}&year=${Y}`, adminToken);
  assert.strictEqual(asAdmin.body.exists, true, 'the admin still sees the special invoice');
});

testCase('issuing invoices later does not release the retired one', async () => {
  seed();
  await takeReading();
  // Raise the special invoice before the admin has issued anything for the period.
  await raiseSpecial();
  assert.strictEqual((await issueNormalInvoices()).body.issued, 0, 'nothing left to issue');

  const asCollector = (await get(`/invoices${listUrl}`, collectorToken)).body;
  assert.strictEqual(asCollector.invoices.length, 0, 'so the client is never handed back');
});

testCase('the period debt a collector would have chased is withdrawn', async () => {
  seed();
  await takeReading();
  await issueNormalInvoices();
  await closeNormalInvoicePartially();
  const open = await get(`/debts${listUrl}`, collectorToken);
  assert.strictEqual(open.body.debts.length, 1, 'the unpaid period is a debt the collector sees');

  await raiseSpecial();

  const after = await get(`/debts${listUrl}`, collectorToken);
  assert.strictEqual(after.body.debts.length, 0, 'and it is gone once the period is billed privately');
  const rows = debtRows();
  assert.strictEqual(rows[0].settled, 1, 'the row is settled rather than deleted');
});

testCase('a debt from another period is left alone', async () => {
  seed();
  getDb().run("INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (1, 77, 0, 3, 2026)");
  await takeReading();
  await issueNormalInvoices();
  await closeNormalInvoicePartially();
  // Unfiltered, so the older debt and the period's own debt are both visible.
  const before = await get(`/debts?zone=${encodeURIComponent(ZONE)}`, collectorToken);
  assert.strictEqual(before.body.debts.length, 2, 'the client owes for both periods to begin with');

  await raiseSpecial();

  const other = debtRows().find(d => d.original_month === 3);
  assert.strictEqual(other.settled, 0, 'an older debt is still owed');
  const after = await get(`/debts?zone=${encodeURIComponent(ZONE)}`, collectorToken);
  assert.strictEqual(after.body.debts.length, 1, 'only the privately billed period is withdrawn');
  assert.strictEqual(after.body.debts[0].original_month, 3, 'and it is the older one that remains');
});

testCase('the collector totals for the period count the special money, not the retired invoice', async () => {
  seed();
  await takeReading();
  await issueNormalInvoices();
  await raiseSpecial();

  const admin = (await get(`/invoices${listUrl}`, adminToken)).body;
  assert.strictEqual(admin.invoices.length, 1, 'the admin sees one live invoice for the period');
  assert.strictEqual(admin.invoices[0].is_special, 1, 'the special one');
  assert.strictEqual(admin.summary.paid.total, 30, 'its money is the period income');
  assert.strictEqual(admin.summary.unpaid.total, 0, 'the retired amount is not outstanding');
});

testCase('the admin can still list the retired rows when they ask', async () => {
  seed();
  await takeReading();
  await issueNormalInvoices();
  const normalId = invoiceRows().find(r => !r.is_special).id;
  await raiseSpecial();

  const hidden = (await get(`/invoices${listUrl}`, adminToken)).body.invoices;
  assert.ok(!hidden.map(i => i.id).includes(normalId), 'hidden by default');

  const audit = (await get(`/invoices${listUrl}&superseded=1`, adminToken)).body.invoices;
  assert.ok(audit.map(i => i.id).includes(normalId), 'and reachable with ?superseded=1');
});

testCase('re-pricing an existing special invoice does not retire anything twice', async () => {
  seed();
  await takeReading();
  await issueNormalInvoices();
  const first = await raiseSpecial();
  const second = await raiseSpecial({ kwh_rate: 0.5 });

  assert.strictEqual(second.body.invoice_id, first.body.invoice_id, 'the same special invoice is re-priced');
  assert.deepStrictEqual(second.body.superseded_invoices, [], 'nothing left to retire');
  const normal = invoiceRows().find(r => !r.is_special);
  assert.strictEqual(normal.superseded_by, first.body.invoice_id, 'still pointing at the right invoice');
});

testCase('a client with no reading yet gets a dedicated reading and nothing to retire', async () => {
  seed();
  const res = await raiseSpecial();
  assert.strictEqual(res.body.success, true);
  assert.deepStrictEqual(res.body.superseded_invoices, [], 'there was no normal invoice to replace');
  const asCollector = (await get(`/invoices${listUrl}`, collectorToken)).body;
  assert.strictEqual(asCollector.invoices.length, 0, 'and the collector still sees nothing');
});

testCase('another client in the same period is unaffected', async () => {
  seed();
  await takeReading(1);
  await takeReading(2);
  await issueNormalInvoices();
  assert.strictEqual((await get(`/invoices${listUrl}`, collectorToken)).body.invoices.length, 2);

  await raiseSpecial();

  const after = (await get(`/invoices${listUrl}`, collectorToken)).body.invoices;
  assert.strictEqual(after.length, 1, 'only the client the admin billed privately is withdrawn');
  assert.strictEqual(after[0].subscriber_id, 2, 'the other client is still the collector to collect');
});

async function main() {
  let failed = 0;
  await setup();
  for (const [name, fn] of cases) {
    try {
      seed();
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
