// A bill that has run past its collection time has to become a debt on the client's profile, once,
// without the same money also still being asked for on the bill.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_carry_over_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;
process.env.RECEIPT_DEDUP_SECONDS = '0';

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const { lastOverdueMonth, carryInvoicesToDebts } = require('../src/lib/carry_over');

const ZONE = 'الباروك';
const SEPT = { month: 9, year: 2026 };
const TABLES = ['receipt_payments', 'debt_settlements', 'discounts', 'debts', 'invoices', 'readings', 'subscribers'];
let server, adminToken, collectorToken, passed = 0, fail = 0;

function request(method, urlPath, token, body) {
  return new Promise((resolve, reject) => {
    const req = http.request({
      host: '127.0.0.1', port: server.address().port, method, path: urlPath, agent: false,
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
    }, res => {
      let raw = '';
      res.on('data', c => (raw += c));
      res.on('end', () => { let json = null; try { json = JSON.parse(raw); } catch (e) { /* empty */ } resolve({ status: res.statusCode, body: json }); });
    });
    req.on('error', reject);
    if (method !== 'GET') req.write(JSON.stringify(body || {}));
    req.end();
  });
}

const db = () => getDb();

async function check(name, fn) {
  for (const t of TABLES) db().run(`DELETE FROM ${t}`);
  try { await fn(); passed++; console.log(`  PASS  ${name}`); }
  catch (e) { fail++; console.log(`  FAIL  ${name}\n        ${e.message}`); }
}

const invoice = (id) => db().get('SELECT * FROM invoices WHERE id = ?', [id]);
const openOldDebts = (subId) => db().all('SELECT * FROM debts WHERE subscriber_id = ? AND settled = 0 AND invoice_id IS NULL', [subId]);

