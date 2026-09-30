const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');
const { replayOf, rememberOp } = require('../lib/idempotency');

const router = express.Router();

router.post('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { invoice_id, amount, reason } = req.body;
    const now = new Date();
    const month = now.getMonth() + 1;
    const year = now.getFullYear();
    const userId = req.user.id;

    // A discount is money given away, and a double tap - or a request the app retried because the
    // reply was lost - used to take it off twice. The client sends a client_op_id, so a repeat of
    // the same request replays the first answer instead of applying the effect again.
    const clientOpId = req.body.client_op_id;
    const prior = replayOf(clientOpId);
    if (prior) return res.json({ ...prior, already_exists: true });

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

    // The status is deliberately left alone. A discount that forgives the whole bill leaves nothing
    // owed, but the invoice stays open until the office closes the receipt, and the close button is
    // only offered on an open invoice. Marking it paid here would hide that button and strand the
    // receipt.
    db.run('UPDATE invoices SET total = ?, remaining = ? WHERE id = ?', [newTotal, newRemaining, invoice_id]);
    const discountId = db.insert(
      'INSERT INTO discounts (subscriber_id, invoice_id, amount, reason, month, year, created_by) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [invoice.subscriber_id, invoice_id, amount, reason || '', invMonth, invYear, userId]
    );

    const updated = db.get('SELECT * FROM invoices WHERE id = ?', [invoice_id]);
    updated.discount = db.get('SELECT COALESCE(SUM(amount), 0) as total_discount FROM discounts WHERE invoice_id = ?', [invoice_id]).total_discount;
    updated.original_amount = updated.total + updated.discount;

    const result = { message: 'تم تطبيق الخصم', invoice: updated, discount_id: discountId };
    rememberOp(clientOpId, 'discount_create', userId, result);
    res.json(result);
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
       ORDER BY d.created_at DESC, d.id DESC`,
      [req.params.id]
    );
    res.json(discounts);
  } catch (err) {
    res.status(500).json({ error: 'خطأ داخلي' });
  }
});

router.delete('/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const id = parseInt(req.params.id);
    if (Number.isNaN(id)) {
      return res.status(400).json({ error: 'رقم غير صحيح' });
    }
    const discount = db.get('SELECT * FROM discounts WHERE id = ?', [id]);
    if (!discount) {
      return res.status(404).json({ error: 'الخصم غير موجود' });
    }
    const invoice = db.get('SELECT * FROM invoices WHERE id = ?', [discount.invoice_id]);
    if (!invoice) {
      return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    }
    // Discounts cannot be applied to paid invoices; undoing must keep invariants
    if (invoice.paid > 0) {
      return res.status(400).json({ error: 'لا يمكن إلغاء خصم على فاتورة مدفوعة' });
    }
    const amount = parseFloat(discount.amount) || 0;
    const newTotal = parseFloat(invoice.total) + amount;
    const newRemaining = parseFloat(invoice.remaining) + amount;
    const status = 'debt';
    db.run('UPDATE invoices SET total = ?, remaining = ?, status = ? WHERE id = ?', [newTotal, newRemaining, status, discount.invoice_id]);
    db.run('DELETE FROM discounts WHERE id = ?', [id]);
    const updated = db.get('SELECT * FROM invoices WHERE id = ?', [discount.invoice_id]);
    updated.discount = db.get('SELECT COALESCE(SUM(amount), 0) as total_discount FROM discounts WHERE invoice_id = ?', [discount.invoice_id]).total_discount;
    updated.original_amount = updated.total + updated.discount;
    res.json({ message: 'تم إلغاء الخصم', invoice: updated });
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'خطأ داخلي' });
  }
});

module.exports = router;
