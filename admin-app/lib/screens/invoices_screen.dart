import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../services/api_service.dart';
import '../services/printer_service.dart';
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
  List<dynamic> _zones = [];
  List<String> _neighborhoods = [];
  String? _selectedNeighborhood;

  @override
  void initState() {
    super.initState();
    _loadCollectors();
    _loadZones();
    _load();
  }

  Future<void> _loadZones() async {
    try {
      final data = await ApiService.getZonesSummary();
      final zones = data['zones'] as List<dynamic>? ?? [];
      if (mounted) setState(() => _zones = zones);
      final hoods = <String>{};
      for (final z in zones) {
        if (z['name'] == null) continue;
        try { hoods.addAll(await ApiService.getNeighborhoods(z['name'].toString())); } catch (_) {}
      }
      if (mounted) setState(() { _neighborhoods = hoods.toList()..sort(); });
    } catch (_) {}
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
        collectedBy: _selectedCollectorId?.toString(),
        neighborhood: _selectedNeighborhood,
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

  void _showGenerateDialog() {
    if (_zones.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا توجد مناطق متاحة'), backgroundColor: Colors.red));
      return;
    }
    String? selectedZone = _zones.first['name'] as String?;
    int genMonth = _filterMonth ?? lebanonNow.month;
    int genYear = _filterYear;
    bool generating = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('توليد الفواتير الشهرية'),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    value: selectedZone,
                    decoration: const InputDecoration(labelText: 'المنطقة', border: OutlineInputBorder()),
                    items: _zones.map((z) => DropdownMenuItem(
                      value: z['name'] as String,
                      child: Text(z['name'] as String),
                    )).toList(),
                    onChanged: (v) => setDialogState(() => selectedZone = v),
                  ),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        value: genMonth,
                        decoration: const InputDecoration(labelText: 'الشهر', border: OutlineInputBorder()),
                        items: List.generate(12, (i) => DropdownMenuItem(value: i + 1, child: Text(_arabicMonth(i + 1)))),
                        onChanged: (v) => setDialogState(() => genMonth = v ?? genMonth),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        value: genYear,
                        decoration: const InputDecoration(labelText: 'السنة', border: OutlineInputBorder()),
                        items: [genYear - 1, genYear, genYear + 1].map((y) => DropdownMenuItem(value: y, child: Text(y.toString()))).toList(),
                        onChanged: (v) => setDialogState(() => genYear = v ?? genYear),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: generating ? null : () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton(
                onPressed: generating ? null : () async {
                  if (selectedZone == null) return;
                  setDialogState(() => generating = true);
                  try {
                    final result = await ApiService.generateBatchInvoices(selectedZone!, genMonth, genYear);
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    if (!mounted) return;
                    showDialog(
                      context: context,
                      builder: (ctx2) => Directionality(
                        textDirection: TextDirection.rtl,
                        child: AlertDialog(
                          title: const Text('تم التوليد بنجاح'),
                          content: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                const Text('تم إنشاء:'),
                                Text('${result['created']} فاتورة', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                              ]),
                              const SizedBox(height: 8),
                              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                const Text('إجمالي المبلغ:'),
                                Text('\$${(result['total_amount'] as num).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0D47A1))),
                              ]),
                            ],
                          ),
                          actions: [
                            ElevatedButton(onPressed: () { Navigator.pop(ctx2); _load(); }, child: const Text('حسناً')),
                          ],
                        ),
                      ),
                    );
                  } catch (e) {
                    if (!ctx.mounted) return;
                    setDialogState(() => generating = false);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(e.toString().replaceFirst('Exception: ', '')),
                      backgroundColor: Colors.red,
                    ));
                  }
                },
                child: generating
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('توليد'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _exportPdf() async {
    // Arabic-capable font so Arabic text renders (default Helvetica has no Arabic glyphs).
    final arabicFont = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Regular.ttf'));
    final arabicBold = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Bold.ttf'));
    final pdf = pw.Document();
    pdf.addPage(pw.Page(pageFormat: PdfPageFormat.a4, textDirection: pw.TextDirection.rtl, theme: pw.ThemeData.withFont(base: arabicFont, bold: arabicBold), build: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Text('ادارة المولدات - الفواتير', style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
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
          actions: [
            IconButton(
              icon: const Icon(Icons.auto_fix_high),
              tooltip: 'توليد الفواتير',
              onPressed: _showGenerateDialog,
            ),
            IconButton(icon: const Icon(Icons.download), onPressed: _invoices.isNotEmpty ? _exportPdf : null),
          ],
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
                // One scroll view for the header and the cards. The header (summary row, tabs,
                // month picker, collector and neighbourhood filters) is taller than a phone screen
                // on its own, so it used to sit in a fixed block above an Expanded list, squeezing
                // the list to nothing and leaving the invoices bunched at the bottom. As slivers the
                // header scrolls away with the cards, and the list always gets the full height.
                onRefresh: _load,
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                        child: Column(children: [
                          _buildSummaryRow(),
                          const SizedBox(height: 12),
                          _buildStatusTabs(),
                          const SizedBox(height: 10),
                          _buildFilterRow(),
                        ]),
                      ),
                    ),
                    if (_invoices.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          Icon(Icons.receipt_long, size: 64, color: Colors.grey),
                          SizedBox(height: 16),
                          Text('لا توجد فواتير', style: TextStyle(color: Colors.grey)),
                        ])),
                      )
                    else
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                        sliver: SliverList.builder(
                          itemCount: _invoices.length,
                          itemBuilder: (ctx, i) => _buildInvoiceCard(_invoices[i]),
                        ),
                      ),
                  ],
                ),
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
      // Counted off the receipts, so it is the invoices this collector actually took money on,
      // which is not the same set as the ones sitting on "paid".
      const SizedBox(width: 8),
      Expanded(child: _summaryCard('جباها 💵', const Color(0xFF6A1B9A), _num(s?['collected'], 'count'), _total(s?['collected']))),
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
          Text('\$${total.toStringAsFixed(2)}', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color)),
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
    return Column(children: [
      SizedBox(width: double.infinity, child: MonthYearFilter(
        initialMonth: _filterMonth, initialYear: _filterYear,
        onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
      )),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(flex: 2, child: _buildCollectorDropdown()),
        const SizedBox(width: 8),
        Expanded(flex: 2, child: _buildNeighborhoodDropdown()),
      ]),
    ]);
  }

  Widget _buildNeighborhoodDropdown() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade400), borderRadius: BorderRadius.circular(4)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String?>(
          isExpanded: true,
          value: _selectedNeighborhood,
          hint: const Text('الحي', style: TextStyle(fontSize: 13)),
          items: [
            DropdownMenuItem<String?>(value: null, child: Text('كل الأحياء', style: TextStyle(fontSize: 13, color: Colors.grey[600]))),
            ..._neighborhoods.map((n) => DropdownMenuItem<String?>(
              value: n,
              child: Text(n, style: const TextStyle(fontSize: 13)),
            )),
          ],
          onChanged: (v) { setState(() { _selectedNeighborhood = v; }); _load(); },
        ),
      ),
    );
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
    final oldDebt = _toDouble(inv['old_debt_total']);
    final remaining = (total - paid) + oldDebt;
    final discountAmount = _toDouble(inv['discount_amount']);
    final isPaid = paid > 0 || status == 'paid';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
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
            // On the card itself next to the other per-invoice actions, so printing from the phone
            // does not mean opening the الديون tab or using the PDF share sheet.
            IconButton(
              onPressed: () => _printInvoice(inv, isPaid: isPaid),
              icon: const Icon(Icons.print_outlined, size: 18),
              color: const Color(0xFF0D47A1),
              tooltip: 'طباعة الفاتورة',
            ),
            _invoiceMenu(inv, isPaid: isPaid),
            // Visible on every card, so a wrong invoice can be removed without hunting through a
            // menu. The server refuses anything carrying money.
            IconButton(
              onPressed: () => _showDeleteDialog(inv),
              icon: const Icon(Icons.delete_outline, size: 18),
              color: Colors.red,
              tooltip: 'حذف الفاتورة',
            ),
          ]),
          const SizedBox(height: 6),
          // الجابي is whoever took the money; the meter reader is shown separately and only when
          // it is a different person, so the card does not imply the reader collected it.
          _infoRow('الجابي', inv['collected_by_name'] ?? inv['collector_name'] ?? ''),
          if ((inv['collected_by_name'] ?? '') != (inv['collector_name'] ?? '') && (inv['collector_name'] ?? '') != '') ...[
            const SizedBox(height: 2),
            _infoRow('قارئ العداد', inv['collector_name'] ?? ''),
          ],
          const SizedBox(height: 2),
          _infoRow('الشهر', '${_arabicMonth(inv['month'])} ${inv['year']}'),
          // What the customer already owed before this bill, on the same line the receipt calls
          // "دين سابق", so the office can see this month and the arrears together without opening
          // the account. It is the old debt only: this invoice's own remaining is in المتبقي below.
          if (oldDebt > 0.005) ...[
            const SizedBox(height: 2),
            _infoRow('دين سابق', '\$${oldDebt.toStringAsFixed(2)}', valueColor: Colors.red),
          ],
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

  /// Prints the current state of an invoice on the paired thermal printer.
  ///
  /// The paper mirrors the card on purpose: when the customer still has arrears, the receipt shows
  /// the bill and the "دين سابق" that make up the same "المتبقي" figure the office is looking at,
  /// so the two cannot disagree. Printing never changes what is owed.
  Future<void> _printInvoice(dynamic inv, {required bool isPaid}) async {
    final printer = PrinterService.instance;
    final connected = await printer.checkConnected();
    if (!connected) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('لا توجد طابعة متصلة. اربطها من الإعدادات > إعدادات الطابعة'),
          backgroundColor: Colors.red,
        ));
      }
      return;
    }
    try {
      final rateData = await ApiService.getExchangeRate();
      final rate = _toDouble(rateData['rate']);
      final total = _toDouble(inv['total']);
      final paid = _toDouble(inv['paid']);
      final oldDebt = _toDouble(inv['old_debt_total']);
      final invoice = Map<String, dynamic>.from(inv as Map);
      if (oldDebt > 0.005) {
        await printer.printCombinedReceipt(
          invoice: invoice,
          customer: {
            'subscriber_name': inv['subscriber_name'],
            'zone': inv['zone'],
            'meter_number': inv['meter_number'],
            'ampere': inv['ampere'],
            'old_debt_total': oldDebt,
            'total_due': (total - paid) + oldDebt,
          },
          exchangeRate: rate,
          paidAmount: paid,
          remainingTotal: (total - paid) + oldDebt,
        );
      } else {
        await printer.printInvoiceReceipt(invoice: invoice, exchangeRate: rate);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(isPaid ? 'تم طباعة الإيصال' : 'تم طباعة الفاتورة'),
          backgroundColor: Colors.green,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشلت الطباعة: ${e.toString().replaceFirst('Exception: ', '')}'), backgroundColor: Colors.red));
      }
    }
  }

  /// The two corrections that undo a mistake, kept behind one menu because neither is done to a normal
  /// invoice: an unpaid one can be reissued against today's rates, a closed one returned to unpaid.
  /// Which is offered follows the invoice's state, so the office is never shown an action the server
  /// refuses.
  Widget _invoiceMenu(dynamic inv, {required bool isPaid}) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert, size: 18),
      tooltip: 'خيارات أخرى',
      onSelected: (value) {
        if (value == 'regenerate') _showRegenerateDialog(inv);
        if (value == 'unclose') _showUncloseDialog(inv);
      },
      itemBuilder: (context) => [
        if (!isPaid)
          const PopupMenuItem(
            value: 'regenerate',
            child: Row(children: [
              Icon(Icons.autorenew, size: 18, color: Color(0xFF0D47A1)),
              SizedBox(width: 8),
              Text('حذف الفاتورة وإعادة توليدها', style: TextStyle(fontSize: 12)),
            ]),
          ),
        if (isPaid)
          const PopupMenuItem(
            value: 'unclose',
            child: Row(children: [
              Icon(Icons.undo, size: 18, color: Colors.red),
              SizedBox(width: 8),
              Text('إرجاع الفاتورة غير مدفوعة', style: TextStyle(fontSize: 12)),
            ]),
          ),
      ],
    );
  }

  /// Removes an invoice for good, without raising a replacement.
  ///
  /// For an invoice that should never have existed rather than one that was priced wrongly: for a
  /// mispriced bill, regenerate is right because it keeps the old row as the record of what was
  /// originally billed, and this does not. The amount is repeated before asking so the wrong card
  /// cannot be deleted by accident in a long list.
  Future<void> _showDeleteDialog(dynamic inv) async {
    final total = _toDouble(inv['total']);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الفاتورة', style: TextStyle(fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('سيتم حذف الفاتورة رقم ${inv['invoice_number'] ?? ''} بقيمة \$${total.toStringAsFixed(2)} '
                '${inv['subscriber_name'] ?? ''} نهائياً.'),
            const SizedBox(height: 10),
            const Text('لا يمكن التراجع عن هذه العملية.', style: TextStyle(color: Colors.red, fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      final res = await ApiService.deleteInvoice(_toInt(inv['id']));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تم حذف الفاتورة رقم ${res['invoice_number']}'),
          backgroundColor: Colors.green,
        ));
      }
      _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذر حذف الفاتورة: ${e.toString().replaceFirst('Exception: ', '')}'), backgroundColor: Colors.red));
      }
    }
  }

  /// A close books money, so returning the invoice takes the money back out of the office account and
  /// reopens the period's debt. It asks for the reason, since that is the only record left of why a
  /// receipt that had been issued was withdrawn.
  Future<void> _showUncloseDialog(dynamic inv) async {
    final total = _toDouble(inv['total']);
    final paid = _toDouble(inv['paid']);
    final controller = TextEditingController();
    String? error;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('إرجاع الفاتورة غير مدفوعة', style: TextStyle(fontSize: 16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('سيتم إرجاع الفاتورة رقم ${inv['invoice_number'] ?? ''} بقيمة \$${total.toStringAsFixed(2)} '
                  'إلى غير مدفوعة، وسحب المبلغ المدفوع \$${paid.toStringAsFixed(2)} من حساب المكتب.'),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                decoration: InputDecoration(
                  labelText: 'سبب الإرجاع',
                  border: const OutlineInputBorder(),
                  errorText: error,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () {
                if (controller.text.trim().isEmpty) {
                  setState(() => error = 'سبب الإرجاع مطلوب');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
              child: const Text('إرجاع الفاتورة'),
            ),
          ],
        ),
      ),
    );

    final reason = controller.text.trim();
    controller.dispose();
    if (confirmed != true || reason.isEmpty) return;

    try {
      final res = await ApiService.uncloseInvoice(_toInt(inv['id']), reason);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تم إرجاع الفاتورة، وسُحب \$${_toDouble(res['removed']).toStringAsFixed(2)} من حساب المكتب'),
          backgroundColor: Colors.green,
        ));
      }
      _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذر إرجاع الفاتورة: $e'), backgroundColor: Colors.red));
      }
    }
  }

  Future<void> _showRegenerateDialog(dynamic inv) async {
    final total = _toDouble(inv['total']);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الفاتورة وإعادة توليدها', style: TextStyle(fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('سيتم حذف الفاتورة رقم ${inv['invoice_number'] ?? ''} بقيمة \$${total.toStringAsFixed(2)} '
                'وتوليد فاتورة جديدة من نفس القراءة بالسعر الحالي.'),
            const SizedBox(height: 12),
            const Text('لا يمكن التراجع عن هذه العملية.', style: TextStyle(color: Colors.red, fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            child: const Text('حذف وإعادة توليد'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      final res = await ApiService.regenerateInvoice(_toInt(inv['id']));
      final newTotal = _toDouble(res['total']);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تم حذف الفاتورة وتوليد فاتورة رقم ${res['invoice_number']} بقيمة \$${newTotal.toStringAsFixed(2)}'),
          backgroundColor: Colors.green,
        ));
      }
      _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذرت إعادة التوليد: $e'), backgroundColor: Colors.red));
      }
    }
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
      Text('\$${amount.toStringAsFixed(2)}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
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
