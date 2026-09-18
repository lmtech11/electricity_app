const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');

const router = express.Router();

router.get('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone, collector_id, month, year } = req.query;
    const now = new Date();
    const utc = now.getTime() + now.getTimezoneOffset() * 60000;
    const ln = new Date(utc + 3 * 3600000);
    const currentMonth = ln.getMonth() + 1;
    const currentYear = ln.getFullYear();

    let sql = `SELECT d.*, s.name as subscriber_name, s.zone, u.name as collector_name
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

router.post('/settle/:id', auth, (req, res) => {
  try {
    const db = getDb();
    const debt = db.get('SELECT * FROM debts WHERE id = ?', [req.params.id]);
    if (!debt) return res.status(404).json({ error: 'الدين غير موجود' });
    if (debt.settled) return res.status(400).json({ error: 'الدين مسوّى مسبقاً' });

    db.insert("INSERT INTO debt_settlements (debt_id, subscriber_id, amount, settled_at) VALUES (?, ?, ?, datetime('now', '+3 hours'))", [debt.id, debt.subscriber_id, Number(debt.amount)]);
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
      db.insert("INSERT INTO debt_settlements (debt_id, subscriber_id, amount, settled_at) VALUES (?, ?, ?, datetime('now', '+3 hours'))", [debt.id, debt.subscriber_id, Number(debt.amount)]);
      db.run('UPDATE debts SET settled = 1 WHERE id = ?', [debt.id]);
      return res.json({ message: 'تم تسوية الدين بالكامل' });
    }

    const remainder = debt.amount - amount;
    db.insert("INSERT INTO debt_settlements (debt_id, subscriber_id, amount, settled_at) VALUES (?, ?, ?, datetime('now', '+3 hours'))", [debt.id, debt.subscriber_id, Number(amount)]);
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

    const openDebts = db.all('SELECT * FROM debts WHERE settled = 0');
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
