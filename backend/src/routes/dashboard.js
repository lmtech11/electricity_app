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
    const { month, year } = req.query;
    const ln = lebanonNow();
    const queryMonth = month ? parseInt(month) : (ln.getMonth() + 1);
    const queryYear = year ? parseInt(year) : ln.getFullYear();

    const activeSubscribers = db.get("SELECT COUNT(*) as count FROM subscribers WHERE is_active = 1").count;
    const collectorCount = db.get("SELECT COUNT(*) as count FROM users WHERE role = 'collector'").count;

    const monthCollection = db.get(
      'SELECT COALESCE(SUM(i.paid), 0) as collected, COALESCE(SUM(i.total + COALESCE(i.carried_amount, 0)), 0) as total FROM invoices i JOIN readings r ON i.reading_id = r.id WHERE r.month = ? AND r.year = ? AND i.superseded_by IS NULL',
      [queryMonth, queryYear]
    );

    let prevMonth = queryMonth - 1;
    let prevYear = queryYear;
    if (prevMonth < 1) { prevMonth = 12; prevYear = queryYear - 1; }
    const lastMonthCollection = db.get(
      'SELECT COALESCE(SUM(i.paid), 0) as collected FROM invoices i JOIN readings r ON i.reading_id = r.id WHERE r.month = ? AND r.year = ? AND i.superseded_by IS NULL',
      [prevMonth, prevYear]
    );

    // Invoice-linked debts are unpaid invoices' own remainders, which the dashboard already counts
    // through those invoices. Adding them again would report the same arrears twice over.
    const openDebt = db.get("SELECT COALESCE(SUM(amount), 0) as total FROM debts WHERE settled = 0 AND invoice_id IS NULL").total;

    const mq = ('0' + queryMonth).slice(-2);
    const pq = ('0' + prevMonth).slice(-2);
    const debtWindow = collectionMonthRange(queryMonth, queryYear);
    const monthDebtIncome = db.get("SELECT COALESCE(SUM(amount), 0) as total FROM debt_settlements WHERE settled_at >= ? AND settled_at < ?", [debtWindow.start, debtWindow.end]).total;

    const zoneStats = db.all(
      `SELECT s.zone, COALESCE(SUM(i.paid), 0) as collected, COALESCE(SUM(i.total + COALESCE(i.carried_amount, 0)), 0) as total
      FROM invoices i
      JOIN readings r ON i.reading_id = r.id
      JOIN subscribers s ON i.subscriber_id = s.id
      WHERE r.month = ? AND r.year = ? AND i.superseded_by IS NULL
      GROUP BY s.zone`,
      [queryMonth, queryYear]
    );

    const collectorStats = db.all(
      `SELECT u.id, u.name, u.zone as collector_zone, COUNT(DISTINCT s.id) as subscriber_count,
        COALESCE(SUM(i.total + COALESCE(i.carried_amount, 0)), 0) as invoices_total, COALESCE(SUM(i.paid), 0) as collected
      FROM users u LEFT JOIN subscribers s ON s.zone = u.zone AND s.is_active = 1
      LEFT JOIN readings r ON r.collector_id = u.id AND r.month = ? AND r.year = ?
      LEFT JOIN invoices i ON i.reading_id = r.id AND i.superseded_by IS NULL
      WHERE u.role = 'collector' GROUP BY u.id`,
      [queryMonth, queryYear]
    );

    const recentInvoices = db.all(
      `SELECT i.*, s.name as subscriber_name, s.zone as subscriber_zone, u.name as collector_name
      FROM invoices i JOIN subscribers s ON i.subscriber_id = s.id
      JOIN readings r ON i.reading_id = r.id
      LEFT JOIN users u ON r.collector_id = u.id
      WHERE i.superseded_by IS NULL ORDER BY i.id DESC LIMIT 10`
    );

    res.json({
      activeSubscribers, collectorCount,
      // Invoice collections only; debt settled is reported as settledDebtIncome, never folded
      // into the month's collection total.
      monthCollected: monthCollection.collected,
      monthTotal: monthCollection.total,
      lastMonthCollected: lastMonthCollection.collected,
      settledDebtIncome: monthDebtIncome,
      openDebt, zoneStats, collectorStats, recentInvoices
    });
  } catch (err) { res.status(500).json({ error: 'Ø®Ø·Ø£ Ø¯Ø§Ø®Ù„ÙŠ' }); }
});

module.exports = router;
