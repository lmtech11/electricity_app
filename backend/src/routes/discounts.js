const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');

const router = express.Router();

router.post('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { invoice_id, amount, reason } = req.body;
    const now = new Date();
    const month = now.getMonth() + 1;
    const year = now.getFullYear();
    const userId = req.user.id;

    if (!invoice_id || !amount || amount <= 0) {
      return res.status(400).json({ error: 'رقم الفاتورة والمبلغ مطلوبان' });
    }

    const invoice = db.get(
      'SELECT i.*, r.month as inv_month, r.year as inv_year FROM invoices i JOIN readings r ON i.reading_id = r.id WHERE i.id = ?',
      [invoice_id]
    );
    if (!invoice) {
      return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    }
    if (invoice.paid > 0) {
      return res.status(400).json({ error: 'لا يمكن تطبيق خصم على فاتورة مدفوعة' });
    }
    if (amount > invoice.total) {
      return res.status(400).json({ error: 'الخصم أكبر من المبلغ المستحق' });
    }

    const invMonth = invoice.inv_month || month;
    const invYear = invoice.inv_year || year;
    const newTotal = invoice.total - amount;
    const newRemaining = Math.max(0, invoice.remaining - amount);

    db.run('UPDATE invoices SET total = ?, remaining = ? WHERE id = ?', [newTotal, newRemaining, invoice_id]);
    const discountId = db.insert(
      'INSERT INTO discounts (subscriber_id, invoice_id, amount, reason, month, year, created_by) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [invoice.subscriber_id, invoice_id, amount, reason || '', invMonth, invYear, userId]
    );

    const updated = db.get('SELECT * FROM invoices WHERE id = ?', [invoice_id]);
    updated.discount = db.get('SELECT COALESCE(SUM(amount), 0) as total_discount FROM discounts WHERE invoice_id = ?', [invoice_id]).total_discount;
    updated.original_amount = updated.total + updated.discount;

    res.json({ message: 'تم تطبيق الخصم', invoice: updated, discount_id: discountId });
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
