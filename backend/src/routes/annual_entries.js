const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');
const { normalizeDate, isBadDateInput } = require('../utils/date');

const router = express.Router();

function getZoneId(db, zoneName) {
  const zone = db.get('SELECT id FROM zones WHERE name = ?', [zoneName]);
  return zone ? zone.id : null;
}

// List entries for zone (optionally month/year, kind)
router.get('/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zoneId = getZoneId(db, req.params.zone);
    if (!zoneId) return res.status(404).json({ error: 'المنطقة غير موجودة' });
    const { month, year, kind } = req.query;
    let sql = 'SELECT * FROM annual_entries WHERE zone_id = ?';
    const params = [zoneId];
    if (month) { sql += ' AND month = ?'; params.push(parseInt(month, 10)); }
    if (year) { sql += ' AND year = ?'; params.push(parseInt(year, 10)); }
    if (kind) { sql += ' AND kind = ?'; params.push(kind); }
    sql += ' ORDER BY year DESC, month DESC, id DESC';
    res.json(db.all(sql, params));
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Add entry
router.post('/:zone', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const zoneId = getZoneId(db, req.params.zone);
    if (!zoneId) return res.status(404).json({ error: 'المنطقة غير موجودة' });
    const { kind, amount, month, year, notes, entry_date } = req.body;
    if (!kind || (kind !== 'income' && kind !== 'expense')) {
      return res.status(400).json({ error: 'نوع القيد يجب أن يكون income أو expense' });
    }
    if (amount === undefined || !month || !year) {
      return res.status(400).json({ error: 'المبلغ والشهر والسنة مطلوبون' });
    }
    const entryDate = normalizeDate(entry_date);
    if (isBadDateInput(entry_date, entryDate)) return res.status(400).json({ error: 'تاريخ القيد غير صالح' });
    const id = db.insert(
      'INSERT INTO annual_entries (zone_id, kind, amount, month, year, notes, entry_date) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [zoneId, kind, parseFloat(amount), parseInt(month, 10), parseInt(year, 10), notes || null, entryDate]
    );
    res.json({ id });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Edit entry
router.put('/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const { kind, amount, month, year, notes, entry_date } = req.body;
    const patchedDate = String(entry_date ?? '').trim() === '' ? null : normalizeDate(entry_date);
    if (isBadDateInput(entry_date, patchedDate)) return res.status(400).json({ error: 'تاريخ القيد غير صالح' });
    db.run(
      `UPDATE annual_entries SET kind = COALESCE(?, kind), amount = COALESCE(?, amount),
       month = COALESCE(?, month), year = COALESCE(?, year), notes = COALESCE(?, notes), entry_date = COALESCE(?, entry_date)
       WHERE id = ?`,
      [kind || null, amount !== undefined ? parseFloat(amount) : null,
       month !== undefined ? parseInt(month, 10) : null,
       year !== undefined ? parseInt(year, 10) : null,
       notes || null, patchedDate, req.params.id]
    );
    res.json({ success: true });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Delete entry
router.delete('/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    db.run('DELETE FROM annual_entries WHERE id = ?', [req.params.id]);
    res.json({ success: true });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

module.exports = router;