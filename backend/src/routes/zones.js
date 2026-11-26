const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');
const { collectionMonthRange } = require('../utils/period');

const router = express.Router();

function lebanonNow() {
  const now = new Date();
  const utc = now.getTime() + now.getTimezoneOffset() * 60000;
  return new Date(utc + 3 * 3600000);
}

router.get('/stats', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone, month, year } = req.query;
    if (!zone) return res.status(400).json({ error: 'الرجاء تحديد المنطقة' });
    const ln = lebanonNow();
    const queryMonth = month ? parseInt(month) : (ln.getMonth() + 1);
    const queryYear = year ? parseInt(year) : ln.getFullYear();
    const activeSubscribers = db.get("SELECT COUNT(*) as count FROM subscribers WHERE zone = ? AND is_active = 1", [zone]).count;
    const collectorCount = db.get("SELECT COUNT(*) as count FROM users WHERE role = 'collector' AND zone = ?", [zone]).count;
    const monthCollection = db.get(
      'SELECT COALESCE(SUM(i.paid), 0) as collected, COALESCE(SUM(i.total + COALESCE(i.carried_amount, 0)), 0) as total FROM invoices i JOIN readings r ON i.reading_id = r.id JOIN subscribers s ON i.subscriber_id = s.id WHERE s.zone = ? AND r.month = ? AND r.year = ? AND i.superseded_by IS NULL',
      [zone, queryMonth, queryYear]
    );
    const openDebt = db.get("SELECT COALESCE(SUM(d.amount), 0) as total FROM debts d JOIN subscribers s ON d.subscriber_id = s.id WHERE s.zone = ? AND d.settled = 0", [zone]).total;
    let prevMonth = queryMonth - 1;
    let prevYear = queryYear;
    if (prevMonth < 1) { prevMonth = 12; prevYear = queryYear - 1; }
    const lastMonthCollection = db.get(
      'SELECT COALESCE(SUM(i.paid), 0) as collected FROM invoices i JOIN readings r ON i.reading_id = r.id JOIN subscribers s ON i.subscriber_id = s.id WHERE s.zone = ? AND r.month = ? AND r.year = ? AND i.superseded_by IS NULL',
      [zone, prevMonth, prevYear]
    );
    const mq = ('0' + queryMonth).slice(-2);
    const pq = ('0' + prevMonth).slice(-2);
    const debtWindow1 = collectionMonthRange(queryMonth, queryYear);
    const monthDebtIncome = db.get("SELECT COALESCE(SUM(ds.amount), 0) as total FROM debt_settlements ds JOIN subscribers s ON ds.subscriber_id = s.id WHERE s.zone = ? AND ds.settled_at >= ? AND ds.settled_at < ?", [zone, debtWindow1.start, debtWindow1.end]).total;
    // "Collected this month" counts money taken against this month's invoices only. Debt that
    // customers paid off is reported separately as settledDebtIncome, because it belongs to an
    // earlier period: adding it here made a month that collected nothing read as if it had
    // collected every old debt that happened to be settled. Both current and previous month use
    // the same rule so the two figures stay comparable.
    res.json({ activeSubscribers, collectorCount, monthCollected: monthCollection.collected, monthTotal: monthCollection.total, openDebt, lastMonthCollected: lastMonthCollection.collected, settledDebtIncome: monthDebtIncome });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

