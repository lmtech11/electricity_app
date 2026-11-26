import 'package:flutter/material.dart';
import '../models/subscriber.dart';
import '../services/api_service.dart';
import '../services/whatsapp_share.dart';
import '../utils/billing_period.dart';
import '../utils/invoice_statement.dart';
import 'collect_screen.dart';

class CollectionView extends StatefulWidget {
  final String zone;
  final String neighborhood;

  /// The neighborhoods a collector is allowed to collect in, comma separated as the server stores
  /// them ("ب,ت,س"). Empty means the whole zone, which is the office account's case.
  final List<String> allowedHoods;

  const CollectionView({
    super.key,
    required this.zone,
    required this.neighborhood,
    this.allowedHoods = const [],
  });

  @override
  State<CollectionView> createState() => CollectionViewState();
}

class CollectionViewState extends State<CollectionView> {
  List<dynamic> _invoices = [];
  Map<String, dynamic>? _summary;
  bool _loading = true;
  String? _error;
  String? _statusFilter;
  late int _month;
  late int _year;
  final _searchController = TextEditingController();
  String _searchQuery = '';

  /// The invoice being sent over WhatsApp, so one tap cannot open two chats.
  int? _sendingInvoiceId;

  /// The حي chips above the list. Null is every neighborhood this account may collect in.
  ///
  /// The list comes from the dashboard, which already holds the zone's subscribers, so the two tabs
  /// offer the same neighborhoods and no extra request is made.
  List<String> _hoods = [];
  String? _selectedHood;

  @override
  void initState() {
    super.initState();
    final period = BillingPeriod.forCollection();
    _month = period.month;
    _year = period.year;
    _hoods = _normalizedHoods(widget.allowedHoods);
    load();
  }

  @override
  void didUpdateWidget(covariant CollectionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The dashboard refreshes its snapshot after a sync, so the chips follow it.
    final fresh = _normalizedHoods(widget.allowedHoods);
    if (!_sameList(fresh, _hoods)) {
      setState(() {
        _hoods = fresh;
        if (_selectedHood != null && !fresh.contains(_selectedHood)) _selectedHood = null;
      });
    }
  }

  static List<String> _normalizedHoods(List<String> raw) {
    final out = <String>[];
    for (final h in raw) {
      final t = h.trim();
      if (t.isNotEmpty && !out.contains(t)) out.add(t);
    }
    out.sort();
    return out;
  }

  static bool _sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<dynamic> get _filteredInvoices {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _invoices;
    return _invoices.where((i) {
      final name = (i['subscriber_name'] ?? '').toString().toLowerCase();
      final meter = (i['meter_number'] ?? '').toString().toLowerCase();
      return name.contains(q) || meter.contains(q);
    }).toList();
  }

  bool get _inDebtorsTab => _statusFilter == 'debtors';

  /// A frozen account (مجمد) has no monthly bill of its own, so it never shows up under مدفوعة or
  /// غير مدفوعة. It only ever appears in the dedicated مجمد tab, which is what makes that tab the
  /// one place a collector can find every frozen account they are owed money from.
  bool get _inFrozenTab => _statusFilter == 'frozen';

  /// Which neighborhoods to ask the server for.
  ///
  /// When a chip is chosen that one neighborhood is sent; otherwise the collector's assigned list
  /// is sent, so the default view is the same as it was before the chips existed and a collector
  /// who is given one neighborhood is never handed another one.
  String? get _hoodQuery {
    if (_selectedHood != null) return _selectedHood;
    return widget.neighborhood.isNotEmpty ? widget.neighborhood : null;
  }

  void _selectHood(String? hood) {
    final next = hood == _selectedHood ? null : hood;
    if (next == _selectedHood) return;
    setState(() => _selectedHood = next);
    load();
  }

