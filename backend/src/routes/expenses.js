const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');

const router = express.Router();

// Fuel entries
router.post('/fuel/:zone', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    const { liters, price_per_liter, date, notes } = req.body;
    if (liters === undefined || price_per_liter === undefined) {
      return res.status(400).json({ error: 'عدد اللترات وسعر الليتر مطلوبان' });
    }
    const totalCost = parseFloat(liters) * parseFloat(price_per_liter);
    const id = db.insert(
      'INSERT INTO fuel_entries (zone, liters, price_per_liter, total_cost, date, notes) VALUES (?, ?, ?, ?, ?, ?)',
      [zone, parseFloat(liters), parseFloat(price_per_liter), totalCost, date || null, notes || null]
    );
    res.json({ id, total_cost: totalCost });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.get('/fuel/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    const { month, year } = req.query;
    let sql = 'SELECT * FROM fuel_entries WHERE zone = ?';
    const params = [zone];
    if (month && year) {
      sql += ' AND strftime(\'%m\', date) = ? AND strftime(\'%Y\', date) = ?';
      params.push(month.padStart(2, '0'), year);
    }
    sql += ' ORDER BY date DESC';
    res.json(db.all(sql, params));
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.delete('/fuel/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    db.run('DELETE FROM fuel_entries WHERE id = ?', [req.params.id]);
    res.json({ success: true });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Oil changes
router.post('/oil/:zone', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    const { cost, date, notes } = req.body;
    if (cost === undefined) {
      return res.status(400).json({ error: 'التكلفة مطلوبة' });
    }
    const id = db.insert(
      'INSERT INTO oil_changes (zone, cost, date, notes) VALUES (?, ?, ?, ?)',
      [zone, parseFloat(cost), date || null, notes || null]
    );
    res.json({ id });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.get('/oil/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    const { month, year } = req.query;
    let sql = 'SELECT * FROM oil_changes WHERE zone = ?';
    const params = [zone];
    if (month && year) {
      sql += ' AND strftime(\'%m\', date) = ? AND strftime(\'%Y\', date) = ?';
      params.push(month.padStart(2, '0'), year);
    }
    sql += ' ORDER BY date DESC';
    res.json(db.all(sql, params));
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.delete('/oil/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    db.run('DELETE FROM oil_changes WHERE id = ?', [req.params.id]);
    res.json({ success: true });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Expense settings (fuel price per liter)
router.get('/settings/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    let setting = db.get('SELECT * FROM expense_settings WHERE zone = ?', [zone]);
    if (!setting) {
      db.run('INSERT INTO expense_settings (zone, fuel_price_per_liter) VALUES (?, 0)', [zone]);
      setting = db.get('SELECT * FROM expense_settings WHERE zone = ?', [zone]);
    }
    res.json(setting);
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.put('/settings/:zone', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    const { fuel_price_per_liter } = req.body;
    if (fuel_price_per_liter === undefined) {
      return res.status(400).json({ error: 'سعر الليتر مطلوب' });
    }
    db.run(
      'UPDATE expense_settings SET fuel_price_per_liter = ?, updated_at = datetime(\'now\',\'localtime\') WHERE zone = ?',
      [parseFloat(fuel_price_per_liter), zone]
    );
    res.json({ success: true, fuel_price_per_liter: parseFloat(fuel_price_per_liter) });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Monthly summary
router.get('/summary/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    const { month, year } = req.query;
    if (!month || !year) {
      return res.status(400).json({ error: 'الشهر والسنة مطلوبان' });
    }
    const m = month.padStart(2, '0');
    const y = year;
    const fuel = db.get(
      `SELECT COALESCE(SUM(total_cost), 0) as total FROM fuel_entries
       WHERE zone = ? AND strftime('%m', date) = ? AND strftime('%Y', date) = ?`,
      [zone, m, y]
    );
    const oil = db.get(
      `SELECT COALESCE(SUM(cost), 0) as total FROM oil_changes
       WHERE zone = ? AND strftime('%m', date) = ? AND strftime('%Y', date) = ?`,
      [zone, m, y]
    );
    res.json({
      total_fuel_cost: fuel.total,
      total_oil_cost: oil.total,
      total_expenses: fuel.total + oil.total,
    });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

module.exports = router;
