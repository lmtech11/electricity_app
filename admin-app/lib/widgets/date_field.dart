import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A date input that only accepts a real calendar date in `YYYY-MM-DD` form.
///
/// Typing is filtered to digits and dashes as the user types, and the value is validated
/// against the real month length (including leap Februaries) so a bad date can never be
/// submitted. The calendar button fills the field for anyone who prefers to pick.
class DateField extends StatefulWidget {
  const DateField({
    super.key,
    required this.controller,
    this.label = 'التاريخ (YYYY-MM-DD)',
    this.required = true,
  });

  final TextEditingController controller;
  final String label;
  final bool required;

  /// True only for a syntactically valid, real calendar date.
  static bool isValid(String? value) {
    final text = (value ?? '').trim();
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text);
    if (m == null) return false;
    final year = int.parse(m.group(1)!);
    final month = int.parse(m.group(2)!);
    final day = int.parse(m.group(3)!);
    if (month < 1 || month > 12) return false;
    if (day < 1) return false;
    // DateTime normalises month 13 into the next year, so this catches it.
    final lastDay = DateTime(year, month + 1, 0).day;
    return day <= lastDay;
  }

  @override
  State<DateField> createState() => _DateFieldState();
}

class _DateFieldState extends State<DateField> {
  String? _error;

  @override
  void initState() {
    super.initState();
    _error = widget.required && widget.controller.text.trim().isNotEmpty && !DateField.isValid(widget.controller.text)
        ? 'تاريخ غير صالح'
        : null;
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    final text = widget.controller.text;
    if (text.trim().isEmpty) {
      if (_error != null) setState(() => _error = null);
      return;
    }
    final valid = DateField.isValid(text);
    final message = valid ? null : 'تاريخ غير صالح، مثال: 2026-09-28';
    if (message != _error) setState(() => _error = message);
  }

  /// Keeps typing to digits and dashes, and caps the length at 10 characters.
  TextInputFormatter get _digitsOnly => TextInputFormatter.withFunction((oldValue, newValue) {
        var cleaned = newValue.text.replaceAll(RegExp(r'[^0-9\-]'), '');
        if (cleaned.length > 10) cleaned = cleaned.substring(0, 10);
        return cleaned == newValue.text ? newValue : newValue.copyWith(text: cleaned, selection: TextSelection.collapsed(offset: cleaned.length));
      });

  Future<void> _pick() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateField.isValid(widget.controller.text)
          ? DateTime.parse(widget.controller.text.trim())
          : now,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 5),
    );
    if (picked == null) return;
    widget.controller.text =
        '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      keyboardType: TextInputType.number,
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.left,
      inputFormatters: [_digitsOnly],
      decoration: InputDecoration(
        labelText: widget.label,
        border: const OutlineInputBorder(),
        errorText: _error,
        suffixIcon: IconButton(icon: const Icon(Icons.calendar_today, size: 18), onPressed: _pick),
      ),
    );
  }
}
