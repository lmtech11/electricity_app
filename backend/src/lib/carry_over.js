const { round2, asStored } = require('../utils/money');

const CHECK_EVERY_MS = 60 * 60 * 1000;

/** The day of the month on which the previous month's unpaid bills become debts. */
const CARRY_DAY = 28;

/**
 * The newest billing month that has run past its collection time on the given date.
 *
 * A bill is collected during the month after its own and becomes a debt on the 28th of that month,
 * as the new month's bills arrive: October's unpaid remainders move on 28 November, November's on
 * 28 December. Before the 28th the month before last is the newest to have moved. Taken in Lebanon
 * time, like the rest of the office's dates, whatever clock the server is on.
 */
function lastOverdueMonth(now = new Date()) {
  const ln = new Date(now.getTime() + 3 * 3600000);
  const back = ln.getUTCDate() >= CARRY_DAY ? 1 : 2;
  const d = new Date(Date.UTC(ln.getUTCFullYear(), ln.getUTCMonth() - back, 1));
  return { month: d.getUTCMonth() + 1, year: d.getUTCFullYear() };
}

/**
 * Moves what is left on every bill up to `through` onto the client's profile as an old debt.
 *
 * Everything that asks what a bill owes works it out as total - paid, the installed apps included,
 * so the bill's total comes down to what was paid and the moved figure is kept in carried_amount.
 * Otherwise the same money would be asked for twice: once on the bill and once as the debt.
 *
 *   - A bill's own remainder row is turned into the debt rather than adding a second one. So is an
 *     unlinked row of the same period holding exactly that figure, which is the same remainder
 *     written before debt rows carried their invoice. A debt of any other amount is separate money
 *     and is left alone.
 *   - Drafts and special invoices stay put: a draft has not been billed yet, and a debt would show a
 *     collector the private bill they are kept away from.
 *
 * Nothing is left to do for a bill once it has moved, so running this again changes nothing, which
 * is what lets a server that was down on the 1st catch up when it comes back.
 */
function carryInvoicesToDebts(db, through = lastOverdueMonth()) {
  const bills = db.all(
    `SELECT i.id, i.subscriber_id, i.total, i.paid, COALESCE(i.carried_amount, 0) as carried_amount, r.month, r.year
     FROM invoices i JOIN readings r ON i.reading_id = r.id
     WHERE r.year * 100 + r.month <= ?
       AND i.superseded_by IS NULL AND i.issued = 1 AND COALESCE(i.is_special, 0) = 0
       AND round(i.total - i.paid, 2) > 0`,
    [through.year * 100 + through.month]);

  let amount = 0;
  for (const bill of bills) {
    const due = round2(Number(bill.total) - Number(bill.paid));
    const own = db.all(
      'SELECT id FROM debts WHERE subscriber_id = ? AND invoice_id = ? AND settled = 0 ORDER BY id',
      [bill.subscriber_id, bill.id]);
    const legacy = own.length ? null : db.get(
      `SELECT id FROM debts
       WHERE subscriber_id = ? AND invoice_id IS NULL AND carried_from_invoice IS NULL
         AND original_month = ? AND original_year = ? AND settled = 0 AND round(amount, 2) = round(?, 2)`,
      [bill.subscriber_id, bill.month, bill.year, due]);
    const existing = own[0] || legacy;

    db.run(
      `UPDATE invoices SET total = paid, remaining = 0, status = 'paid', carried_amount = ?,
         carried_at = datetime('now', '+3 hours') WHERE id = ?`,
      [asStored(round2(bill.carried_amount + due)), bill.id]);

    if (existing) {
      db.run('UPDATE debts SET amount = ?, invoice_id = NULL, carried_from_invoice = ? WHERE id = ?',
        [asStored(due), bill.id, existing.id]);
    } else {
      db.insert(
        `INSERT INTO debts (subscriber_id, amount, settled, original_month, original_year, note, carried_from_invoice)
         VALUES (?, ?, 0, ?, ?, 'ترحيل باقي الفاتورة', ?)`,
        [bill.subscriber_id, asStored(due), bill.month, bill.year, bill.id]);
    }
    for (const extra of own.slice(1)) db.run('UPDATE debts SET settled = 1 WHERE id = ?', [extra.id]);
    amount = round2(amount + due);
  }
  return { invoices: bills.length, amount, through };
}

/** Runs at start-up and then hourly, so the move lands within the hour after midnight on the 28th. */
function scheduleCarryOver(db) {
  const run = () => {
    try {
      const result = carryInvoicesToDebts(db);
      if (result.invoices > 0) {
        console.log(`carried ${result.invoices} invoices (${result.amount}) to debts, through ${result.through.month}/${result.through.year}`);
      }
    } catch (err) { console.error('carry over failed:', err.message); }
  };
  run();
  return setInterval(run, CHECK_EVERY_MS);
}

module.exports = { CARRY_DAY, lastOverdueMonth, carryInvoicesToDebts, scheduleCarryOver };
