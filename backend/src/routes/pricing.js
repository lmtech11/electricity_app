const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');

const router = express.Router();

router.get('/kwh/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const row = db.get('SELECT kwh_rate FROM pricing WHERE zone = ? LIMIT 1', [req.params.zone]);
    res.json({ kwh_rate: row ? row.kwh_rate : 0 });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.put('/kwh/:zone', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const zone = req.params.zone;
    const kwh_rate = parseFloat(req.body.kwh_rate);

    if (isNaN(kwh_rate)) {
      return res.status(400).json({ error: 'قيمة غير صحيحة' });
    }

    const existing = db.get('SELECT id FROM pricing WHERE zone = ? LIMIT 1', [zone]);

    if (existing) {
      db.run('UPDATE pricing SET kwh_rate = ?, updated_at = datetime(\'now\',\'localtime\') WHERE zone = ?', [kwh_rate, zone]);
    } else {
      db.run('INSERT INTO pricing (zone, ampere, monthly_rate, kwh_rate) VALUES (?, ?, ?, ?)', [zone, 'all', 0, kwh_rate]);
    }

    res.json({ success: true, kwh_rate });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.get('/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    res.json(db.all(`SELECT * FROM pricing WHERE zone = ? ORDER BY
      CASE
        WHEN ampere LIKE '3×%' OR ampere LIKE '3x%' THEN 2
        ELSE 1
      END,
      CAST(REPLACE(REPLACE(REPLACE(ampere, '3×', ''), '3x', ''), 'A', '') AS INTEGER) ASC`, [req.params.zone]));
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.put('/:zone/:ampere', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const { monthly_rate } = req.body;
    if (monthly_rate === undefined || monthly_rate < 0) {
      return res.status(400).json({ error: 'السعر الشهري مطلوب' });
    }
    db.run('UPDATE pricing SET monthly_rate = ?, updated_at = datetime(\'now\',\'localtime\') WHERE zone = ? AND ampere = ?', [monthly_rate, req.params.zone, req.params.ampere]);
    res.json(db.get('SELECT * FROM pricing WHERE zone = ? AND ampere = ?', [req.params.zone, req.params.ampere]));
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

module.exports = router;
