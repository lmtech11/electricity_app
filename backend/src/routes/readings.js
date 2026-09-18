const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');
const multer = require('multer');
const path = require('path');

const storage = multer.diskStorage({
  destination: path.join(__dirname, '..', '..', 'uploads'),
  filename: (req, file, cb) => { cb(null, `reading_${Date.now()}_${file.originalname}`); }
});
const upload = multer({ storage });

const router = express.Router();

router.get('/subscriber/:id', auth, (req, res) => {
  try {
    const db = getDb();
    res.json(db.all('SELECT r.*, u.name as collector_name FROM readings r LEFT JOIN users u ON r.collector_id = u.id WHERE r.subscriber_id = ? ORDER BY r.id DESC', [req.params.id]));
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/', auth, upload.single('photo'), (req, res) => {
  try {
    const db = getDb();
    const { subscriber_id, old_reading, new_reading, month, year, date } = req.body;
    if (!subscriber_id || old_reading === undefined || new_reading === undefined || !month || !year) {
      return res.status(400).json({ error: 'جميع الحقول مطلوبة' });
    }
    if (Number(new_reading) < Number(old_reading)) {
      return res.status(400).json({ error: 'القراءة الجديدة لا يمكن أن تكون أقل من القديمة' });
    }
    const sub = db.get('SELECT * FROM subscribers WHERE id = ?', [subscriber_id]);
    if (!sub) return res.status(404).json({ error: 'المشترك غير موجود' });

    const dup = db.get('SELECT id FROM readings WHERE subscriber_id = ? AND month = ? AND year = ?', [subscriber_id, month, year]);
    if (dup) return res.status(400).json({ error: 'تم تسجيل قراءة لهذا المشترك في هذا الشهر مسبقاً' });

    const consumption = Number(new_reading) - Number(old_reading);
    function ampToStr(v) {
      if (typeof v === 'number') return Math.round(v) + 'A';
      if (typeof v === 'string' && v.trim()) return v.trim();
      return '0A';
    }
    const ampereLabel = ampToStr(sub.ampere);
    const pricingZone = sub.zone === 'barouk' ? 'الباروك' : sub.zone === 'baissour' ? 'بيصور' : sub.zone;
    const pricing = db.get('SELECT * FROM pricing WHERE zone = ? AND ampere = ?', [pricingZone, ampereLabel]);
    let amount_due;
    if (pricing) {
      if (pricing.kwh_rate > 0 && pricing.monthly_rate > 0) {
        amount_due = pricing.monthly_rate + (consumption * pricing.kwh_rate);
      } else if (pricing.kwh_rate > 0) {
        amount_due = consumption * pricing.kwh_rate;
      } else {
        amount_due = pricing.monthly_rate;
      }
    } else {
      amount_due = consumption * sub.monthly_rate;
    }
    const photoUri = req.file ? `/uploads/${req.file.filename}` : null;

    const id = db.insert(
      'INSERT INTO readings (subscriber_id, collector_id, old_reading, new_reading, consumption, amount_due, month, year, date, photo_uri) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [subscriber_id, req.user.id, old_reading, new_reading, consumption, amount_due, month, year, date || null, photoUri]
    );

    res.json(db.get('SELECT * FROM readings WHERE id = ?', [id]));
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

module.exports = router;
