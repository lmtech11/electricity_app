const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');

const router = express.Router();

router.post('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { invoice_id, subscriber_id, amount, month, year } = req.body;
    if (!invoice_id || !subscriber_id || amount === undefined) {
      return res.status(400).json({ error: 'جميع الحقول مطلوبة' });
    }

    const invoice = db.get(
      `SELECT i.*, r.month, r.year
       FROM invoices i
       JOIN readings r ON i.reading_id = r.id
       WHERE i.id = ?`,
      [invoice_id]
    );
    if (!invoice) return res.status(404).json({ error: 'الفاتورة غير موجودة' });

    const amountNum = Number(amount);
    if (amountNum > (invoice.total - (invoice.paid || 0))) {
      return res.status(400).json({ error: 'المبلغ المدفوع لا يمكن أن يكون أكبر من المبلغ المستحق' });
    }

    const newPaid = (invoice.paid || 0) + amountNum;
    const newRemaining = invoice.total - newPaid;
    let status = 'debt';
    if (newRemaining <= 0) status = 'paid';
    else if (newPaid > 0) status = 'partial';

    db.run(
      'UPDATE invoices SET paid = ?, remaining = ?, status = ? WHERE id = ?',
      [newPaid, Math.max(0, newRemaining), status, invoice_id]
    );

    const m = month || invoice.month || new Date().getMonth() + 1;
    const y = year || invoice.year || new Date().getFullYear();

    if (newRemaining > 0) {
      const existingDebt = db.get(
        'SELECT id, amount FROM debts WHERE subscriber_id = ? AND original_month = ? AND original_year = ? AND settled = 0',
        [subscriber_id, m, y]
      );
      if (existingDebt) {
        db.run('UPDATE debts SET amount = ? WHERE id = ?', [newRemaining, existingDebt.id]);
      } else {
        db.insert(
          'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year) VALUES (?, ?, 0, ?, ?)',
          [subscriber_id, newRemaining, m, y]
        );
      }
    } else {
      db.run(
        'UPDATE debts SET settled = 1 WHERE subscriber_id = ? AND original_month = ? AND original_year = ?',
        [subscriber_id, m, y]
      );
    }

    res.json(db.get('SELECT * FROM invoices WHERE id = ?', [invoice_id]));
  } catch (err) {
    console.error('Payment route error:', err.message, err.stack);
    res.status(500).json({ error: 'خطأ داخلي', details: err.message });
  }
});

module.exports = router;
