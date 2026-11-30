import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../services/api_service.dart';
import '../services/printer_service.dart';
import '../services/receipt_pdf.dart';
import '../services/whatsapp_send.dart';
import '../utils/invoice_search.dart';
import '../utils/special_invoice_counters.dart';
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
  List<String> _neighborhoods = [];
  String? _selectedNeighborhood;

  // "فواتير خاصة": invoices priced by hand, ignoring the pricing settings.
  bool _showSpecial = false;
  List<dynamic> _specialInvoices = [];
  bool _loadingSpecial = false;

  // The search box. Filtering happens on the rows already loaded, so typing is instant and does
  // not ask the server for every keystroke.
  final TextEditingController _searchCtl = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  /// The invoices on screen, narrowed by whatever is in the search box. Each tab searches its own
  /// list, so a name typed on الفواتير الخاصة is not also tested against the ordinary bills.
  List<dynamic> get _visibleInvoices =>
      _showSpecial ? InvoiceSearch.filter(_specialInvoices, _searchQuery) : InvoiceSearch.filter(_invoices, _searchQuery);

  String get _arabicZone => widget.zoneName == 'barouk' ? 'الباروك' : widget.zoneName == 'baissour' ? 'بيصور' : widget.zoneName;

  /// The dollar-to-pound rate, held for a day the way the collector app holds it so a page load or
  /// a batch of prints does not ask the server for it every time.
  static double? _cachedExchangeRate;
  static DateTime? _cachedAt;
  double _rate = 89500;

  @override
  void initState() {
    super.initState();
    _loadCollectors();
    _load();
    _loadExchangeRate();
  }

  Future<void> _loadExchangeRate() async {
    final held = _cachedExchangeRate;
    final since = _cachedAt;
    if (held != null && since != null && DateTime.now().difference(since).inHours < 24) {
      if (mounted) setState(() => _rate = held);
      return;
    }
    try {
      final data = await ApiService.getExchangeRate();
      final fetched = (data['rate'] as num?)?.toDouble();
      if (fetched != null && fetched > 0) {
        _cachedExchangeRate = fetched;
        _cachedAt = DateTime.now();
        if (mounted) setState(() => _rate = fetched);
      }
    } catch (_) {
      // A receipt without a fresh rate still prints, at the last known one.
    }
  }

  @override
  void didChangeDependencies() { super.didChangeDependencies(); _loadCollectors(); _load(); }

  Future<void> _loadSpecial() async {
    setState(() => _loadingSpecial = true);
    try {
      final rows = await ApiService.getSpecialInvoices(month: _filterMonth, year: _filterYear, zone: _arabicZone);
      if (mounted) setState(() => _specialInvoices = rows);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
    }
    if (mounted) setState(() => _loadingSpecial = false);
  }

  void _switchTab(bool special) {
    setState(() => _showSpecial = special);
    if (special) _loadSpecial();
  }

  void _showGenerateDialog() {
    int selectedMonth = DateTime.now().month;
    int selectedYear = DateTime.now().year;
    bool generating = false;
    bool loadedMissing = false;
    bool loadingMissing = false;
    List<dynamic> missing = [];
    Map<String, dynamic>? selectedClient;
    final searchCtl = TextEditingController();

    // Every reading in this zone still waiting for a bill, whichever month it belongs to, so a
    // client read late in any month can be found by name or meter number instead of guessing the
    // month first. Each row carries its own month and year, which the generate step uses.
    Future<void> loadMissing(StateSetter setDialogState) async {
      setDialogState(() => loadingMissing = true);
      try {
        final rows = await ApiService.getMissingInvoices(_arabicZone);
        if (!mounted) return;
        setDialogState(() { missing = rows; loadingMissing = false; loadedMissing = true; });
      } catch (_) {
        if (!mounted) return;
        setDialogState(() { missing = []; loadingMissing = false; loadedMissing = true; });
      }
    }

    List<dynamic> filteredMissing() {
      final q = searchCtl.text.trim().toLowerCase();
      if (q.isEmpty) return missing;
      return missing.where((m) {
        final name = (m['subscriber_name'] ?? '').toString().toLowerCase();
        final meter = (m['meter_number'] ?? '').toString().toLowerCase();
        return name.contains(q) || meter.contains(q);
      }).toList();
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          if (!loadedMissing) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (ctx.mounted && !loadedMissing) loadMissing(setDialogState);
            });
          }
          final filtered = filteredMissing();
          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Row(children: [
                Icon(Icons.auto_awesome, color: Color(0xFF0D47A1)),
                SizedBox(width: 8),
                Text('توليد الفواتير'),
              ]),
              content: SizedBox(
                width: 460,
                child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const Text('لتوليد فواتير كل المنطقة اختر الشهر والسنة. أما مشترك أُدخل عداده متأخراً فابحث عنه بالاسم أو رقم العداد واختره لتوليد فاتورته وحده.'),
                    const SizedBox(height: 16),
                    Row(children: [
                      Expanded(child: DropdownButtonFormField<int>(
                        initialValue: selectedMonth,
                        decoration: const InputDecoration(labelText: 'الشهر', border: OutlineInputBorder(), isDense: true),
                        items: List.generate(12, (i) => DropdownMenuItem(value: i + 1, child: Text(_arabicMonth(i + 1)))),
                        onChanged: selectedClient != null ? null : (v) => setDialogState(() => selectedMonth = v ?? selectedMonth),
                      )),
                      const SizedBox(width: 12),
                      Expanded(child: DropdownButtonFormField<int>(
                        initialValue: selectedYear,
                        decoration: const InputDecoration(labelText: 'السنة', border: OutlineInputBorder(), isDense: true),
                        items: List.generate(5, (i) => DropdownMenuItem(value: selectedYear - 2 + i, child: Text('${selectedYear - 2 + i}'))),
                        onChanged: selectedClient != null ? null : (v) => setDialogState(() => selectedYear = v ?? selectedYear),
                      )),
                    ]),
                    const SizedBox(height: 16),
                    const Text('مشترك محدد (اختياري)', style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    if (selectedClient != null)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(color: const Color(0xFFE8F0FE), borderRadius: BorderRadius.circular(8)),
                        child: Row(children: [
                          const Icon(Icons.person, color: Color(0xFF0D47A1)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${selectedClient!['subscriber_name']} - ${selectedClient!['meter_number'] ?? ''}  (${_arabicMonth(_toInt(selectedClient!['month']))} ${selectedClient!['year']})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(icon: const Icon(Icons.close), tooltip: 'إلغاء الاختيار', onPressed: () => setDialogState(() => selectedClient = null)),
                        ]),
                      )
                    else ...[
                      TextField(
                        controller: searchCtl,
                        decoration: const InputDecoration(labelText: 'بحث باسم المشترك أو رقم العداد', prefixIcon: Icon(Icons.search), border: OutlineInputBorder(), isDense: true),
                        onChanged: (_) => setDialogState(() {}),
                      ),
                      const SizedBox(height: 8),
                      if (loadingMissing)
                        const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Center(child: CircularProgressIndicator()))
                      else if (missing.isEmpty)
                        const Padding(padding: EdgeInsets.symmetric(vertical: 20), child: Text('لا يوجد أي مشترك بحاجة لفاتورة', textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)))
                      else
                        Container(
                          height: 200,
                          decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade300), borderRadius: BorderRadius.circular(8)),
                          child: filtered.isEmpty
                              ? const Center(child: Text('لا نتائج مطابقة', style: TextStyle(color: Colors.grey)))
                              : ListView.builder(
                                  itemCount: filtered.length,
                                  itemBuilder: (_, i) {
                                    final m = filtered[i];
                                    return ListTile(
                                      dense: true,
                                      title: Text(m['subscriber_name']?.toString() ?? ''),
                                      subtitle: Text('عداد ${m['meter_number'] ?? '-'} — ${_arabicMonth(_toInt(m['month']))} ${m['year']}'),
                                      onTap: () => setDialogState(() => selectedClient = Map<String, dynamic>.from(m as Map)),
                                    );
                                  },
                                ),
                        ),
                    ],
                    const SizedBox(height: 16),
                    if (generating) const Column(children: [CircularProgressIndicator(), SizedBox(height: 8), Text('جاري التوليد...')]),
                    if (!generating)
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: () async {
                            setDialogState(() => generating = true);
                            try {
                              final subId = selectedClient != null ? _toInt(selectedClient!['subscriber_id']) : null;
                              final month = selectedClient != null ? _toInt(selectedClient!['month']) : selectedMonth;
                              final year = selectedClient != null ? _toInt(selectedClient!['year']) : selectedYear;
                              final resp = await ApiService.generateBatchInvoices(
                                _arabicZone, month, year, subscriberId: subId);
                              if (!ctx.mounted) return;
                              Navigator.pop(ctx);
                              _load();
                              final created = resp['created'] ?? 0;
                              final total = (resp['total_amount'] as num?)?.toDouble() ?? 0;
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                content: Text('تم إنشاء $created فاتورة بقيمة \$${total.toStringAsFixed(2)}'),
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
        },
      ),
    );
  }

  void _showIssueDialog() {
    int selectedMonth = DateTime.now().month;
    int selectedYear = DateTime.now().year;
    bool issuing = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Row(children: [
              Icon(Icons.rocket_launch_outlined, color: Color(0xFF2E7D32)),
              SizedBox(width: 8),
              Text('إصدار الفواتير'),
            ]),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('الفواتير المتولدة (مسودات) لن تظهر للجباة قبل إصدارها. اختر الشهر والسنة لإظهار فواتيره للجباة.'),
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
              if (issuing) const Column(children: [CircularProgressIndicator(), SizedBox(height: 8), Text('جاري الإصدار...')]),
              if (!issuing)
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      setDialogState(() => issuing = true);
                      try {
                        final resp = await ApiService.issueBatchInvoices(_arabicZone, selectedMonth, selectedYear);
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        _load();
                        final issued = (resp['issued'] as num?)?.toInt() ?? 0;
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text('تم إصدار $issued فاتورة وسوف تظهر للجباة'),
                          backgroundColor: Colors.green,
                        ));
                      } catch (e) {
                        setDialogState(() => issuing = false);
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text('خطأ: $e'),
                          backgroundColor: Colors.red,
                        ));
                      }
                    },
                    icon: const Icon(Icons.rocket_launch_outlined),
                    label: const Text('إصدار'),
                    style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12), backgroundColor: const Color(0xFF2E7D32)),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  /// Removes a whole month that was billed by mistake. The server is asked what would go before
  /// anything happens, so the admin agrees to real figures, and any invoice holding money is named
  /// instead of offering a button the server would refuse.
  Future<void> _showWipeMonthDialog() async {
    int selectedMonth = _filterMonth ?? DateTime.now().month;
    int selectedYear = _filterYear;
    Map<String, dynamic>? preview;
    bool busy = false;
    String? error;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final blocked = (preview?['blocked'] as List<dynamic>?) ?? const [];
          final count = _toInt(preview?['invoices']);
          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('حذف فواتير شهر كامل', style: TextStyle(fontSize: 16)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(child: DropdownButtonFormField<int>(
                        initialValue: selectedMonth,
                        decoration: const InputDecoration(labelText: 'الشهر', border: OutlineInputBorder(), isDense: true),
                        items: List.generate(12, (i) => DropdownMenuItem(value: i + 1, child: Text(_arabicMonth(i + 1)))),
                        onChanged: (v) => setDialogState(() { selectedMonth = v ?? selectedMonth; preview = null; }),
                      )),
                      const SizedBox(width: 12),
                      Expanded(child: DropdownButtonFormField<int>(
                        initialValue: selectedYear,
                        decoration: const InputDecoration(labelText: 'السنة', border: OutlineInputBorder(), isDense: true),
                        items: List.generate(5, (i) => DropdownMenuItem(value: lebanonNow.year - 2 + i, child: Text('${lebanonNow.year - 2 + i}'))),
                        onChanged: (v) => setDialogState(() { selectedYear = v ?? selectedYear; preview = null; }),
                      )),
                    ]),
                    const SizedBox(height: 12),
                    if (busy) const Center(child: CircularProgressIndicator()),
                    if (error != null) Text(error!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                    if (preview != null && !busy) ...[
                      if (count == 0)
                        const Text('لا توجد فواتير لهذا الشهر.')
                      else
                        Text('$count فاتورة بقيمة \$${_toDouble(preview!['total']).toStringAsFixed(2)}، '
                            'و${_toInt(preview!['debts_removed'])} دين ناتج عنها.'),
                      if (blocked.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        const Text('لا يمكن الحذف، هذه الفواتير عليها مبالغ مسددة. أرجعها غير مدفوعة أولاً:',
                            style: TextStyle(color: Colors.red, fontSize: 12)),
                        const SizedBox(height: 4),
                        ...blocked.map((b) => Text(
                            '• رقم ${b['invoice_number'] ?? ''} - ${b['subscriber_name'] ?? ''} - \$${_toDouble(b['paid']).toStringAsFixed(2)}'
                            '${b['retired'] == true ? ' (فاتورة مستبدلة)' : ''}',
                            style: const TextStyle(fontSize: 12))),
                      ] else if (count > 0) ...[
                        const SizedBox(height: 8),
                        const Text('تبقى القراءات والخصومات، ويمكن توليد فواتير هذا الشهر من جديد.',
                            style: TextStyle(fontSize: 12, color: Colors.black54)),
                        const SizedBox(height: 4),
                        const Text('لا يمكن التراجع عن هذه العملية.', style: TextStyle(color: Colors.red, fontSize: 12)),
                      ],
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: busy ? null : () => Navigator.pop(ctx), child: const Text('إلغاء')),
                if (preview == null)
                  ElevatedButton(
                    onPressed: busy ? null : () async {
                      setDialogState(() { busy = true; error = null; });
                      try {
                        final res = await ApiService.wipeInvoicesPeriod(_arabicZone, selectedMonth, selectedYear, dryRun: true);
                        setDialogState(() { preview = res; busy = false; });
                      } catch (e) {
                        setDialogState(() { error = e.toString().replaceFirst('Exception: ', ''); busy = false; });
                      }
                    },
                    child: const Text('متابعة'),
                  )
                else if (count > 0 && blocked.isEmpty)
                  ElevatedButton(
                    onPressed: busy ? null : () async {
                      setDialogState(() { busy = true; error = null; });
                      try {
                        final res = await ApiService.wipeInvoicesPeriod(_arabicZone, selectedMonth, selectedYear);
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        _load();
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text('تم حذف ${res['invoices']} فاتورة'),
                          backgroundColor: Colors.green,
                        ));
                      } catch (e) {
                        // The month changed since the preview, most likely a collection came in.
                        setDialogState(() { error = e.toString().replaceFirst('Exception: ', ''); preview = null; busy = false; });
                      }
                    },
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                    child: const Text('حذف نهائي'),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _loadCollectors() async {
    try {
      final c = await ApiService.getCollectors(zone: _arabicZone);
      if (mounted) setState(() => _collectors = c);
    } catch (_) {}
    try {
      final n = await ApiService.getNeighborhoods(_arabicZone);
      if (mounted) setState(() => _neighborhoods = n);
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
        collectedBy: _selectedCollectorId?.toString(),
        neighborhood: _selectedNeighborhood,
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
                // Header and list in one scroll view. As a fixed block above an Expanded list, the
                // header is taller than a phone screen, which left the list with almost no height
                // and pushed the invoices to the bottom of the page.
                onRefresh: _load,
                child: CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                        child: _buildMainTabs(),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(children: [
                      if (!_showSpecial)
                        SizedBox(width: double.infinity, child: Row(children: [
                        Expanded(child: ElevatedButton.icon(
                          onPressed: _showGenerateDialog,
                          icon: const Icon(Icons.auto_awesome, size: 18),
                          label: const Text('توليد الفواتير'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0D47A1),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        )),
                        const SizedBox(width: 8),
                        Expanded(child: ElevatedButton.icon(
                          onPressed: _showIssueDialog,
                          icon: const Icon(Icons.rocket_launch_outlined, size: 18),
                          label: const Text('إصدار الفواتير'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF2E7D32),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        )),
                        const SizedBox(width: 4),
                        IconButton(
                          onPressed: _showWipeMonthDialog,
                          icon: const Icon(Icons.delete_sweep_outlined),
                          color: Colors.red,
                          tooltip: 'حذف فواتير شهر كامل',
                        ),
                        ])),
                      if (_showSpecial) ...[
                        SizedBox(width: double.infinity, child: ElevatedButton.icon(
                          onPressed: _showSpecialInvoiceDialog,
                          icon: const Icon(Icons.price_change, size: 18),
                          label: const Text('فاتورة خاصة جديدة'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF6A1B9A),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        )),
                        const SizedBox(height: 12),
                        _buildFilterRow(),
                        const SizedBox(height: 10),
                        _buildSearchBar(),
                      ] else ...[
                        const SizedBox(height: 12),
                        _buildSummaryRow(),
                        const SizedBox(height: 12),
                        _buildStatusTabs(),
                        const SizedBox(height: 10),
                        _buildFilterRow(),
                        const SizedBox(height: 10),
                        _buildSearchBar(),
                      ],
                    ]),
                  ),
                    ),
                    if (_showSpecial)
                      ..._buildSpecialSlivers()
                    else if (_invoices.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: Text('لا توجد فواتير', style: TextStyle(color: Colors.grey))),
                      )
                    else if (_visibleInvoices.isEmpty)
                      SliverFillRemaining(hasScrollBody: false, child: _noResults())
                    else
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        sliver: SliverList.builder(
                          itemCount: _visibleInvoices.length,
                          itemBuilder: (ctx, i) => _buildInvoiceCard(_visibleInvoices[i]),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildMainTabs() {
    Widget tab(String label, bool special, IconData icon) {
      final active = _showSpecial == special;
      return Expanded(
        child: GestureDetector(
          onTap: () => _switchTab(special),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: active ? (special ? const Color(0xFF6A1B9A) : const Color(0xFF0D47A1)) : Colors.grey[200],
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 18, color: active ? Colors.white : Colors.grey[700]),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(color: active ? Colors.white : Colors.grey[700], fontWeight: FontWeight.bold)),
            ]),
          ),
        ),
      );
    }

    return Row(children: [
      tab('فواتير خاصة', true, Icons.price_change),
      const SizedBox(width: 8),
      tab('الفواتير العادية', false, Icons.receipt_long),
    ]);
  }


  double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;
  int _toInt(dynamic v) => int.tryParse(v?.toString() ?? '') ?? 0;

  /// Mirrors the server side special-invoice math so the admin sees the amount before saving.
  double previewTotal(String sub, String oldR, String newR, String kwh) {
    final consumption = _toDouble(newR) - _toDouble(oldR);
    if (consumption < 0) return 0;
    return _toDouble(sub) + consumption * _toDouble(kwh);
  }

  void _showDiscountDialog(Map<String, dynamic> invoice) {
    final amtCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    final invoiceId = _toInt(invoice['id']);
    final currentTotal = _toDouble(invoice['total']);
    // One id for this whole dialog: a retry of the same discount is recognised by the server as a
    // repeat, so a lost reply cannot cost the client the money twice.
    final opId = ApiService.newOpId('discount');

    showDialog(
      context: context,
      builder: (ctx) {
        double discountAmount = 0;
        bool submitting = false;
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
                  // A double tap on a slow connection posts the discount twice, and the client is
                  // charged for it. The button is disabled the moment a submit starts, so a second
                  // tap during the round trip is dropped rather than queued.
                  if (submitting) return;
                  final amount = double.tryParse(amtCtrl.text);
                  if (amount == null || amount <= 0) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى إدخال مبلغ صحيح'), backgroundColor: Colors.red));
                    return;
                  }
                  if (amount > currentTotal) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('الخصم أكبر من المبلغ المستحق'), backgroundColor: Colors.red));
                    return;
                  }
                  setDialogState(() => submitting = true);
                  try {
                    await ApiService.createDiscount({
                      'invoice_id': invoiceId,
                      'amount': amount,
                      'reason': reasonCtrl.text,
                    }, clientOpId: opId);
                    if (!mounted) return;
                    Navigator.pop(ctx);
                    _load();
                  } catch (e) {
                    if (!mounted) return;
                    setDialogState(() => submitting = false);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
                  }
                }, child: Text(submitting ? '...' : 'تطبيق')),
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

  Widget _buildSearchBar() {
    final searching = _searchQuery.trim().isNotEmpty;
    return TextField(
      controller: _searchCtl,
      onChanged: (v) => setState(() => _searchQuery = v),
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: Colors.grey[100],
        hintText: 'ابحث باسم المشترك أو رقم العداد أو رقم الفاتورة',
        prefixIcon: const Icon(Icons.search, size: 20),
        suffixIcon: searching
            ? IconButton(
                icon: const Icon(Icons.clear, size: 18),
                tooltip: 'مسح البحث',
                onPressed: () {
                  _searchCtl.clear();
                  setState(() => _searchQuery = '');
                },
              )
            : null,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
      ),
    );
  }

  Widget _buildInvoiceCard(dynamic inv) {
    final status = (inv['status'] ?? '').toString();
    final total = (inv['total'] as num?)?.toDouble() ?? 0;
    final paid = (inv['paid'] as num?)?.toDouble() ?? 0;
    final oldDebt = _toDouble(inv['old_debt_total']);
    final invoiceRemaining = total - paid;
    // The card owes the whole account: this month's remainder plus what came before.
    final remaining = invoiceRemaining + oldDebt;
    final discountAmount = _toDouble(inv['discount_amount']);
    final isPaid = paid > 0 || status == 'paid';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // The name has a line of its own. It used to share one row with the printer mark, the draft
          // badge, the discount chip and the status badge, which on a phone left the name a few pixels
          // wide, so its letters wrapped one under another and piled up.
          Text(
            inv['subscriber_name'] ?? '',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text((inv['printed'] as num?)?.toInt() == 1 ? '🖨️ ✅' : '🖨️ ❌', style: const TextStyle(fontSize: 13)),
            if ((inv['issued'] as num?)?.toInt() != 1)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: Colors.orange.withOpacity(0.15), borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.orange)),
                child: const Text('مسودة - غير مصدرة', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.orange)),
              ),
            _statusBadge(status),
            if (!isPaid)
              InkWell(
                onTap: () => _showDiscountDialog(inv),
                child: Container(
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
          // The bill reads as settled once its remainder moves, so the card says where the money went.
          if (_toDouble(inv['carried_amount']) > 0)
            _infoRow('مرحّل إلى الديون', '\$${_toDouble(inv['carried_amount']).toStringAsFixed(2)}'),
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
          const SizedBox(height: 8),
          // Closing settles this bill only. The arrears are separate debts and are not taken by closing an
          // invoice, so the close dialog is given the invoice's own remainder, not the combined card total.
          _buildInvoiceActions(inv, isPaid: isPaid, remaining: invoiceRemaining, periodLabel: '${_arabicMonth(inv['month'])} ${inv['year']}'),
        ]),
      ),
    );
  }

  /// Prints (paid or unpaid) and, for the admin, closes the invoice into the office account.
  Widget _buildInvoiceActions(dynamic inv, {required bool isPaid, required double remaining, required String periodLabel}) {
    return Row(children: [
      if (!isPaid)
        Expanded(child: OutlinedButton.icon(
          onPressed: () => _printInvoice(inv, periodLabel: periodLabel, isPaid: false),
          icon: const Icon(Icons.print_outlined, size: 16),
          label: const Text('طباعة غير مدفوع', style: TextStyle(fontSize: 11)),
          style: OutlinedButton.styleFrom(foregroundColor: Colors.red, padding: const EdgeInsets.symmetric(vertical: 8)),
        )),
      if (!isPaid) const SizedBox(width: 6),
      Expanded(child: OutlinedButton.icon(
        onPressed: () => _printInvoice(inv, periodLabel: periodLabel, isPaid: true),
        icon: const Icon(Icons.receipt, size: 16),
        label: Text(isPaid ? 'إعادة طباعة السند' : 'طباعة سند دفع', style: const TextStyle(fontSize: 11)),
        style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF0D47A1), padding: const EdgeInsets.symmetric(vertical: 8)),
      )),
      const SizedBox(width: 6),
      if (!isPaid)
        Expanded(child: ElevatedButton.icon(
          onPressed: () => _showCloseDialog(inv, remaining: remaining, periodLabel: periodLabel),
          icon: const Icon(Icons.lock, size: 16),
          label: const Text('إغلاق', style: TextStyle(fontSize: 11)),
          style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 8)),
        )),
      const SizedBox(width: 6),
      _invoiceMenu(inv, isPaid: isPaid),
      IconButton(
        onPressed: () => _sendWhatsApp(inv, periodLabel: periodLabel),
        icon: const Icon(Icons.chat, size: 18),
        color: const Color(0xFF25D366),
        tooltip: 'إرسال الفاتورة عبر واتساب',
      ),
      // Deleting is offered on every card, including a special invoice, because there is no other
      // way to get rid of one: regenerate needs a reading to re-price and a special invoice has
      // none. The server still refuses anything with money on it.
      IconButton(
        onPressed: () => _showDeleteDialog(inv),
        icon: const Icon(Icons.delete_outline, size: 18),
        color: Colors.red,
        tooltip: 'حذف الفاتورة',
      ),
    ]);
  }

  /// Composes a short invoice summary and opens WhatsApp on the subscriber's number with it typed
  /// in. The admin still taps send, which is what keeps the office number from looking automated.
  Future<void> _sendWhatsApp(dynamic inv, {required String periodLabel}) async {
    final name = (inv['subscriber_name'] ?? '').toString();
    final phone = (inv['subscriber_phone'] ?? '').toString();
    final total = _toDouble(inv['total']);
    final paid = _toDouble(inv['paid']);
    final remaining = inv['remaining'] != null ? _toDouble(inv['remaining']) : (total - paid).clamp(0, double.infinity);
    final number = (inv['invoice_number'] ?? '').toString();
    final message = 'السلام عليكم $name\n'
        'فاتورة $periodLabel${number.isEmpty ? '' : ' - رقم $number'}\n'
        'المبلغ: \$${total.toStringAsFixed(2)}\n'
        'المدفوع: \$${paid.toStringAsFixed(2)}\n'
        '${remaining > 0.005 ? 'المتبقي: \$${remaining.toStringAsFixed(2)}' : 'الحالة: مدفوعة'}\n'
        'شكراً لتعاونكم.';
    try {
      await WhatsAppSend.send(phone: phone, message: message);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e.toString().replaceFirst('Exception: ', '')),
        backgroundColor: Colors.red,
      ));
    }
  }

  /// The two corrections that undo a mistake, kept off the row because neither is done to a normal
  /// invoice and neither can be taken back: an unpaid one can be reissued against today's rates, a
  /// closed one can be returned to unpaid. Which one is offered follows the invoice's state, so the
  /// office is never shown an action the server will refuse.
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
  /// Used when the invoice should never have existed at all rather than when it was priced wrongly:
  /// a special invoice typed against the wrong subscriber, or a bill raised on a mis-entered reading.
  /// For a bill that is merely mispriced, regenerate is the right action because it leaves the old
  /// row behind as the record of what was originally billed; this does not.
  ///
  /// The dialog repeats the amount before asking, so nobody deletes the wrong card in a long list,
  /// and it says plainly that the row is gone afterwards.
  Future<void> _showDeleteDialog(dynamic inv) async {
    final total = _toDouble(inv['total']);
    final number = inv['invoice_number'] ?? '';
    final isSpecial = _toInt(inv['is_special']) == 1;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الفاتورة', style: TextStyle(fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('سيتم حذف الفاتورة رقم $number بقيمة \$${total.toStringAsFixed(2)} '
                '${inv['subscriber_name'] ?? ''} نهائياً.'),
            const SizedBox(height: 10),
            Text(
              isSpecial
                  ? 'هذه فاتورة خاصة، يمكنك إنشاء فاتورة خاصة جديدة بعد الحذف.'
                  : 'إذا كان سبب الحذف هو سعر خاطئ، استخدم "حذف الفاتورة وإعادة توليدها" بدلاً من ذلك، '
                      'فهي تُبقي سجل الفاتورة القديمة.',
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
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
      // A deleted invoice leaves the special list stale as well as the month list.
      if (isSpecial) {
        _loadSpecial();
      } else {
        _load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذر حذف الفاتورة: ${e.toString().replaceFirst('Exception: ', '')}'), backgroundColor: Colors.red));
      }
    }
  }

  /// A close books money, so returning the invoice takes the money back out of the office account
  /// and reopens the period's debt. It asks for the reason, because that is the only record left of
  /// why a receipt that had been issued was withdrawn.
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
      if (_toInt(inv['is_special']) == 1) {
        _loadSpecial();
      } else {
        _load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تعذر إرجاع الفاتورة: $e'), backgroundColor: Colors.red));
      }
    }
  }

  /// Deleting and reissuing an invoice throws the old one away, so it asks properly and says what
  /// will happen rather than only what will not. The amount shown before is the one on the invoice
  /// now; the new figure is decided by the server from the reading and today's rates, so it is not
  /// guessed here.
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

  Future<void> _printInvoice(dynamic inv, {required String periodLabel, required bool isPaid}) async {
    final fonts = await ReceiptPdf.loadFonts();
    final doc = ReceiptPdf.build(
      baseFont: fonts[0],
      boldFont: fonts[1],
      subscriberName: (inv['subscriber_name'] ?? '').toString(),
      // A client with no meter number on file is shown their id, as the collector shows it.
      meterNumber: (inv['meter_number']?.toString().trim().isNotEmpty ?? false)
          ? inv['meter_number'].toString().trim()
          : inv['subscriber_id']?.toString(),

      zone: inv['zone']?.toString(),
      ampere: inv['ampere']?.toString(),
      // The collector's sheet names the month on its own, with no year, so this is not the wider
      // "أيلول 2026" label the close dialog uses.
      monthLabel: _arabicMonth(inv['month']),
      total: _toDouble(inv['total']),
      paid: _toDouble(inv['paid']),
      remaining: _toDouble(inv['total']) - _toDouble(inv['paid']),
      consumption: inv['consumption'] == null ? null : _toDouble(inv['consumption']),
      oldReading: inv['old_reading'] == null ? null : _toDouble(inv['old_reading']),
      newReading: inv['new_reading'] == null ? null : _toDouble(inv['new_reading']),
      // Sent by the server for every invoice, so these are the prices actually charged and they
      // match what the collector's copy of the same receipt prints.
      kwhRate: _toDouble(inv['kwh_rate']),
      monthlyRate: _toDouble(inv['monthly_rate']),
      discount: _toDouble(inv['discount_amount']),
      installValue: _toDouble(inv['installation_value']),
      exchangeRate: _rate,
      isPaid: isPaid,
    );
    // Prefer the Bluetooth thermal printer: it is what the office actually hands the customer.
    // The PDF path stays as the fallback when no printer is paired, so a receipt can still be
    // produced on paper via the system print dialog.
    final printer = PrinterService.instance;
    if (await printer.checkConnected()) {
      try {
        final invoice = Map<String, dynamic>.from(inv as Map);
        // The thermal receipt reads "discount", the invoice payload carries "discount_amount".
        invoice['discount'] = _toDouble(inv['discount_amount']);
        await printer.printInvoiceReceipt(invoice: invoice, exchangeRate: _rate);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(isPaid ? 'تم طباعة الإيصال' : 'تم طباعة الفاتورة'),
            backgroundColor: Colors.green,
          ));
        }
        try { await ApiService.markInvoicePrinted(_toInt(inv['id'])); } catch (_) {}
        return;
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('فشلت الطباعة على الطابعة: ${e.toString().replaceFirst('Exception: ', '')}'),
            backgroundColor: Colors.red,
          ));
        }
        return;
      }
    }
    try {
      await Printing.layoutPdf(onLayout: (_) async => doc.save());
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشل الطباعة: $e'), backgroundColor: Colors.red));
    }
    try { await ApiService.markInvoicePrinted(_toInt(inv['id'])); } catch (_) {}
  }

  /// Closing books the money to the office account, never to a collector.
  Future<void> _showCloseDialog(dynamic inv, {required double remaining, required String periodLabel}) async {
    final amountCtl = TextEditingController();
    final noteCtl = TextEditingController();
    final name = (inv['subscriber_name'] ?? '').toString();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إغلاق الفاتورة'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('المتبقي على $name: \$${remaining.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red)),
            const SizedBox(height: 4),
            const Text('ال Closer هو المكتب، وتُسجّل قيمة التحصيل في حساب المكتب.', style: TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 12),
            // Nothing left to collect: the whole bill was discounted away. The amount box is hidden
            // rather than shown disabled, because there is no amount to enter and asking for one
            // is what made this look unclosable.
            if (remaining > 0.005)
              TextField(
                controller: amountCtl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'المبلغ المُدفوع الآن (فارغ = الإجمالي)', border: OutlineInputBorder()),
              )
            else
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: Colors.green),
                ),
                child: const Text(
                  'لا يوجد مبلغ مستحق على هذه الفاتورة (تم تطبيق خصم كامل). سيتم إغلاقها وتسجيلها كمستحقة.',
                  style: TextStyle(fontSize: 12, color: Colors.green),
                ),
              ),
            const SizedBox(height: 8),
            TextField(controller: noteCtl, decoration: const InputDecoration(labelText: 'ملاحظة', border: OutlineInputBorder())),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إغلاق وطباعة')),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    final raw = amountCtl.text.trim();
    // A discount can forgive the whole bill, leaving nothing to take. The receipt still has to be
    // closable, or the invoice stays open forever with no way out, so a zero balance is closed as
    // settled rather than rejected as an invalid amount. Anything the worker actually types is
    // still validated.
    final fullyDiscounted = remaining <= 0.005;
    final amount = raw.isEmpty ? remaining : double.tryParse(raw);
    if (amount == null) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('المبلغ غير صالح'), backgroundColor: Colors.red));
      return;
    }
    if (!fullyDiscounted && amount <= 0) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('المبلغ غير صالح'), backgroundColor: Colors.red));
      return;
    }
    try {
      final res = await ApiService.closeInvoice(_toInt(inv['id']), amount: amount, note: noteCtl.text.trim());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(fullyDiscounted ? 'تم إغلاق الفاتورة (مبلغ مستحق صفر)' : 'تم إغلاق الفاتورة وتسجيلها في حساب المكتب'),
          backgroundColor: Colors.green,
        ));
      }
      // The receipt that follows must print the money the server just booked, not the unpaid row
      // still held in this card, and a special invoice has to be reloaded from its own list or the
      // card keeps offering إغلاق on an invoice that is already closed.
      final closed = Map<String, dynamic>.from(inv as Map);
      if (res['paid'] != null) closed['paid'] = res['paid'];
      if (res['remaining'] != null) closed['remaining'] = res['remaining'];
      if (res['status'] != null) closed['status'] = res['status'];
      if (_toInt(inv['is_special']) == 1) {
        _loadSpecial();
      } else {
        _load();
      }
      if (mounted) _printInvoice(closed, periodLabel: periodLabel, isPaid: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
    }
  }

  List<Widget> _buildSpecialSlivers() {
    if (_loadingSpecial) {
      return const [SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()))];
    }
    if (_specialInvoices.isEmpty) {
      return [const SliverFillRemaining(hasScrollBody: false, child: Center(child: Text('لا توجد فواتير خاصة', style: TextStyle(color: Colors.grey))))];
    }
    final rows = _visibleInvoices;
    if (rows.isEmpty) return [SliverFillRemaining(hasScrollBody: false, child: _noResults())];
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        sliver: SliverList.builder(
          itemCount: rows.length,
          itemBuilder: (ctx, i) => _buildSpecialCard(rows[i]),
        ),
      ),
    ];
  }

  /// What the page shows when the list has rows but the search has ruled all of them out.
  Widget _noResults() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('لا توجد نتائج', style: TextStyle(color: Colors.grey, fontSize: 15)),
          const SizedBox(height: 6),
          Text('لا فاتورة تطابق "$_searchQuery"', textAlign: TextAlign.center, style: const TextStyle(color: Colors.grey, fontSize: 12)),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () { _searchCtl.clear(); setState(() => _searchQuery = ''); },
            icon: const Icon(Icons.clear, size: 16),
            label: const Text('مسح البحث'),
          ),
        ],
      ),
    );
  }

  Widget _buildSpecialCard(dynamic inv) {
    final total = _toDouble(inv['total']);
    final paid = _toDouble(inv['paid']);
    final remaining = total - paid;
    final isPaid = paid > 0;
    final periodLabel = '${_arabicMonth(inv['month'])} ${inv['year']}';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: const Color(0xFF6A1B9A).withOpacity(0.12), borderRadius: BorderRadius.circular(12)),
              child: const Text('فواتر خاصة', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF6A1B9A))),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(inv['subscriber_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
            _statusBadge(inv['status'] ?? ''),
          ]),
          const SizedBox(height: 6),
          _infoRow('العداد', inv['meter_number']?.toString() ?? ''),
          const SizedBox(height: 2),
          _infoRow('الشهر', periodLabel),
          _infoRow('الاشتراك الشهري', _bothCurrencies(_toDouble(inv['special_subscription']))),
          _infoRow('سعر الكيلوواط', _bothCurrencies(_toDouble(inv['special_kwh_rate']))),
          // The same three counter lines the collector's bill shows, rather than the old single
          // "المصرف" line, so an office bill and a field bill read the same.
          if (inv['old_reading'] != null) _infoRow('العداد السابق', _toDouble(inv['old_reading']).toStringAsFixed(0)),
          if (inv['new_reading'] != null) _infoRow('العداد الحالي', _toDouble(inv['new_reading']).toStringAsFixed(0)),
          if (inv['consumption'] != null) _infoRow('الكيلووات المستهلكة', _toDouble(inv['consumption']).toStringAsFixed(0)),
          const Divider(height: 12),
          Row(children: [
            _amountCol('الإجمالي', total, Colors.black),
            const SizedBox(width: 16),
            _amountCol('المدفوع', paid, Colors.green),
            const SizedBox(width: 16),
            _amountCol('المتبقي', remaining, remaining > 0 ? Colors.red : Colors.grey),
          ]),
          const SizedBox(height: 8),
          _buildInvoiceActions(inv, isPaid: isPaid, remaining: remaining, periodLabel: periodLabel),
        ]),
      ),
    );
  }

  /// فاتورة خاصة: subscription and kWh prices are typed in by the admin, so the pricing
  /// settings for the subscriber's ampere/zone are never consulted.
  Future<void> _showSpecialInvoiceDialog() async {
    List<dynamic> subs = [];
    try {
      subs = await ApiService.getSubscribers(zone: _arabicZone, status: 'active');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
      return;
    }
    if (subs.isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا يوجد مشتركون في هذه المنطقة')));
      return;
    }

    final searchCtl = TextEditingController();
    final oldCtl = TextEditingController();
    final newCtl = TextEditingController();
    final subCtl = TextEditingController();
    final kwhCtl = TextEditingController();
    final notesCtl = TextEditingController();
    dynamic selected;
    String? counterHint;
    var month = lebanonNow.month;
    var year = lebanonNow.year;
    var paid = false;

    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
        // Fills the counter boxes from the subscriber's own page, so the admin is not retyping a
        // reading the collector has already taken. When the meter has been read for the chosen
        // month both counters come from that reading; otherwise the old counter is where the meter
        // last stood and the new one is left for the admin to type.
        Future<void> fillCounters(dynamic subscriber) async {
          var readings = <dynamic>[];
          try {
            readings = await ApiService.getSubscriberReadings(_toInt(subscriber['id']));
          } catch (_) {
            // The subscriber row alone is still enough for the old counter.
          }
          if (!ctx.mounted) return;
          final period = SpecialInvoiceCounters.readingForPeriod(readings, month, year);
          if (period != null) {
            oldCtl.text = SpecialInvoiceCounters.counterText(period['old_reading']);
            newCtl.text = SpecialInvoiceCounters.counterText(period['new_reading']);
            counterHint = 'تم أخذ قراءة هذا المشترك في ${_arabicMonth(month)} $year — القراءات من صفحة المشتركون';
          } else {
            oldCtl.text = SpecialInvoiceCounters.counterText(SpecialInvoiceCounters.counterBefore(subscriber, readings));
            newCtl.clear();
            counterHint = 'لا توجد قراءة لـ ${_arabicMonth(month)} $year — اكتب العداد الجديد';
          }
          setD(() {});
        }

        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Row(children: [
              Icon(Icons.price_change, color: Color(0xFF6A1B9A)),
              SizedBox(width: 8),
              Text('فاتورة خاصة'),
            ]),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(
                  controller: searchCtl,
                  decoration: const InputDecoration(labelText: 'بحث مشترك', prefixIcon: Icon(Icons.search), border: OutlineInputBorder()),
                  onChanged: (_) => setD(() {}),
                ),
                const SizedBox(height: 8),
                Container(
                  constraints: const BoxConstraints(maxHeight: 180),
                  decoration: BoxDecoration(border: Border.all(color: Colors.grey[300]!), borderRadius: BorderRadius.circular(6)),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: subs.where((s) {
                      final q = searchCtl.text.trim();
                      if (q.isEmpty) return true;
                      return (s['name'] ?? '').toString().contains(q) || (s['meter_number'] ?? '').toString().contains(q);
                    }).length,
                    itemBuilder: (_, i) {
                      final list = subs.where((s) {
                        final q = searchCtl.text.trim();
                        if (q.isEmpty) return true;
                        return (s['name'] ?? '').toString().contains(q) || (s['meter_number'] ?? '').toString().contains(q);
                      }).toList();
                      final s = list[i];
                      final active = selected?['id'] == s['id'];
                      return ListTile(
                        dense: true,
                        selected: active,
                        title: Text(s['name'] ?? '', style: const TextStyle(fontSize: 13)),
                        subtitle: Text('${s['meter_number'] ?? ''}  ${s['ampere'] ?? ''}', style: const TextStyle(fontSize: 11)),
                        onTap: () {
                          setD(() => selected = s);
                          fillCounters(s);
                        },
                      );
                    },
                  ),
                ),
                if (selected != null) ...[
                  const SizedBox(height: 8),
                  Align(alignment: Alignment.centerRight, child: Text('المشترك: ${selected['name']}  (${selected['meter_number'] ?? ''})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold))),
                ],
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: DropdownButtonFormField<int>(
                    value: month,
                    decoration: const InputDecoration(labelText: 'الشهر', border: OutlineInputBorder()),
                    items: List.generate(12, (i) => DropdownMenuItem(value: i + 1, child: Text(_arabicMonth(i + 1)))),
                    onChanged: (v) {
                      setD(() => month = v ?? month);
                      if (selected != null) fillCounters(selected);
                    },
                  )),
                  const SizedBox(width: 8),
                  Expanded(child: DropdownButtonFormField<int>(
                    value: year,
                    decoration: const InputDecoration(labelText: 'السنة', border: OutlineInputBorder()),
                    items: List.generate(4, (i) => DropdownMenuItem(value: lebanonNow.year - 1 + i, child: Text('${lebanonNow.year - 1 + i}'))),
                    onChanged: (v) {
                      setD(() => year = v ?? year);
                      if (selected != null) fillCounters(selected);
                    },
                  )),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: TextField(
                    controller: oldCtl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'القراءة القديمة', border: OutlineInputBorder()),
                  )),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(
                    controller: newCtl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'القراءة الجديدة', border: OutlineInputBorder()),
                    onChanged: (_) => setD(() {}),
                  )),
                ]),
                if (selected != null && counterHint != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Text(counterHint!, style: const TextStyle(fontSize: 11, color: Colors.blueGrey)),
                    ),
                  ),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: TextField(
                    controller: subCtl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'الاشتراك الشهري \$', border: OutlineInputBorder()),
                    onChanged: (_) => setD(() {}),
                  )),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(
                    controller: kwhCtl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'سعر الكيلوواط \$', border: OutlineInputBorder()),
                    onChanged: (_) => setD(() {}),
                  )),
                ]),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: const Color(0xFF6A1B9A).withOpacity(0.08), borderRadius: BorderRadius.circular(8)),
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    const Text('الإجمالي المحسوب', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                    Text('\$${previewTotal(subCtl.text, oldCtl.text, newCtl.text, kwhCtl.text).toStringAsFixed(2)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF6A1B9A))),
                  ]),
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('الفاتورة مدفوعة', style: TextStyle(fontSize: 13)),
                  value: paid,
                  onChanged: (v) => setD(() => paid = v),
                ),
                TextField(controller: notesCtl, decoration: const InputDecoration(labelText: 'ملاحظات', border: OutlineInputBorder())),
              ])),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF6A1B9A)),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('حفظ'),
              ),
            ],
          ),
        );
        },
      ),
    );

    if (ok != true) return;
    final consumption = _toDouble(newCtl.text) - _toDouble(oldCtl.text);
    if (selected == null || subCtl.text.trim().isEmpty || kwhCtl.text.trim().isEmpty || newCtl.text.trim().isEmpty || consumption < 0) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أكمل المشترك والقراءات والأسعار'), backgroundColor: Colors.red));
      return;
    }
    try {
      await ApiService.createSpecialInvoice(
        subscriberId: _toInt(selected['id']),
        month: month,
        year: year,
        oldReading: _toDouble(oldCtl.text),
        newReading: _toDouble(newCtl.text),
        subscription: _toDouble(subCtl.text),
        kwhRate: _toDouble(kwhCtl.text),
        paid: paid,
        notes: notesCtl.text.trim(),
      );
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(paid ? 'تم حفظ الفاتورة الخاصة كمدفوعة' : 'تم حفظ الفاتورة الخاصة كغير مدفوعة'), backgroundColor: Colors.green));
      _loadSpecial();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
    }
  }

  Widget _infoRow(String label, String value, {Color? valueColor}) {    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(children: [
        Text('$label: ', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
        Text(value, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: valueColor)),
      ]),
    );
  }

  /// A figure in both currencies, the way the collector's receipt prints it: the dollars with the
  /// pounds beside them.
  String _bothCurrencies(double amount) => '${ReceiptPdf.money(amount)}  ${ReceiptPdf.pounds(amount, _rate)}';

  Widget _amountCol(String label, double amount, Color color) {
    return Expanded(child: Column(children: [
      Text(label, style: TextStyle(fontSize: 10, color: Colors.grey[600])),
      Text('\$${amount.toStringAsFixed(2)}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
      Text(ReceiptPdf.pounds(amount, _rate), style: TextStyle(fontSize: 10, color: Colors.grey[600])),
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

  /// A meter counter as typed: whole numbers without a decimal tail, fractions kept as they are.
  String counterText(dynamic value) => SpecialInvoiceCounters.counterText(value);
}