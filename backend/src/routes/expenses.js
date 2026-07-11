const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');

const router = express.Router();

// Fuel entries
router.post('/fuel/:zone', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    const { liters, price_per_liter, date, notes, generator_id } = req.body;
    if (liters === undefined || price_per_liter === undefined) {
      return res.status(400).json({ error: 'عدد اللترات وسعر الليتر مطلوبان' });
    }
    const totalCost = parseFloat(liters) * parseFloat(price_per_liter);
    const id = db.insert(
      'INSERT INTO fuel_entries (zone, liters, price_per_liter, total_cost, date, notes, generator_id) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [zone, parseFloat(liters), parseFloat(price_per_liter), totalCost, date || null, notes || null, generator_id || null]
    );
    res.json({ id, total_cost: totalCost });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.get('/fuel/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    const { month, year, generator_id } = req.query;
    let sql = 'SELECT * FROM fuel_entries WHERE zone = ?';
    const params = [zone];
    if (month && year) {
      sql += ' AND strftime(\'%m\', date) = ? AND strftime(\'%Y\', date) = ?';
      params.push(month.padStart(2, '0'), year);
    }
    if (generator_id) {
      sql += ' AND generator_id = ?';
      params.push(parseInt(generator_id));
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
    const { cost, date, notes, generator_id, motor_number } = req.body;
    if (cost === undefined) {
      return res.status(400).json({ error: 'التكلفة مطلوبة' });
    }
    const id = db.insert(
      'INSERT INTO oil_changes (zone, cost, date, notes, generator_id, motor_number) VALUES (?, ?, ?, ?, ?, ?)',
      [zone, parseFloat(cost), date || null, notes || null, generator_id || null, motor_number || 1]
    );
    res.json({ id });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.get('/oil/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    const { month, year, generator_id, motor_number } = req.query;
    let sql = 'SELECT * FROM oil_changes WHERE zone = ?';
    const params = [zone];
    if (month && year) {
      sql += ' AND strftime(\'%m\', date) = ? AND strftime(\'%Y\', date) = ?';
      params.push(month.padStart(2, '0'), year);
    }
    if (generator_id) {
      sql += ' AND generator_id = ?';
      params.push(parseInt(generator_id));
    }
    if (motor_number) {
      sql += ' AND motor_number = ?';
      params.push(parseInt(motor_number));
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
    const zoneName = req.params.zone;
    const { month, year } = req.query;
    if (!month || !year) {
      return res.status(400).json({ error: 'الشهر والسنة مطلوبان' });
    }
    const m = month.padStart(2, '0');
    const y = year;

    const zone = db.get('SELECT id FROM zones WHERE name = ?', [zoneName]);
    if (!zone) return res.status(404).json({ error: 'المنطقة غير موجودة' });

    const generators = db.all('SELECT id, name FROM generators WHERE zone_id = ?', [zone.id]);

    let zoneTotal = 0;
    const genResults = generators.map(g => {
      const fuel = db.get(
        `SELECT COALESCE(SUM(total_cost), 0) as total FROM fuel_entries
         WHERE zone = ? AND generator_id = ? AND strftime('%m', date) = ? AND strftime('%Y', date) = ?`,
        [zoneName, g.id, m, y]
      );
      const oil = db.get(
        `SELECT COALESCE(SUM(cost), 0) as total FROM oil_changes
         WHERE zone = ? AND generator_id = ? AND strftime('%m', date) = ? AND strftime('%Y', date) = ?`,
        [zoneName, g.id, m, y]
      );
      const total = fuel.total + oil.total;
      zoneTotal += total;
      return {
        id: g.id,
        name: g.name,
        fuel_cost: fuel.total,
        oil_cost: oil.total,
        total: total
      };
    });

    res.json({
      generators: genResults,
      total_fuel_cost: genResults.reduce((s, g) => s + g.fuel_cost, 0),
      total_oil_cost: genResults.reduce((s, g) => s + g.oil_cost, 0),
      zone_total: zoneTotal
    });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

module.exports = router;
