const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');

const router = express.Router();

router.get('/:zone', auth, (req, res) => {
  try {
    const db = getDb();
    const zoneName = req.params.zone;
    const zone = db.get('SELECT id FROM zones WHERE name = ?', [zoneName]);
    if (!zone) return res.status(404).json({ error: 'المنطقة غير موجودة' });
    const generators = db.all('SELECT * FROM generators WHERE zone_id = ? AND is_active = 1 ORDER BY id', [zone.id]);
    res.json(generators);
  } catch (err) { res.status(500).json({ error: err.message }); }
});

module.exports = router;
