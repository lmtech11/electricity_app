// Undoing a debt payment collected by mistake: the customer owes the money again, the collector is
// no longer credited with it, and a chain of part-payments is unwound newest first.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_debt_undo_test_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;
process.env.JWT_SECRET_FILE = path.join(os.tmpdir(), `electricity_debt_undo_test_${process.pid}.secret`);
// Two identical part-payments back to back are part of these cases, not a double tap.
process.env.RECEIPT_DEDUP_SECONDS = '0';

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const { jsonErrorHandler } = require('../src/middleware/errors');
const { linkOldDebtReceipts } = require('../src/lib/debt_undo');
const debtsRouter = require('../src/routes/debts');

const cases = [];
const testCase = (name, fn) => cases.push([name, fn]);
let server;
let admin;
let collector;
let collectorId;

function request(method, urlPath, payload, token) {
  return new Promise((resolve, reject) => {
    const data = JSON.stringify(payload === undefined ? {} : payload);
    const headers = { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(data) };
    if (token) headers.Authorization = `Bearer ${token}`;
    const req = http.request(
      { host: '127.0.0.1', port: server.address().port, path: urlPath, method, agent: false, headers },
      res => {
        let raw = '';
        res.setEncoding('utf8');
        res.on('data', c => { raw += c; });
        res.on('end', () => {
          let body = null;
          try { body = raw ? JSON.parse(raw) : null; } catch (e) { body = raw; }
          resolve({ status: res.statusCode, body });
        });
      }
    );
    req.on('error', reject);
    req.end(data);
  });
}

function newSubscriberWithDebt(amount) {
  const db = getDb();
  const subId = db.insert("INSERT INTO subscribers (name, zone, ampere, monthly_rate, is_active) VALUES ('مشترك', 'بيصور', 6, 0, 0)");
  const debtId = db.insert('INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, ?, 0, 9, 2026)', [subId, amount]);
  return { subId, debtId };
}

const pay = (subId, amount) => request('POST', `/api/debts/subscriber/${subId}/settle`, { amount }, collector);
const lastReceipt = (subId) => getDb().get("SELECT * FROM receipt_payments WHERE subscriber_id = ? ORDER BY id DESC LIMIT 1", [subId]);
const openDebt = (subId) => Math.round(getDb().get('SELECT COALESCE(SUM(amount),0) AS t FROM debts WHERE subscriber_id = ? AND settled = 0', [subId]).t * 100) / 100;
const collected = () => getDb().get('SELECT COALESCE(SUM(amount),0) AS t FROM receipt_payments WHERE collector_id = ?', [collectorId]).t;

testCase('undoing a full payment makes the customer owe it again and removes it from the collector', async () => {
  const { subId, debtId } = newSubscriberWithDebt(80);
  const before = collected();
  assert.strictEqual((await pay(subId, 80)).status, 200);
  assert.strictEqual(openDebt(subId), 0);
  const receipt = lastReceipt(subId);
  assert.ok(receipt.debt_settlement_id, 'new payments are linked to their settlement');

  const res = await request('POST', `/api/debts/payments/${receipt.id}/undo`, { reason: 'خطأ' }, admin);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.amount, 80);
  assert.strictEqual(openDebt(subId), 80);
  assert.strictEqual(getDb().get('SELECT settled FROM debts WHERE id = ?', [debtId]).settled, 0);
  assert.strictEqual(getDb().get('SELECT COUNT(*) AS n FROM receipt_payments WHERE id = ?', [receipt.id]).n, 0);
  assert.strictEqual(getDb().get('SELECT COUNT(*) AS n FROM debt_settlements WHERE subscriber_id = ?', [subId]).n, 0);
  assert.ok(Math.abs(collected() - before) < 0.001, 'collector total back to where it was');
  assert.strictEqual(getDb().get('SELECT COUNT(*) AS n FROM undone_payments WHERE receipt_id = ?', [receipt.id]).n, 1, 'audited');
});

testCase('undoing a part-payment folds the remainder back into one open debt', async () => {
  const { subId, debtId } = newSubscriberWithDebt(1263.77);
  await pay(subId, 100);
  assert.strictEqual(openDebt(subId), 1163.77);
  const res = await request('POST', `/api/debts/payments/${lastReceipt(subId).id}/undo`, {}, admin);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  const rows = getDb().all('SELECT * FROM debts WHERE subscriber_id = ?', [subId]);
  assert.strictEqual(rows.length, 1, 'the remainder row is gone');
  assert.strictEqual(rows[0].id, debtId);
  assert.strictEqual(rows[0].amount, 1263.77);
  assert.strictEqual(rows[0].settled, 0);
});

testCase('the real case: pay $100 then the rest by mistake; undoing the rest leaves $1063.77 owed', async () => {
  const { subId } = newSubscriberWithDebt(1163.77);
  await pay(subId, 100);
  await pay(subId, 1063.77);
  assert.strictEqual(openDebt(subId), 0);
  const mistaken = lastReceipt(subId);
  assert.strictEqual(mistaken.amount, 1063.77);
  const res = await request('POST', `/api/debts/payments/${mistaken.id}/undo`, {}, admin);
  assert.strictEqual(res.status, 200, JSON.stringify(res.body));
  assert.strictEqual(res.body.debt_owed_again, 1063.77);
  assert.strictEqual(openDebt(subId), 1063.77);
  assert.strictEqual(getDb().get('SELECT COUNT(*) AS n FROM receipt_payments WHERE subscriber_id = ?', [subId]).n, 1, 'the real $100 stays');
});

testCase('an older payment cannot be undone while a newer one on the same debt stands', async () => {
  const { subId } = newSubscriberWithDebt(300);
  await pay(subId, 100);
  const first = lastReceipt(subId);
  await pay(subId, 50);
  const second = lastReceipt(subId);
  const refused = await request('POST', `/api/debts/payments/${first.id}/undo`, {}, admin);
  assert.strictEqual(refused.status, 409);
  assert.strictEqual(openDebt(subId), 150, 'nothing changed');
  assert.strictEqual((await request('POST', `/api/debts/payments/${second.id}/undo`, {}, admin)).status, 200);
  assert.strictEqual(openDebt(subId), 200);
  assert.strictEqual((await request('POST', `/api/debts/payments/${first.id}/undo`, {}, admin)).status, 200);
  assert.strictEqual(openDebt(subId), 300, 'back to the original debt');
  assert.strictEqual(getDb().all('SELECT id FROM debts WHERE subscriber_id = ?', [subId]).length, 1);
});

testCase('a collector cannot undo, and a receipt cannot be undone twice', async () => {
  const { subId } = newSubscriberWithDebt(40);
  await pay(subId, 40);
  const receipt = lastReceipt(subId);
  assert.strictEqual((await request('POST', `/api/debts/payments/${receipt.id}/undo`, {}, collector)).status, 403);
  assert.strictEqual(openDebt(subId), 0, 'nothing changed');
  assert.strictEqual((await request('POST', `/api/debts/payments/${receipt.id}/undo`, {}, admin)).status, 200);
  assert.strictEqual((await request('POST', `/api/debts/payments/${receipt.id}/undo`, {}, admin)).status, 404);
});

testCase('an invoice receipt is refused', async () => {
  const db = getDb();
  const { subId } = newSubscriberWithDebt(10);
  const rid = db.insert("INSERT INTO receipt_payments (invoice_id, subscriber_id, collector_id, amount, source, paid_at) VALUES (NULL, ?, ?, 25, 'collector', datetime('now','localtime'))", [subId, collectorId]);
  const res = await request('POST', `/api/debts/payments/${rid}/undo`, {}, admin);
  assert.strictEqual(res.status, 400);
  assert.ok(db.get('SELECT id FROM receipt_payments WHERE id = ?', [rid]));
});

testCase('a payment recorded before the link existed is linked at boot and can be undone', async () => {
  const db = getDb();
  const { subId } = newSubscriberWithDebt(60);
  await pay(subId, 60);
  const receipt = lastReceipt(subId);
  db.run('UPDATE receipt_payments SET debt_settlement_id = NULL WHERE id = ?', [receipt.id]);
  assert.strictEqual((await request('POST', `/api/debts/payments/${receipt.id}/undo`, {}, admin)).status, 409, 'unlinked is refused');
  linkOldDebtReceipts(db);
  assert.ok(db.get('SELECT debt_settlement_id FROM receipt_payments WHERE id = ?', [receipt.id]).debt_settlement_id);
  assert.strictEqual((await request('POST', `/api/debts/payments/${receipt.id}/undo`, {}, admin)).status, 200);
  assert.strictEqual(openDebt(subId), 60);
});

(async () => {
  await initDatabase();
  const db = getDb();
  const adminId = db.insert("INSERT INTO users (name, phone, role, password) VALUES ('مدير', '03100000', 'admin', 'x')");
  collectorId = db.insert("INSERT INTO users (name, phone, role, password, zone) VALUES ('جابي', '03100001', 'collector', 'x', 'بيصور')");
  admin = jwt.sign({ id: adminId, role: 'admin', name: 'مدير' }, JWT_SECRET, { expiresIn: '1h' });
  collector = jwt.sign({ id: collectorId, role: 'collector', name: 'جابي', zone: 'بيصور' }, JWT_SECRET, { expiresIn: '1h' });

  const app = express();
  app.use(express.json());
  app.use('/api/debts', debtsRouter);
  app.use(jsonErrorHandler);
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
