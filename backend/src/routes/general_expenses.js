const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');

const router = express.Router();

function getZoneId(db, zoneName) {
  const zone = db.get('SELECT id FROM zones WHERE name = ?', [zoneName]);
  return zone ? zone.id : null;
}

// Categories
router.get('/categories/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zoneId = getZoneId(db, req.params.zone);
    if (!zoneId) return res.status(404).json({ error: 'المنطقة غير موجودة' });
    res.json(db.all('SELECT * FROM general_expense_categories WHERE zone_id = ? ORDER BY id', [zoneId]));
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.post('/category/:zone', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const zoneId = getZoneId(db, req.params.zone);
    if (!zoneId) return res.status(404).json({ error: 'المنطقة غير موجودة' });
    const { name } = req.body;
    if (!name) return res.status(400).json({ error: 'اسم الفئة مطلوب' });
    const id = db.insert('INSERT INTO general_expense_categories (zone_id, name) VALUES (?, ?)', [zoneId, name]);
    res.json({ id, name });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.delete('/category/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    db.run('DELETE FROM general_expense_categories WHERE id = ?', [req.params.id]);
    db.run('DELETE FROM general_expenses WHERE category_id = ?', [req.params.id]);
    res.json({ success: true });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// General expenses
router.get('/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zoneId = getZoneId(db, req.params.zone);
    if (!zoneId) return res.status(404).json({ error: 'المنطقة غير موجودة' });
    const { month, year, category_id } = req.query;
    let sql = 'SELECT e.*, c.name as category_name FROM general_expenses e LEFT JOIN general_expense_categories c ON e.category_id = c.id WHERE e.zone_id = ?';
    const params = [zoneId];
    if (month && year) {
      sql += ' AND strftime(\'%m\', e.date) = ? AND strftime(\'%Y\', e.date) = ?';
      params.push(month.padStart(2, '0'), year);
    }
    if (category_id) {
      sql += ' AND e.category_id = ?';
      params.push(parseInt(category_id));
    }
    sql += ' ORDER BY e.date DESC';
    res.json(db.all(sql, params));
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.post('/:zone', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const zoneId = getZoneId(db, req.params.zone);
    if (!zoneId) return res.status(404).json({ error: 'المنطقة غير موجودة' });
    const { category_id, amount, date, notes } = req.body;
    if (!category_id || amount === undefined) {
      return res.status(400).json({ error: 'الفئة والمبلغ مطلوبان' });
    }
    const id = db.insert(
      'INSERT INTO general_expenses (category_id, zone_id, amount, date, notes) VALUES (?, ?, ?, ?, ?)',
      [category_id, zoneId, parseFloat(amount), date || null, notes || null]
    );
    res.json({ id });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.delete('/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    db.run('DELETE FROM general_expenses WHERE id = ?', [req.params.id]);
    res.json({ success: true });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

module.exports = router;
