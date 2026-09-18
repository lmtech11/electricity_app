const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');

const router = express.Router();

router.get('/collectors', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone } = req.query;
    let sql = "SELECT id, name, phone, role, zone, neighborhood, created_at FROM users WHERE role = 'collector'";
    const params = [];
    if (zone) { sql += ' AND zone = ?'; params.push(zone); }
    res.json(db.all(sql, params));
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/collectors/:id/stats', auth, (req, res) => {
  try {
    const db = getDb();
    const { id } = req.params;
    const { month, year } = req.query;
    const now = new Date();
    const utc = now.getTime() + now.getTimezoneOffset() * 60000;
    const ln = new Date(utc + 3 * 3600000);
    const queryMonth = month ? parseInt(month) : (ln.getMonth() + 1);
    const queryYear = year ? parseInt(year) : ln.getFullYear();

    const collector = db.get("SELECT id, name, phone, zone FROM users WHERE id = ? AND role = 'collector'", [id]);
    if (!collector) return res.status(404).json({ error: 'الجابي غير موجود' });

    const zoneCount = db.get('SELECT COUNT(*) as count FROM subscribers WHERE zone = ? AND is_active = 1', [collector.zone]).count;

    const invoicesTotal = db.get(
      'SELECT COALESCE(SUM(i.total), 0) as total, COALESCE(SUM(i.paid), 0) as paid FROM invoices i JOIN readings r ON i.reading_id = r.id WHERE r.collector_id = ? AND r.month = ? AND r.year = ?',
      [id, queryMonth, queryYear]
    );

    const subscribers = db.all(
      `SELECT s.id, s.name, i.total as amount_due, i.paid as amount_paid, i.status,
              r.date as reading_date, r.month, r.year
       FROM invoices i
       JOIN readings r ON i.reading_id = r.id
       JOIN subscribers s ON i.subscriber_id = s.id
       WHERE r.collector_id = ? AND r.month = ? AND r.year = ?
       ORDER BY s.name`,
      [id, queryMonth, queryYear]
    );

    const debtTotal = db.get(
      `SELECT COALESCE(SUM(d.amount), 0) as total
       FROM debts d
       JOIN subscribers s ON d.subscriber_id = s.id
       WHERE s.zone = ? AND d.settled = 0`,
      [collector.zone]
    ).total;

    res.json({
      collector,
      subscriberCount: zoneCount,
      readingCount: subscribers.length,
      monthTotal: invoicesTotal.total, monthCollected: invoicesTotal.paid,
      monthRemaining: invoicesTotal.total - invoicesTotal.paid, debtTotal,
      subscribers
    });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/users', auth, (req, res) => {
  try {
    res.json(getDb().all('SELECT id, name, phone, role, zone FROM users'));
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.post('/users', auth, (req, res) => {
  try {
    const db = getDb();
    const { name, phone, password, role, zone, neighborhood } = req.body;
    if (!name || !phone || !password || !role) return res.status(400).json({ error: 'جميع الحقول مطلوبة' });
    let zoneId = null;
    if (zone) {
      const z = db.get('SELECT id FROM zones WHERE name = ?', [zone]);
      if (z) zoneId = z.id;
    }
    const id = db.insert('INSERT INTO users (name, phone, password, role, zone, zone_id, neighborhood) VALUES (?, ?, ?, ?, ?, ?, ?)', [name, phone, password, role, zone || null, zoneId, neighborhood || '']);
    res.json({ id, name, phone, role, zone });
  } catch (e) {
    if (e.message && e.message.includes('UNIQUE')) return res.status(400).json({ error: 'رقم الهاتف موجود مسبقاً' });
    res.status(500).json({ error: 'خطأ في إنشاء المستخدم' });
  }
});

router.put('/users/:id', auth, (req, res) => {
  try {
    const db = getDb();
    const { id } = req.params;
    const { name, phone, password, role, zone, neighborhood } = req.body;
    let zoneId = null;
    if (zone) {
      const z = db.get('SELECT id FROM zones WHERE name = ?', [zone]);
      if (z) zoneId = z.id;
    }
    if (password) {
      db.run('UPDATE users SET name = ?, phone = ?, password = ?, role = ?, zone = ?, zone_id = ?, neighborhood = ? WHERE id = ?', [name, phone, password, role, zone || null, zoneId, neighborhood || '', id]);
    } else {
      db.run('UPDATE users SET name = ?, phone = ?, role = ?, zone = ?, zone_id = ?, neighborhood = ? WHERE id = ?', [name, phone, role, zone || null, zoneId, neighborhood || '', id]);
    }
    res.json({ message: 'تم التحديث' });
  } catch (e) {
    if (e.message && e.message.includes('UNIQUE')) return res.status(400).json({ error: 'رقم الهاتف موجود مسبقاً' });
    res.status(500).json({ error: 'خطأ في التحديث' });
  }
});

router.delete('/users/:id', auth, (req, res) => {
  try {
    const db = getDb();
    const id = req.params.id;
    const now = new Date();
    const utc = now.getTime() + now.getTimezoneOffset() * 60000;
    const ln = new Date(utc + 3 * 3600000);
    const cm = ln.getMonth() + 1;
    const cy = ln.getFullYear();
    const hasInvoice = db.get(
      'SELECT COUNT(*) as count FROM invoices i JOIN readings r ON i.reading_id = r.id WHERE r.collector_id = ? AND r.month = ? AND r.year = ?',
      [id, cm, cy]
    );
    if (hasInvoice.count > 0) {
      return res.status(400).json({ error: 'لا يمكن حذف جابي له فواتير هذا الشهر' });
    }
    db.run('DELETE FROM users WHERE id = ?', [id]);
    res.json({ message: 'تم الحذف' });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

module.exports = router;
