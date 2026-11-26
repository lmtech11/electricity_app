const express = require('express');
const { getDb } = require('../database');
const { auth } = require('../middleware/auth');
const { collectionMonthRange } = require('../utils/period');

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
    const month = req.query.month ? parseInt(req.query.month) : null;
    const zoneId = getZoneId(db, zoneName);
    if (!zoneId) return res.status(404).json({ error: 'المنطقة غير موجودة' });
    if (month && (month < 1 || month > 12)) return res.status(400).json({ error: 'الشهر يجب أن يكون بين 1 و 12' });

    const months = [];
    let totalIncome = 0;
    let totalExpenses = 0;

    for (let m = 1; m <= 12; m++) {
      const mStr = m.toString().padStart(2, '0');

      // A retired invoice (replaced by a private special invoice) is left out, so the period is
      // only ever counted through the invoice that actually stands for it.
      const invoiceIncome = db.get(
        `SELECT COALESCE(SUM(i.paid), 0) as total FROM invoices i
         JOIN readings r ON i.reading_id = r.id
         JOIN subscribers s ON r.subscriber_id = s.id
         WHERE s.zone_id = ? AND r.month = ? AND r.year = ? AND i.superseded_by IS NULL`,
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

      const maintenanceExpense = db.get(
        `SELECT COALESCE(SUM(cost), 0) as total FROM generator_maintenance
         WHERE zone = ? AND strftime('%m', date) = ? AND strftime('%Y', date) = ?`,
        [zoneName, mStr, year.toString()]
      );

      // Debt money follows the collection window (26th of the month through the 25th of the next),
      // not the calendar month, so a debt the collector closes in early October is September's.
      const debtWindow = collectionMonthRange(m, year);
      const debtIncome = db.get(
        `SELECT COALESCE(SUM(amount), 0) as total FROM debt_settlements ds
         JOIN subscribers s ON ds.subscriber_id = s.id
         WHERE s.zone_id = ? AND ds.settled_at >= ? AND ds.settled_at < ?`,
        [zoneId, debtWindow.start, debtWindow.end]
      );

      const manualIncome = db.get(
        `SELECT COALESCE(SUM(amount), 0) as total FROM annual_entries
         WHERE zone_id = ? AND kind = 'income' AND month = ? AND year = ?`,
        [zoneId, m, year]
      );

      const manualExpense = db.get(
        `SELECT COALESCE(SUM(amount), 0) as total FROM annual_entries
         WHERE zone_id = ? AND kind = 'expense' AND month = ? AND year = ?`,
        [zoneId, m, year]
      );

      const income = invoiceIncome.total + annualIncome.total + debtIncome.total + manualIncome.total;
      const expenses = fuelExpense.total + oilExpense.total + generalExpense.total + maintenanceExpense.total + manualExpense.total;
      totalIncome += income;
      totalExpenses += expenses;

      months.push({
        month: m,
        invoice_income: invoiceIncome.total,
        annual_sub_income: annualIncome.total,
        debt_settlement_income: debtIncome.total,
        manual_income: manualIncome.total,
        total_income: income,
        fuel_expense: fuelExpense.total,
        oil_expense: oilExpense.total,
        general_expense: generalExpense.total,
        maintenance_expense: maintenanceExpense.total,
        manual_expense: manualExpense.total,
        total_expenses: expenses,
        net: income - expenses
      });
    }

    const response = {
      year: year,
      months: months,
      totals: {
        total_income: totalIncome,
        total_expenses: totalExpenses,
        net_profit: totalIncome - totalExpenses
      }
    };

    if (month) {
      const mStr = month.toString().padStart(2, '0');
      const generators = db.all('SELECT id, name FROM generators WHERE zone_id = ? ORDER BY id', [zoneId]);

      const generalByCategory = db.all(
        `SELECT c.name as category, COALESCE(SUM(g.amount), 0) as total
         FROM general_expenses g
         JOIN general_expense_categories c ON g.category_id = c.id
         WHERE g.zone_id = ? AND strftime('%m', g.date) = ? AND strftime('%Y', g.date) = ?
         GROUP BY c.name ORDER BY total DESC`,
        [zoneId, mStr, year.toString()]
      );

      const fuelByGenerator = db.all(
        `SELECT g.id, g.name as generator_name, COALESCE(SUM(f.total_cost), 0) as total
         FROM fuel_entries f JOIN generators g ON f.generator_id = g.id
         WHERE f.zone = ? AND strftime('%m', f.date) = ? AND strftime('%Y', f.date) = ?
         GROUP BY g.id ORDER BY total DESC`,
        [zoneName, mStr, year.toString()]
      );

      const oilByMotor = db.all(
        `SELECT g.name as generator_name, o.motor_number, COALESCE(SUM(o.cost), 0) as total
         FROM oil_changes o JOIN generators g ON o.generator_id = g.id
         WHERE o.zone = ? AND strftime('%m', o.date) = ? AND strftime('%Y', o.date) = ?
         GROUP BY g.id, o.motor_number ORDER BY g.id, o.motor_number`,
        [zoneName, mStr, year.toString()]
      );

      const maintenanceByMotor = db.all(
        `SELECT g.name as generator_name, m.motor_number, COALESCE(SUM(m.cost), 0) as total
         FROM generator_maintenance m JOIN generators g ON m.generator_id = g.id
         WHERE m.zone = ? AND strftime('%m', m.date) = ? AND strftime('%Y', m.date) = ?
         GROUP BY g.id, m.motor_number ORDER BY g.id, m.motor_number`,
        [zoneName, mStr, year.toString()]
      );

      const entries = db.all(
        `SELECT kind, amount, notes, entry_date FROM annual_entries
         WHERE zone_id = ? AND month = ? AND year = ? ORDER BY id`,
        [zoneId, month, year]
      );

      const monthDetail = months.find((m) => m.month === month) || null;

      response.month_detail = {
        ...monthDetail,
        general_by_category: generalByCategory,
        fuel_by_generator: fuelByGenerator,
        oil_by_motor: oilByMotor,
        maintenance_by_motor: maintenanceByMotor,
        manual_entries: entries
      };
    }

    res.json(response);
  } catch (err) { res.status(500).json({ error: err.message }); }
});

module.exports = router;
