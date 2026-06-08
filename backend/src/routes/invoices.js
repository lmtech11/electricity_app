const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');

const router = express.Router();

router.get('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { month, year, collector_id, status, subscriber_id, zone } = req.query;
    let where = ' WHERE 1=1';
    const params = [];
    if (month) { where += ' AND r.month = ?'; params.push(month); }
    if (year) { where += ' AND r.year = ?'; params.push(year); }
    if (collector_id) { where += ' AND r.collector_id = ?'; params.push(collector_id); }
    if (status) {
      const statuses = status.split(',');
      if (statuses.length === 1) { where += ' AND i.status = ?'; params.push(status); }
      else { where += ` AND i.status IN (${statuses.map(() => '?').join(',')})`; params.push(...statuses); }
    }
    if (subscriber_id) { where += ' AND i.subscriber_id = ?'; params.push(subscriber_id); }
    if (zone) { where += ' AND s.zone = ?'; params.push(zone); }

    const from = ' FROM invoices i JOIN subscribers s ON i.subscriber_id = s.id JOIN readings r ON i.reading_id = r.id LEFT JOIN users u ON r.collector_id = u.id';

    const summary = {
      paid: db.get(`SELECT COUNT(*) as count, COALESCE(SUM(i.total), 0) as total${from}${where} AND i.status = 'paid'`, params),
      partial: db.get(`SELECT COUNT(*) as count, COALESCE(SUM(i.total), 0) as total${from}${where} AND i.status = 'partial'`, params),
      unpaid: db.get(`SELECT COUNT(*) as count, COALESCE(SUM(i.total), 0) as total${from}${where} AND i.status = 'debt'`, params),
    };

    const invoices = db.all(`SELECT i.*, s.name as subscriber_name, s.zone, u.name as collector_name, r.month, r.year, r.old_reading, r.new_reading, r.consumption${from}${where} ORDER BY i.id DESC`, params);

    res.json({ summary, invoices });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/:id', auth, (req, res) => {
  try {
    const db = getDb();
    const invoice = db.get(`SELECT i.*, s.name as subscriber_name, s.address, s.zone, s.monthly_rate,
      u.name as collector_name, r.old_reading, r.new_reading, r.consumption, r.month, r.year, r.date as reading_date, r.photo_uri
      FROM invoices i JOIN subscribers s ON i.subscriber_id = s.id
      JOIN readings r ON i.reading_id = r.id
      LEFT JOIN users u ON r.collector_id = u.id WHERE i.id = ?`, [req.params.id]);
    if (!invoice) return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    const debts = db.all('SELECT * FROM debts WHERE subscriber_id = ? AND original_month = ? AND original_year = ?', [invoice.subscriber_id, invoice.month, invoice.year]);
    res.json({ ...invoice, debts });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { reading_id, subscriber_id, total } = req.body;
    if (!reading_id || !subscriber_id || total === undefined) return res.status(400).json({ error: 'جميع الحقول مطلوبة' });
    const existing = db.get('SELECT id FROM invoices WHERE reading_id = ?', [reading_id]);
    if (existing) return res.status(400).json({ error: 'الفاتورة موجودة مسبقاً لهذه القراءة' });
    const id = db.insert('INSERT INTO invoices (reading_id, subscriber_id, total, paid, remaining, status) VALUES (?, ?, ?, 0, ?, ?)', [reading_id, subscriber_id, total, total, 'debt']);
    res.json(db.get('SELECT * FROM invoices WHERE id = ?', [id]));
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

module.exports = router;