router.get('/summary', auth, (req, res) => {
  try {
    const db = getDb();
    const zones = db.all(`
      SELECT
        z.id,
        z.name,
        (SELECT COUNT(*) FROM users
         WHERE zone_id = z.id AND role = 'collector') as collectors_count,
        (SELECT COUNT(*) FROM subscribers
         WHERE zone_id = z.id AND is_active = 1) as active_subscribers_count
      FROM zones z
    `);
    res.json({ zones });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

router.get('/dashboard/stats', auth, (req, res) => {
  try {
    const db = getDb();
    const { zone, month, year } = req.query;
    if (!zone) return res.status(400).json({ error: 'الرجاء تحديد المنطقة' });
    const ln = lebanonNow();
    const queryMonth = month ? parseInt(month) : (ln.getMonth() + 1);
    const queryYear = year ? parseInt(year) : ln.getFullYear();
    const activeSubscribers = db.get("SELECT COUNT(*) as count FROM subscribers WHERE is_active = 1 AND zone = ?", [zone]).count;
    const collectorCount = db.get("SELECT COUNT(*) as count FROM users WHERE role = 'collector' AND zone = ?", [zone]).count;
    const collectorStats = db.all(
      `SELECT u.id, u.name, u.zone as collector_zone, COUNT(DISTINCT s.id) as subscriber_count,
        COALESCE(SUM(i.total + COALESCE(i.carried_amount, 0)), 0) as invoices_total, COALESCE(SUM(i.paid), 0) as collected
      FROM users u LEFT JOIN subscribers s ON s.zone = u.zone AND s.is_active = 1
      LEFT JOIN readings r ON r.collector_id = u.id AND r.month = ? AND r.year = ?
      LEFT JOIN invoices i ON i.reading_id = r.id AND i.superseded_by IS NULL
      WHERE u.role = 'collector' AND u.zone = ? GROUP BY u.id`,
      [queryMonth, queryYear, zone]
    );
    const recentInvoices = db.all(
      `SELECT i.*, s.name as subscriber_name, s.zone as subscriber_zone, u.name as collector_name
      FROM invoices i JOIN subscribers s ON i.subscriber_id = s.id
      JOIN readings r ON i.reading_id = r.id
      LEFT JOIN users u ON r.collector_id = u.id
      WHERE s.zone = ? AND i.superseded_by IS NULL ORDER BY i.id DESC LIMIT 10`,
      [zone]
    );
    let prevMonth = queryMonth - 1;
    let prevYear = queryYear;
    if (prevMonth < 1) { prevMonth = 12; prevYear = queryYear - 1; }
    const monthCollection = db.get(
      'SELECT COALESCE(SUM(i.paid), 0) as collected, COALESCE(SUM(i.total + COALESCE(i.carried_amount, 0)), 0) as total FROM invoices i JOIN readings r ON i.reading_id = r.id JOIN subscribers s ON i.subscriber_id = s.id WHERE s.zone = ? AND r.month = ? AND r.year = ? AND i.superseded_by IS NULL',
      [zone, queryMonth, queryYear]
    );
    const lastMonthCollection = db.get(
      'SELECT COALESCE(SUM(i.paid), 0) as collected FROM invoices i JOIN readings r ON i.reading_id = r.id JOIN subscribers s ON i.subscriber_id = s.id WHERE s.zone = ? AND r.month = ? AND r.year = ? AND i.superseded_by IS NULL',
      [zone, prevMonth, prevYear]
    );
    const openDebt = db.get("SELECT COALESCE(SUM(amount), 0) as total FROM debts d JOIN subscribers s ON d.subscriber_id = s.id WHERE s.zone = ? AND d.settled = 0", [zone]).total;
    const mq = ('0' + queryMonth).slice(-2);
    const pq = ('0' + prevMonth).slice(-2);
    const debtWindow2 = collectionMonthRange(queryMonth, queryYear);
    const monthDebtIncome = db.get("SELECT COALESCE(SUM(ds.amount), 0) as total FROM debt_settlements ds JOIN subscribers s ON ds.subscriber_id = s.id WHERE s.zone = ? AND ds.settled_at >= ? AND ds.settled_at < ?", [zone, debtWindow2.start, debtWindow2.end]).total;
    res.json({
      activeSubscribers, collectorCount,
      collectorStats, recentInvoices,
      // Invoice collections only; debt settled is reported as settledDebtIncome, never folded
      // into the month's collection total.
      monthCollected: monthCollection.collected,
      monthTotal: monthCollection.total,
      lastMonthCollected: lastMonthCollection.collected,
      settledDebtIncome: monthDebtIncome,
      openDebt
    });
  } catch (err) { res.status(500).json({ error: 'خطأ داخلي' }); }
});

module.exports = router;
