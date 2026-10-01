const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');
const { replayOf, rememberOp } = require('../lib/idempotency');
const { accountIdFor, recordCollection } = require('../lib/collections');

const router = express.Router();

function toNum(v) {
  if (v == null) return 0;
  if (typeof v === 'number') return v;
  const n = parseFloat(v);
  return isNaN(n) ? 0 : n;
}

router.post('/collect', auth, (req, res) => {
  try {
    const db = getDb();
    const { invoice_id, subscriber_id, amount, client_op_id } = req.body;
    if (!invoice_id || !subscriber_id || amount === undefined) {
      return res.status(400).json({ error: 'جميع الحقول مطلوبة' });
    }
    // Offline outbox replay: return the original result instead of charging twice.
    const priorCollect = replayOf(client_op_id);
    if (priorCollect) return res.json({ ...priorCollect, already_exists: true });

    const invoice = db.get(
      `SELECT i.*, r.month, r.year
       FROM invoices i
       JOIN readings r ON i.reading_id = r.id
       WHERE i.id = ?`,
      [invoice_id]
    );
    if (!invoice) return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    if (req.user.role === 'collector' && (!invoice.issued || invoice.issued !== 1)) {
      return res.status(403).json({ error: 'لم يتم إصدار هذه الفاتورة بعد' });
    }

    const sub = db.get('SELECT id, installation_value, installation_paid FROM subscribers WHERE id = ?', [subscriber_id]);
    if (!sub) return res.status(404).json({ error: 'المشترك غير موجود' });

    const dueInvoice = Math.max(0, toNum(invoice.total) - toNum(invoice.paid));
    // Only debts that stand on their own are extra money owed. A debt tied to an invoice is that
    // invoice's own unpaid remainder, and dueInvoice above is already that same figure, so counting
    // the row as well would ask the customer for it twice.
    const openDebts = db.all(
      `SELECT * FROM debts WHERE subscriber_id = ? AND settled = 0 AND invoice_id IS NULL
       ORDER BY original_year, original_month, id`,
      [subscriber_id]
    );
    const dueDebt = openDebts.reduce((s, d) => s + toNum(d.amount), 0);
    const installValue = toNum(sub.installation_value);
    const dueInstall = toNum(sub.installation_paid) ? 0 : installValue;
    const totalDue = dueInvoice + dueDebt + dueInstall;

    const amountNum = Number(amount);
    if (isNaN(amountNum) || amountNum <= 0) return res.status(400).json({ error: 'المبلغ غير صالح' });
    if (amountNum > totalDue) {
      return res.status(400).json({ error: 'المبلغ المدفوع لا يمكن أن يكون أكبر من المبلغ المستحق' });
    }

    let remaining = amountNum;

    // 1) Pay current-month invoice first
    const payToInvoice = Math.min(remaining, dueInvoice);
    if (payToInvoice > 0) {
      const newPaid = toNum(invoice.paid) + payToInvoice;
      const newRemaining = Math.max(0, toNum(invoice.total) - newPaid);
      let status = 'debt';
      if (newRemaining <= 0) status = 'paid';
      else if (newPaid > 0) status = 'partial';
      db.run('UPDATE invoices SET paid = ?, remaining = ?, status = ? WHERE id = ?', [newPaid, newRemaining, status, invoice_id]);

      const m = invoice.month;
      const y = invoice.year;
      if (newRemaining > 0) {
        // Prefer the debt this very invoice raised. Only fall back to a period match when there is
        // none, and even then only adopt an unlinked debt -- one belonging to a different invoice
        // must keep its own identity or it would be overwritten by this invoice's remainder.
        const ownDebt = db.get(
          'SELECT id, amount, invoice_id FROM debts WHERE invoice_id = ? AND settled = 0',
          [invoice_id]
        );
        const periodDebt = ownDebt ? null : db.get(
          'SELECT id, amount, invoice_id FROM debts WHERE subscriber_id = ? AND original_month = ? AND original_year = ? AND settled = 0 AND (invoice_id IS NULL OR invoice_id = ?)',
          [subscriber_id, m, y, invoice_id]
        );
        if (ownDebt) {
          db.run('UPDATE debts SET amount = ? WHERE id = ?', [newRemaining, ownDebt.id]);
        } else if (periodDebt) {
          // Adopt it, so from now on it is unambiguously this invoice's remainder.
          db.run('UPDATE debts SET amount = ?, invoice_id = ? WHERE id = ?', [newRemaining, invoice_id, periodDebt.id]);
        } else {
          db.insert(
            'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, invoice_id) VALUES (?, ?, 0, ?, ?, ?)',
            [subscriber_id, newRemaining, m, y, invoice_id]
          );
        }
      } else {
        // Only this invoice's own remainder is settled by paying the invoice. An old debt that
        // happens to fall in the same month is a separate, still-collectable amount: it used to be
        // wiped here with no money taken, which made it permanently uncollectable.
        db.run('UPDATE debts SET settled = 1 WHERE invoice_id = ? AND settled = 0', [invoice_id]);
      }
      remaining -= payToInvoice;
    }

    // 2) Pay old debts (oldest first, partial handling like debts settle)
    let debtPaid = 0;
    const paidDebts = [];
    if (remaining > 0 && dueDebt > 0) {
      const currentOpen = db.all('SELECT * FROM debts WHERE subscriber_id = ? AND settled = 0 AND invoice_id IS NULL ORDER BY original_year, original_month, id', [subscriber_id]);
      let toPay = remaining;
      for (const debt of currentOpen) {
        if (toPay <= 0.005) break;
        const debtAmount = toNum(debt.amount);
        const pay = Math.min(toPay, debtAmount);
        toPay -= pay;
        debtPaid += pay;
        // Kept per debt so the receipt can print one line per period rather than a single
        // "old debt" figure, and so the admin's collector view shows the same split.
        paidDebts.push({
          amount: pay,
          original_month: debt.original_month,
          original_year: debt.original_year,
          fully_paid: pay >= debtAmount - 0.005,
        });
        if (pay >= debtAmount - 0.005) {
          db.insert("INSERT INTO debt_settlements (debt_id, subscriber_id, amount, settled_at) VALUES (?, ?, ?, datetime('now', '+3 hours'))", [debt.id, subscriber_id, debtAmount]);
          db.run('UPDATE debts SET settled = 1 WHERE id = ?', [debt.id]);
        } else {
          db.insert("INSERT INTO debt_settlements (debt_id, subscriber_id, amount, settled_at) VALUES (?, ?, ?, datetime('now', '+3 hours'))", [debt.id, subscriber_id, pay]);
          db.run('UPDATE debts SET amount = ?, settled = 1 WHERE id = ?', [pay, debt.id]);
          db.insert(
            'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, parent_debt_id) VALUES (?, ?, 0, ?, ?, ?)',
            [subscriber_id, debtAmount - pay, debt.original_month, debt.original_year, debt.id]
          );
        }
      }
      remaining -= debtPaid;
    }

    // 3) Pay installation value last
    let installPaid = 0;
    if (remaining > 0.005 && dueInstall > 0) {
      installPaid = Math.min(remaining, dueInstall);
      if (installPaid >= dueInstall - 0.005) {
        db.run('UPDATE subscribers SET installation_paid = 1 WHERE id = ?', [subscriber_id]);
      }
      remaining -= installPaid;
    }

    // What is left to chase, so the receipt can show it. Invoice-linked debts are left out because
    // they are an unpaid invoice's own remainder and the receipt already shows that as the balance
    // on the invoice, which would otherwise print the same money twice.
    const debtRemaining = toNum(db.get('SELECT COALESCE(SUM(amount), 0) as t FROM debts WHERE subscriber_id = ? AND settled = 0 AND invoice_id IS NULL', [subscriber_id]).t);

    // The receipt needs to show what the money was for, line by line, not as one blended number:
    // the current invoice, the old debts taken at the same time, and the total of the two. Each old
    // debt carries its own period, recorded as it is paid, so the customer can see which month each
    // one belongs to.
    const breakdown = {
      invoice_due: dueInvoice,
      invoice_paid: toNum(payToInvoice),
      invoice_remaining: toNum(db.get('SELECT remaining FROM invoices WHERE id = ?', [invoice_id]).remaining),
      debt_due_before: dueDebt,
      debt_paid: toNum(debtPaid),
      debt_remaining: debtRemaining,
      install_due: dueInstall,
      install_paid: toNum(installPaid),
      total_due: totalDue,
      total_paid: amountNum,
      remaining_total: Math.max(0, totalDue - amountNum),
      debt_lines: paidDebts,
    };
    const installPaidFinal = toNum(db.get('SELECT installation_paid FROM subscribers WHERE id = ?', [subscriber_id]).installation_paid) === 1;

    // Credit the money to whoever closed this receipt, not to whoever took the reading.
    recordCollection(db, {
      invoiceId: invoice_id,
      subscriberId: subscriber_id,
      collectorId: accountIdFor(db, req.user),
      amount: amountNum,
      source: req.user.role === 'admin' ? 'admin' : 'collector',
      // Split the receipt so both the printout and the admin's collector page can say what each
      // part paid for. The install value counts as neither the invoice nor an old debt.
      invoiceAmount: payToInvoice,
      debtAmount: debtPaid,
    });

    const updated = db.get(
      `SELECT i.*, r.month, r.year, r.old_reading, r.new_reading, r.consumption, r.amount_due,
              (SELECT COALESCE(SUM(amount), 0) FROM discounts WHERE invoice_id = i.id) as discount
       FROM invoices i
       JOIN readings r ON i.reading_id = r.id
       WHERE i.id = ?`,
      [invoice_id]
    );
    updated.original_amount = toNum(updated.total) + toNum(updated.discount);

    const collectResult = {
      invoice: updated,
      debt_paid: debtPaid,
      debt_remaining: debtRemaining,
      install_value: installValue,
      install_paid: installPaidFinal,
      total_due: totalDue,
      total_paid: amountNum,
      remaining_total: Math.max(0, totalDue - amountNum),
      breakdown,
    };
    rememberOp(client_op_id, 'payments_collect', req.user.id, collectResult);
    res.json(collectResult);
  } catch (err) {
    console.error('Collect route error:', err.message, err.stack);
    res.status(500).json({ error: 'خطأ داخلي', details: err.message });
  }
});