function seed({ month = 9, total = 120, paid = 0, issued = 1, special = 0, subscriberId } = {}) {
  const d = db();
  const sub = subscriberId || d.insert("INSERT INTO subscribers (name, zone, ampere) VALUES ('منير', ?, '10A')", [ZONE]);
  const readingId = d.insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date)
     VALUES (?, 2, 0, 100, 100, ?, ?, 2026, '2026-09-26')`, [sub, total, month]);
  const invoiceId = d.insert(
    `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, issued, original_amount, is_special)
     VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?, ?)`,
    [readingId, sub, total, paid, total - paid, paid > 0 ? (paid >= total ? 'paid' : 'partial') : 'debt', issued, total, special]);
  return { subscriberId: sub, readingId, invoiceId };
}

async function main() {
  try { fs.rmSync(TMP_DB, { force: true }); } catch (e) { /* first run */ }
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/invoices', require('../src/routes/invoices'));
  app.use('/debts', require('../src/routes/debts'));
  app.use('/payments', require('../src/routes/payments'));
  await new Promise(r => { server = app.listen(0, r); });
  adminToken = jwt.sign({ id: 1, name: 'مدير', role: 'admin' }, JWT_SECRET);
  collectorToken = jwt.sign({ id: 2, name: 'جابي', role: 'collector', zone: ZONE }, JWT_SECRET);

  await check('the 28th moves the previous month, in Lebanon time', async () => {
    // 27 November 23:59 in Lebanon: October is still being collected, September is the last to move.
    assert.deepStrictEqual(lastOverdueMonth(new Date('2026-11-27T20:59:00Z')), { month: 9, year: 2026 });
    // 28 November 00:00 in Lebanon: October's unpaid bills become debts.
    assert.deepStrictEqual(lastOverdueMonth(new Date('2026-11-27T21:00:00Z')), { month: 10, year: 2026 });
    assert.deepStrictEqual(lastOverdueMonth(new Date('2026-11-30T12:00:00Z')), { month: 10, year: 2026 });
    // Early in the month nothing new moves: still the month before last.
    assert.deepStrictEqual(lastOverdueMonth(new Date('2026-12-01T00:00:00Z')), { month: 10, year: 2026 });
    assert.deepStrictEqual(lastOverdueMonth(new Date('2027-01-01T00:00:00Z')), { month: 11, year: 2026 });
    assert.deepStrictEqual(lastOverdueMonth(new Date('2027-01-15T00:00:00Z')), { month: 11, year: 2026 });
    // Across the year end, and February's 28th.
    assert.deepStrictEqual(lastOverdueMonth(new Date('2027-01-28T00:00:00Z')), { month: 12, year: 2026 });
    assert.deepStrictEqual(lastOverdueMonth(new Date('2027-02-28T00:00:00Z')), { month: 1, year: 2027 });
  });

  await check('an unpaid bill becomes a debt and stops being owed on the bill', async () => {
    const { subscriberId, invoiceId } = seed();
    const res = carryInvoicesToDebts(db(), SEPT);
    assert.strictEqual(res.invoices, 1);
    assert.strictEqual(res.amount, 120);
    const debts = openOldDebts(subscriberId);
    assert.strictEqual(debts.length, 1);
    assert.strictEqual(debts[0].amount, 120);
    assert.strictEqual(debts[0].original_month, 9);
    const inv = invoice(invoiceId);
    assert.strictEqual(inv.total - inv.paid, 0, 'the money is still asked for on the bill');
    assert.strictEqual(inv.carried_amount, 120);
  });

  await check('a part-paid bill moves only its remainder, using its own debt row', async () => {
    const { subscriberId, invoiceId } = seed({ paid: 50 });
    const own = db().insert(
      'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, invoice_id) VALUES (?, 70, 0, 9, 2026, ?)',
      [subscriberId, invoiceId]);
    carryInvoicesToDebts(db(), SEPT);
    const debts = openOldDebts(subscriberId);
    assert.strictEqual(debts.length, 1, 'the remainder was counted twice');
    assert.strictEqual(debts[0].id, own);
    assert.strictEqual(debts[0].amount, 70);
    assert.strictEqual(invoice(invoiceId).paid, 50, 'money collected changed');
  });

  await check('a remainder already standing as an unlinked debt is not added again', async () => {
    const { subscriberId } = seed();
    db().insert('INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, 120, 0, 9, 2026)', [subscriberId]);
    carryInvoicesToDebts(db(), SEPT);
    assert.strictEqual(openOldDebts(subscriberId).length, 1);
  });

  await check('a separate debt of the same month stays beside the moved one', async () => {
    const { subscriberId } = seed();
    db().insert('INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, 75, 0, 9, 2026)', [subscriberId]);
    carryInvoicesToDebts(db(), SEPT);
    assert.strictEqual(openOldDebts(subscriberId).reduce((s, d) => s + d.amount, 0), 195);
  });

  await check('running again moves nothing', async () => {
    const { subscriberId } = seed();
    carryInvoicesToDebts(db(), SEPT);
    assert.strictEqual(carryInvoicesToDebts(db(), SEPT).invoices, 0);
    assert.strictEqual(openOldDebts(subscriberId).length, 1);
  });

  await check('October, drafts, special and paid bills stay where they are', async () => {
    const october = seed({ month: 10 });
    const draft = seed({ issued: 0 });
    const special = seed({ special: 1 });
    const paid = seed({ paid: 120 });
    assert.strictEqual(carryInvoicesToDebts(db(), SEPT).invoices, 0);
    for (const b of [october, draft, special]) assert.strictEqual(invoice(b.invoiceId).total, 120);
    assert.strictEqual(invoice(paid.invoiceId).carried_amount, 0);
    assert.strictEqual(db().get('SELECT COUNT(*) as c FROM debts').c, 0);
  });

  await check('paying the October bill takes the moved debt first, and only once', async () => {
    const { subscriberId } = seed({ total: 100 });
    const oct = seed({ month: 10, total: 80, subscriberId });
    carryInvoicesToDebts(db(), SEPT);
    const tooMuch = await request('POST', '/payments/collect', adminToken, { invoice_id: oct.invoiceId, subscriber_id: subscriberId, amount: 181 });
    assert.strictEqual(tooMuch.status, 400, 'more than is owed was accepted');
    const res = await request('POST', '/payments/collect', adminToken, { invoice_id: oct.invoiceId, subscriber_id: subscriberId, amount: 180 });
    assert.strictEqual(res.status, 200, JSON.stringify(res.body));
    assert.strictEqual(openOldDebts(subscriberId).length, 0);
    assert.strictEqual(invoice(oct.invoiceId).status, 'paid');
  });

  await check('a moved bill cannot be regenerated, deleted, closed or returned', async () => {
    const { subscriberId, invoiceId } = seed();
    carryInvoicesToDebts(db(), SEPT);
    assert.strictEqual((await request('POST', `/invoices/${invoiceId}/regenerate`, adminToken)).status, 400);
    assert.strictEqual((await request('DELETE', `/invoices/${invoiceId}`, adminToken)).status, 400);
    assert.strictEqual((await request('POST', `/invoices/${invoiceId}/close`, adminToken)).status, 400);
    assert.strictEqual((await request('POST', `/invoices/${invoiceId}/unclose`, adminToken, { reason: 'خطأ' })).status, 400);
    assert.strictEqual(openOldDebts(subscriberId).length, 1, 'the debt was lost');
    assert.ok(invoice(invoiceId), 'the bill was lost');
  });

  await check('wiping the month takes its moved debts too, unless money was paid on them', async () => {
    const { subscriberId } = seed();
    const paidOn = seed();
    carryInvoicesToDebts(db(), SEPT);
    const debt = openOldDebts(paidOn.subscriberId)[0];
    await request('POST', `/debts/settle/${debt.id}`, adminToken);
    const body = { zone: ZONE, month: 9, year: 2026 };
    assert.strictEqual((await request('POST', '/invoices/wipe-period', adminToken, body)).status, 400);
    db().run('DELETE FROM debt_settlements');
    db().run('DELETE FROM receipt_payments');
    assert.strictEqual((await request('POST', '/invoices/wipe-period', adminToken, body)).status, 200);
    assert.strictEqual(openOldDebts(subscriberId).length, 0, 'the moved debt outlived its bill');
  });

  await check('a collector no longer sees a fully moved bill, but does see a part-paid one', async () => {
    const unpaid = seed();
    const part = seed({ paid: 50 });
    carryInvoicesToDebts(db(), SEPT);
    const res = await request('GET', '/invoices?month=9&year=2026', collectorToken);
    const ids = res.body.invoices.map(i => i.id);
    assert.ok(!ids.includes(unpaid.invoiceId), 'the moved bill is still listed');
    assert.ok(ids.includes(part.invoiceId), 'the money collected on it vanished from the list');
  });

  server.close();
  try { fs.rmSync(TMP_DB, { force: true }); } catch (e) { /* best effort */ }
  console.log(fail === 0 ? `\n${passed}/${passed} passed` : `\n${passed} passed, ${fail} failed`);
  process.exit(fail === 0 ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
