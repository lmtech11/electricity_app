/// Money helpers, in whole cents.
///
/// Mirrors backend/src/utils/money.js on purpose. Amounts come back from the server as doubles, and
/// a double cannot hold 23.85 exactly, so the collector's own total came out as 43.849999999999998
/// while the screen showed 43.85 - and the server, comparing its own unrounded total, refused the
/// very figure the screen had asked for.
///
/// Rounding here as well keeps what the collector is shown, what is validated, and what is sent the
/// same number, so the field and the server can never disagree by a fraction of a cent.

/// Rounds [value] to whole cents.
///
/// The nudge keeps a value that is a hair under a half cent from being pushed down to the cent
/// below, which is how 23.85 - 0.005 would end up as 23.84.
double round2(num value) {
  if (value.isNaN || value.isInfinite) return 0;
  final n = value + (value < 0 ? -1 : 1) * 1e-12;
  return (n * 100).roundToDouble() / 100;
}

/// True when [amount] is a real overpayment against [limit], rather than the float noise of what
/// is the same figure. Anything at or under half a cent above the limit counts as equal.
bool moneyExceeds(num amount, num limit) => round2(amount - limit) > 0;
