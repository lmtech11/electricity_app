const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');

const router = express.Router();

router.post('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { subscriber_id, amount, reason } = req.body;
    const now = new Date();
    const month = now.getMonth() + 1;
    const year = now.getFullYear();
    const userId = req.user.id;

    if (!subscriber_id || !amount || amount <= 0) {
      return res.status(400).json({ error: 'المشترك والمبلغ مطلوبان' });
    }

    const invoice = db.get(
      'SELECT id, total, remaining, paid FROM invoices WHERE subscriber_id = ? AND month = ? AND year = ?',
      [subscriber_id, month, year]
    );

    if (invoice) {
      if (amount > invoice.total) {
        return res.status(400).json({ error: 'الخصم أكبر من المبلغ المستحق' });
      }
      const newTotal = invoice.total - amount;
      const newRemaining = Math.max(0, invoice.remaining - amount);
      db.run('UPDATE invoices SET total = ?, remaining = ? WHERE id = ?', [newTotal, newRemaining, invoice.id]);
      db.insert(
        'INSERT INTO discounts (subscriber_id, invoice_id, amount, reason, month, year, created_by) VALUES (?, ?, ?, ?, ?, ?, ?)',
        [subscriber_id, invoice.id, amount, reason || '', month, year, userId]
      );
      res.json({ message: 'تم تطبيق الخصم', invoice_id: invoice.id });
    } else {
      db.insert(
        'INSERT INTO discounts (subscriber_id, invoice_id, amount, reason, month, year, created_by) VALUES (?, ?, ?, ?, ?, ?, ?)',
        [subscriber_id, null, amount, reason || '', month, year, userId]
      );
      res.json({ message: 'سيتم تطبيق الخصم عند إنشاء الفاتورة', pending: true });
    }
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'خطأ داخلي' });
  }
});

router.get('/subscriber/:id', auth, (req, res) => {
  try {
    const db = getDb();
    const discounts = db.all(
      `SELECT d.*, i.total as invoice_total 
       FROM discounts d 
       LEFT JOIN invoices i ON d.invoice_id = i.id 
       WHERE d.subscriber_id = ? 
       ORDER BY d.created_at DESC`,
      [req.params.id]
    );
    res.json(discounts);
  } catch (err) {
    res.status(500).json({ error: 'خطأ داخلي' });
  }
});

module.exports = router;
