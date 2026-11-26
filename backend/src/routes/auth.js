const express = require('express');
const jwt = require('jsonwebtoken');
const { getDb } = require('../database');
const { JWT_SECRET } = require('../middleware/auth');
const { verifyPassword, isHashed, hashPassword } = require('../lib/passwords');

const router = express.Router();

router.post('/login', (req, res) => {
  try {
    const { phone, password } = req.body;
    if (!phone || !password) return res.status(400).json({ error: 'يرجى إدخال رقم الهاتف وكلمة المرور' });

    const db = getDb();
    const user = db.get('SELECT * FROM users WHERE phone = ?', [phone]);
    if (!user || !verifyPassword(password, user.password)) return res.status(401).json({ error: 'رقم الهاتف أو كلمة المرور غير صحيحة' });
    // Safety net for a row the boot migration has not converted: store it hashed from now on.
    if (!isHashed(user.password)) {
      try { db.run('UPDATE users SET password = ? WHERE id = ?', [hashPassword(password), user.id]); } catch (e) {}
    }
    // The office is a bookkeeping account for admin-closed receipts, not a login-able person.
    if (user.is_office) return res.status(403).json({ error: 'حساب المكتب للتسويات فقط ولا يمكن الدخول منه' });

    const token = jwt.sign({ id: user.id, role: user.role, name: user.name, zone: user.zone, neighborhood: user.neighborhood || '' }, JWT_SECRET, { expiresIn: '30d', algorithm: 'HS256' });
    res.json({ token, user: { id: user.id, name: user.name, phone: user.phone, role: user.role, zone: user.zone, neighborhood: user.neighborhood || '' } });
  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'خطأ داخلي في الخادم' });
  }
});

module.exports = router;
