const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');
const { replayOf, rememberOp } = require('../lib/idempotency');
const { accountIdFor, recordCollection } = require('../lib/collections');
const { undoDebtPayment, UndoError } = require('../lib/debt_undo');
const { round2, sum2, asStored } = require('../utils/money');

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
  const settlementId = db.insert(
    `INSERT INTO debt_settlements (debt_id, subscriber_id, amount, settled_at, collector_id)
     VALUES (?, ?, ?, datetime('now', '+3 hours'), ?)`,
    [debt.id, subscriberId, pay, collectorId]
  );
  const receiptId = recordCollection(db, {
    invoiceId: null,
    subscriberId,
    collectorId,
    amount: pay,
    source: 'debt',
    note: note || 'تسوية دين',
    // A debt receipt is all debt and no invoice, recorded explicitly so the split columns reconcile
    // against debt_settlements instead of reading as money nobody can account for.
    invoiceAmount: 0,
    debtAmount: pay,
  });
  // Ties the receipt to its settlement so the payment can be undone exactly (lib/debt_undo.js).
  if (receiptId && settlementId) {
    try { db.run('UPDATE receipt_payments SET debt_settlement_id = ? WHERE id = ?', [settlementId, receiptId]); } catch (e) {}
  }
  return collectorId;
}

/**
 * Admin only: undo a debt payment collected by mistake. The customer owes the money again and the
 * collector who took it is no longer credited with it. See lib/debt_undo.js for the rules.
 */
