const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');
const { normalizeReadingDate, readDayNumber, isReadingDayAllowed, readingWindowDays, READING_WINDOW_START, READING_WINDOW_END } = require('../utils/date');
const { findPricing } = require('../lib/pricing');
const { round2, asStored } = require('../utils/money');
const multer = require('multer');
const path = require('path');

const storage = multer.diskStorage({
  destination: path.join(__dirname, '..', '..', 'uploads'),
  filename: (req, file, cb) => { cb(null, `reading_${Date.now()}_${file.originalname}`); }
});
const upload = multer({ storage });

const router = express.Router();

router.get('/subscriber/:id', auth, (req, res) => {
  try {
    const db = getDb();
    res.json(db.all('SELECT r.*, u.name as collector_name FROM readings r LEFT JOIN users u ON r.collector_id = u.id WHERE r.subscriber_id = ? ORDER BY r.id DESC', [req.params.id]));
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/', auth, upload.single('photo'), (req, res) => {
  try {
    const db = getDb();
    const { subscriber_id, old_reading, new_reading, month, year, date, client_op_id } = req.body;
    if (!subscriber_id || old_reading === undefined || new_reading === undefined || !month || !year) {
      return res.status(400).json({ error: 'جميع الحقول مطلوبة' });
    }
    if (Number(new_reading) < Number(old_reading)) {
      return res.status(400).json({ error: 'القراءة الجديدة لا يمكن أن تكون أقل من القديمة' });
    }
    // Business rule: a meter may only be read between day 25 and day 30 of the month.
    // An explicitly submitted day outside that window is refused so the collector is told why,
    // instead of having the reading silently re-dated. An absent date still falls back to the
    // window below, which keeps older collector builds syncing.
    const claimedDay = readDayNumber(date);
    if (claimedDay !== null && !isReadingDayAllowed(year, month, claimedDay)) {
      return res.status(400).json({
        error: `لا يمكن أخذ القراءة إلا بين ${READING_WINDOW_START} و${READING_WINDOW_END} من الشهر`,
        allowed_days: readingWindowDays(Number(year), Number(month)),
      });
    }
    // The stored date is always YYYY-MM-DD inside the reading month window.
    const readingDate = normalizeReadingDate(date, month, year);
    const sub = db.get('SELECT * FROM subscribers WHERE id = ?', [subscriber_id]);
    if (!sub) return res.status(404).json({ error: 'المشترك غير موجود' });

    // Offline replay de-duplication: the same queued op is never counted twice.
    if (client_op_id) {
      const prior = db.get('SELECT * FROM readings WHERE client_op_id = ?', [client_op_id]);
      if (prior) return res.json({ ...prior, already_exists: true });
    }

    const dup = db.get('SELECT * FROM readings WHERE subscriber_id = ? AND month = ? AND year = ?', [subscriber_id, month, year]);
    if (dup) {
      // Admin override: allow re-entering a reading for the same subscriber+month even when the
      // collector already recorded one. The stored reading is replaced (keeping the correct prior
      // period old_reading) and the linked invoice amount is recomputed.
      if (req.user.role !== 'admin') {
        // A queued offline op that lost the race was already applied by someone else.
        return res.status(200).json({ ...dup, already_exists: true });
      }
      const newReading = Number(new_reading);
      if (isNaN(newReading) || newReading < Number(dup.old_reading)) {
        return res.status(400).json({ error: 'القراءة الجديدة لا يمكن أن تكون أقل من القديمة' });
      }
      const consumption = newReading - Number(dup.old_reading);
      const amountDue = computeAmount(db, sub, consumption);
      const photoUri = req.file ? `/uploads/${req.file.filename}` : dup.photo_uri;
      db.run('UPDATE readings SET new_reading = ?, consumption = ?, amount_due = ?, date = ?, photo_uri = ? WHERE id = ?',
        [newReading, consumption, amountDue, readingDate || dup.date, photoUri, dup.id]);
      refreshInvoice(db, dup.id, amountDue);
      return res.json(db.get('SELECT * FROM readings WHERE id = ?', [dup.id]));
    }

    const consumption = Number(new_reading) - Number(old_reading);
    const amount_due = computeAmount(db, sub, consumption);
    const photoUri = req.file ? `/uploads/${req.file.filename}` : null;

    const id = db.insert(
      'INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date, photo_uri, client_op_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [subscriber_id, req.user.id, old_reading, new_reading, consumption, amount_due, month, year, readingDate, photoUri, client_op_id || null]
    );

    res.json(db.get('SELECT * FROM readings WHERE id = ?', [id]));
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

// Admin-only counter correction (تصحيح العداد). Recomputes consumption, amount_due and
// reconciles the linked invoice AND any debt row so the ledger never drifts.
router.put('/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const reading = db.get('SELECT * FROM readings WHERE id = ?', [req.params.id]);
    if (!reading) return res.status(404).json({ error: 'القراءة غير موجودة' });

    const newReading = Number(req.body.new_reading);
    if (isNaN(newReading)) return res.status(400).json({ error: 'قراءة غير صالحة' });
    if (newReading < 0) return res.status(400).json({ error: 'القراءة لا يمكن أن تكون سالبة' });

    // "العداد الحالي قبل القراءة" is optional: when supplied the admin is also correcting the
    // starting counter for this period, otherwise it keeps the stored value.
    const prevOldStored = toNum0(reading.old_reading);
    const hasOldOverride = req.body.old_reading !== undefined && req.body.old_reading !== null
      && req.body.old_reading !== '';
    const oldReading = hasOldOverride ? Number(req.body.old_reading) : prevOldStored;
    if (isNaN(oldReading)) return res.status(400).json({ error: 'العداد الحالي قبل القراءة غير صالح' });
    if (oldReading < 0) return res.status(400).json({ error: 'العداد الحالي قبل القراءة لا يمكن أن يكون سالباً' });
    if (newReading < oldReading) {
      return res.status(400).json({ error: 'القراءة الجديدة لا يمكن أن تكون أقل من العداد الحالي قبل القراءة' });
    }
    const oldCounterChanged = hasOldOverride && toNum0(oldReading) !== prevOldStored;

    const sub = db.get('SELECT * FROM subscribers WHERE id = ?', [reading.subscriber_id]);
    if (!sub) return res.status(404).json({ error: 'المشترك غير موجود' });

    // Backward cascade: readings are a chain, so the previous period's new_reading must equal the
    // corrected starting counter. Refuse rather than create a negative month for the subscriber.
    let prev = null;
    if (oldCounterChanged) {
      prev = db.get(
        `SELECT * FROM readings WHERE subscriber_id = ? AND (year < ? OR (year = ? AND month < ?))
         ORDER BY year DESC, month DESC LIMIT 1`,
        [reading.subscriber_id, reading.year, reading.year, reading.month]
      );
      if (prev && Number(prev.old_reading) > oldReading) {
        return res.status(409).json({
          error: 'لا يمكن التصحيح: العداد الحالي قبل القراءة أقل من قراءة الشهر السابق',
          conflicting_reading_id: prev.id,
          conflicting_period: `${prev.month}/${prev.year}`,
        });
      }
      if (prev && Number(prev.new_reading) === oldReading) prev = null; // already in sync
    }

    // A correction must not make a later month's reading inconsistent: the old_reading of the
    // next month is the new_reading we are changing, so chain forward and recompute each.
    const later = db.all(
      'SELECT * FROM readings WHERE subscriber_id = ? AND (year > ? OR (year = ? AND month > ?)) ORDER BY year ASC, month ASC',
      [reading.subscriber_id, reading.year, reading.year, reading.month]
    );

    // Refuse rather than silently create a negative consumption in a later month: the first
    // following reading must still be greater than or equal to the corrected value.
    let carryCheck = newReading;
    for (const r of later) {
      if (Number(r.new_reading) < carryCheck) {
        return res.status(409).json({
          error: 'لا يمكن التصحيح: القراءة التالية لهذا المشترك أقل من القراءة الجديدة المطلوبة',
          conflicting_reading_id: r.id,
          conflicting_period: `${r.month}/${r.year}`,
        });
      }
      carryCheck = Number(r.new_reading);
    }

    const oldConsumption = toNum0(reading.consumption);
    const consumption = toNum0(newReading - oldReading);
    const amountDue = computeAmount(db, sub, consumption);

    // Cascade backward first so the previous month is consistent before this period is written.
    let prevAdjusted = false;
    if (prev) {
      const prevConsumption = toNum0(oldReading - Number(prev.old_reading));
      const prevAmount = computeAmount(db, sub, prevConsumption);
      db.run('UPDATE readings SET new_reading = ?, consumption = ?, amount_due = ? WHERE id = ?',
        [oldReading, prevConsumption, prevAmount, prev.id]);
      prevAdjusted = !!refreshInvoice(db, prev.id, prevAmount);
      syncDebt(db, prev.subscriber_id, prev.month, prev.year);
    }

    db.run('UPDATE readings SET old_reading = ?, new_reading = ?, consumption = ?, amount_due = ? WHERE id = ?',
      [oldReading, newReading, consumption, amountDue, reading.id]);

    const invoiceAdjusted = refreshInvoice(db, reading.id, amountDue);
    syncDebt(db, reading.subscriber_id, reading.month, reading.year);

    // Chain forward: each later reading's old_reading follows the previous new_reading.
    let carry = newReading;
    for (const r of later) {
      const newConsumption = toNum0(Number(r.new_reading) - carry);
      const rAmount = computeAmount(db, sub, newConsumption);
      db.run('UPDATE readings SET old_reading = ?, consumption = ?, amount_due = ? WHERE id = ?',
        [carry, newConsumption, rAmount, r.id]);
      refreshInvoice(db, r.id, rAmount);
      syncDebt(db, r.subscriber_id, r.month, r.year);
      carry = Number(r.new_reading);
    }

    db.insert(`INSERT INTO reading_corrections
        (reading_id, subscriber_id, old_reading, new_reading, old_consumption, new_consumption, reason, corrected_by, corrected_by_name, invoice_adjusted, was_old_reading, now_old_reading)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      [reading.id, reading.subscriber_id, toNum0(reading.new_reading), newReading, oldConsumption,
        consumption, req.body.reason || null, req.user.id, req.user.name || null,
        invoiceAdjusted ? 1 : 0, prevOldStored, oldReading]);

    res.json({
      reading: db.get('SELECT * FROM readings WHERE id = ?', [reading.id]),
      previous_reading: prev ? db.get('SELECT * FROM readings WHERE id = ?', [prev.id]) : null,
      invoice_adjusted: !!invoiceAdjusted,
      previous_invoice_adjusted: prevAdjusted,
      old_reading_changed: oldCounterChanged,
      cascaded_readings: later.length,
    });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

// Keep the debt row for a period consistent with the corrected invoice remaining balance.
function syncDebt(db, subscriberId, month, year) {
  const invoice = db.get(
    `SELECT i.id, i.total, i.paid FROM invoices i JOIN readings r ON i.reading_id = r.id
     WHERE i.subscriber_id = ? AND r.month = ? AND r.year = ? AND i.is_special = 0
     ORDER BY i.id DESC LIMIT 1`,
    [subscriberId, month, year]
  );
  if (!invoice) return;
  // The remainder belongs to the bill it came from. It used to be matched by month/year only, so once
  // the bill's own debt row had been settled the correction inserted a second standalone row for the
  // same money and the card showed it twice: once as the bill's المتبقي and again as دين سابق.
  const remaining = round2(Math.max(0, toNum0(invoice.total) - toNum0(invoice.paid)));
  const own = db.get(
    'SELECT id FROM debts WHERE subscriber_id = ? AND invoice_id = ? AND settled = 0',
    [subscriberId, invoice.id]
  );
  if (remaining > 0) {
    if (own) db.run('UPDATE debts SET amount = ? WHERE id = ?', [asStored(remaining), own.id]);
    else db.run('INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, invoice_id) VALUES (?, ?, 0, ?, ?, ?)', [subscriberId, asStored(remaining), month, year, invoice.id]);
  } else if (own) {
    db.run('UPDATE debts SET settled = 1 WHERE id = ?', [own.id]);
  }
}

// Correction history for a reading / subscriber
router.get('/corrections/:id', auth, (req, res) => {
  try {
    const db = getDb();
    res.json(db.all('SELECT * FROM reading_corrections WHERE reading_id = ? ORDER BY id DESC', [req.params.id]));
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

function computeAmount(db, sub, consumption) {
  function ampToStr(v) {
    if (typeof v === 'number') return Math.round(v) + 'A';
    if (typeof v === 'string' && v.trim()) return v.trim();
    return '0A';
  }
  const ampereLabel = ampToStr(sub.ampere);
  const pricingZone = sub.zone === 'barouk' ? 'الباروك' : sub.zone === 'baissour' ? 'بيصور' : sub.zone;
  const pricing = findPricing(db, pricingZone, ampereLabel);
  if (pricing) {
    if (pricing.kwh_rate > 0 && pricing.monthly_rate > 0) return pricing.monthly_rate + (consumption * pricing.kwh_rate);
    if (pricing.kwh_rate > 0) return consumption * pricing.kwh_rate;
    return pricing.monthly_rate;
  }
  return consumption * toNum0(sub.monthly_rate);
}

function refreshInvoice(db, readingId, amountDue) {
  const invoice = db.get('SELECT id, paid, carried_amount FROM invoices WHERE reading_id = ?', [readingId]);
  if (!invoice) return false;
  const discount = toNum0(db.get('SELECT COALESCE(SUM(amount), 0) as d FROM discounts WHERE invoice_id = ?', [invoice.id]).d);
  // Money already moved to the client's debts is still owed there, so it stays off the bill. Only a
  // correction that raises the bill leaves something new on it.
  const carried = toNum0(invoice.carried_amount);
  const total = carried > 0
    ? Math.max(toNum0(invoice.paid), amountDue - discount - carried)
    : Math.max(0, amountDue - discount);
  const newPaid = Math.min(toNum0(invoice.paid), total);
  const newRemaining = Math.max(0, total - newPaid);
  let status = 'debt';
  if (newRemaining <= 0) status = 'paid';
  else if (newPaid > 0) status = 'partial';
  db.run('UPDATE invoices SET total = ?, original_amount = ?, paid = ?, remaining = ?, status = ? WHERE id = ?',
    [total, amountDue, newPaid, newRemaining, status, invoice.id]);
  return true;
}

function toNum0(v) {
  if (v == null) return 0;
  if (typeof v === 'number') return v;
  const n = parseFloat(v);
  return isNaN(n) ? 0 : n;
}

module.exports = router;