  Future<void> load() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; _invoices = []; _summary = null; });
    try {
      final data = await ApiService.getInvoices(
        zone: widget.zone,
        month: _month,
        year: _year,
        neighborhood: _hoodQuery,
        status: (_inDebtorsTab || _inFrozenTab) ? null : _statusFilter,
        debtors: (_inDebtorsTab || _inFrozenTab) ? true : null,
        frozen: _inFrozenTab ? true : null,
      );
      if (!mounted) return;
      setState(() {
        _summary = data['summary'] as Map<String, dynamic>?;
        _invoices = (data['invoices'] as List<dynamic>?) ?? [];
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = e.toString().replaceFirst('Exception: ', ''); _invoices = []; });
    }
  }

  void _openCollect(dynamic inv) {
    final sub = Subscriber(
      id: (inv['subscriber_id'] as num).toInt(),
      name: (inv['subscriber_name'] ?? '').toString(),
      zone: (inv['zone'] ?? widget.zone).toString(),
      ampere: (inv['ampere'] as String? ?? '0A'),
      meterNumber: (inv['meter_number'] ?? '').toString(),
      monthlyRate: (inv['total'] as num?)?.toDouble() ?? 0,
      isActive: inv['is_debt_only'] != null ? 0 : ((inv['is_active'] as num?)?.toInt() ?? 1),
      debtTotal: (inv['debt_total'] as num?)?.toDouble(),
    );
    Navigator.push(context, MaterialPageRoute(
      builder: (_) => CollectScreen(
        subscriber: sub,
        month: (inv['month'] as num?)?.toInt() ?? _month,
        year: (inv['year'] as num?)?.toInt() ?? _year,
      ),
    )).then((_) => load());
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        const Icon(Icons.error_outline, size: 48, color: Colors.red),
        const SizedBox(height: 16),
        Text('خطأ: $_error', textAlign: TextAlign.center),
        const SizedBox(height: 16),
        ElevatedButton(onPressed: load, child: const Text('إعادة محاولة')),
      ]));
    }
    return RefreshIndicator(
      onRefresh: load,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
          child: _buildPeriodPicker(),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: _buildSummaryRow(),
        ),
        if (_hoods.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 12, left: 12, top: 6),
            child: _buildHoodRow(),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: _buildSearchBar(),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: _buildStatusTabs(),
        ),
        Expanded(child: _filteredInvoices.isEmpty
            ? (_invoices.isEmpty
                ? Center(child: _inDebtorsTab
                    ? Text(_inFrozenTab
                        ? 'لا توجد ديون على المشتركين المجمدين'
                        : 'لا توجد ديون على المشتركين', style: TextStyle(color: Colors.grey))
                    : const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text('لا توجد فواتير لهذا الشهر في حيّك', style: TextStyle(color: Colors.grey)),
                        SizedBox(height: 8),
                        Text('تظهر الفواتير بعد تسجيل القراءة وتوليد الفواتير وإصدارها من الإدارة', style: TextStyle(fontSize: 12, color: Colors.grey)),
                      ]))
                : const Center(child: Text('لا توجد نتائج مطابقة للبحث', style: TextStyle(color: Colors.grey))))
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                itemCount: _filteredInvoices.length,
                itemBuilder: (ctx, i) => _buildInvoiceCard(_filteredInvoices[i]),
              )),
      ]),
    );
  }

  Widget _buildPeriodPicker() {
    final now = DateTime.now();
    final years = [now.year + 1, now.year, now.year - 1, now.year - 2];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: const Color(0xFFE3F2FD), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF0D47A1).withOpacity(0.3))),
      child: Row(children: [
        Icon(Icons.calendar_month, color: Color(0xFF0D47A1), size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: DropdownButtonFormField<int>(
            value: _month,
            isDense: true,
            decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(vertical: 8, horizontal: 8), border: OutlineInputBorder()),
            items: List.generate(12, (i) => DropdownMenuItem(value: i + 1, child: Text(BillingPeriod.arabicMonths[i + 1], style: const TextStyle(fontSize: 13)))),
            onChanged: (v) { if (v != null) { setState(() => _month = v); load(); } },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: DropdownButtonFormField<int>(
            value: years.contains(_year) ? _year : now.year,
            isDense: true,
            decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(vertical: 8, horizontal: 8), border: OutlineInputBorder()),
            items: years.map((y) => DropdownMenuItem(value: y, child: Text('$y', style: const TextStyle(fontSize: 13), textDirection: TextDirection.ltr))).toList(),
            onChanged: (v) { if (v != null) { setState(() => _year = v); load(); } },
          ),
        ),
        const SizedBox(width: 8),
        Tooltip(
          message: 'الشهر الحالي',
          child: IconButton(
            icon: const Icon(Icons.refresh, size: 20, color: Color(0xFF0D47A1)),
            onPressed: () {
              final p = BillingPeriod.forCollection();
              setState(() { _month = p.month; _year = p.year; });
              load();
            },
          ),
        ),
      ]),
    );
  }

  Widget _buildSearchBar() {
    return TextField(
      controller: _searchController,
      onChanged: (v) => setState(() => _searchQuery = v),
      decoration: InputDecoration(
        hintText: 'ابحث باسم المشترك أو رقم العداد...',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _searchQuery.isNotEmpty
            ? IconButton(
                icon: const Icon(Icons.clear),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _searchQuery = '');
                },
              )
            : null,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
        filled: true,
        fillColor: Colors.grey[100],
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
      ),
    );
  }

  Widget _buildSummaryRow() {
    int cnt(dynamic s, String k) => ((s as Map<String, dynamic>?)?[k] as num?)?.toInt() ?? 0;
    if (_inDebtorsTab) {
      final totalDebt = _invoices.fold<double>(0, (sum, i) => sum + ((i['debt_total'] as num?)?.toDouble() ?? 0));
      return Row(children: [
        Expanded(child: _summaryCard(_inFrozenTab ? 'عدد المجمدين' : 'عدد المدينين', Colors.red, _invoices.length)),
        const SizedBox(width: 6),
        Expanded(child: _summaryCard('إجمالي الديون', Colors.red, totalDebt)),
      ]);
    }
    return Row(children: [
      Expanded(child: _summaryCard('مدفوعة', Colors.green, cnt(_summary?['paid'], 'count'))),
      const SizedBox(width: 6),
      Expanded(child: _summaryCard('جزئية', Colors.orange, cnt(_summary?['partial'], 'count'))),
      const SizedBox(width: 6),
      Expanded(child: _summaryCard('غير مدفوعة', Colors.red, cnt(_summary?['unpaid'], 'count'))),
    ]);
  }

  Widget _summaryCard(String title, Color color, num count) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(8), border: Border.all(color: color.withOpacity(0.4))),
      child: Column(children: [
        Text(title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color)),
        const SizedBox(height: 2),
        Text('$count', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color)),
      ]),
    );
  }

  /// The حي filter, matching the readings tab so the two tabs are used the same way.
  ///
  /// Nothing to switch between when the account collects a single neighborhood, so the chips only
  /// appear once there is a choice.
  Widget _buildHoodRow() {
    final label = widget.neighborhood.isEmpty ? widget.zone : 'الحي المخصص: ${widget.neighborhood.replaceAll(',', '،')}';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Icon(Icons.place, size: 14, color: Color(0xFF0D47A1)),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            _selectedHood != null ? 'حي $_selectedHood' : label,
            style: const TextStyle(fontSize: 11, color: Color(0xFF0D47A1), fontWeight: FontWeight.bold),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ]),
      if (_hoods.length > 1)
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(top: 4),
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: ChoiceChip(
                  label: const Text('كل الأحياء'),
                  selected: _selectedHood == null,
                  onSelected: (_) => _selectHood(null),
                ),
              ),
              ..._hoods.map((h) => Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: ChoiceChip(
                      label: Text(h),
                      selected: _selectedHood == h,
                      onSelected: (sel) => _selectHood(sel ? h : null),
                    ),
                  )),
            ],
          ),
        ),
    ]);
  }

  Widget _buildStatusTabs() {
    final tabs = [
      ('الكل', null),
      ('مدفوعة', 'paid'),
      ('جزئية', 'partial'),
      ('غير مدفوعة', 'debt'),
      // مجمد has a tab of its own rather than being folded into الديون. A collector chasing a
      // frozen account does not care what the month's bill was, only what is owed and that the
      // meter is not producing, and mixing the two lists made both harder to read.
      ('مجمد', 'frozen'),
      ('الديون', 'debtors'),
    ];
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: tabs.map((t) {
        final selected = _statusFilter == t.$2;
        final isFrozen = t.$2 == 'frozen';
        final isDebtors = t.$2 == 'debtors';
        final base = isFrozen ? Colors.orange : (isDebtors ? Colors.red : const Color(0xFF0D47A1));
        return GestureDetector(
          onTap: () { setState(() => _statusFilter = t.$2); load(); },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? base : Colors.grey[100],
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: selected ? base : Colors.grey[300]!),
            ),
            child: Text(t.$1, textAlign: TextAlign.center, style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.bold, color: selected ? Colors.white : Colors.grey[600],
            )),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildInvoiceCard(dynamic inv) {
    final isDebtOnly = inv['is_debt_only'] != null && inv['is_debt_only'] == 1;
    if (isDebtOnly) return _buildDebtCard(inv, frozen: _inFrozenTab);
    final status = (inv['status'] ?? '').toString();
    final total = (inv['total'] as num?)?.toDouble() ?? 0;
    final paid = (inv['paid'] as num?)?.toDouble() ?? 0;
    // What the customer already owed before this bill. The collector chases one person, not one
    // invoice, so the card's "المتبقي" is the whole amount he has to collect: this month's
    // remainder plus the arrears behind it. Matches the printed receipt.
    final oldDebt = (inv['old_debt_total'] as num?)?.toDouble() ?? 0;
    final remaining = (total - paid) + oldDebt;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(inv['subscriber_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
            _statusBadge(status),
          ]),
          const SizedBox(height: 2),
          if ((inv['meter_number'] ?? '').toString().isNotEmpty)
            Text('عداد: ${inv['meter_number']}', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
          if (oldDebt > 0.005) ...[
            const SizedBox(height: 2),
            Text('دين سابق: \$${oldDebt.toStringAsFixed(2)}', style: TextStyle(fontSize: 12, color: Colors.red[700])),
          ],
          const Divider(height: 12),
          Row(children: [
            Expanded(child: _amountCol('الإجمالي', total, Colors.black)),
            Expanded(child: _amountCol('المدفوع', paid, Colors.green)),
            Expanded(child: _amountCol('المتبقي', remaining, remaining > 0 ? Colors.red : Colors.grey)),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: () => _openCollect(inv),
                icon: const Icon(Icons.monetization_on, size: 18),
                label: Text(remaining > 0 ? 'جباية / دفع' : 'عرض السند'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: remaining > 0 ? const Color(0xFF0D47A1) : Colors.green,
                  foregroundColor: Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 8),
            _buildWhatsAppButton(inv),
          ]),
        ]),
      ),
    );
  }

  Widget _buildDebtCard(dynamic inv, {bool frozen = false}) {
    final total = (inv['debt_total'] as num?)?.toDouble() ?? (inv['total'] as num?)?.toDouble() ?? 0;
    final badgeColor = frozen ? Colors.orange : Colors.red;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: BorderSide(color: badgeColor, width: 1)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(inv['subscriber_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: badgeColor.withOpacity(0.15), borderRadius: BorderRadius.circular(12)),
              child: Text(frozen ? 'مجمد' : 'مدين',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: badgeColor)),
            ),
          ]),
          const SizedBox(height: 2),
          Text('عداد: ${inv['meter_number'] ?? ''}', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
          const Divider(height: 12),
          Row(children: [
            Expanded(child: _amountCol('الدين', total, badgeColor)),
            const Expanded(child: SizedBox()),
            const Expanded(child: SizedBox()),
          ]),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _openCollect(inv),
              icon: const Icon(Icons.monetization_on, size: 18),
              label: Text(frozen ? 'جباية الدين' : 'جباية / تسوية الدين'),
              style: ElevatedButton.styleFrom(backgroundColor: badgeColor, foregroundColor: Colors.white),
            ),
          ),
        ]),
      ),
    );
  }

  /// One tap: builds this invoice as a PDF and opens WhatsApp on the customer's chat with the file
  /// and a caption already attached. The collector only presses send in WhatsApp, which no app is
  /// allowed to do for them.
  Widget _buildWhatsAppButton(dynamic inv) {
    final statement = InvoiceStatement.fromInvoiceRow(Map<String, dynamic>.from(inv as Map));
    final id = (inv['id'] as num?)?.toInt();
    final busy = id != null && _sendingInvoiceId == id;
    return ElevatedButton.icon(
      onPressed: _sendingInvoiceId != null ? null : () => _sendInvoice(statement, id),
      icon: busy
          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
          : const Icon(Icons.send, size: 18),
      label: const Text('واتساب'),
      style: ElevatedButton.styleFrom(
        backgroundColor: statement.hasPhone ? const Color(0xFF25D366) : Colors.grey,
        foregroundColor: Colors.white,
      ),
    );
  }

  Future<void> _sendInvoice(InvoiceStatement s, int? invoiceId) async {
    if (!s.hasPhone) {
      _snack('لا يوجد رقم هاتف لـ ${s.name}. أضف الرقم من شاشة المشترك ثم أعد الإرسال.', Colors.orange);
      return;
    }
    setState(() => _sendingInvoiceId = invoiceId ?? -1);
    try {
      double rate = 0;
      try {
        rate = await ApiService.getExchangeRate();
      } catch (_) {
        // Offline or the rate is unavailable: send dollars only rather than not at all.
      }
      final bytes = await s.buildPdf(exchangeRate: rate);
      await WhatsAppShare.send(
        bytes: bytes,
        fileName: s.fileName,
        message: s.message(exchangeRate: rate),
        phone: s.phone,
      );
      _snack('تم فتح واتساب لإرسال الفاتورة إلى ${s.name}', Colors.green);
    } catch (e) {
      _snack(e is WhatsAppShareException ? e.message : e.toString().replaceFirst('Exception: ', ''), Colors.red);
    } finally {
      if (mounted) setState(() => _sendingInvoiceId = null);
    }
  }

  void _snack(String text, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), backgroundColor: color));
  }

  Widget _amountCol(String label, double amount, Color color) {
    return Column(children: [
      Text(label, style: TextStyle(fontSize: 10, color: Colors.grey[600])),
      Text('\$${amount.toStringAsFixed(2)}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
    ]);
  }

  Widget _statusBadge(String status) {
    final map = <String, List<dynamic>>{
      'paid': ['مدفوعة', Colors.green],
      'partial': ['جزئية', Colors.orange],
      'debt': ['غير مدفوعة', Colors.red],
    };
    final entry = map[status] ?? [status, Colors.grey];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: (entry[1] as Color).withOpacity(0.15), borderRadius: BorderRadius.circular(12)),
      child: Text(entry[0] as String, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: entry[1] as Color)),
    );
  }
}