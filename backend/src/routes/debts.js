const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');
const { replayOf, rememberOp } = require('../lib/idempotency');
const { accountIdFor, recordCollection } = require('../lib/collections');

const router = express.Router();

/**
 * Writes one payment against one debt and books the cash to the collector who took it.
 *
 * The old code only wrote debt_settlements, which meant money collected in the الديون tab never
 * reached anybody's balance and never showed up in a receipt log: the same payment made through
 * the invoice screen credited the collector, but the same payment made against an old debt was
 * invisible. Both paths now book through here, so the balance is the same either way.
 *
 * `invoiceId` is null for a debt with no invoice behind it, which is the normal case for a frozen
 * account: the receipt still carries the subscriber and the collector.
 */
function settleOneDebt(db, { debt, subscriberId, pay, user, note }) {
  const collectorId = accountIdFor(db, user);
  db.insert(
    `INSERT INTO debt_settlements (debt_id, subscriber_id, amount, settled_at, collector_id)
     VALUES (?, ?, ?, datetime('now', '+3 hours'), ?)`,
    [debt.id, subscriberId, pay, collectorId]
  );
  recordCollection(db, {
    invoiceId: null,
    subscriberId,
    collectorId,
    amount: pay,
    source: 'debt',
    note: note || 'تسوية دين',
  });
  return collectorId;
}

