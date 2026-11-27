import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../services/printer_service.dart';
import '../utils/money.dart';
import '../widgets/month_year_filter.dart';

/// The office settles a customer's whole account in one visit, so this lists one card per customer
/// rather than one row per debt row. What decides how the money is taken is whether they have an
/// unpaid invoice: with one, the payment starts on this month's bill and spills onto the arrears;
/// without one, it goes straight to the arrears. Either way the arrears are visible, because a
/// customer who has already paid up can still turn up and clear them.
class DebtsScreen extends StatefulWidget {
  const DebtsScreen({super.key});

  @override
  State<DebtsScreen> createState() => _DebtsScreenState();
}

class _DebtsScreenState extends State<DebtsScreen> {
  List<dynamic> _customers = [];
  bool _loading = true;
  double _totalDebt = 0;
  String? _filterZone;
  String? _filterNeighborhood;
  int? _filterMonth;
  int _filterYear = lebanonNow.year;
  final _searchController = TextEditingController();
  String _searchQuery = '';
  final _printer = PrinterService.instance;

  @override
  void initState() { super.initState(); _load(); }

  @override
  void dispose() { _searchController.dispose(); super.dispose(); }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await ApiService.getDebts(zone: _filterZone, month: _filterMonth, year: _filterYear);
      if (!mounted) return;
      final debts = (data['debts'] as List<dynamic>?) ?? [];
      setState(() {
        // Older servers only send the flat per-debt list; fall back to grouping it locally so the
        // screen still works rather than showing nothing.
        _customers = (data['customers'] as List<dynamic>?) ?? _groupLocally(debts);
        _totalDebt = ((data['total'] as num?) ?? 0).toDouble();
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Fallback for a server without the grouped endpoint: one pseudo-customer per subscriber, with
  /// the arrears totalled and no invoice known, which is the debt-only case.
  List<dynamic> _groupLocally(List<dynamic> debts) {
    final byId = <int, Map<String, dynamic>>{};
    for (final d in debts) {
      final id = (d['subscriber_id'] as num?)?.toInt();
      if (id == null) continue;
      final entry = byId.putIfAbsent(id, () => {
        'subscriber_id': id,
        'subscriber_name': d['subscriber_name'],
        'zone': d['zone'],
        'neighborhood': d['neighborhood'],
        'ampere': d['ampere'],
        'meter_number': d['meter_number'],
        'is_active': d['is_active'],
        'collector_name': d['collector_name'],
        'installation_value': 0,
        'installation_paid': 1,
        'invoice': null,
        'old_debt_total': 0.0,
      });
      entry['old_debt_total'] = (entry['old_debt_total'] as double) + ((d['amount'] as num?) ?? 0).toDouble();
    }
    return byId.values.toList()
      ..sort((a, b) => ((b['old_debt_total'] as double).compareTo(a['old_debt_total'] as double)));
  }

  List<String> get _neighborhoods {
    final set = <String>{};
    for (final c in _customers) {
      final base = _baseNeighborhood(c);
      if (base.isNotEmpty) set.add(base);
    }
    final list = set.toList()..sort();
    return list;
  }

  String _baseNeighborhood(dynamic c) =>
    ((c['neighborhood'] as String? ?? '').split(RegExp(r'[/\\]')).first).trim();

  bool _matchesNeighborhood(dynamic c) {
    if (_filterNeighborhood == null || _filterNeighborhood!.isEmpty) return true;
    return _baseNeighborhood(c) == _filterNeighborhood;
  }

  bool _matchesSearch(dynamic c) {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    final name = '${c['subscriber_name'] ?? ''} ${c['neighborhood'] ?? ''} ${c['meter_number'] ?? ''}'.toLowerCase();
    return name.contains(q);
  }

  bool _isFrozen(dynamic c) => (c['is_active'] as num?)?.toInt() == 0;

  List<dynamic> get _visible => _customers.where((c) => _matchesNeighborhood(c) && _matchesSearch(c)).toList();
  List<dynamic> get _activeCustomers => _visible.where((c) => !_isFrozen(c)).toList();
  List<dynamic> get _frozenCustomers => _visible.where((c) => _isFrozen(c)).toList();

  Map<String, dynamic>? _invoice(dynamic c) => c['invoice'] as Map<String, dynamic>?;

  bool _hasOpenInvoice(dynamic c) => _invoice(c)?['collectable'] == true;

  double _num(dynamic v) => (v as num?)?.toDouble() ?? 0;

  String _monthName(dynamic m) {
    const names = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];
    final i = (m as num?)?.toInt() ?? 0;
    return i >= 1 && i <= 12 ? names[i] : '';
  }

  Future<double> _exchangeRate() async {
    try {
      final data = await ApiService.getExchangeRate();
      return _num(data['rate']);
    } catch (_) {
      return 89500;
    }
  }

  /// Collects from the office and prints the matching receipt.
  ///
  /// The server decides the split, so the amount entered here is the whole payment: it lands on
  /// this month's invoice first and then on the arrears oldest first. The receipt repeats the same
  /// order, and the response carries the per-period breakdown so the paper can itemise it.
  Future<void> _collect(dynamic c) async {
    final invoice = _invoice(c);
    final oldDebt = _num(c['old_debt_total']);
    final invoiceRemaining = _hasOpenInvoice(c) ? round2(_num(invoice?['remaining'])) : 0;
    final installDue = (_num(c['installation_paid']) == 1) ? 0 : round2(_num(c['installation_value']));
    // Summed in cents, so the figure the office is shown, the figure this box starts on, and the
    // figure the server compares against are all the same number.
    final totalDue = round2(invoiceRemaining + oldDebt + installDue);
    if (totalDue <= 0.005) return;

    final result = await showDialog<double>(context: context, builder: (ctx) {
      final ctl = TextEditingController(text: totalDue.toStringAsFixed(2));
      return Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تحصيل'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (invoice != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  _hasOpenInvoice(c)
                      ? 'فاتورة شهر ${_monthName(invoice['month'])}: \$${invoiceRemaining.toStringAsFixed(2)}'
                      : 'فاتورة شهر ${_monthName(invoice['month'])} مدفوعة',
                  style: TextStyle(color: _hasOpenInvoice(c) ? Colors.black : Colors.green),
                ),
              ),
            if (oldDebt > 0.005) Text('دين سابق: \$${oldDebt.toStringAsFixed(2)}'),
            if (installDue > 0.005) Text('التركيب: \$${installDue.toStringAsFixed(2)}'),
            const Divider(),
            TextField(
              controller: ctl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: 'المبلغ (الحد الأقصى: \$${totalDue.toStringAsFixed(2)})', border: const OutlineInputBorder()),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () {
                final amt = double.tryParse(ctl.text);
                if (amt == null || amt <= 0 || moneyExceeds(amt, totalDue)) {
                  ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('مبلغ غير صالح'), backgroundColor: Colors.red));
                  return;
                }
                Navigator.pop(ctx, amt);
              },
              child: const Text('تحصيل'),
            ),
          ],
        ),
      );
    });
    if (result == null || !mounted) return;

    try {
      final rate = await _exchangeRate();
      if (_hasOpenInvoice(c)) {
        final res = await ApiService.collectPayment(
          invoiceId: _num(invoice?['id']).toInt(),
          subscriberId: _num(c['subscriber_id']).toInt(),
          amount: result,
        );
        final breakdown = res['breakdown'] as Map<String, dynamic>? ?? const {};
        final lines = <({double amount, int originalMonth})>[];
        for (final l in (breakdown['debt_lines'] as List<dynamic>?) ?? const []) {
          final line = l as Map<String, dynamic>;
          lines.add((amount: _num(line['amount']), originalMonth: (_num(line['original_month'])).toInt()));
        }
        await _printer.printCombinedReceipt(
          invoice: invoice!,
          customer: c,
          exchangeRate: rate,
          paidAmount: _num(breakdown['total_paid']),
          remainingTotal: _num(res['remaining_total']),
          debtLines: lines,
        );
      } else {
        final res = await ApiService.settleSubscriberDebts(_num(c['subscriber_id']).toInt(), result);
        await _printer.printDebtReceipt(
          customer: c,
          exchangeRate: rate,
          debtTotalBefore: _num(res['total']),
          paidAmount: _num(res['paid']),
          remainingTotal: _num(res['remaining']),
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم التحصيل والطباعة'), backgroundColor: Colors.green));
      _load();
    } catch (e) {
      if (!mounted) return;
      // The money is booked before the paper is printed, so a printer failure must be reported as
      // such rather than looking like the collection failed and inviting a second payment.
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('تم التحصيل، لكن الطباعة فشلت: ${e.toString().replaceFirst('Exception: ', '')}'),
        backgroundColor: Colors.orange,
      ));
      _load();
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('الديون')),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.all(12), children: [
      Card(color: Colors.red[50], child: Padding(padding: const EdgeInsets.all(16), child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text('إجمالي الديون غير المسوّاة:', style: TextStyle(fontSize: 16)),
          Text('\$${_totalDebt.toStringAsFixed(2)}', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Colors.red)),
        ],
      ))),
      const SizedBox(height: 4),
      MonthYearFilter(
        initialMonth: _filterMonth, initialYear: _filterYear,
        onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        SizedBox(width: 130, child: DropdownButtonFormField<String?>(initialValue: _filterZone, decoration: const InputDecoration(labelText: 'المنطقة', border: OutlineInputBorder(), isDense: true),
          items: const [
            DropdownMenuItem<String?>(value: null, child: Text('الكل')),
            DropdownMenuItem<String?>(value: 'الباروك', child: Text('الباروك')),
            DropdownMenuItem<String?>(value: 'بيصور', child: Text('بيصور')),
          ], onChanged: (v) { _filterZone = v; _load(); })),
        SizedBox(width: 140, child: DropdownButtonFormField<String?>(initialValue: _filterNeighborhood, decoration: const InputDecoration(labelText: 'الحي', border: OutlineInputBorder(), isDense: true),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('الكل')),
            ..._neighborhoods.map((n) => DropdownMenuItem<String?>(value: n, child: Text(n))),
          ], onChanged: (v) => setState(() => _filterNeighborhood = v))),
      ]),
      const SizedBox(height: 8),
      TextField(
        controller: _searchController,
        onChanged: (v) => setState(() => _searchQuery = v),
        decoration: InputDecoration(
          hintText: 'ابحث بالاسم أو الحي...',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(icon: const Icon(Icons.clear), onPressed: () { _searchController.clear(); setState(() => _searchQuery = ''); })
              : null,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          filled: true, fillColor: Colors.grey[100], isDense: true,
        ),
      ),
      const SizedBox(height: 12),
      if (_frozenCustomers.isNotEmpty) ...[
        _sectionHeader('مجمّدون (${_frozenCustomers.length})', Colors.orange),
        ..._frozenCustomers.map((c) => _buildCustomerCard(c, frozen: true)),
        const SizedBox(height: 12),
      ],
      _sectionHeader('نشطون (${_activeCustomers.length})', Colors.blue),
      if (_activeCustomers.isEmpty)
        const Padding(padding: EdgeInsets.only(top: 24, bottom: 24), child: Center(child: Text('لا توجد ديون مفتوحة', style: TextStyle(color: Colors.grey))))
      else
        ..._activeCustomers.map((c) => _buildCustomerCard(c)),
    ])),
  ));

  Widget _sectionHeader(String title, Color color) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
      child: Row(children: [
        Container(width: 4, height: 16, color: color),
        const SizedBox(width: 6),
        Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
      ]),
    );
  }

  Widget _buildCustomerCard(dynamic c, {bool frozen = false}) {
    final invoice = _invoice(c);
    final oldDebt = round2(_num(c['old_debt_total']));
    final invoiceRemaining = _hasOpenInvoice(c) ? round2(_num(invoice?['remaining'])) : 0;
    final installDue = (_num(c['installation_paid']) == 1) ? 0 : round2(_num(c['installation_value']));
    // The one figure the customer owes for this visit: the bill if there is one, then the arrears.
    final totalDue = round2(invoiceRemaining + oldDebt + installDue);
    final meta = [
      if ((c['collector_name'] as String? ?? '').isNotEmpty) c['collector_name'],
      c['zone'] ?? '',
      _baseNeighborhood(c),
      if ((c['meter_number'] as String? ?? '').isNotEmpty) 'عداد ${c['meter_number']}',
    ].where((e) => e != null && e.toString().isNotEmpty).join(' | ');

    return Card(margin: const EdgeInsets.only(bottom: 8), color: frozen ? Colors.orange[50] : null, child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (frozen) ...[const Icon(Icons.ac_unit, size: 16, color: Colors.orange), const SizedBox(width: 4)],
          Expanded(child: Text(c['subscriber_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
          Text('\$${totalDue.toStringAsFixed(2)}', style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold, fontSize: 15)),
        ]),
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(meta, style: TextStyle(color: Colors.grey[600], fontSize: 13)),
        ],
        const SizedBox(height: 8),
        // The bill, whether or not it is collectable, so the office can see at a glance that this
        // month's money is already taken and the rest is arrears.
        if (invoice != null)
          _line(
            'فاتورة شهر ${_monthName(invoice['month'])}',
            _hasOpenInvoice(c) ? '\$${invoiceRemaining.toStringAsFixed(2)}' : 'مدفوعة',
            color: _hasOpenInvoice(c) ? Colors.black : Colors.green,
          ),
        if (invoice == null)
          _line('فاتورة هذا الشهر', 'لا توجد فاتورة', color: Colors.grey),
        if (oldDebt > 0.005)
          _line('دين سابق', '\$${oldDebt.toStringAsFixed(2)}', color: Colors.red),
        if (installDue > 0.005)
          _line('التركيب', '\$${installDue.toStringAsFixed(2)}', color: Colors.orange),
        const Divider(height: 16),
        Row(children: [
          const Text('المتبقي', style: TextStyle(fontSize: 13, color: Colors.grey)),
          const SizedBox(width: 6),
          Text('\$${totalDue.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          const Spacer(),
          FilledButton.icon(
            onPressed: totalDue <= 0.005 ? null : () => _collect(c),
            icon: const Icon(Icons.payments, size: 18),
            label: const Text('تحصيل وطباعة'),
            style: FilledButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
          ),
        ]),
      ]),
    ));
  }

  Widget _line(String label, String value, {Color color = Colors.black}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(label, style: TextStyle(fontSize: 13, color: Colors.grey[700])),
        Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
      ]),
    );
  }
}