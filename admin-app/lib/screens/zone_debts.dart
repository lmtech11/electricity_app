import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../widgets/month_year_filter.dart';

class ZoneDebts extends StatefulWidget {
  final String zoneName;
  const ZoneDebts({super.key, required this.zoneName});

  @override
  State<ZoneDebts> createState() => _ZoneDebtsState();
}

class _ZoneDebtsState extends State<ZoneDebts> {
  Map<String, dynamic>? _debtsData;
  bool _loading = true;
  String? _error;
  int? _filterMonth;
  int _filterYear = lebanonNow.year;

  String get _arabicZone => widget.zoneName == 'barouk' ? 'الباروك' : widget.zoneName == 'baissour' ? 'بيصور' : widget.zoneName;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
      _debtsData = null;
    });
    try {
      final debts = await ApiService.getDebts(zone: _arabicZone, month: _filterMonth, year: _filterYear);
      if (mounted) {
        setState(() {
          _debtsData = debts;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
          _debtsData = null;
        });
      }
    }
  }

  Future<void> _settle(int id) async {
    final confirm = await showDialog<bool>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
      title: const Text('تسوية الدين'),
      content: const Text('هل أنت متأكد من تسوية هذا الدين بالكامل؟'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تسوية'))],
    )));
    if (confirm != true) return;
    try { await ApiService.settleDebt(id); if (!mounted) return; ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تسوية الدين'), backgroundColor: Colors.green)); _load(); }
    catch (e) { if (!mounted) return; ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red)); }
  }

  Future<void> _partialSettle(int id, double currentAmount) async {
    final amountCtl = TextEditingController();
    final result = await showDialog<double>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
      title: const Text('تسوية جزئية'),
      content: TextField(
        controller: amountCtl, keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: 'المبلغ (الحد الأقصى: \$${currentAmount.toStringAsFixed(2)})', border: const OutlineInputBorder()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        ElevatedButton(onPressed: () {
          final amt = double.tryParse(amountCtl.text);
          if (amt == null || amt <= 0 || amt > currentAmount) {
            ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('مبلغ غير صالح'), backgroundColor: Colors.red));
            return;
          }
          Navigator.pop(ctx, amt);
        }, child: const Text('تسوية')),
      ],
    )));
    if (result == null) return;
    try { await ApiService.partialSettleDebt(id, result); if (!mounted) return; ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تمت التسوية الجزئية'), backgroundColor: Colors.green)); _load(); }
    catch (e) { if (!mounted) return; ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red)); }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.error_outline,
                      size: 48,
                      color: Colors.red,
                    ),
                    const SizedBox(height: 16),
                    Text('خطأ: $_error', textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _load,
                      child: const Text('إعادة محاولة'),
                    ),
                  ],
                ),
              )
            : _debtsData == null
            ? const Center(child: Text('فشل تحميل البيانات'))
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    MonthYearFilter(
                      initialMonth: _filterMonth, initialYear: _filterYear,
                      onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
                    ),
                    Card(
                      color: Colors.red.withOpacity(0.1),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'إجمالي الديون المفتوحة',
                              style: TextStyle(
                                fontSize: 14,
                                color: Colors.grey,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '\$${((_debtsData!['total'] as num?) ?? 0).toStringAsFixed(2)}',
                              style: const TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.bold,
                                color: Colors.red,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ...((_debtsData!['debts'] as List<dynamic>?) ?? [])
                        .map((d) => _buildDebtCard(d))
                        .toList(),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildDebtCard(dynamic d) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              d['subscriber_name'] ?? '',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('الجابي: ${d['collector_name'] ?? 'بدون'}'),
                Text(
                  '\$${((d['amount'] as num?) ?? 0).toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.red,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text('الشهر الأصلي: ${d['originalMonth'] ?? 'N/A'}'),
            Text('كم شهر مضى: ${d['monthsPassed'] ?? 0} شهر'),
            const SizedBox(height: 12),
            Row(
              children: [
                ElevatedButton(
                  onPressed: () => _settle((d['id'] as num).toInt()),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                  child: const Text('تسوية'),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => _partialSettle((d['id'] as num).toInt(), ((d['amount'] as num?) ?? 0).toDouble()),
                  child: const Text('تسوية جزئية'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
