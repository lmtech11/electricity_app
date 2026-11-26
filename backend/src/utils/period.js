// Billing period helpers (Lebanese electricity cycle)
// Reading window: 25th-29th of each month (reading taken on day >= 25 counts for the CURRENT month).
// Catch-up: a reading taken on days 1-24 counts for the PREVIOUS month (e.g. a missed reading
// taken on Oct 2 is billed as September).
// Collection window: collections for a given month run from the 30th of that month through the
// 29th of the following month.

function billingPeriod(d = new Date()) {
  const day = d.getDate();
  const month = d.getMonth() + 1;
  const year = d.getFullYear();
  if (day >= 25) return { month, year };
  // Step back one month
  const prev = new Date(year, month - 2, 1);
  return { month: prev.getMonth() + 1, year: prev.getFullYear() };
}

function collectionPeriod(d = new Date()) {
  const day = d.getDate();
  const month = d.getMonth() + 1;
  const year = d.getFullYear();
  if (day >= 26) return { month, year };
  const prev = new Date(year, month - 2, 1);
  return { month: prev.getMonth() + 1, year: prev.getFullYear() };
}

/**
 * The date window a collection month covers, as [start, end) strings ready to compare against a
 * stored datetime.
 *
 * Money taken comes in after the reading, not during the month it belongs to: the office counts a
 * receipt or debt settlement dated on the 26th or later against its own month, and one dated on the
 * 25th or earlier against the month before. So September runs from 26 September through 25 October
 * inclusive, and a debt closed today lands in September rather than in the calendar month.
 */
function collectionMonthRange(month, year) {
  const m = parseInt(month, 10);
  const y = parseInt(year, 10);
  const pad = (n) => String(n).padStart(2, '0');
  const fmt = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} 00:00:00`;
  return {
    start: fmt(new Date(y, m - 1, 26)),
    end: fmt(new Date(y, m, 26)),
  };
}

module.exports = { billingPeriod, collectionPeriod, collectionMonthRange };