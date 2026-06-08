const jwt = require('jsonwebtoken');

const JWT_SECRET = 'electricity-app-secret-key-2024';

function auth(req, res, next) {
  const header = req.headers.authorization;
  if (!header || !header.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'لا يوجد رمز دخول' });
  }
  const token = header.split(' ')[1];
  try {
    const decoded = jwt.verify(token, JWT_SECRET);
    req.user = decoded;
    next();
  } catch (err) {
    return res.status(401).json({ error: 'رمز الدخول غير صالح' });
  }
}

function adminOnly(req, res, next) {
  if (req.user.role !== 'admin') {
    return res.status(403).json({ error: 'هذه العملية تتطلب صلاحية مدير' });
  }
  next();
}

module.exports = { auth, adminOnly, JWT_SECRET };
