const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');

const router = express.Router();

function getZoneId(db, zoneName) {
  const zone = db.get('SELECT id FROM zones WHERE name = ?', [zoneName]);
  return zone ? zone.id : null;
}

router.get('/:zone/:year', auth, (req, res) => {
  try {
    const db = getDb();
    const zoneName = req.params.zone;
    const year = parseInt(req.params.year);
    const zoneId = getZoneId(db, zoneName);
    if (!zoneId) return res.status(404).json({ error: 'المنطقة غير موجودة' });

    const months = [];
    let totalIncome = 0;
    let totalExpenses = 0;

    for (let m = 1; m <= 12; m++) {
      const mStr = m.toString().padStart(2, '0');

      const invoiceIncome = db.get(
        `SELECT COALESCE(SUM(i.paid), 0) as total FROM invoices i
         JOIN readings r ON i.reading_id = r.id
         JOIN subscribers s ON r.subscriber_id = s.id
         WHERE s.zone_id = ? AND r.month = ? AND r.year = ?`,
        [zoneId, m, year]
      );

      const annualIncome = db.get(
        `SELECT COALESCE(SUM(ap.amount_paid), 0) as total FROM annual_subscriber_payments ap
         JOIN annual_subscribers s ON ap.subscriber_id = s.id
         WHERE s.zone_id = ? AND strftime('%m', ap.payment_date) = ? AND strftime('%Y', ap.payment_date) = ?`,
        [zoneId, mStr, year.toString()]
      );

      const fuelExpense = db.get(
        `SELECT COALESCE(SUM(total_cost), 0) as total FROM fuel_entries
         WHERE zone = ? AND strftime('%m', date) = ? AND strftime('%Y', date) = ?`,
        [zoneName, mStr, year.toString()]
      );

      const oilExpense = db.get(
        `SELECT COALESCE(SUM(cost), 0) as total FROM oil_changes
         WHERE zone = ? AND strftime('%m', date) = ? AND strftime('%Y', date) = ?`,
        [zoneName, mStr, year.toString()]
      );

      const generalExpense = db.get(
        `SELECT COALESCE(SUM(amount), 0) as total FROM general_expenses
         WHERE zone_id = ? AND strftime('%m', date) = ? AND strftime('%Y', date) = ?`,
        [zoneId, mStr, year.toString()]
      );

      const debtIncome = db.get(
        `SELECT COALESCE(SUM(amount), 0) as total FROM debt_settlements ds
         JOIN subscribers s ON ds.subscriber_id = s.id
         WHERE s.zone_id = ? AND strftime('%m', ds.settled_at) = ? AND strftime('%Y', ds.settled_at) = ?`,
        [zoneId, mStr, year.toString()]
      );

      const income = invoiceIncome.total + annualIncome.total + debtIncome.total;
      const expenses = fuelExpense.total + oilExpense.total + generalExpense.total;
      totalIncome += income;
      totalExpenses += expenses;

      months.push({
        month: m,
        invoice_income: invoiceIncome.total,
        annual_sub_income: annualIncome.total,
        debt_settlement_income: debtIncome.total,
        total_income: income,
        fuel_expense: fuelExpense.total,
        oil_expense: oilExpense.total,
        general_expense: generalExpense.total,
        total_expenses: expenses,
        net: income - expenses
      });
    }

    res.json({
      year: year,
      months: months,
      totals: {
        total_income: totalIncome,
        total_expenses: totalExpenses,
        net_profit: totalIncome - totalExpenses
      }
    });
  } catch (err) { res.status(500).json({ error: err.message }); }
});

module.exports = router;
