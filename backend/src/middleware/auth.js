const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const jwt = require('jsonwebtoken');

/**
 * The key logins are signed with. It must never be in the code: the repository is public, and
 * anyone holding the key can mint a valid admin login.
 *
 * Taken from the JWT_SECRET environment variable when set; otherwise from backend/.jwt_secret,
 * which is created with a random key the first time the server starts (and is git-ignored).
 * Replacing the key logs everyone out once, because logins signed with the old key stop working.
 */
function loadSecret() {
  if (process.env.JWT_SECRET && process.env.JWT_SECRET.length >= 32) return process.env.JWT_SECRET;
  const file = process.env.JWT_SECRET_FILE || path.join(__dirname, '..', '..', '.jwt_secret');
  try {
    const existing = fs.readFileSync(file, 'utf8').trim();
    if (existing.length >= 32) return existing;
  } catch (e) { /* not created yet */ }
  const fresh = crypto.randomBytes(48).toString('hex');
  fs.writeFileSync(file, fresh + '\n', { mode: 0o600 });
  console.log(`Created a new login signing key in ${file}`);
  return fresh;
}

const JWT_SECRET = loadSecret();

function auth(req, res, next) {
  const header = req.headers.authorization;
  if (!header || !header.startsWith('Bearer ')) {
    return res.status(401).json({ error: 'لا يوجد رمز دخول' });
  }
  const token = header.split(' ')[1];
  try {
    const decoded = jwt.verify(token, JWT_SECRET, { algorithms: ['HS256'] });
    req.user = decoded;
    next();
  } catch (err) {
    return res.status(401).json({ error: 'رمز الدخول غير صالح' });
  }
}

function adminOnly(req, res, next) {
  if (!req.user || req.user.role !== 'admin') {
    return res.status(403).json({ error: 'هذه العملية تتطلب صلاحية مدير' });
  }
  next();
}

module.exports = { auth, adminOnly, JWT_SECRET };
