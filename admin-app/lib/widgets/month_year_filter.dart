import 'package:flutter/material.dart';

const List<String> arabicMonths = [
  'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران',
  'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول',
];

DateTime get lebanonNow {
  final now = DateTime.now().toUtc();
  return now.add(const Duration(hours: 3));
}

class MonthYearFilter extends StatefulWidget {
  final int? initialMonth;
  final int initialYear;
  final void Function(int? month, int year) onChanged;

  const MonthYearFilter({
    super.key,
    this.initialMonth,
    required this.initialYear,
    required this.onChanged,
  });

  @override
  State<MonthYearFilter> createState() => _MonthYearFilterState();
}

class _MonthYearFilterState extends State<MonthYearFilter> {
  late int? _month;
  late int _year;
  late int _currentMonth;
  late int _currentYear;

  @override
  void initState() {
    final lb = lebanonNow;
    _currentMonth = lb.month;
    _currentYear = lb.year;
    _month = widget.initialMonth;
    _year = widget.initialYear;
    super.initState();
  }

  void _onChanged() {
    widget.onChanged(_month, _year);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          DropdownButton<int>(
            value: _year,
            underline: const SizedBox(),
            items: [2024, 2025, 2026].map((y) =>
              DropdownMenuItem(value: y, child: Text('$y', style: const TextStyle(fontSize: 14)))
            ).toList(),
            onChanged: (y) {
              if (y == null) return;
              setState(() => _year = y);
              _onChanged();
            },
          ),
          const SizedBox(width: 12),
          DropdownButton<int>(
            value: _month ?? 0,
            underline: const SizedBox(),
            items: [
              const DropdownMenuItem(value: 0, child: Text('كل الأشهر', style: TextStyle(fontSize: 14))),
              for (int m = 1; m <= 12; m++)
                if (_year < _currentYear || m <= _currentMonth)
                  DropdownMenuItem(
                    value: m,
                    child: Text(arabicMonths[m - 1], style: const TextStyle(fontSize: 14)),
                  ),
            ],
            onChanged: (m) {
              if (m == null) return;
              setState(() => _month = m == 0 ? null : m);
              _onChanged();
            },
          ),
        ],
      ),
    );
  }
}
