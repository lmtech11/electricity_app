const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');
const { normalizeDate, isBadDateInput } = require('../utils/date');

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
    const fuelDate = normalizeDate(date);
    if (isBadDateInput(date, fuelDate)) return res.status(400).json({ error: 'تاريخ المازوت غير صالح' });
    const totalCost = parseFloat(liters) * parseFloat(price_per_liter);
    const id = db.insert(
      'INSERT INTO fuel_entries (zone, liters, price_per_liter, total_cost, date, notes, generator_id) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [zone, parseFloat(liters), parseFloat(price_per_liter), totalCost, fuelDate, notes || null, generator_id || null]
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
    const costDate = normalizeDate(date);
    if (isBadDateInput(date, costDate)) return res.status(400).json({ error: 'التاريخ غير صالح' });
    const id = db.insert(
      'INSERT INTO oil_changes (zone, cost, date, notes, generator_id, motor_number) VALUES (?, ?, ?, ?, ?, ?)',
      [zone, parseFloat(cost), costDate, notes || null, generator_id || null, motor_number || 1]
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

// Maintenance entries (صيانة المولدات) — same logic as oil
router.post('/maintenance/:zone', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    const { cost, date, notes, generator_id, motor_number } = req.body;
    if (cost === undefined) {
      return res.status(400).json({ error: 'التكلفة مطلوبة' });
    }
    const costDate = normalizeDate(date);
    if (isBadDateInput(date, costDate)) return res.status(400).json({ error: 'التاريخ غير صالح' });
    const id = db.insert(
      'INSERT INTO generator_maintenance (zone, cost, date, notes, generator_id, motor_number) VALUES (?, ?, ?, ?, ?, ?)',
      [zone, parseFloat(cost), costDate, notes || null, generator_id || null, motor_number || 1]
    );
    res.json({ id });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.get('/maintenance/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    const { month, year, generator_id, motor_number } = req.query;
    let sql = 'SELECT * FROM generator_maintenance WHERE zone = ?';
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

router.delete('/maintenance/:id', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    db.run('DELETE FROM generator_maintenance WHERE id = ?', [req.params.id]);
    res.json({ success: true });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

// Custom motor names (admin renames موتور 1 / موتور 2)
router.get('/motors/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    const gens = db.all('SELECT id FROM generators WHERE zone_id = (SELECT id FROM zones WHERE name = ?)', [zone]);
    const ids = gens.map(g => g.id);
    let rows = [];
    if (ids.length > 0) {
      rows = db.all(`SELECT generator_id, motor_number, name FROM generator_motor_names WHERE generator_id IN (${ids.map(() => '?').join(',')})`, ids);
    }
    res.json(rows);
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.put('/motors/:generatorId/:motorNumber', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const { name } = req.body;
    if (name === undefined || String(name).trim() === '') {
      return res.status(400).json({ error: 'اسم الموتور مطلوب' });
    }
    db.run(
      'INSERT OR REPLACE INTO generator_motor_names (generator_id, motor_number, name) VALUES (?, ?, ?)',
      [parseInt(req.params.generatorId), parseInt(req.params.motorNumber), String(name).trim()]
    );
    res.json({ success: true, name: String(name).trim() });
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
      const maintenance = db.get(
        `SELECT COALESCE(SUM(cost), 0) as total FROM generator_maintenance
         WHERE zone = ? AND generator_id = ? AND strftime('%m', date) = ? AND strftime('%Y', date) = ?`,
        [zoneName, g.id, m, y]
      );
      const total = fuel.total + oil.total + maintenance.total;
      zoneTotal += total;
      return {
        id: g.id,
        name: g.name,
        fuel_cost: fuel.total,
        oil_cost: oil.total,
        maintenance_cost: maintenance.total,
        total: total
      };
    });

    const totalFuel = genResults.reduce((s, g) => s + g.fuel_cost, 0);
    const totalOil = genResults.reduce((s, g) => s + g.oil_cost, 0);
    const totalMaintenance = genResults.reduce((s, g) => s + g.maintenance_cost, 0);
    const generatorTotal = totalFuel + totalOil + totalMaintenance;

    // Same month filter the المصاريف العامة page uses, so the summary can never disagree with it.
    const generalRow = db.get(
      `SELECT COALESCE(SUM(e.amount), 0) as total
       FROM general_expenses e WHERE e.zone_id = ? AND strftime('%m', e.date) = ? AND strftime('%Y', e.date) = ?`,
      [zone.id, m, y]
    );
    const generalTotal = Number(generalRow.total) || 0;

    res.json({
      generators: genResults,
      total_fuel_cost: totalFuel,
      total_oil_cost: totalOil,
      total_maintenance_cost: totalMaintenance,
      zone_total: generatorTotal,
      generator_total: generatorTotal,
      general_total: generalTotal,
      total_expenses: generatorTotal + generalTotal,
    });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

module.exports = router;
