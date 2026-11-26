/// Money helpers, in whole cents.
///
/// Amounts are dollars with two decimals, but SQLite hands them back as doubles and a double cannot
/// hold 23.85 exactly: reading it back gives 23.849999999999998. Adding a bill to its arrears that
/// way gives 43.849999999999998, so the office types the figure the screen showed - 43.85 - and the
/// server answers "the paid amount cannot be more than the amount due". That is the exact report
/// this module exists to prevent.
///
/// So every amount that enters a route, is stored, or is compared against another amount is rounded
/// to the cent first, and a limit is only exceeded when it is out by more than half a cent.

/// Rounds [value] to whole cents.
///
/// Nudging by Number.EPSILON first keeps a value that is a hair under a half cent from being
/// pushed down to the cent below, which is how 23.85 - 0.005 would end up as 23.84.
function round2(value) {
  const n = typeof value === 'number' ? value : parseFloat(value);
  if (!isFinite(n)) return 0;
  return Math.round((n + Number.EPSILON * (n < 0 ? -1 : 1)) * 100) / 100;
}

/// Sums [values] in cents, so a column total matches the sum of its rows to the cent.
function sum2(values) {
  let total = 0;
  for (const v of values) total = round2(total + round2(v));
  return round2(total);
}

/// True when [amount] is a real overpayment against [limit], rather than the float noise of what
/// is the same figure. Anything at or under half a cent above the limit is treated as equal.
function exceeds(amount, limit) {
  return round2(round2(amount) - round2(limit)) > 0;
}

/// Never a negative zero or a stray long tail when a figure is written back to the database.
function asStored(value) {
  const r = round2(value);
  return Object.is(r, -0) ? 0 : r;
}

module.exports = { round2, sum2, exceeds, asStored };
