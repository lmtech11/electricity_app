const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');
const { replayOf, rememberOp } = require('../lib/idempotency');
const { normalizeDate, isBadDateInput } = require('../utils/date');

const router = express.Router();

function getZoneId(db, zoneName) {
  const zone = db.get('SELECT id FROM zones WHERE name = ?', [zoneName]);
  return zone ? zone.id : null;
}

function startDateOf(sub) {
  const raw = sub && sub.start_date;
  if (!raw) return null;
  const d = new Date(String(raw).replace(/-/g, '/'));
  return isNaN(d.getTime()) ? null : d;
}

// Latest recorded counter reading for an annual subscriber, or null.
function lastReadingOf(db, sub) {
  return db.get(
    'SELECT * FROM annual_subscriber_readings WHERE subscriber_id = ? ORDER BY id DESC LIMIT 1',
    [sub.id]
  );
}

// A new counter can be recorded once 12 months have passed since the previous reading
// (or since the admin-set start_date when no reading exists yet).
function readGate(sub, last) {
  const start = startDateOf(sub);
  const now = new Date();
  let nextAt;
  if (last && last.reading_date) {
    const d = new Date(String(last.reading_date).replace(/-/g, '/'));
    nextAt = isNaN(d.getTime()) ? null : new Date(d.getFullYear() + 1, d.getMonth(), d.getDate());
  } else if (start) {
    nextAt = new Date(start.getFullYear() + 1, start.getMonth(), start.getDate());
  } else {
    return { canRead: true, nextReadAt: null, lastCounter: null };
  }
  if (!nextAt) return { canRead: true, nextReadAt: null, lastCounter: last ? last.counter : null };
  return {
    canRead: now >= nextAt,
    nextReadAt: nextAt.toISOString().slice(0, 10),
    lastCounter: last ? last.counter : (sub.current_counter != null ? sub.current_counter : null),
  };
}

