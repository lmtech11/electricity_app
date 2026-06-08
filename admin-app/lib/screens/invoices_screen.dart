import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../services/api_service.dart';
import '../widgets/month_year_filter.dart';

class InvoicesScreen extends StatefulWidget {
  const InvoicesScreen({super.key});

  @override
  State<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends State<InvoicesScreen> {
  List<dynamic> _invoices = [];
  Map<String, dynamic>? _summary;
  bool _loading = true;
  String? _error;
  String? _statusFilter;
  int? _filterMonth;
  int _filterYear = lebanonNow.year;
  List<dynamic> _collectors = [];
  int? _selectedCollectorId;

  @override
  void initState() {
    super.initState();
    _loadCollectors();
    _load();
  }

  Future<void> _loadCollectors() async {
    try {
      final c = await ApiService.getCollectors();
      if (mounted) setState(() => _collectors = c);
    } catch (_) {}
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; _invoices = []; _summary = null; });
    try {
      final data = await ApiService.getInvoices(
        status: _statusFilter,
        month: _filterMonth?.toString(),
        year: _filterYear.toString(),
        collectorId: _selectedCollectorId?.toString(),
      );
      if (mounted) setState(() {
        _summary = data['summary'] as Map<String, dynamic>?;
        _invoices = (data['invoices'] as List<dynamic>?) ?? [];
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = e.toString(); });
    }
  }

  Future<void> _exportPdf() async {
    final pdf = pw.Document();
    pdf.addPage(pw.Page(pageFormat: PdfPageFormat.a4, textDirection: pw.TextDirection.rtl, build: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Text('مولدات النور - الفواتير', style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 16), pw.Text('الشهر: ${_filterMonth ?? 'الكل'}/$_filterYear'), pw.SizedBox(height: 8),
      pw.TableHelper.fromTextArray(headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
        headers: ['المشترك', 'الجابي', 'الشهر', 'الإجمالي', 'المدفوع', 'المتبقي', 'الحالة'],
        data: _invoices.map((i) => [
          i['subscriber_name'] ?? '', i['collector_name'] ?? '',
          '${i['month'] ?? ''}/${i['year'] ?? ''}',
          '\$${((i['total'] ?? 0) as num).toStringAsFixed(2)}',
          '\$${((i['paid'] ?? 0) as num).toStringAsFixed(2)}',
          '\$${(((i['total'] ?? 0) as num) - ((i['paid'] ?? 0) as num)).toStringAsFixed(2)}',
          _pdfStatus(i['status']),
        ]).toList(),
      ),
    ])));
    await Printing.layoutPdf(onLayout: (format) => pdf.save());
  }

  String _pdfStatus(String? s) {
    switch (s) {
      case 'paid': return 'مدفوعة ✅';
      case 'partial': return 'جزئية 🟡';
      default: return 'غير مدفوعة ❌';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('الفواتير'),
          actions: [IconButton(icon: const Icon(Icons.download), onPressed: _invoices.isNotEmpty ? _exportPdf : null)],
        ),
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
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Column(children: [
                      _buildSummaryRow(),
                      const SizedBox(height: 12),
                      _buildStatusTabs(),
                      const SizedBox(height: 10),
                      _buildFilterRow(),
                    ]),
                  ),
                  Expanded(child: _invoices.isEmpty
                    ? const Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(Icons.receipt_long, size: 64, color: Colors.grey),
                        SizedBox(height: 16),
                        Text('لا توجد فواتير', style: TextStyle(color: Colors.grey)),
                      ]))
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                        itemCount: _invoices.length,
                        itemBuilder: (ctx, i) => _buildInvoiceCard(_invoices[i]),
                      )
                  ),
                ]),
              ),
      ),
    );
  }

  Widget _buildSummaryRow() {
    final s = _summary;
    return Row(children: [
      Expanded(child: _summaryCard('مدفوعة ✅', Colors.green, _num(s?['paid'], 'count'), _total(s?['paid']))),
      const SizedBox(width: 8),
      Expanded(child: _summaryCard('جزئية 🟡', Colors.orange, _num(s?['partial'], 'count'), _total(s?['partial']))),
      const SizedBox(width: 8),
      Expanded(child: _summaryCard('غير مدفوعة ❌', Colors.red, _num(s?['unpaid'], 'count'), _total(s?['unpaid']))),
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

  Widget _buildInvoiceCard(dynamic inv) {
    final status = (inv['status'] ?? '').toString();
    final total = (inv['total'] as num?)?.toDouble() ?? 0;
    final paid = (inv['paid'] as num?)?.toDouble() ?? 0;
    final remaining = total - paid;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(inv['subscriber_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
            _statusBadge(status),
          ]),
          const SizedBox(height: 6),
          _infoRow('الجابي', inv['collector_name'] ?? ''),
          const SizedBox(height: 2),
          _infoRow('الشهر', '${_arabicMonth(inv['month'])} ${inv['year']}'),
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

  Widget _infoRow(String label, String value) {
    return Row(children: [
      Text('$label: ', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
      Text(value, style: const TextStyle(fontSize: 12)),
    ]);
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
    const ms = ['', 'يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
    return ms[(m as int?) ?? 0];
  }
}