router.post('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { invoice_id, subscriber_id, amount, month, year, client_op_id } = req.body;
    if (!invoice_id || !subscriber_id || amount === undefined) {
      return res.status(400).json({ error: 'جميع الحقول مطلوبة' });
    }
    const priorPayment = replayOf(client_op_id);
    if (priorPayment) return res.json({ ...priorPayment, already_exists: true });

    const invoice = db.get(
      `SELECT i.*, r.month, r.year
       FROM invoices i
       JOIN readings r ON i.reading_id = r.id
       WHERE i.id = ?`,
      [invoice_id]
    );
    if (!invoice) return res.status(404).json({ error: 'الفاتورة غير موجودة' });
    if (req.user.role === 'collector' && (!invoice.issued || invoice.issued !== 1)) {
      return res.status(403).json({ error: 'لم يتم إصدار هذه الفاتورة بعد' });
    }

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

    recordCollection(db, {
      invoiceId: invoice_id,
      subscriberId: subscriber_id,
      collectorId: accountIdFor(db, req.user),
      amount: amountNum,
      source: req.user.role === 'admin' ? 'admin' : 'collector',
      // This route settles the invoice only; old debts are handled by the combined route above.
      invoiceAmount: amountNum,
      debtAmount: 0,
    });

    const m = month || invoice.month || new Date().getMonth() + 1;
    const y = year || invoice.year || new Date().getFullYear();

    if (newRemaining > 0) {
      // Same rule as the combined /collect route: track the debt by its invoice, not by period, so
      // an unrelated old debt in the same month is never overwritten or wiped here either.
      const ownDebt = db.get(
        'SELECT id, amount FROM debts WHERE invoice_id = ? AND settled = 0', [invoice_id]
      );
      const periodDebt = ownDebt ? null : db.get(
        'SELECT id, amount FROM debts WHERE subscriber_id = ? AND original_month = ? AND original_year = ? AND settled = 0 AND (invoice_id IS NULL OR invoice_id = ?)',
        [subscriber_id, m, y, invoice_id]
      );
      if (ownDebt) {
        db.run('UPDATE debts SET amount = ? WHERE id = ?', [newRemaining, ownDebt.id]);
      } else if (periodDebt) {
        db.run('UPDATE debts SET amount = ?, invoice_id = ? WHERE id = ?', [newRemaining, invoice_id, periodDebt.id]);
      } else {
        db.insert(
          'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, invoice_id) VALUES (?, ?, 0, ?, ?, ?)',
          [subscriber_id, newRemaining, m, y, invoice_id]
        );
      }
    } else {
      db.run('UPDATE debts SET settled = 1 WHERE invoice_id = ? AND settled = 0', [invoice_id]);
    }

    const updated = db.get(
      `SELECT i.*, r.month, r.year, r.old_reading, r.new_reading, r.consumption, r.amount_due,
              (SELECT COALESCE(SUM(amount), 0) FROM discounts WHERE invoice_id = i.id) as discount
       FROM invoices i
       JOIN readings r ON i.reading_id = r.id
       WHERE i.id = ?`,
      [invoice_id]
    );
    updated.original_amount = updated.total + updated.discount;
    rememberOp(client_op_id, 'payments', req.user.id, updated);
    res.json(updated);
  } catch (err) {
    console.error('Payment route error:', err.message, err.stack);
    res.status(500).json({ error: 'خطأ داخلي', details: err.message });
  }
});

module.exports = router;