router.post('/payments/:receiptId/undo', auth, adminOnly, (req, res) => {
  try {
    const result = undoDebtPayment(getDb(), Number(req.params.receiptId), {
      adminId: req.user.id,
      reason: typeof req.body?.reason === 'string' ? req.body.reason.slice(0, 500) : '',
    });
    console.log(`Debt payment undone by admin ${req.user.id}: receipt ${result.receipt_id}, $${result.amount}`);
    res.json({ message: 'تم التراجع عن دفعة الدين', ...result });
  } catch (err) {
    if (err instanceof UndoError) return res.status(err.status).json({ error: err.message });
    console.error(`Debt undo failed: ${err.message}`);
    res.status(500).json({ error: 'خطأ داخلي' });
  }
});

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

    // One row per customer rather than per debt, because the office settles a customer's whole
    // account in one go and needs to see it against this month's bill. A customer can only settle
    // arrears if they have arrears, so the candidate list is taken from the open debts and then
    // each one is decorated with the latest invoice, which is what decides the collection path:
    // the arrears are taken first, then whatever is left comes off this month's bill.
    const customerWhere = ['d.settled = 0'];
    const customerParams = [];
    if (zone) { customerWhere.push('s.zone = ?'); customerParams.push(zone); }
    if (collector_id) { customerWhere.push('s.collector_id = ?'); customerParams.push(collector_id); }

    const customerRows = db.all(
      `SELECT s.id as subscriber_id, s.name as subscriber_name, s.zone, s.ampere, s.meter_number,
              s.neighborhood, s.is_active, s.installation_value, s.installation_paid,
              u.name as collector_name,
              (SELECT COALESCE(SUM(d2.amount), 0) FROM debts d2
                WHERE d2.subscriber_id = s.id AND d2.settled = 0 AND d2.invoice_id IS NULL) as old_debt_total,
              (SELECT COUNT(*) FROM debts d3
                WHERE d3.subscriber_id = s.id AND d3.settled = 0 AND d3.invoice_id IS NULL) as old_debt_count
       FROM subscribers s
       LEFT JOIN users u ON u.id = s.collector_id
       JOIN debts d ON d.subscriber_id = s.id
       WHERE ${customerWhere.join(' AND ')}
       GROUP BY s.id
       ORDER BY old_debt_total DESC, s.name`,
      customerParams
    );

    const customers = customerRows.map((c) => {
      // The most recent bill decides whether there is an invoice to collect against at all. An
      // invoice tied to a debt of its own still shows as its own remaining, never as old debt.
      const inv = db.get(
        `SELECT i.id, i.invoice_number, i.total, i.paid, i.remaining, i.status, r.month, r.year
         FROM invoices i JOIN readings r ON r.id = i.reading_id
         WHERE i.subscriber_id = ? AND i.is_special = 0
         ORDER BY r.year DESC, r.month DESC, i.id DESC LIMIT 1`,
        [c.subscriber_id]
      );
      const invoiceRemaining = inv ? Math.max(0, Number(inv.total) - Number(inv.paid)) : 0;
      const invoice = inv ? {
        id: inv.id,
        invoice_number: inv.invoice_number ?? inv.id,
        month: inv.month,
        year: inv.year,
        total: Number(inv.total),
        paid: Number(inv.paid),
        remaining: invoiceRemaining,
        status: invoiceRemaining <= 0.005 ? 'paid' : inv.status,
        collectable: invoiceRemaining > 0.005,
      } : null;
      const oldDebt = Number(c.old_debt_total) || 0;
      const installDue = Number(c.installation_paid) === 1 ? 0 : Number(c.installation_value) || 0;
      return {
        ...c,
        invoice,
        old_debt_total: oldDebt,
        // The arrears are taken first, then this month's bill, then an unpaid installation
        // value, so this is the one figure the customer owes for the whole visit.
        total_due: invoiceRemaining + oldDebt + installDue,
      };
    });

    res.json({ debts, customers, total: totalDebt, totalAccumulated });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/', auth, (req, res) => {
  try {
    const db = getDb();
    const { subscriber_id, amount, note } = req.body;
    if (!subscriber_id) return res.status(400).json({ error: 'المشترك مطلوب' });
    const amt = round2(amount);
    if (!Number.isFinite(amt) || amt <= 0) return res.status(400).json({ error: 'المبلغ غير صالح' });
    const sub = db.get('SELECT id FROM subscribers WHERE id = ?', [subscriber_id]);
    if (!sub) return res.status(404).json({ error: 'المشترك غير موجود' });

    // A bill that is still open is already being shown as its own المتبقي. Adding a separate debt on
    // top of it charged the customer for the same money twice. Refuse it, and say what the bill owes
    // so the amount can go through the invoice screen instead.
    const openInvoices = db.all(
      `SELECT i.id, i.invoice_number, r.month, r.year
       FROM invoices i JOIN readings r ON i.reading_id = r.id
       WHERE i.subscriber_id = ? AND i.superseded_by IS NULL
         AND round(i.total - i.paid, 2) > 0`,
      [subscriber_id]
    );
    if (openInvoices.length > 0) {
      const summary = openInvoices
        .map(i => `فاتورة ${i.invoice_number} (${i.month}/${i.year}): $${round2(i.total - i.paid)}`)
        .join(' - ');
      return res.status(400).json({
        error: `لا يمكن إضافة دين: هذا المشترك لديه فاتورة غير مسددة. ${summary} - برجاء السداد من شاشة الفاتورة`,
        open_invoices: openInvoices.map(i => ({
          id: i.id,
          invoice_number: i.invoice_number,
          month: i.month,
          year: i.year,
          remaining: round2(i.total - i.paid),
        })),
      });
    }

    const now = new Date();
    const utc = now.getTime() + now.getTimezoneOffset() * 60000;
    const ln = new Date(utc + 3 * 3600000);

    const id = db.insert(
      'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, note) VALUES (?, ?, 0, ?, ?, ?)',
      [subscriber_id, asStored(amt), ln.getMonth() + 1, ln.getFullYear(), note ? String(note).trim() : '']
    );
    res.json({ id, message: 'تمت إضافة الدين' });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

/**
 * Admin-only amount correction for a debt.
 *
 * Only the amount is written. A correction is not a payment, so nothing is created: no
 * debt_settlements row, no receipt_payments row and no balance change. The collected total and the
 * collector balances are sums of those tables, so leaving them alone is what keeps a corrected
 * figure from reading as money that was taken.
 *
 * A bill's own remainder (invoice_id set) is excluded on purpose: it is kept equal to
 * invoices.total - invoices.paid by the invoice and reading code, so editing the row here would be
 * overwritten on the next collection or correction and would leave the card disagreeing with the
 * bill. That money is corrected through the invoice instead.
 */
router.put('/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const debt = db.get('SELECT * FROM debts WHERE id = ?', [req.params.id]);
    if (!debt) return res.status(404).json({ error: 'الدين غير موجود' });
    if (debt.invoice_id) {
      return res.status(400).json({ error: 'هذا الدين مرتبط بفاتورة. عدّل الفاتورة نفسها بدلاً من ذلك' });
    }

    const amount = Number(req.body.amount);
    if (isNaN(amount) || amount < 0) return res.status(400).json({ error: 'المبلغ غير صالح' });

    db.run('UPDATE debts SET amount = ? WHERE id = ?', [asStored(amount), debt.id]);
    const updated = db.get('SELECT * FROM debts WHERE id = ?', [debt.id]);

    // A debt corrected down to nothing is no longer owed, so it is closed without writing a
    // settlement: the amount is the only thing that changed.
    if (amount <= 0 && updated.settled === 0) {
      db.run('UPDATE debts SET settled = 1 WHERE id = ?', [debt.id]);
      updated.settled = 1;
    }
    res.json(updated);
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

/**
 * Everybody who owes something right now, whether or not they have a debt row.
 *
 * The list above is built from open debts, so a customer whose bill is simply unpaid and who has no
 * arrears never appears on it at all. That is the wrong list for chasing: most of the unpaid
 * customers are exactly those people. This route asks the three questions that decide whether money
 * is owed, and reports the answer per customer:
 *
 *   - is the newest bill short of money,
 *   - is there an arrears row still open (invoice_id IS NULL, so a bill's own remainder is not
 *     counted twice: it is already the first question),
 *   - is an installation value still unpaid.
 *
 * The phone number travels with the row because the collector sends the receipt to the number the
 * office already has on file, and should not have to go looking for it.
 */
router.get('/unpaid-customers', auth, (req, res) => {
  try {
    const db = getDb();
    const { neighborhood, search } = req.query;

    // A collector only ever sees the zone they are answerable for, and the zone is taken from their
    // token rather than the request, so one cannot read another zone by editing the url. The office
    // may ask for any zone.
    const zone = req.user.role === 'collector' ? (req.user.zone || '') : (req.query.zone || '');
    // Falls back to the collector's own neighborhoods when the app does not send a selection, which
    // is what the readings and collection lists already do.
    const hoodInput = neighborhood || (req.user.role === 'collector' ? req.user.neighborhood : '');

    const where = [];
    const params = [];
    if (zone) { where.push('s.zone = ?'); params.push(zone); }
    if (hoodInput) {
      const hoods = String(hoodInput).split(',').map(h => h.trim()).filter(Boolean);
      if (hoods.length > 0) {
        // Same leading-letter grouping the subscriber lists use, so a neighborhood chip means here
        // exactly what it means on the other screens.
        const col = "substr(coalesce(s.neighborhood, s.meter_number, ''), 1, instr(coalesce(s.neighborhood, s.meter_number, ''), '/') - 1)";
        where.push(hoods.length === 1 ? `${col} = ?` : `${col} IN (${hoods.map(() => '?').join(',')})`);
        params.push(...hoods);
      }
    }

    const rows = db.all(
      `SELECT s.id AS subscriber_id, s.name AS subscriber_name, s.zone, s.ampere, s.meter_number,
              s.neighborhood, s.address, s.is_active, s.phone,
              s.installation_value, s.installation_paid,
              (SELECT COALESCE(SUM(d2.amount), 0) FROM debts d2
                WHERE d2.subscriber_id = s.id AND d2.settled = 0 AND d2.invoice_id IS NULL) AS old_debt_total,
              (SELECT COUNT(*) FROM debts d3
                WHERE d3.subscriber_id = s.id AND d3.settled = 0 AND d3.invoice_id IS NULL) AS old_debt_count
       FROM subscribers s
       WHERE ${where.length ? where.join(' AND ') : '1=1'}`,
      params
    );

    // Every open bill in scope in one pass, then the newest one per customer is picked here rather
    // than with a correlated subquery per row, so the list costs two queries and not one per
    // customer.
    const openInvoices = db.all(
      `SELECT i.id, i.invoice_number, i.total, i.paid, i.status, i.subscriber_id,
              r.month, r.year, r.year * 100 + r.month AS period
       FROM invoices i
       JOIN readings r ON r.id = i.reading_id
       JOIN subscribers s ON s.id = i.subscriber_id
       WHERE i.is_special = 0 AND i.superseded_by IS NULL
         AND round(i.total - i.paid, 2) > 0
         ${where.length ? 'AND ' + where.join(' AND ') : ''}`,
      params
    );

    const newestBySubscriber = new Map();
    for (const inv of openInvoices) {
      const held = newestBySubscriber.get(inv.subscriber_id);
      if (!held || inv.period > held.period || (inv.period === held.period && inv.id > held.id)) {
        newestBySubscriber.set(inv.subscriber_id, inv);
      }
    }

    let customers = rows.map((c) => {
      const inv = newestBySubscriber.get(c.subscriber_id) || null;
      const invoiceRemaining = inv ? round2(Math.max(0, Number(inv.total) - Number(inv.paid))) : 0;
      const oldDebt = round2(Number(c.old_debt_total) || 0);
      const installDue = Number(c.installation_paid) === 1 ? 0 : round2(Number(c.installation_value) || 0);
      const totalDue = round2(invoiceRemaining + oldDebt + installDue);
      return {
        subscriber_id: c.subscriber_id,
        subscriber_name: c.subscriber_name,
        zone: c.zone,
        ampere: c.ampere,
        meter_number: c.meter_number,
        neighborhood: c.neighborhood,
        address: c.address,
        is_active: c.is_active,
        phone: c.phone || '',
        invoice: inv ? {
          id: inv.id,
          invoice_number: inv.invoice_number ?? inv.id,
          month: inv.month,
          year: inv.year,
          total: Number(inv.total),
          paid: Number(inv.paid),
          remaining: invoiceRemaining,
          status: inv.status,
        } : null,
        old_debt_total: oldDebt,
        old_debt_count: Number(c.old_debt_count) || 0,
        install_due: installDue,
        total_due: totalDue,
      };
    });

    // Only people who actually owe something: an unpaid bill, or arrears still open, or an
    // installation value never paid.
    customers = customers.filter(c => c.total_due > 0.005);

    const q = String(search || '').trim();
    if (q) {
      // Digits are matched against the phone with its punctuation removed, because a collector
      // reading a number off a card will type it without the separators the office saved it with.
      const digits = q.replace(/\D/g, '');
      const needle = q.toLowerCase();
      customers = customers.filter(c =>
        String(c.subscriber_name || '').toLowerCase().includes(needle) ||
        String(c.meter_number || '').toLowerCase().includes(needle) ||
        (digits.length > 0 && String(c.phone || '').replace(/\D/g, '').includes(digits))
      );
    }

    customers.sort((a, b) => b.total_due - a.total_due || String(a.subscriber_name).localeCompare(String(b.subscriber_name)));

    res.json({
      customers,
      total: round2(customers.reduce((s, c) => s + c.total_due, 0)),
      // The collector needs to know these two before promising a receipt can be sent, so they are
      // counted rather than left for the app to discover one missing number at a time.
      without_phone: customers.filter(c => !String(c.phone || '').trim()).length,
      without_invoice: customers.filter(c => !c.invoice).length,
    });
  } catch (err) {
    res.status(500).json({ error: 'خطأ داخلي', details: err.message });
  }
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

    const total = sum2(openDebts.map((d) => Number(d.amount)));
    if (amount !== null && (isNaN(amount) || amount <= 0)) return res.status(400).json({ error: 'المبلغ غير صالح' });

    // Rounded like the collect route, so settling the exact figure the screen shows is accepted.
    let toPay = amount === null ? total : round2(Math.min(round2(amount), total));
    let paid = 0;

    for (const debt of openDebts) {
      if (toPay <= 0) break;
      const debtAmount = round2(Number(debt.amount));
      const pay = round2(Math.min(toPay, debtAmount));
      toPay = round2(toPay - pay);
      paid = round2(paid + pay);

      if (pay >= debtAmount) {
        settleOneDebt(db, { debt, subscriberId: subId, pay: asStored(debtAmount), user: req.user });
        db.run('UPDATE debts SET settled = 1 WHERE id = ?', [debt.id]);
      } else {
        const remainder = round2(debtAmount - pay);
        settleOneDebt(db, { debt, subscriberId: subId, pay: asStored(pay), user: req.user });
        db.run('UPDATE debts SET amount = ?, settled = 1 WHERE id = ?', [asStored(pay), debt.id]);
        db.insert(
          'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, parent_debt_id) VALUES (?, ?, 0, ?, ?, ?)',
          [subId, asStored(remainder), debt.original_month, debt.original_year, debt.id]
        );
      }
    }

    const settleResult = { message: amount === null || round2(amount) >= total ? 'تم تسوية الدين بالكامل' : 'تم دفع جزء من الدين', paid: round2(paid), total, remaining: round2(total - paid) };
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

    settleOneDebt(db, { debt, subscriberId: debt.subscriber_id, pay: round2(Number(debt.amount)), user: req.user });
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

    const debtAmount = round2(Number(debt.amount));
    if (round2(amount) >= debtAmount) {
      settleOneDebt(db, { debt, subscriberId: debt.subscriber_id, pay: asStored(debtAmount), user: req.user });
      db.run('UPDATE debts SET settled = 1 WHERE id = ?', [debt.id]);
      return res.json({ message: 'تم تسوية الدين بالكامل' });
    }

    const pay = round2(amount);
    const remainder = round2(debtAmount - pay);
    settleOneDebt(db, { debt, subscriberId: debt.subscriber_id, pay: asStored(pay), user: req.user });
    db.run('UPDATE debts SET amount = ? WHERE id = ?', [asStored(pay), debt.id]);
    db.run('UPDATE debts SET settled = 1 WHERE id = ?', [debt.id]);

    db.insert(
      'INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, parent_debt_id) VALUES (?, ?, 0, ?, ?, ?)',
      [debt.subscriber_id, asStored(remainder), debt.original_month, debt.original_year, debt.id]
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

    // Nothing is copied. An unpaid debt is already carried into every later month simply by staying
    // open, so adding a fresh row for the current month billed the customer for the same old debt
    // twice: once as دين سابق and again as the new month's debt.
    //
    // The count is still returned so the caller can report that the debts are being chased.
    const alreadyCurrent = openDebts.filter(
      d => d.original_month === currentMonth && d.original_year === currentYear).length;

    res.json({
      message: 'الديون القديمة مرحّلة تلقائياً ما دامت غير مسددة',
      count: openDebts.length,
      carried: 0,
      already_current_month: alreadyCurrent,
    });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

module.exports = router;
