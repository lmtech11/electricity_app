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
  if (day >= 30) return { month, year };
  const prev = new Date(year, month - 2, 1);
  return { month: prev.getMonth() + 1, year: prev.getFullYear() };
}

module.exports = { billingPeriod, collectionPeriod };