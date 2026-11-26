// Closing an invoice books money: it marks the invoice paid, settles the period's debt and writes a
// receipt against the office account. Nothing could undo that, so a close made by mistake had to be
// corrected by editing the database by hand.
//
// These tests pin that reopening takes all of it back, and more importantly pin the cases where
// taking it back would quietly lose somebody's money and must be refused instead.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_unclose_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const invoicesRouter = require('../src/routes/invoices');
const { OFFICE_NAME } = require('../src/lib/collections');

const ZONE = 'الباروك';
const TABLES = ['receipt_payments', 'debt_settlements', 'discounts', 'debts',
  'collector_settlements', 'collector_balances', 'invoices', 'readings',
  'subscribers', 'users'];

let server, adminToken, collectorToken, passed = 0, fail = 0;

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

const post = (p, t, b) => request('POST', p, t, b);

async function check(name, fn) {
  try { await fn(); passed++; console.log(`  PASS  ${name}`); }
  catch (e) { fail++; console.log(`  FAIL  ${name}\n        ${e.message}`); }
}

const db = () => getDb();
const officeId = () => db().get('SELECT id FROM users WHERE is_office = 1').id;
// Looked up by name rather than hardcoded: clear() re-inserts the users, so the id a collector had
// in one test is not the id it has in the next.
const collectorId = () => db().get("SELECT id FROM users WHERE name = 'جابي'").id;
const receiptsOn = (id) => db().get('SELECT COUNT(*) as c FROM receipt_payments WHERE invoice_id = ?', [id]).c;

/**
 * A subscriber with a reading and one invoice, optionally already closed.
 *
 * `closedWith` books the receipt the way a close does: the invoice is marked paid, the period's debt
 * is settled and a receipt is written against `collectorId`. `officeSettled` reproduces a تسوية the
 * office has already handed over.
 */
function seed({ total = 120, discount = 0, closedWith, foreignReceipt = false, officeSettled = 0, priorReceipts = 0 } = {}) {
  const d = db();
  const subscriberId = d.insert(
    "INSERT INTO subscribers (name, zone, ampere) VALUES ('منير', ?, '10A')", [ZONE]);
  const readingId = d.insert(
    `INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date)
     VALUES (?, 2, 0, 100, 100, ?, 9, 2026, '2026-09-01')`, [subscriberId, total]);
  const invoiceId = d.insert(
    `INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status, invoice_number, issued, original_amount)
     VALUES (?, ?, ?, 0, ?, 'debt', 1, 0, ?)`,
    [readingId, subscriberId, total, total, total]);
  if (discount > 0) {
    d.insert(`INSERT INTO discounts (subscriber_id, invoice_id, amount, reason, month, year, created_by)
              VALUES (?, ?, ?, 'خصم', 9, 2026, 1)`, [subscriberId, invoiceId, discount]);
  }
  // Receipts from earlier periods, already handed over in a تسوية. Not tied to an invoice, so they
  // are untouched by an unclose and only affect what the office balance comes to.
  if (priorReceipts > 0) {
    d.insert(`INSERT INTO receipt_payments (collector_id, amount, source, note)
              VALUES (?, ?, 'admin', 'إيرادات سابقة')`, [officeId(), priorReceipts]);
  }
  if (officeSettled > 0) {
    d.insert(`INSERT INTO collector_settlements (collector_id, amount, note)
              VALUES (?, ?, 'تسوية')`, [officeId(), officeSettled]);
  }
  if (closedWith != null) {
    const paid = closedWith;
    d.run("UPDATE invoices SET paid = ?, remaining = ?, status = ? WHERE id = ?",
      [paid, Math.max(0, total - paid), paid >= total ? 'paid' : 'partial', invoiceId]);
    d.run('UPDATE debts SET settled = 1 WHERE subscriber_id = ? AND original_month = 9 AND original_year = 2026',
      [subscriberId]);
    if (paid > 0) {
      d.insert(`INSERT INTO receipt_payments (invoice_id, subscriber_id, collector_id, amount, source, note)
                VALUES (?, ?, ?, ?, 'admin', 'إغلاق من الإدارة')`,
        [invoiceId, subscriberId, foreignReceipt ? collectorId() : officeId(), paid]);
    }
  }
  return { invoiceId, subscriberId, total };
}

function clear() {
  for (const t of TABLES) { try { db().run(`DELETE FROM ${t}`); } catch (e) { /* absent */ } }
  db().run("INSERT INTO users (name, phone, role, password, zone) VALUES (?, 'a', 'admin', 'x', ?)", ['مدير', ZONE]);
  db().run("INSERT INTO users (name, phone, role, password, zone) VALUES (?, 'c', 'collector', 'x', ?)", ['جابي', ZONE]);
  db().run("INSERT INTO users (name, phone, role, password, is_office) VALUES (?, 'o', 'collector', 'x', 1)", [OFFICE_NAME]);
}

