/**
 * Undoing a debt payment that was collected by mistake.
 *
 * Paying a debt writes three things (see settleOneDebt in routes/debts.js):
 *   - a debt_settlements row,
 *   - a receipt_payments row, which is what puts the money in the collector's history and balance,
 *   - the debt marked settled; for a part-payment the debt row is cut down to what was paid and the
 *     rest is moved to a new open row whose parent_debt_id points back at it.
 * Undoing reverses exactly those, so the customer owes the money again and the collector is no
 * longer credited with it.
 *
 * Payments on one debt chain are undone newest first: a part-payment can only be undone while the
 * remainder it left is still unpaid and untouched, otherwise the later payment would be orphaned.
 *
 * The database layer has no transactions, so every check runs before the first write. Each call
 * runs synchronously, so no other request can interleave with it.
 */

const { round2 } = require('../utils/money');

class UndoError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

function ensureSchema(db) {
  try { db.run('ALTER TABLE receipt_payments ADD COLUMN debt_settlement_id INTEGER'); } catch (e) {}
  try {
    db.run(`CREATE TABLE IF NOT EXISTS undone_payments (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      receipt_id INTEGER,
      subscriber_id INTEGER,
      collector_id INTEGER,
      amount REAL,
      undone_by INTEGER,
      reason TEXT,
      snapshot TEXT,
      undone_at TEXT DEFAULT (datetime('now','localtime'))
    )`);
  } catch (e) {}
}

/**
 * Links debt receipts written before debt_settlement_id existed to their settlement. A receipt and
 * its settlement are written in the same request, so they share subscriber, collector and amount
 * and are seconds apart. settled_at is stored at UTC+3 while paid_at is the machine's local time,
 * so the two differ by a whole number of hours (three on the server, which runs on UTC) plus at
 * most a few seconds; that is what is matched. Only an unambiguous
 * single match is linked; anything else stays unlinked and simply cannot be undone from the app.
 */
function linkOldDebtReceipts(db) {
  let settlements;
  try {
    settlements = db.all(
      `SELECT ds.* FROM debt_settlements ds
       WHERE NOT EXISTS (SELECT 1 FROM receipt_payments rp WHERE rp.debt_settlement_id = ds.id)`);
  } catch (e) { return; }
  for (const ds of settlements) {
    let candidates;
    try {
      candidates = db.all(
        `SELECT id FROM receipt_payments
         WHERE source = 'debt' AND debt_settlement_id IS NULL
           AND subscriber_id = ? AND collector_id IS ? AND ABS(amount - ?) < 0.005
           AND ABS((julianday(paid_at) - julianday(?)) * 86400) <= 3 * 3600 + 5
           AND ABS((julianday(paid_at) - julianday(?)) * 86400
                   - ROUND((julianday(paid_at) - julianday(?)) * 24) * 3600) <= 5`,
        [ds.subscriber_id, ds.collector_id, ds.amount, ds.settled_at, ds.settled_at, ds.settled_at]);
    } catch (e) { continue; }
    if (candidates.length === 1) {
      try { db.run('UPDATE receipt_payments SET debt_settlement_id = ? WHERE id = ?', [ds.id, candidates[0].id]); } catch (e) {}
    }
  }
}

/** Everything the undo would change, after every check has passed. Throws UndoError otherwise. */
function planUndo(db, receiptId) {
  const receipt = db.get('SELECT * FROM receipt_payments WHERE id = ?', [receiptId]);
  if (!receipt) throw new UndoError(404, 'السند غير موجود');
  if (receipt.source !== 'debt') throw new UndoError(400, 'هذا السند ليس دفعة دين، ولا يمكن التراجع عنه من هنا');
  if (!receipt.debt_settlement_id) throw new UndoError(409, 'لا يمكن ربط هذا السند بتسوية الدين، يرجى مراجعة الإدارة التقنية');

  const settlement = db.get('SELECT * FROM debt_settlements WHERE id = ?', [receipt.debt_settlement_id]);
  if (!settlement) throw new UndoError(409, 'تسوية الدين المرتبطة بهذا السند غير موجودة');
  if (Math.abs(Number(settlement.amount) - Number(receipt.amount)) > 0.005) {
    throw new UndoError(409, 'مبلغ السند لا يطابق تسوية الدين');
  }

  const debt = db.get('SELECT * FROM debts WHERE id = ?', [settlement.debt_id]);
  if (!debt) throw new UndoError(409, 'الدين المرتبط غير موجود');
  if (!debt.settled) throw new UndoError(409, 'هذا الدين غير مسوّى أصلاً');
  const others = db.get('SELECT COUNT(*) AS n FROM debt_settlements WHERE debt_id = ? AND id <> ?', [debt.id, settlement.id]).n;
  if (others > 0) throw new UndoError(409, 'على هذا الدين أكثر من دفعة، ولا يمكن التراجع تلقائياً');

  // A part-payment left a remainder row behind. It must still be open and untouched.
  const children = db.all('SELECT * FROM debts WHERE parent_debt_id = ?', [debt.id]);
  if (children.length > 1) throw new UndoError(409, 'لهذا الدين أكثر من باقٍ، ولا يمكن التراجع تلقائياً');
  const remainder = children[0] || null;
  if (remainder) {
    const touched = remainder.settled
      || db.get('SELECT COUNT(*) AS n FROM debts WHERE parent_debt_id = ?', [remainder.id]).n > 0
      || db.get('SELECT COUNT(*) AS n FROM debt_settlements WHERE debt_id = ?', [remainder.id]).n > 0;
    if (touched) throw new UndoError(409, 'تم دفع جزء آخر من هذا الدين بعد هذه الدفعة. تراجع عن الدفعة الأحدث أولاً');
  }

  const restoredAmount = remainder ? round2(Number(debt.amount) + Number(remainder.amount)) : round2(Number(debt.amount));
  return { receipt, settlement, debt, remainder, restoredAmount };
}

/** Undoes the debt payment behind receipt [receiptId]. Returns what was undone. */
function undoDebtPayment(db, receiptId, { adminId = null, reason = '' } = {}) {
  const plan = planUndo(db, receiptId);
  const { receipt, settlement, debt, remainder, restoredAmount } = plan;

  db.run('DELETE FROM receipt_payments WHERE id = ?', [receipt.id]);
  db.run('DELETE FROM debt_settlements WHERE id = ?', [settlement.id]);
  if (remainder) db.run('DELETE FROM debts WHERE id = ?', [remainder.id]);
  db.run('UPDATE debts SET amount = ?, settled = 0 WHERE id = ?', [restoredAmount, debt.id]);
  try {
    db.run(
      `INSERT INTO undone_payments (receipt_id, subscriber_id, collector_id, amount, undone_by, reason, snapshot)
       VALUES (?, ?, ?, ?, ?, ?, ?)`,
      [receipt.id, receipt.subscriber_id, receipt.collector_id, receipt.amount, adminId, reason || null,
       JSON.stringify({ receipt, settlement, debt, remainder })]);
  } catch (e) { /* the undo itself is done; the audit row is best effort */ }

  return {
    receipt_id: receipt.id,
    subscriber_id: receipt.subscriber_id,
    collector_id: receipt.collector_id,
    amount: round2(receipt.amount),
    debt_id: debt.id,
    debt_owed_again: restoredAmount,
  };
}

module.exports = { ensureSchema, linkOldDebtReceipts, planUndo, undoDebtPayment, UndoError };
