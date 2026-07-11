const express = require('express');
const { getDb } = require('../database');
const { auth, adminOnly } = require('../middleware/auth');

const router = express.Router();

router.get('/', auth, (req, res) => {
  try {
    const db = getDb();
    const row = db.get('SELECT rate, updated_at FROM exchange_rate WHERE id = 1');
    res.json({ rate: row ? row.rate : 89500, updated_at: row ? row.updated_at : null });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.put('/', auth, adminOnly, (req, res) => {
  try {
    const db = getDb();
    const rate = parseFloat(req.body.rate);
    if (isNaN(rate) || rate <= 0) {
      return res.status(400).json({ error: 'سعر صرف غير صحيح' });
    }
    db.run("UPDATE exchange_rate SET rate = ?, updated_at = datetime('now','localtime') WHERE id = 1", [rate]);
    const row = db.get('SELECT rate, updated_at FROM exchange_rate WHERE id = 1');
    res.json({ success: true, rate: row.rate, updated_at: row.updated_at });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

module.exports = router;
