import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../widgets/month_year_filter.dart';

class ZoneInvoices extends StatefulWidget {
  final String zoneName;
  const ZoneInvoices({super.key, required this.zoneName});

  @override
  State<ZoneInvoices> createState() => _ZoneInvoicesState();
}

class _ZoneInvoicesState extends State<ZoneInvoices> {
  List<dynamic> _invoices = [];
  Map<String, dynamic>? _summary;
  bool _loading = true;
  String? _error;
  String? _statusFilter;
  int? _filterMonth;
  int _filterYear = lebanonNow.year;
  List<dynamic> _collectors = [];
  int? _selectedCollectorId;

  String get _arabicZone => widget.zoneName == 'barouk' ? 'الباروك' : widget.zoneName == 'baissour' ? 'بيصور' : widget.zoneName;

  @override
  void initState() { super.initState(); _loadCollectors(); _load(); }

  @override
  void didChangeDependencies() { super.didChangeDependencies(); _loadCollectors(); _load(); }

  void _showGenerateDialog() {
    int selectedMonth = DateTime.now().month;
    int selectedYear = DateTime.now().year;
    bool generating = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Row(children: [
              Icon(Icons.auto_awesome, color: Color(0xFF0D47A1)),
              SizedBox(width: 8),
              Text('توليد الفواتير'),
            ]),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('اختر الشهر والسنة لتوليد الفواتير للمشتركين الذين لم تصدر لهم فواتير بعد'),
              const SizedBox(height: 16),
              Row(children: [
                Expanded(child: DropdownButtonFormField<int>(
                  initialValue: selectedMonth,
                  decoration: const InputDecoration(labelText: 'الشهر', border: OutlineInputBorder(), isDense: true),
                  items: List.generate(12, (i) => DropdownMenuItem(value: i + 1, child: Text(_arabicMonth(i + 1)))),
                  onChanged: (v) => setDialogState(() => selectedMonth = v ?? selectedMonth),
                )),
                const SizedBox(width: 12),
                Expanded(child: DropdownButtonFormField<int>(
                  initialValue: selectedYear,
                  decoration: const InputDecoration(labelText: 'السنة', border: OutlineInputBorder(), isDense: true),
                  items: List.generate(5, (i) => DropdownMenuItem(value: selectedYear - 2 + i, child: Text('${selectedYear - 2 + i}'))),
                  onChanged: (v) => setDialogState(() => selectedYear = v ?? selectedYear),
                )),
              ]),
              const SizedBox(height: 16),
              if (generating) const Column(children: [CircularProgressIndicator(), SizedBox(height: 8), Text('جاري التوليد...')]),
              if (!generating)
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      setDialogState(() => generating = true);
                      try {
                        final resp = await ApiService.generateBatchInvoices(_arabicZone, selectedMonth, selectedYear);
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        _load();
                        final imported = resp['imported'] ?? 0;
                        final total = (resp['total'] as num?)?.toDouble() ?? 0;
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text('تم إنشاء $imported فاتورة بقيمة \$${total.toStringAsFixed(2)}'),
                          backgroundColor: Colors.green,
                        ));
                      } catch (e) {
                        setDialogState(() => generating = false);
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text('خطأ: $e'),
                          backgroundColor: Colors.red,
                        ));
                      }
                    },
                    icon: const Icon(Icons.auto_awesome),
                    label: const Text('توليد'),
                    style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _loadCollectors() async {
    try {
      final c = await ApiService.getCollectors(zone: _arabicZone);
      if (mounted) setState(() => _collectors = c);
    } catch (_) {}
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; _invoices = []; _summary = null; });
    try {
      final data = await ApiService.getInvoices(
        zone: _arabicZone,
        status: _statusFilter,
        month: _filterMonth?.toString(),
        year: _filterYear.toString(),
        collectorId: _selectedCollectorId?.toString(),
      );
      if (mounted) setState(() {
        _summary = data['summary'] as Map<String, dynamic>?;
        _invoices = (data['invoices'] as List<dynamic>?) ?? [];
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = e.toString(); _invoices = []; _summary = null; });
    }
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
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const Icon(Icons.error_outline, size: 48, color: Colors.red),
                  const SizedBox(height: 16),
                  Text('خطأ: $_error', textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  ElevatedButton(onPressed: _load, child: const Text('إعادة محاولة')),
                ]),
              )
            : RefreshIndicator(
                onRefresh: _load,
                child: Column(children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(children: [
                      SizedBox(width: double.infinity, child: ElevatedButton.icon(
                        onPressed: _showGenerateDialog,
                        icon: const Icon(Icons.auto_awesome, size: 18),
                        label: const Text('توليد الفواتير'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0D47A1),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                        ),
                      )),
                      const SizedBox(height: 12),
                      _buildSummaryRow(),
                      const SizedBox(height: 12),
                      _buildStatusTabs(),
                      const SizedBox(height: 10),
                      _buildFilterRow(),
                    ]),
                  ),
                  Expanded(child: _buildInvoiceList()),
                ]),
              ),
      ),
    );
  }

  double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;
  int _toInt(dynamic v) => int.tryParse(v?.toString() ?? '') ?? 0;

  void _showDiscountDialog(Map<String, dynamic> invoice) {
    final amtCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    final invoiceId = _toInt(invoice['id']);
    final currentTotal = _toDouble(invoice['total']);

    showDialog(
      context: context,
      builder: (ctx) {
        double discountAmount = 0;
        return StatefulBuilder(
          builder: (ctx, setDialogState) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: Text('إضافة خصم - فاتورة #${invoice['invoice_number'] ?? invoice['id']}'),
              content: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  const Text('المبلغ الحالي:'),
                  Text('\$${currentTotal.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                ]),
                const SizedBox(height: 12),
                TextField(
                  controller: amtCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'مبلغ الخصم بالدولار',
                    prefixText: '\$ ',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (v) {
                    setDialogState(() {
                      discountAmount = double.tryParse(v) ?? 0;
                    });
                  },
                ),
                const SizedBox(height: 8),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  const Text('المبلغ بعد الخصم:'),
                  Text('\$${(currentTotal - discountAmount).toStringAsFixed(2)}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: discountAmount > 0 ? const Color(0xFF0D47A1) : Colors.black,
                    ),
                  ),
                ]),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'السبب (اختياري)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ]),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
                ElevatedButton(onPressed: () async {
                  final amount = double.tryParse(amtCtrl.text);
                  if (amount == null || amount <= 0) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى إدخال مبلغ صحيح'), backgroundColor: Colors.red));
                    return;
                  }
                  if (amount > currentTotal) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('الخصم أكبر من المبلغ المستحق'), backgroundColor: Colors.red));
                    return;
                  }
                  try {
                    await ApiService.createDiscount({
                      'invoice_id': invoiceId,
                      'amount': amount,
                      'reason': reasonCtrl.text,
                    });
                    if (!mounted) return;
                    Navigator.pop(ctx);
                    _load();
                  } catch (e) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
                  }
                }, child: const Text('تطبيق')),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSummaryRow() {
    final s = _summary;
    return Row(children: [
      Expanded(child: _summaryCard(
        'مدفوعة ✅', Colors.green,
        _num(s?['paid'], 'count'), _total(s?['paid']),
      )),
      const SizedBox(width: 8),
      Expanded(child: _summaryCard(
        'جزئية 🟡', Colors.orange,
        _num(s?['partial'], 'count'), _total(s?['partial']),
      )),
      const SizedBox(width: 8),
      Expanded(child: _summaryCard(
        'غير مدفوعة ❌', Colors.red,
        _num(s?['unpaid'], 'count'), _total(s?['unpaid']),
      )),
    ]);
  }

  Widget _summaryCard(String title, Color color, int count, double total) {
    return Card(
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        child: Column(children: [
          Text(title, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color), textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text('\$${total.toStringAsFixed(0)}', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color)),
          Text('$count فاتورة', style: TextStyle(fontSize: 10, color: Colors.grey[600])),
        ]),
      ),
    );
  }

  int _num(dynamic section, String key) => ((section as Map<String, dynamic>?)?[key] as num?)?.toInt() ?? 0;
  double _total(dynamic section) => ((section as Map<String, dynamic>?)?['total'] as num?)?.toDouble() ?? 0;

  Widget _buildStatusTabs() {
    final tabs = [
      ('الكل', null, Colors.blue),
      ('مدفوعة ✅', 'paid', Colors.green),
      ('جزئية 🟡', 'partial', Colors.orange),
      ('غير مدفوعة ❌', 'debt', Colors.red),
    ];
    return Row(children: tabs.map((t) {
      final selected = _statusFilter == t.$2;
      return Expanded(child: GestureDetector(
        onTap: () { setState(() { _statusFilter = t.$2; }); _load(); },
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? t.$3.withOpacity(0.15) : Colors.grey[100],
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: selected ? t.$3 : Colors.grey[300]!),
          ),
          child: Text(t.$1, textAlign: TextAlign.center, style: TextStyle(
            fontSize: 11, fontWeight: FontWeight.bold, color: selected ? t.$3 : Colors.grey[600],
          )),
        ),
      ));
    }).toList());
  }

  Widget _buildFilterRow() {
    return Row(children: [
      Expanded(flex: 3, child: MonthYearFilter(
        initialMonth: _filterMonth, initialYear: _filterYear,
        onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
      )),
      const SizedBox(width: 8),
      Expanded(flex: 2, child: _buildCollectorDropdown()),
    ]);
  }

  Widget _buildCollectorDropdown() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade400), borderRadius: BorderRadius.circular(4)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int?>(
          isExpanded: true,
          value: _selectedCollectorId,
          hint: const Text('الجابي', style: TextStyle(fontSize: 13)),
          items: [
            DropdownMenuItem<int?>(value: null, child: Text('كل الجباة', style: TextStyle(fontSize: 13, color: Colors.grey[600]))),
            ..._collectors.map((c) => DropdownMenuItem<int?>(
              value: c['id'] as int?,
              child: Text(c['name'] ?? '', style: const TextStyle(fontSize: 13)),
            )),
          ],
          onChanged: (v) { setState(() { _selectedCollectorId = v; }); _load(); },
        ),
      ),
    );
  }

  Widget _buildInvoiceList() {
    if (_invoices.isEmpty) {
      return const Center(child: Text('لا توجد فواتير', style: TextStyle(color: Colors.grey)));
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      itemCount: _invoices.length,
      itemBuilder: (ctx, i) => _buildInvoiceCard(_invoices[i]),
    );
  }

  Widget _buildInvoiceCard(dynamic inv) {
    final status = (inv['status'] ?? '').toString();
    final total = (inv['total'] as num?)?.toDouble() ?? 0;
    final paid = (inv['paid'] as num?)?.toDouble() ?? 0;
    final remaining = total - paid;
    final discountAmount = _toDouble(inv['discount_amount']);
    final isPaid = paid > 0 || status == 'paid';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text((inv['printed'] as num?)?.toInt() == 1 ? '🖨️ ✅' : '🖨️ ❌', style: const TextStyle(fontSize: 13)),
            const SizedBox(width: 6),
            Expanded(child: Text(inv['subscriber_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
            if (!isPaid)
              InkWell(
                onTap: () => _showDiscountDialog(inv),
                child: Container(
                  margin: const EdgeInsets.only(left: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0D47A1).withOpacity(0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF0D47A1).withOpacity(0.3)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.discount, size: 14, color: Color(0xFF0D47A1)),
                    const SizedBox(width: 2),
                    Text(discountAmount > 0 ? 'تعديل الخصم' : 'إضافة خصم', style: const TextStyle(fontSize: 10, color: Color(0xFF0D47A1))),
                  ]),
                ),
              ),
            _statusBadge(status),
          ]),
          const SizedBox(height: 6),
          _infoRow('الجابي', inv['collector_name'] ?? ''),
          const SizedBox(height: 2),
          _infoRow('الشهر', '${_arabicMonth(inv['month'])} ${inv['year']}'),
          if (discountAmount > 0) ...[
            const SizedBox(height: 2),
            _infoRow('الخصم', '-\$${discountAmount.toStringAsFixed(2)}', valueColor: Colors.green),
          ],
          const Divider(height: 12),
          Row(children: [
            _amountCol('الإجمالي', total, Colors.black),
            const SizedBox(width: 16),
            _amountCol('المدفوع', paid, Colors.green),
            const SizedBox(width: 16),
            _amountCol('المتبقي', remaining, remaining > 0 ? Colors.red : Colors.grey),
          ]),
        ]),
      ),
    );
  }

  Widget _infoRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(children: [
        Text('$label: ', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
        Text(value, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: valueColor)),
      ]),
    );
  }

  Widget _amountCol(String label, double amount, Color color) {
    return Expanded(child: Column(children: [
      Text(label, style: TextStyle(fontSize: 10, color: Colors.grey[600])),
      Text('\$${amount.toStringAsFixed(0)}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
    ]));
  }

  Widget _statusBadge(String status) {
    final map = {'paid': ['مدفوعة ✅', Colors.green], 'partial': ['جزئية 🟡', Colors.orange], 'debt': ['غير مدفوعة ❌', Colors.red]};
    final entry = map[status] ?? [status, Colors.grey];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: (entry[1] as Color).withOpacity(0.15), borderRadius: BorderRadius.circular(12)),
      child: Text(entry[0] as String, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: entry[1] as Color)),
    );
  }

  String _arabicMonth(dynamic m) {
    const ms = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];
    return ms[(m as int?) ?? 0];
  }
}