async function main() {
  // Start from nothing: Windows reuses process ids, so a file left behind by an earlier run of this
  // same test would be picked up again and the ledger would not add up.
  try { fs.rmSync(TMP_DB, { force: true }); } catch (e) { /* first run */ }
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/invoices', invoicesRouter);
  await new Promise(r => { server = app.listen(0, r); });
  adminToken = jwt.sign({ id: 1, name: 'مدير', role: 'admin' }, JWT_SECRET);
  collectorToken = jwt.sign({ id: 2, name: 'جابي', role: 'collector', zone: ZONE }, JWT_SECRET);

  await check('a closed invoice goes back to unpaid', async () => {
    clear();
    const { invoiceId, total } = seed({ closedWith: 120 });
    const res = await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'أُغلقت بالخطأ' });
    assert.strictEqual(res.status, 200, `unclose failed: ${JSON.stringify(res.body)}`);
    const inv = db().get('SELECT * FROM invoices WHERE id = ?', [invoiceId]);
    assert.strictEqual(inv.paid, 0, 'the invoice is still marked paid');
    assert.strictEqual(inv.remaining, total, 'the invoice is not asking for the full amount again');
    assert.strictEqual(inv.status, 'debt');
  });

  await check('the office receipt is taken back out of the ledger', async () => {
    clear();
    const { invoiceId, total } = seed({ closedWith: 120 });
    const res = await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'خطأ' });
    assert.strictEqual(res.body.removed, total, `wrong amount reported: ${JSON.stringify(res.body)}`);
    assert.strictEqual(receiptsOn(invoiceId), 0, 'the receipt is still counted as money in');
  });

  await check('the office balance drops by exactly what was un-booked', async () => {
    clear();
    const first = seed({ total: 120, closedWith: 40 });
    seed({ total: 120, closedWith: 50 });
    const officeSum = () => db().get(`SELECT COALESCE(SUM(rp.amount), 0) as sum
                                       FROM receipt_payments rp JOIN users u ON rp.collector_id = u.id
                                       WHERE u.is_office = 1`).sum;
    const before = officeSum();
    const res = await post(`/invoices/${first.invoiceId}/unclose`, adminToken, { reason: 'خطأ' });
    assert.strictEqual(before - officeSum(), res.body.removed, 'the balance and the reported amount disagree');
    assert.strictEqual(res.body.removed, 40, 'the wrong receipt came out');
    assert.strictEqual(res.body.office_balance, 50, 'the balance is not what the office still holds');
  });

  await check('the period debt is open again for the full bill', async () => {
    clear();
    const { invoiceId, subscriberId, total } = seed({ closedWith: 120 });
    await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'خطأ' });
    const debt = db().get('SELECT * FROM debts WHERE subscriber_id = ? AND original_month = 9 AND original_year = 2026',
      [subscriberId]);
    assert.ok(debt, 'the debt row is gone, so the bill can never be chased');
    assert.strictEqual(debt.settled, 0, 'the debt is still settled');
    assert.strictEqual(debt.amount, total, 'the debt is for the wrong amount');
  });

  await check('a partly closed invoice goes back to fully unpaid, not partly', async () => {
    clear();
    const { invoiceId, total } = seed({ total: 120, closedWith: 60 });
    const res = await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'خطأ' });
    assert.strictEqual(res.status, 200, `unclose failed: ${JSON.stringify(res.body)}`);
    const inv = db().get('SELECT * FROM invoices WHERE id = ?', [invoiceId]);
    assert.strictEqual(inv.paid, 0);
    assert.strictEqual(inv.remaining, total, 'the partial payment was left on the invoice');
    assert.strictEqual(receiptsOn(invoiceId), 0, 'the partial receipt is still in the ledger');
  });

  await check('the discount is left alone, the bill just becomes payable again', async () => {
    clear();
    const { invoiceId } = seed({ total: 90, discount: 30, closedWith: 90 });
    await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'خطأ' });
    const inv = db().get('SELECT * FROM invoices WHERE id = ?', [invoiceId]);
    assert.strictEqual(inv.total, 90, 'the discount was added back to the bill');
    assert.strictEqual(inv.remaining, 90);
    assert.strictEqual(db().get('SELECT COUNT(*) as c FROM discounts WHERE invoice_id = ?', [invoiceId]).c, 1,
      'the discount was deleted');
  });

  await check('a debt the office was already chasing keeps the figure it had', async () => {
    clear();
    // The real shape of this: a debt row for the period that predates the invoice and carries its
    // own amount. It is somebody else's money, so returning the bill must not overwrite its figure.
    // The bill's own remainder is a separate row tied to the invoice, which is why there are two:
    // the old debt at 74.64 and this bill at 91.50.
    const { invoiceId, subscriberId } = seed({ total: 91.5, closedWith: 91.5 });
    const d = db();
    const oldDebtId = d.insert(
      'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, ?, 1, 9, 2026)',
      [subscriberId, 74.64]);
    const res = await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'خطأ' });
    assert.strictEqual(res.status, 200, `unclose failed: ${JSON.stringify(res.body)}`);

    const oldDebt = d.get('SELECT amount, settled, invoice_id FROM debts WHERE id = ?', [oldDebtId]);
    assert.strictEqual(oldDebt.amount, 74.64, 'the debt figure the office was chasing was overwritten');
    assert.strictEqual(oldDebt.settled, 0, 'the old debt was left settled, so it cannot be chased');
    assert.strictEqual(oldDebt.invoice_id, null,
      'an unrelated old debt was adopted as this bill, so the two would be chased as one');

    const own = d.get('SELECT amount, settled FROM debts WHERE subscriber_id = ? AND invoice_id = ?',
      [subscriberId, invoiceId]);
    assert.ok(own, 'the reopened bill has no debt row of its own to chase');
    assert.strictEqual(own.amount, 91.5, 'the reopened bill is chased at the wrong figure');
    assert.strictEqual(own.settled, 0, "the reopened bill's own debt is still settled");
  });

  await check('a leftover old debt of the same period that is really this bill is adopted, not doubled', async () => {
    clear();
    // Rows written before debt rows carried their invoice look like old debts. One holding exactly
    // what the bill owes is this bill's remainder, so it is adopted rather than chased twice.
    const { invoiceId, subscriberId } = seed({ total: 91.5, closedWith: 91.5 });
    const d = db();
    const legacyId = d.insert(
      'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, ?, 1, 9, 2026)',
      [subscriberId, 91.5]);
    const res = await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'خطأ' });
    assert.strictEqual(res.status, 200, `unclose failed: ${JSON.stringify(res.body)}`);

    const rows = d.all('SELECT amount, settled, invoice_id FROM debts WHERE subscriber_id = ?', [subscriberId]);
    assert.strictEqual(rows.length, 1, `the same money is chased twice: ${JSON.stringify(rows)}`);
    assert.strictEqual(rows[0].invoice_id, invoiceId, 'the leftover row was not adopted by the bill');
    assert.strictEqual(d.get('SELECT settled FROM debts WHERE id = ?', [legacyId]).settled, 0,
      'the adopted remainder was left settled');
  });

  await check('a debt the customer paid earlier on the same period is not dragged back open', async () => {
    clear();
    // Closing settles the whole period, so reopening has to look at the whole period too. But this
    // debt carries a settlement row: the money was really collected on another invoice that month,
    // so returning this one must not resurrect it as if it were still owed.
    const { invoiceId, subscriberId } = seed({ total: 91.5, closedWith: 91.5 });
    const d = db();
    const paidDebt = d.insert(
      'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, 30, 1, 9, 2026)',
      [subscriberId]);
    d.insert('INSERT INTO debt_settlements (debt_id, subscriber_id, amount, collector_id) VALUES (?, ?, 30, 2)',
      [paidDebt, subscriberId]);
    const res = await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'خطأ' });
    assert.strictEqual(res.status, 200, `unclose failed: ${JSON.stringify(res.body)}`);
    assert.strictEqual(d.get('SELECT settled FROM debts WHERE id = ?', [paidDebt]).settled, 1,
      'a debt that was really paid was reopened, so the customer is chased twice for it');
  });

  await check("this invoice's own remainder is reopened even with a settlement row", async () => {
    clear();
    // A debt linked to the invoice is that invoice's remainder, so it belongs to this bill whatever
    // its paperwork says. Closing takes it to settled; returning the bill has to take it back.
    const { invoiceId, subscriberId } = seed({ total: 91.5, closedWith: 91.5 });
    const d = db();
    const ownId = d.insert(
      'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, invoice_id) VALUES (?, 5, 1, 9, 2026, ?)',
      [subscriberId, invoiceId]);
    d.insert('INSERT INTO debt_settlements (debt_id, subscriber_id, amount, collector_id) VALUES (?, ?, 5, 2)',
      [ownId, subscriberId]);
    const res = await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'خطأ' });
    assert.strictEqual(res.status, 200, `unclose failed: ${JSON.stringify(res.body)}`);
    assert.strictEqual(d.get('SELECT settled FROM debts WHERE id = ?', [ownId]).settled, 0,
      "the invoice's own remainder is still marked settled, so the bill looks unpaid but cannot be chased");
  });

  await check('a reason is required', async () => {
    clear();
    const { invoiceId } = seed({ closedWith: 120 });
    const res = await post(`/invoices/${invoiceId}/unclose`, adminToken, {});
    assert.strictEqual(res.status, 400, 'a close was undone with no explanation');
  });

  await check('the reason is handed back, so the admin can see what was done', async () => {
    clear();
    const { invoiceId } = seed({ closedWith: 120 });
    const res = await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'أُغلقت بالخطأ' });
    assert.strictEqual(res.body.reason, 'أُغلقت بالخطأ');
    assert.strictEqual(res.body.status, 'debt');
  });

  await check('an invoice that was never closed is refused', async () => {
    clear();
    const { invoiceId } = seed({});
    const res = await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'خطأ' });
    assert.strictEqual(res.status, 400);
  });

  await check("a collector's receipt is taken back too, and the collector is left owing it", async () => {
    clear();
    // A collector closes what they collect, so most receipts are not the office's. Refusing to
    // reopen those made the button look broken for exactly the bills it was needed for.
    const { invoiceId } = seed({ closedWith: 120, foreignReceipt: true });
    const before = Number(db().get(`SELECT COALESCE(SUM(amount),0) as c FROM receipt_payments WHERE collector_id = ?`, [collectorId()]).c);
    const res = await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'خطأ' });
    assert.strictEqual(res.status, 200, `status ${res.status}: ${JSON.stringify(res.body)}`);
    assert.strictEqual(receiptsOn(invoiceId), 0, "the collector's receipt survived the reopen");
    assert.strictEqual(res.body.removed_collector, 120, 'the amount taken back is reported');
    // The collector no longer holds this receipt, so it shows up in what they owe the office.
    const after = db().get(`SELECT COALESCE(SUM(amount),0) as c FROM receipt_payments WHERE collector_id = ?`, [collectorId()]);
    assert.strictEqual(Number(after.c), before - 120, 'the collector money was never taken off them');
    assert.strictEqual(db().get('SELECT status FROM invoices WHERE id = ?', [invoiceId]).status, 'debt');
  });

  await check('a receipt the office already handed over is refused, with the numbers', async () => {
    clear();
    // The office holds 1000 from earlier periods and 120 from this close, and has already handed
    // over all 1120 in a تسوية, so its balance is 0. Taking this receipt back would put it at -120,
    // which is not a bookkeeping slip but money that has genuinely left the office.
    const { invoiceId } = seed({ closedWith: 120, priorReceipts: 1000, officeSettled: 1120 });
    const res = await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'خطأ' });
    assert.strictEqual(res.status, 400, `status ${res.status}`);
    assert.strictEqual(res.body.office_balance, 0, 'the starting balance is not 0, so this is not the case being tested');
    assert.strictEqual(res.body.removed, 120, 'the wrong amount was reported');
    assert.strictEqual(res.body.projected_balance, -120, 'the admin was not told where the balance lands');
    assert.strictEqual(receiptsOn(invoiceId), 1, 'the receipt was deleted anyway');
  });

  await check('an invoice replaced by a regeneration cannot be unclosed', async () => {
    clear();
    const { invoiceId } = seed({ closedWith: 120 });
    db().run('UPDATE invoices SET superseded_by = 999 WHERE id = ?', [invoiceId]);
    const res = await post(`/invoices/${invoiceId}/unclose`, adminToken, { reason: 'خطأ' });
    assert.strictEqual(res.status, 400);
  });

  await check('a collector cannot unclose', async () => {
    clear();
    const { invoiceId } = seed({ closedWith: 120 });
    const res = await post(`/invoices/${invoiceId}/unclose`, collectorToken, { reason: 'خطأ' });
    assert.strictEqual(res.status, 403, `status ${res.status}`);
  });

  await check('nobody at all cannot unclose', async () => {
    clear();
    const { invoiceId } = seed({ closedWith: 120 });
    const res = await post(`/invoices/${invoiceId}/unclose`, null, { reason: 'خطأ' });
    assert.strictEqual(res.status, 401, `status ${res.status}`);
  });

  await check('a missing invoice is a 404', async () => {
    const res = await post('/invoices/999999/unclose', adminToken, { reason: 'خطأ' });
    assert.strictEqual(res.status, 404, `status ${res.status}`);
  });

  server.close();
  try { fs.rmSync(TMP_DB, { force: true }); } catch (e) { /* best effort */ }
  console.log(fail === 0 ? `\n${passed}/${passed} passed` : `\n${passed} passed, ${fail} failed`);
  process.exit(fail === 0 ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });