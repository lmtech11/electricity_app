// Security fixes: passwords stored as hashes, user management limited to the admin, request bodies
// kept out of the error log, and the old receipt backfill no longer booking rounding residue.
const assert = require('node:assert');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');

const TMP_DB = path.join(os.tmpdir(), `electricity_security_test_${process.pid}.db`);
process.env.ELECTRICITY_DB = TMP_DB;
process.env.JWT_SECRET_FILE = path.join(os.tmpdir(), `electricity_security_test_${process.pid}.secret`);

const express = require('express');
const jwt = require('jsonwebtoken');
const { initDatabase, getDb, hashStoredPasswords, repairLegacyReceiptRows } = require('../src/database');
const { JWT_SECRET } = require('../src/middleware/auth');
const { jsonErrorHandler } = require('../src/middleware/errors');
const { hashPassword, verifyPassword, isHashed } = require('../src/lib/passwords');
const authRouter = require('../src/routes/auth');
const usersRouter = require('../src/routes/users');

const cases = [];
const testCase = (name, fn) => cases.push([name, fn]);
let server;

function request(method, urlPath, payload, token, rawBody) {
  return new Promise((resolve, reject) => {
    const data = rawBody !== undefined ? rawBody : JSON.stringify(payload === undefined ? {} : payload);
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

const tokenFor = (id, role) => jwt.sign({ id, role, name: role, zone: 'الباروك' }, JWT_SECRET, { expiresIn: '1h' });

testCase('a hashed password verifies, a wrong one does not, and the hash hides the password', () => {
  const h = hashPassword('s3cret!');
  assert.ok(isHashed(h));
  assert.ok(!h.includes('s3cret!'));
  assert.ok(verifyPassword('s3cret!', h));
  assert.ok(!verifyPassword('s3cret?', h));
  assert.notStrictEqual(hashPassword('s3cret!'), h, 'each hash is salted');
});

testCase('boot converts plain-text passwords and everyone keeps their password', async () => {
  const db = getDb();
  db.run("INSERT INTO users (name, phone, role, password, zone) VALUES ('جابي', '03111111', 'collector', 'col-pass', 'الباروك')");
  hashStoredPasswords();
  const row = db.get("SELECT password FROM users WHERE phone = '03111111'");
  assert.ok(isHashed(row.password), 'stored as a hash after boot');
  const res = await request('POST', '/api/auth/login', { phone: '03111111', password: 'col-pass' });
  assert.strictEqual(res.status, 200);
  assert.ok(res.body.token);
  const bad = await request('POST', '/api/auth/login', { phone: '03111111', password: 'wrong' });
  assert.strictEqual(bad.status, 401);
});

testCase('a row missed by the migration still logs in and is hashed on that login', async () => {
  const db = getDb();
  db.run("INSERT INTO users (name, phone, role, password, zone) VALUES ('جابي ٢', '03222222', 'collector', 'plain-left', 'الباروك')");
  const res = await request('POST', '/api/auth/login', { phone: '03222222', password: 'plain-left' });
  assert.strictEqual(res.status, 200);
  assert.ok(isHashed(db.get("SELECT password FROM users WHERE phone = '03222222'").password));
});

testCase('a collector can no longer list, create, edit or delete users', async () => {
  const db = getDb();
  const adminId = db.insert("INSERT INTO users (name, phone, role, password) VALUES ('مدير', '03333333', 'admin', ?)", [hashPassword('admin-pass')]);
  const colId = db.get("SELECT id FROM users WHERE phone = '03111111'").id;
  const col = tokenFor(colId, 'collector');
  assert.strictEqual((await request('GET', '/api/users', undefined, col)).status, 403);
  assert.strictEqual((await request('POST', '/api/users', { name: 'x', phone: '03999999', password: 'p', role: 'admin' }, col)).status, 403);
  assert.strictEqual((await request('PUT', `/api/users/${adminId}`, { name: 'مدير', phone: '03333333', password: 'taken', role: 'admin' }, col)).status, 403);
  assert.strictEqual((await request('DELETE', `/api/users/${adminId}`, undefined, col)).status, 403);
  assert.ok(verifyPassword('admin-pass', db.get('SELECT password FROM users WHERE id = ?', [adminId]).password), 'admin password unchanged');
});

testCase('the admin creates and edits users, and the passwords are stored hashed', async () => {
  const db = getDb();
  const adminId = db.get("SELECT id FROM users WHERE phone = '03333333'").id;
  const admin = tokenFor(adminId, 'admin');
  const created = await request('POST', '/api/users', { name: 'جديد', phone: '03444444', password: 'first', role: 'collector', zone: 'الباروك' }, admin);
  assert.strictEqual(created.status, 200);
  assert.ok(isHashed(db.get("SELECT password FROM users WHERE phone = '03444444'").password));
  assert.strictEqual((await request('POST', '/api/auth/login', { phone: '03444444', password: 'first' })).status, 200);
  const edited = await request('PUT', `/api/users/${created.body.id}`, { name: 'جديد', phone: '03444444', password: 'second', role: 'collector', zone: 'الباروك' }, admin);
  assert.strictEqual(edited.status, 200);
  assert.strictEqual((await request('POST', '/api/auth/login', { phone: '03444444', password: 'first' })).status, 401);
  assert.strictEqual((await request('POST', '/api/auth/login', { phone: '03444444', password: 'second' })).status, 200);
  const list = await request('GET', '/api/users', undefined, admin);
  assert.strictEqual(list.status, 200);
  assert.ok(list.body.every(u => !('password' in u)), 'the list never carries passwords');
});

testCase('a login signed with the old public key is refused', async () => {
  const forged = jwt.sign({ id: 1, role: 'admin', name: 'x' }, 'electricity-app-secret-key-2024', { expiresIn: '1h' });
  const res = await request('GET', '/api/users', undefined, forged);
  assert.strictEqual(res.status, 401);
});

testCase('a malformed login body is answered 400 and its password never reaches the log', async () => {
  const logged = [];
  const original = console.error;
  console.error = (...args) => { logged.push(args.map(a => (typeof a === 'string' ? a : JSON.stringify(a))).join(' ')); };
  let res;
  try {
    res = await request('POST', '/api/auth/login', undefined, null, '{"phone":"03900705","password":"TopSecret\\q"}');
  } finally {
    console.error = original;
  }
  assert.strictEqual(res.status, 400);
  assert.ok(logged.length > 0, 'the failure is still logged');
  assert.ok(logged.every(l => !l.includes('TopSecret') && !l.includes('03900705')), 'no body in the log');
});

testCase('zero-value carry-over rows are removed and M/YYYY dates become YYYY-MM-01', () => {
  const db = getDb();
  const subId = db.insert("INSERT INTO subscribers (name, zone, ampere, monthly_rate) VALUES ('مشترك', 'الباروك', 10, 0)");
  const colId = db.get("SELECT id FROM users WHERE phone = '03111111'").id;
  db.run("INSERT INTO receipt_payments (invoice_id, subscriber_id, collector_id, amount, source, note, paid_at) VALUES (NULL, ?, ?, 7.105427357601002e-15, 'legacy', 'ترحيل تلقائي', '9/2026')", [subId, colId]);
  db.run("INSERT INTO receipt_payments (invoice_id, subscriber_id, collector_id, amount, source, note, paid_at) VALUES (NULL, ?, ?, 12.5, 'legacy', 'ترحيل تلقائي', '9/2026')", [subId, colId]);
  db.run("INSERT INTO receipt_payments (invoice_id, subscriber_id, collector_id, amount, source, note, paid_at) VALUES (NULL, ?, ?, 0, 'cash', 'not legacy', '2026-11-01')", [subId, colId]);
  repairLegacyReceiptRows();
  const rows = db.all('SELECT amount, source, paid_at FROM receipt_payments WHERE subscriber_id = ? ORDER BY id', [subId]);
  assert.strictEqual(rows.length, 2, 'only the residue row is removed');
  assert.strictEqual(rows[0].amount, 12.5);
  assert.strictEqual(rows[0].paid_at, '2026-09-01');
  assert.strictEqual(rows[1].source, 'cash', 'non-legacy rows are left alone');
  repairLegacyReceiptRows();
  assert.strictEqual(db.all('SELECT id FROM receipt_payments WHERE subscriber_id = ?', [subId]).length, 2, 'running again changes nothing');
});

(async () => {
  await initDatabase();
  const app = express();
  app.use(express.json());
  app.use('/api/auth', authRouter);
  app.use('/api', usersRouter);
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
