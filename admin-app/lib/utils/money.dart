/// Money helpers, in whole cents.
///
/// Mirrors backend/src/utils/money.js and collector-app/lib/utils/money.dart. Amounts come back from
/// the server as doubles, and a double cannot hold 23.85 exactly, so the office's own total could
/// come out a fraction under the figure it displayed - and then the screen would refuse the very
/// amount the receipt expects. Rounding here keeps what is shown, what is accepted, and what is
/// sent the same number.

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