router.get('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone, collector_id, month, year } = req.query;
    const now = new Date();
    const utc = now.getTime() + now.getTimezoneOffset() * 60000;
    const ln = new Date(utc + 3 * 3600000);
    const currentMonth = ln.getMonth() + 1;
    const currentYear = ln.getFullYear();

    let sql = `SELECT d.*, s.name as subscriber_name, s.zone, s.neighborhood, s.is_active, u.name as collector_name
      FROM debts d
      JOIN subscribers s ON d.subscriber_id = s.id
      LEFT JOIN users u ON s.collector_id = u.id
      WHERE 1=1`;
    const params = [];
    if (zone) { sql += ' AND s.zone = ?'; params.push(zone); }
    if (collector_id) { sql += ' AND s.collector_id = ?'; params.push(collector_id); }
    if (month) { sql += ' AND d.original_month = ?'; params.push(month); }
    if (year) { sql += ' AND d.original_year = ?'; params.push(year); }
    sql += ' ORDER BY d.id DESC';

    const allDebts = db.all(sql, params);

    const openDebts = allDebts.filter(d => d.settled === 0);
    const settledDebts = allDebts.filter(d => d.settled === 1);

    const debts = openDebts.map(d => {
      const monthsPassed = (currentYear - d.original_year) * 12 + (currentMonth - d.original_month);
      const totalAccumulated = openDebts
        .filter(od => od.subscriber_id === d.subscriber_id)
        .reduce((sum, od) => sum + od.amount, 0);
      return {
        ...d,
        months_passed: monthsPassed,
        total_accumulated: totalAccumulated
      };
    });

    const totalDebt = debts.reduce((sum, d) => sum + d.amount, 0);
    const totalAccumulated = openDebts.reduce((sum, d) => {
      return sum + d.amount;
    }, 0);

    res.json({ debts, total: totalDebt, totalAccumulated });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { subscriber_id, amount, note } = req.body;
    if (!subscriber_id) return res.status(400).json({ error: 'المشترك مطلوب' });
    const amt = Number(amount);
    if (isNaN(amt) || amt <= 0) return res.status(400).json({ error: 'المبلغ غير صالح' });
    const sub = db.get('SELECT id FROM subscribers WHERE id = ?', [subscriber_id]);
    if (!sub) return res.status(404).json({ error: 'المشترك غير موجود' });

    const now = new Date();
    const utc = now.getTime() + now.getTimezoneOffset() * 60000;
    const ln = new Date(utc + 3 * 3600000);

    const id = db.insert(
      'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, note) VALUES (?, ?, 0, ?, ?, ?)',
      [subscriber_id, amt, ln.getMonth() + 1, ln.getFullYear(), note ? String(note).trim() : '']
    );
    res.json({ id, message: 'تمت إضافة الدين' });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/subscriber/:subscriberId', auth, (req, res) => {
  try {
    const db = getDb();
    const subId = Number(req.params.subscriberId);
    // A debt tied to an invoice is just that invoice's unpaid remainder, which the invoice screen
    // already shows. Listing it here as well made the customer look two months behind on a bill
    // they were only part way through paying.
    const debts = db.all(
      'SELECT * FROM debts WHERE subscriber_id = ? AND settled = 0 AND invoice_id IS NULL ORDER BY id DESC',
      [subId]
    );
    const total = debts.reduce((sum, d) => sum + d.amount, 0);
    const paidRow = db.get('SELECT COALESCE(SUM(amount), 0) as paid FROM debt_settlements WHERE subscriber_id = ?', [subId]);
    const paid = paidRow ? Number(paidRow.paid) : 0;
    res.json({ debts, total, paid });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/subscriber/:subscriberId/settle', auth, (req, res) => {
  try {
    const db = getDb();
    const subId = Number(req.params.subscriberId);
    const amount = req.body.amount === undefined ? null : Number(req.body.amount);
    const clientOpId = req.body.client_op_id;
    const priorSettle = replayOf(clientOpId);
    if (priorSettle) return res.json({ ...priorSettle, already_exists: true });

    const openDebts = db.all(
      `SELECT * FROM debts WHERE subscriber_id = ? AND settled = 0 AND invoice_id IS NULL
       ORDER BY original_year, original_month, id`, [subId]);
    if (openDebts.length === 0) return res.json({ message: 'لا توجد ديون مستحقة', paid: 0, total: 0, remaining: 0 });

    const total = openDebts.reduce((sum, d) => sum + Number(d.amount), 0);
    if (amount !== null && (isNaN(amount) || amount <= 0)) return res.status(400).json({ error: 'المبلغ غير صالح' });

    let toPay = amount === null ? total : Math.min(amount, total);
    let paid = 0;

    for (const debt of openDebts) {
      if (toPay <= 0) break;
      const debtAmount = Number(debt.amount);
      const pay = Math.min(toPay, debtAmount);
      toPay -= pay;
      paid += pay;

      if (pay >= debtAmount) {
        settleOneDebt(db, { debt, subscriberId: subId, pay: debtAmount, user: req.user });
        db.run('UPDATE debts SET settled = 1 WHERE id = ?', [debt.id]);
      } else {
        const remainder = debtAmount - pay;
        settleOneDebt(db, { debt, subscriberId: subId, pay, user: req.user });
        db.run('UPDATE debts SET amount = ?, settled = 1 WHERE id = ?', [pay, debt.id]);
        db.insert(
          'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, parent_debt_id) VALUES (?, ?, 0, ?, ?, ?)',
          [subId, remainder, debt.original_month, debt.original_year, debt.id]
        );
      }
    }

    const settleResult = { message: amount === null || amount >= total ? 'تم تسوية الدين بالكامل' : 'تم دفع جزء من الدين', paid, total, remaining: total - paid };
    rememberOp(clientOpId, 'debts_settle', req.user.id, settleResult);
    res.json(settleResult);
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/settle/:id', auth, (req, res) => {
  try {
    const db = getDb();
    const debt = db.get('SELECT * FROM debts WHERE id = ?', [req.params.id]);
    if (!debt) return res.status(404).json({ error: 'الدين غير موجود' });
    if (debt.settled) return res.status(400).json({ error: 'الدين مسوّى مسبقاً' });

    settleOneDebt(db, { debt, subscriberId: debt.subscriber_id, pay: Number(debt.amount), user: req.user });
    db.run('UPDATE debts SET settled = 1 WHERE id = ?', [debt.id]);
    res.json({ message: 'تم تسوية الدين' });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/settle/:id/partial', auth, (req, res) => {
  try {
    const db = getDb();
    const { amount } = req.body;
    if (!amount || amount <= 0) return res.status(400).json({ error: 'المبلغ غير صالح' });

    const debt = db.get('SELECT * FROM debts WHERE id = ?', [req.params.id]);
    if (!debt) return res.status(404).json({ error: 'الدين غير موجود' });
    if (debt.settled) return res.status(400).json({ error: 'الدين مسوّى مسبقاً' });

    if (amount >= debt.amount) {
      settleOneDebt(db, { debt, subscriberId: debt.subscriber_id, pay: Number(debt.amount), user: req.user });
      db.run('UPDATE debts SET settled = 1 WHERE id = ?', [debt.id]);
      return res.json({ message: 'تم تسوية الدين بالكامل' });
    }

    const remainder = debt.amount - amount;
    settleOneDebt(db, { debt, subscriberId: debt.subscriber_id, pay: Number(amount), user: req.user });
    db.run('UPDATE debts SET amount = ? WHERE id = ?', [amount, debt.id]);
    db.run('UPDATE debts SET settled = 1 WHERE id = ?', [debt.id]);

    db.insert(
      'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, parent_debt_id) VALUES (?, ?, 0, ?, ?, ?)',
      [debt.subscriber_id, remainder, debt.original_month, debt.original_year, debt.id]
    );

    res.json({ message: 'تم تسوية جزئية', remainder });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/carry-over', auth, (req, res) => {
  try {
    const db = getDb();
    const now = new Date();
    const utc = now.getTime() + now.getTimezoneOffset() * 60000;
    const ln = new Date(utc + 3 * 3600000);
    const currentMonth = ln.getMonth() + 1;
    const currentYear = ln.getFullYear();

    const openDebts = db.all('SELECT * FROM debts WHERE settled = 0 AND invoice_id IS NULL');
    const grouped = {};
    openDebts.forEach(d => {
      const key = d.subscriber_id;
      if (!grouped[key]) grouped[key] = 0;
      grouped[key] += d.amount;
    });

    let carried = 0;
    for (const subscriber_id of Object.keys(grouped)) {
      const existing = db.get(
        'SELECT id FROM debts WHERE subscriber_id = ? AND original_month = ? AND original_year = ? AND settled = 0',
        [Number(subscriber_id), currentMonth, currentYear]
      );
      if (!existing) {
        db.insert(
          'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, ?, 0, ?, ?)',
          [Number(subscriber_id), grouped[subscriber_id], currentMonth, currentYear]
        );
        carried++;
      }
    }

    res.json({ message: 'تمت معالجة الترحيل', count: openDebts.length, carried });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

module.exports = router;
