/**
 * Attribution of closed receipts.
 *
 * A receipt is credited to the user who actually closed it, not to whoever took the reading.
 * The office account ("المكتب") is a synthetic collector that collects everything the admin
 * closes, so it appears in the collectors list with its own balance and a تسوية button.
 */
const crypto = require('crypto');

const OFFICE_NAME = 'المكتب';
const OFFICE_PHONE = '00000000';

function toNum(v) {
  if (v == null) return 0;
  const n = typeof v === 'number' ? v : parseFloat(v);
  return isNaN(n) ? 0 : n;
}

/** Returns the office user id, creating the account on first use. */
function getOfficeId(db) {
  let existing = null;
  try { existing = db.get('SELECT id FROM users WHERE is_office = 1 LIMIT 1'); } catch (e) { existing = null; }
  if (existing) return existing.id;

  // Reuse an existing user that is already named "المكتب" so re-seeding is harmless.
  const byName = db.get('SELECT id FROM users WHERE name = ? LIMIT 1', [OFFICE_NAME]);
  if (byName) {
    db.run('UPDATE users SET is_office = 1, role = ? WHERE id = ?', ['collector', byName.id]);
    return byName.id;
  }

  // The office is a bookkeeping account, not a person. Give it an unusable random password so it
  // can never be logged into (the login route also rejects is_office accounts).
  const unusable = crypto.randomBytes(24).toString('hex');
  let id;
  try {
    id = db.insert(
      `INSERT INTO users (name, phone, role, password, zone, is_office, created_at)
       VALUES (?, ?, 'collector', ?, '', 1, datetime('now','localtime'))`,
      [OFFICE_NAME, OFFICE_PHONE, unusable]
    );
  } catch (e) {
    // The reserved phone is already taken by a real user; fall back to a unique one.
    const altPhone = '0000' + String(crypto.randomInt(1000, 9999));
    id = db.insert(
      `INSERT INTO users (name, phone, role, password, zone, is_office, created_at)
       VALUES (?, ?, 'collector', ?, '', 1, datetime('now','localtime'))`,
      [OFFICE_NAME, altPhone, unusable]
    );
  }
  try { db.run('INSERT OR IGNORE INTO collector_balances (collector_id, opening_balance) VALUES (?, 0)', [id]); } catch (e) {}
  return id;
}

/** The account a receipt should be booked against for the given request user. */
function accountIdFor(db, user) {
  if (user && user.role === 'admin') return getOfficeId(db);
  return user ? user.id : getOfficeId(db);
}

/**
 * Records one closed receipt against an account. Safe to call with amount <= 0 (no-op).
 * `source` is 'collector', 'admin' or 'special'.
 *
 * A payment can cover the current invoice and old debts at once, so the two parts are stored
 * side by side. That lets the receipt print "المبلغ المستحق / دين قديم / المجموع" and lets the
 * admin's collector page show the same split per collection, instead of one number nobody can
 * account for. Rows written before these columns existed leave them null and are treated as
 * all-invoice.
 */
function recordCollection(db, { invoiceId, subscriberId, collectorId, amount, source, note, invoiceAmount, debtAmount }) {
  const value = toNum(amount);
  if (value <= 0) return null;
  return db.insert(
    `INSERT INTO receipt_payments (invoice_id, subscriber_id, collector_id, amount, source, note, paid_at,
                                    invoice_amount, debt_amount)
     VALUES (?, ?, ?, ?, ?, ?, datetime('now','localtime'), ?, ?)`,
    [
      invoiceId ?? null,
      subscriberId ?? null,
      collectorId ?? null,
      value,
      source || 'collector',
      note || null,
      toNum(invoiceAmount),
      toNum(debtAmount),
    ]
  );
}

module.exports = { getOfficeId, accountIdFor, recordCollection, toNum, OFFICE_NAME };
