const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');

const router = express.Router();

function getZoneId(db, zoneName) {
  const zone = db.get('SELECT id FROM zones WHERE name = ?', [zoneName]);
  return zone ? zone.id : null;
}

// List annual subscribers for zone
router.get('/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zoneId = getZoneId(db, req.params.zone);
    if (!zoneId) return res.status(404).json({ error: 'المنطقة غير موجودة' });
    const subs = db.all(
      `SELECT s.*,
        (SELECT amount_paid FROM annual_subscriber_payments WHERE subscriber_id = s.id AND year = ? ORDER BY payment_date DESC LIMIT 1) as last_payment_amount,
        (SELECT payment_date FROM annual_subscriber_payments WHERE subscriber_id = s.id AND year = ? ORDER BY payment_date DESC LIMIT 1) as last_payment_date,
        (SELECT year FROM annual_subscriber_payments WHERE subscriber_id = s.id ORDER BY year DESC LIMIT 1) as last_payment_year
       FROM annual_subscribers s WHERE s.zone_id = ? AND s.is_active = 1 ORDER BY s.name`,
      [new Date().getFullYear(), new Date().getFullYear(), zoneId]
    );
    res.json(subs);
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Add annual subscriber
router.post('/:zone', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const zoneId = getZoneId(db, req.params.zone);
    if (!zoneId) return res.status(404).json({ error: 'المنطقة غير موجودة' });
    const { name, phone, address, neighborhood, ampere, yearly_amount } = req.body;
    if (!name || yearly_amount === undefined) {
      return res.status(400).json({ error: 'الاسم والمبلغ السنوي مطلوبان' });
    }
    const id = db.insert(
      'INSERT INTO annual_subscribers (zone_id, name, phone, address, neighborhood, ampere, yearly_amount) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [zoneId, name, phone || null, address || null, neighborhood || null, ampere || null, parseFloat(yearly_amount)]
    );
    res.json({ id });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Edit annual subscriber
router.put('/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const { name, phone, address, neighborhood, ampere, yearly_amount, is_active } = req.body;
    db.run(
      `UPDATE annual_subscribers SET name = COALESCE(?, name), phone = COALESCE(?, phone), address = COALESCE(?, address),
       neighborhood = COALESCE(?, neighborhood), ampere = COALESCE(?, ampere), yearly_amount = COALESCE(?, yearly_amount),
       is_active = COALESCE(?, is_active) WHERE id = ?`,
      [name || null, phone || null, address || null, neighborhood || null, ampere || null,
       yearly_amount !== undefined ? parseFloat(yearly_amount) : null,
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

// Record payment
router.post('/:id/pay', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const { amount_paid, payment_date, year, notes } = req.body;
    if (amount_paid === undefined || !year) {
      return res.status(400).json({ error: 'المبلغ والسنة مطلوبان' });
    }
    const id = db.insert(
      'INSERT INTO annual_subscriber_payments (subscriber_id, amount_paid, payment_date, year, notes) VALUES (?, ?, ?, ?, ?)',
      [req.params.id, parseFloat(amount_paid), payment_date || null, parseInt(year), notes || null]
    );
    res.json({ id });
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
