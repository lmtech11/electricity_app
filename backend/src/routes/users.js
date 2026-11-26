const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');
const { getOfficeId } = require('../lib/collections');
const { hashPassword } = require('../lib/passwords');
const { collectionMonthRange } = require('../utils/period');

const router = express.Router();

function toNum(v) {
  if (v == null) return 0;
  const n = Number(v);
  return isNaN(n) ? 0 : n;
}

router.get('/collectors', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone } = req.query;
    // Make sure the office account exists so it is always listed.
    try { getOfficeId(db); } catch (e) {}
    let sql = `SELECT u.id, u.name, u.phone, u.role, u.zone, u.neighborhood, u.created_at, u.is_office,
                      COALESCE(cb.opening_balance, 0) as opening_balance,
                      COALESCE((SELECT SUM(rp.amount) FROM receipt_payments rp WHERE rp.collector_id = u.id), 0) as collected_total,
                      COALESCE((SELECT SUM(cs.amount) FROM collector_settlements cs WHERE cs.collector_id = u.id), 0) as received_total
               FROM users u
               LEFT JOIN collector_balances cb ON cb.collector_id = u.id
               WHERE u.role = 'collector'`;
    const params = [];
    // The office holds receipts from every zone, so it is never hidden by a zone filter.
    if (zone) { sql += ' AND (u.zone = ? OR COALESCE(u.is_office, 0) = 1)'; params.push(zone); }
    const rows = db.all(sql, params).map(r => ({
      ...r,
      balance: toNum(r.opening_balance) + toNum(r.collected_total) - toNum(r.received_total),
    }));
    res.json(rows);
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/collectors/:id/stats', auth, (req, res) => {
  try {
    const db = getDb();
    const { id } = req.params;
    const { month, year, zone } = req.query;
    const now = new Date();
    const utc = now.getTime() + now.getTimezoneOffset() * 60000;
    const ln = new Date(utc + 3 * 3600000);
    const queryMonth = month ? parseInt(month) : (ln.getMonth() + 1);
    const queryYear = year ? parseInt(year) : ln.getFullYear();

    const collector = db.get("SELECT id, name, phone, zone, is_office FROM users WHERE id = ? AND role = 'collector'", [id]);
    if (!collector) return res.status(404).json({ error: 'الجابي غير موجود' });

    // The office account holds receipts from every zone, and it is deliberately listed under each
    // one so it is never lost from a zone's screen. Without a zone predicate on the month's figures
    // its whole month -- both zones' money -- was reported under Barouk and again under Baissour.
    // So when a screen names a zone, the month's money is that zone's only. Account-wide figures
    // (the balance) are left alone: they are one cash account and do not change by which zone asks.
    const scopeZone = zone || collector.zone;
    const zoneScoped = zone ? ' AND s.zone = ?' : '';
    const zoneScopedParams = zone ? [zone] : [];

    const zoneCount = db.get('SELECT COUNT(*) as count FROM subscribers WHERE zone = ? AND is_active = 1', [scopeZone]).count;

    // The office spans every zone, so it gets the whole subscriber base rather than one zone.
    const invoicesTotal = db.get(
      'SELECT COALESCE(SUM(i.total + COALESCE(i.carried_amount, 0)), 0) as total, COALESCE(SUM(i.paid), 0) as paid FROM invoices i JOIN readings r ON i.reading_id = r.id WHERE r.collector_id = ? AND r.month = ? AND r.year = ? AND i.superseded_by IS NULL',
      [id, queryMonth, queryYear]
    );

    // Receipts this account closed, in the selected month. Keyed on the collection ledger rather
    // than on readings.collector_id, so money is credited to whoever actually took it.
    //
    // The paid_at arm is what catches a receipt with no reading behind it, i.e. a debt settlement.
    // It follows the collection window rather than the calendar month, so a debt closed on the 1st
    // to the 25th is counted against the month before, the way the office settles its books. The
    // reading arm keeps an invoice receipt on the month its reading was taken.
    const collectionWindow = collectionMonthRange(queryMonth, queryYear);
    const receipts = db.all(
      `SELECT rp.id, rp.amount, rp.source, rp.note, rp.paid_at, rp.subscriber_id,
              s.name as subscriber_name, s.meter_number, r.month, r.year, r.date as reading_date,
              i.invoice_number, i.total as amount_due, i.paid as amount_paid, i.status,
              -- What this receipt paid for, split as it was collected. Rows from before the split
              -- existed have no columns, so they read as all-invoice.
              CASE WHEN rp.debt_amount IS NULL THEN rp.amount ELSE rp.invoice_amount END as invoice_paid,
              COALESCE(rp.debt_amount, 0) as debt_paid,
              CASE WHEN rp.debt_amount IS NULL THEN 0
                   ELSE rp.amount - rp.invoice_amount - rp.debt_amount END as install_paid
       FROM receipt_payments rp
       JOIN subscribers s ON rp.subscriber_id = s.id
       LEFT JOIN invoices i ON rp.invoice_id = i.id
       LEFT JOIN readings r ON i.reading_id = r.id
       WHERE rp.collector_id = ?
         AND ((r.month = ? AND r.year = ?) OR (rp.paid_at >= ? AND rp.paid_at < ?))
         ${zoneScoped}
       ORDER BY rp.paid_at DESC, rp.id DESC`,
      [id, queryMonth, queryYear, collectionWindow.start, collectionWindow.end, ...zoneScopedParams]
    );

    const monthCollected = receipts.reduce((sum, r) => sum + toNum(r.amount), 0);

    // What the collector actually took this month, which is what their own screen reports as
    // collected. Split out because only some of it belongs to this month's billing.
    const invoiceCollected = receipts
      .filter(r => r.source !== 'debt')
      .reduce((sum, r) => sum + toNum(r.amount), 0);
    const debtCollected = monthCollected - invoiceCollected;

    const monthInvoices = db.get(
      `SELECT COALESCE(SUM(i.total + COALESCE(i.carried_amount, 0)), 0) as total
       FROM invoices i JOIN readings r ON i.reading_id = r.id
       JOIN subscribers s ON i.subscriber_id = s.id
       WHERE r.collector_id = ? AND r.month = ? AND r.year = ? AND i.superseded_by IS NULL
       ${zoneScoped}`,
      [id, queryMonth, queryYear, ...zoneScopedParams]
    );

    const debtTotal = db.get(
      `SELECT COALESCE(SUM(d.amount), 0) as total
       FROM debts d
       JOIN subscribers s ON d.subscriber_id = s.id
       WHERE s.zone = ? AND d.settled = 0`,
      [scopeZone]
    ).total;

    // Balance: opening balance + money this account collected (all time) - money settled by admin
    // COALESCE via a LEFT JOIN: db.get() returns undefined when the collector has no
    // collector_balances row yet, which used to throw and 500 the whole stats call. Only
    // collectors who had already been given an opening balance ever worked.
    const openingBalance = toNum(db.get(
      `SELECT COALESCE(cb.opening_balance, 0) as opening_balance
       FROM users u LEFT JOIN collector_balances cb ON cb.collector_id = u.id
       WHERE u.id = ?`, [id]).opening_balance);
    const collectedTotal = toNum(db.get(
      'SELECT COALESCE(SUM(amount), 0) as total FROM receipt_payments WHERE collector_id = ?',
      [id]
    ).total);
    const receivedTotal = toNum(db.get('SELECT COALESCE(SUM(amount), 0) as total FROM collector_settlements WHERE collector_id = ?', [id]).total);
    const balance = openingBalance + collectedTotal - receivedTotal;

    // The account list the two collector screens show under "المشتركون الذين جبى منهم هذا الشهر".
    // Both screens read a `subscribers` key that was never returned, so the section was always
    // empty. It is built from the same receipts the balance is built from, one row per account,
    // so the list and the money can never disagree.
    const bySubscriber = new Map();
    for (const r of receipts) {
      const key = r.subscriber_id ?? r.subscriber_name;
      const prior = bySubscriber.get(key);
      if (prior) {
        prior.amount_paid += toNum(r.amount);
        continue;
      }
      bySubscriber.set(key, {
        id: r.subscriber_id,
        name: r.subscriber_name,
        meter_number: r.meter_number,
        amount_due: toNum(r.amount_due),
        amount_paid: toNum(r.amount),
        status: r.status,
        reading_date: r.reading_date,
      });
    }
    const subscribers = [...bySubscriber.values()];

    res.json({
      collector,
      subscriberCount: zoneCount,
      readingCount: receipts.length,
      monthTotal: monthInvoices.total, monthCollected,
      // Only invoice money may be set against this month's billing. Letting a debt payment count
      // here drove this figure negative -- a collector who cleared an old debt then appeared to
      // have over-collected this month's bills, which is not what happened and reads as an error.
      monthRemaining: Math.max(0, monthInvoices.total - invoiceCollected),
      settledDebtIncome: debtCollected, debtTotal,
      openingBalance, collectedTotal, receivedTotal, balance,
      receipts, subscribers
    });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.put('/collectors/:id/opening-balance', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const { id } = req.params;
    const amount = Number(req.body.opening_balance);
    if (isNaN(amount) || amount < 0) return res.status(400).json({ error: 'المبلغ غير صالح' });
    const exists = db.get('SELECT collector_id FROM collector_balances WHERE collector_id = ?', [id]);
    if (exists) {
      db.run('UPDATE collector_balances SET opening_balance = ?, updated_at = datetime(\'now\',\'localtime\') WHERE collector_id = ?', [amount, id]);
    } else {
      db.insert('INSERT INTO collector_balances (collector_id, opening_balance) VALUES (?, ?)', [id, amount]);
    }
    res.json({ message: 'تم تحديث الرصيد الافتتاحي', opening_balance: amount });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/collectors/:id/receive', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const { id } = req.params;
    const amount = Number(req.body.amount);
    if (isNaN(amount) || amount <= 0) return res.status(400).json({ error: 'المبلغ غير صالح' });
    const note = (req.body.note || '').toString().trim();
    const settlementId = db.insert("INSERT INTO collector_settlements (collector_id, amount, note, received_at) VALUES (?, ?, ?, datetime('now','+3 hours'))", [id, amount, note]);
    // The id comes back so the screen can offer "تراجع" straight away: a تسوية is almost always
    // discovered as a mistake within seconds, while the admin is still looking at it.
    res.json({ message: 'تم استلام المبلغ', amount, id: settlementId });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

// Settlement history, so the admin can audit every تسوية for any account.
router.get('/collectors/:id/settlements', auth, adminOnly, (req, res) => {
  try {
    const rows = getDb().all(
      `SELECT cs.id, cs.amount, cs.note, cs.received_at, cs.created_at, u.name as collector_name
       FROM collector_settlements cs
       LEFT JOIN users u ON cs.collector_id = u.id
       WHERE cs.collector_id = ?
       ORDER BY cs.id DESC`,
      [req.params.id]
    );
    res.json(rows);
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

// Reverses a mistaken تسوية. Removing the last row restores the balance automatically.
router.delete('/collectors/:id/settlements/:settlementId', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const row = db.get('SELECT id FROM collector_settlements WHERE id = ? AND collector_id = ?',
      [req.params.settlementId, req.params.id]);
    if (!row) return res.status(404).json({ error: 'التسوية غير موجودة' });
    db.run('DELETE FROM collector_settlements WHERE id = ?', [req.params.settlementId]);
    res.json({ success: true });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

// Every receipt closed by an account, with full detail (used by the collectors screen).
router.get('/collectors/:id/receipts', auth, (req, res) => {
  try {
    const { month, year } = req.query;
    const params = [req.params.id];
    let where = 'WHERE rp.collector_id = ?';
    if (month && year) {
      where += ` AND (strftime('%m', rp.paid_at) = ? OR (r.month = ? AND r.year = ?))`;
      params.push(String(month).padStart(2, '0'), parseInt(month, 10), parseInt(year, 10));
    }
    const rows = getDb().all(
      `SELECT rp.id, rp.amount, rp.source, rp.note, rp.paid_at,
              s.name as subscriber_name, s.meter_number, s.zone,
              r.month, r.year, r.date as reading_date,
              i.invoice_number, i.total as amount_due, i.paid as amount_paid, i.status
       FROM receipt_payments rp
       JOIN subscribers s ON rp.subscriber_id = s.id
       LEFT JOIN invoices i ON rp.invoice_id = i.id
       LEFT JOIN readings r ON i.reading_id = r.id
       ${where}
       ORDER BY rp.paid_at DESC, rp.id DESC`,
      params
    );
    res.json(rows);
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/users', auth, adminOnly, (req, res) => {
  try {
    res.json(getDb().all('SELECT id, name, phone, role, zone FROM users'));
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/users', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const { name, phone, password, role, zone, neighborhood } = req.body;
    if (!name || !phone || !password || !role) return res.status(400).json({ error: 'جميع الحقول مطلوبة' });
    let zoneId = null;
    if (zone) {
      const z = db.get('SELECT id FROM zones WHERE name = ?', [zone]);
      if (z) zoneId = z.id;
    }
    const id = db.insert('INSERT INTO users (name, phone, password, role, zone, zone_id, neighborhood) VALUES (?, ?, ?, ?, ?, ?, ?)', [name, phone, hashPassword(password), role, zone || null, zoneId, neighborhood || '']);
    res.json({ id, name, phone, role, zone });
  } catch (e) {
    if (e.message && e.message.includes('UNIQUE')) return res.status(400).json({ error: 'رقم الهاتف موجود مسبقاً' });
    res.status(500).json({ error: 'خطأ في إنشاء المستخدم' });
  }
});

router.put('/users/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const { id } = req.params;
    const { name, phone, password, role, zone, neighborhood } = req.body;
    let zoneId = null;
    if (zone) {
      const z = db.get('SELECT id FROM zones WHERE name = ?', [zone]);
      if (z) zoneId = z.id;
    }
    if (password) {
      db.run('UPDATE users SET name = ?, phone = ?, password = ?, role = ?, zone = ?, zone_id = ?, neighborhood = ? WHERE id = ?', [name, phone, hashPassword(password), role, zone || null, zoneId, neighborhood || '', id]);
    } else {
      db.run('UPDATE users SET name = ?, phone = ?, role = ?, zone = ?, zone_id = ?, neighborhood = ? WHERE id = ?', [name, phone, role, zone || null, zoneId, neighborhood || '', id]);
    }
    res.json({ message: 'تم التحديث' });
  } catch (e) {
    if (e.message && e.message.includes('UNIQUE')) return res.status(400).json({ error: 'رقم الهاتف موجود مسبقاً' });
    res.status(500).json({ error: 'خطأ في التحديث' });
  }
});

router.delete('/users/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const id = req.params.id;
    const now = new Date();
    const utc = now.getTime() + now.getTimezoneOffset() * 60000;
    const ln = new Date(utc + 3 * 3600000);
    const cm = ln.getMonth() + 1;
    const cy = ln.getFullYear();
    const hasInvoice = db.get(
      'SELECT COUNT(*) as count FROM invoices i JOIN readings r ON i.reading_id = r.id WHERE r.collector_id = ? AND r.month = ? AND r.year = ?',
      [id, cm, cy]
    );
    if (hasInvoice.count > 0) {
      return res.status(400).json({ error: 'لا يمكن حذف جابي له فواتير هذا الشهر' });
    }
    db.run('DELETE FROM users WHERE id = ?', [id]);
    res.json({ message: 'تم الحذف' });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

module.exports = router;