// List annual subscribers for zone (optionally scoped to neighborhood)
router.get('/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zoneId = getZoneId(db, req.params.zone);
    if (!zoneId) return res.status(404).json({ error: 'المنطقة غير موجودة' });
    const year = new Date().getFullYear();
    let where = 's.zone_id = ? AND s.is_active = 1';
    const params = [zoneId];
    const { neighborhood } = req.query;
    if (neighborhood) {
      const hoods = neighborhood.split(',').map(h => h.trim()).filter(Boolean);
      if (hoods.length > 0) {
        const col = "CASE WHEN instr(coalesce(s.neighborhood, ''), '/') > 0 THEN substr(coalesce(s.neighborhood, ''), 1, instr(coalesce(s.neighborhood, ''), '/') - 1) ELSE coalesce(s.neighborhood, '') END";
        const clause = hoods.length === 1 ? ` AND ${col} = ?` : ` AND ${col} IN (${hoods.map(() => '?').join(',')})`;
        where += clause;
        params.push(...hoods);
      }
    }
    const subs = db.all(
      `SELECT s.*,
        (SELECT COALESCE(SUM(amount_paid), 0) FROM annual_subscriber_payments WHERE subscriber_id = s.id AND year = ?) as year_paid,
        (SELECT COUNT(*) FROM annual_subscriber_payments WHERE subscriber_id = s.id AND year = ?) as payments_count,
        (SELECT amount_paid FROM annual_subscriber_payments WHERE subscriber_id = s.id AND year = ? ORDER BY payment_date DESC LIMIT 1) as last_payment_amount,
        (SELECT payment_date FROM annual_subscriber_payments WHERE subscriber_id = s.id AND year = ? ORDER BY payment_date DESC LIMIT 1) as last_payment_date,
        (SELECT year FROM annual_subscriber_payments WHERE subscriber_id = s.id ORDER BY year DESC LIMIT 1) as last_payment_year
       FROM annual_subscribers s WHERE ${where} ORDER BY s.name`,
      [year, year, year, year, ...params]
    );
    res.json(subs.map((s) => Object.assign(s, readGate(s, lastReadingOf(db, s)))));
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Add annual subscriber
router.post('/:zone', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const zoneId = getZoneId(db, req.params.zone);
    if (!zoneId) return res.status(404).json({ error: 'المنطقة غير موجودة' });
    const { name, phone, address, neighborhood, ampere, yearly_amount, start_date, monthly_rate, past_counter, current_counter } = req.body;
    if (!name || yearly_amount === undefined) {
      return res.status(400).json({ error: 'الاسم والمبلغ السنوي مطلوبان' });
    }
    const id = db.insert(
      'INSERT INTO annual_subscribers (zone_id, name, phone, address, neighborhood, ampere, yearly_amount, start_date, monthly_rate, past_counter, current_counter) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [zoneId, name, phone || null, address || null, neighborhood || null, ampere || null, parseFloat(yearly_amount),
       start_date || null, monthly_rate !== undefined ? parseFloat(monthly_rate) : null,
       past_counter !== undefined ? parseFloat(past_counter) : null, current_counter !== undefined ? parseFloat(current_counter) : null]
    );
    res.json({ id });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Edit annual subscriber
router.put('/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const { name, phone, address, neighborhood, ampere, yearly_amount, start_date, monthly_rate, past_counter, current_counter, is_active } = req.body;
    db.run(
      `UPDATE annual_subscribers SET name = COALESCE(?, name), phone = COALESCE(?, phone), address = COALESCE(?, address),
       neighborhood = COALESCE(?, neighborhood), ampere = COALESCE(?, ampere), yearly_amount = COALESCE(?, yearly_amount),
       start_date = COALESCE(?, start_date), monthly_rate = COALESCE(?, monthly_rate),
       past_counter = COALESCE(?, past_counter), current_counter = COALESCE(?, current_counter),
       is_active = COALESCE(?, is_active) WHERE id = ?`,
      [name || null, phone || null, address || null, neighborhood || null, ampere || null,
       yearly_amount !== undefined ? parseFloat(yearly_amount) : null,
       start_date || null,
       monthly_rate !== undefined ? parseFloat(monthly_rate) : null,
       past_counter !== undefined ? parseFloat(past_counter) : null,
       current_counter !== undefined ? parseFloat(current_counter) : null,
       is_active !== undefined ? (is_active ? 1 : 0) : null, req.params.id]
    );
    res.json({ success: true });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Delete annual subscriber
router.delete('/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    db.run('DELETE FROM annual_subscribers WHERE id = ?', [req.params.id]);
    db.run('DELETE FROM annual_subscriber_payments WHERE subscriber_id = ?', [req.params.id]);
    res.json({ success: true });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Record payment (admin)
router.post('/:id/pay', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const { amount_paid, payment_date, year, notes } = req.body;
    if (amount_paid === undefined || !year) {
      return res.status(400).json({ error: 'المبلغ والسنة مطلوبان' });
    }
    const paidOn = normalizeDate(payment_date);
    if (isBadDateInput(payment_date, paidOn)) return res.status(400).json({ error: 'تاريخ الدفع غير صالح' });
    const id = db.insert(
      'INSERT INTO annual_subscriber_payments (subscriber_id, amount_paid, payment_date, year, notes) VALUES (?, ?, ?, ?, ?)',
      [req.params.id, parseFloat(amount_paid), paidOn, parseInt(year), notes || null]
    );
    res.json({ id });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Record payment by collector from the field (any authenticated user)
router.post('/:id/collect', auth, (req, res) => {
  try {
    const db = getDb();
    const { amount_paid, payment_date, year, notes, client_op_id } = req.body;
    if (amount_paid === undefined || !year) {
      return res.status(400).json({ error: 'المبلغ والسنة مطلوبان' });
    }
    const paidOn = normalizeDate(payment_date);
    if (isBadDateInput(payment_date, paidOn)) return res.status(400).json({ error: 'تاريخ الدفع غير صالح' });
    const priorCollect = replayOf(client_op_id);
    if (priorCollect) return res.json({ ...priorCollect, already_exists: true });
    const sub = db.get('SELECT * FROM annual_subscribers WHERE id = ?', [req.params.id]);
    if (!sub) return res.status(404).json({ error: 'المشترك غير موجود' });
    const id = db.insert(
      'INSERT INTO annual_subscriber_payments (subscriber_id, amount_paid, payment_date, year, notes, collector_id) VALUES (?, ?, ?, ?, ?, ?)',
      [req.params.id, parseFloat(amount_paid), paidOn, parseInt(year), notes || null, req.user.id]
    );
    const result = { id, collector_id: req.user.id };
    rememberOp(client_op_id, 'annual_collect', req.user.id, result);
    res.json(result);
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Record a new counter reading for an annual subscriber (collector).
// Allowed only once 12 months have passed since the previous reading / start_date.
router.post('/:id/read', auth, (req, res) => {
  try {
    const db = getDb();
    const sub = db.get('SELECT * FROM annual_subscribers WHERE id = ?', [req.params.id]);
    if (!sub) return res.status(404).json({ error: 'المشترك غير موجود' });
    const clientOpId = req.body.client_op_id;
    if (clientOpId) {
      const priorRead = db.get('SELECT * FROM annual_subscriber_readings WHERE client_op_id = ?', [clientOpId]);
      if (priorRead) return res.json({ ...priorRead, already_exists: true });
    }
    const counter = parseFloat(req.body.counter);
    if (isNaN(counter) || counter < 0) {
      return res.status(400).json({ error: 'قيمة العداد مطلوبة' });
    }
    const last = lastReadingOf(db, sub);
    const gate = readGate(sub, last);
    if (!gate.canRead) {
      return res.status(400).json({ error: 'يمكن تسجيل قراءة العداد بعد ' + gate.nextReadAt });
    }
    const prev = gate.lastCounter != null ? parseFloat(gate.lastCounter) : null;
    if (prev != null && counter < prev) {
      return res.status(400).json({ error: 'القراءة الجديدة لا يمكن أن تكون أقل من السابقة (' + prev + ')' });
    }
    const now = new Date();
    const date = now.toISOString().slice(0, 10);
    const id = db.insert(
      'INSERT INTO annual_subscriber_readings (subscriber_id, counter, reading_date, year, collector_id, notes, client_op_id) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [req.params.id, counter, date, now.getFullYear(), req.user.id, req.body.notes || null, clientOpId || null]
    );
    db.run('UPDATE annual_subscribers SET current_counter = ?, past_counter = ? WHERE id = ?',
      [counter, prev != null ? prev : counter, req.params.id]);
    res.json({ id, counter, reading_date: date });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Counter reading history for an annual subscriber
router.get('/:id/readings', auth, (req, res) => {
  try {
    const db = getDb();
    const rows = db.all(
      'SELECT r.*, u.name as collector_name FROM annual_subscriber_readings r LEFT JOIN users u ON u.id = r.collector_id WHERE r.subscriber_id = ? ORDER BY r.id DESC',
      [req.params.id]
    );
    res.json(rows);
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Payment history
router.get('/:id/history', auth, (req, res) => {
  try {
    const db = getDb();
    const history = db.all(
      'SELECT * FROM annual_subscriber_payments WHERE subscriber_id = ? ORDER BY year DESC, payment_date DESC',
      [req.params.id]
    );
    res.json(history);
  } catch (err) { res.status(500).json({ error: err.message }); }
});

module.exports = router;
