/// Bidi helpers for values that must always read left-to-right.
///
/// The app renders inside an RTL `Directionality`, so a phone number placed in a normal `Text`
/// becomes a trailing RTL run and the digits get reordered (or a leading zero is dropped).
/// Wrapping the value in an explicit LTR isolate pins it to logical order, which is what the
/// user actually expects to see.
library;

const String _lri = '\u2066'; // LEFT-TO-RIGHT ISOLATE
const String _pdi = '\u2069'; // POP DIRECTIONAL ISOLATE

/// Isolates [value] so bidi reordering can never touch it.
///
/// Safe for any string: labels, numbers, mixed text, and empty input all pass through.
String ltrIsolate(String? value) {
  if (value == null || value.isEmpty) return '';
  return '$_lri$value$_pdi';
}

/// Builds an Arabic label plus an isolated value, e.g. `هاتف: 03331234`.
///
/// Keeping the two halves in one string is safe now that the value carries its own isolate.
String labelledLtr(String label, String? value, {String separator = ': '}) {
  if (value == null || value.isEmpty) return label;
  return '$label$separator${ltrIsolate(value)}';
}
