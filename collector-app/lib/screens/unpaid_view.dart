import 'dart:async';

import 'package:flutter/material.dart';

import '../models/unpaid_customer.dart';
import '../services/api_service.dart';
import '../services/whatsapp_share.dart';
import '../utils/money.dart';
import '../utils/office_contacts.dart';
import '../utils/unpaid_receipt.dart';

/// Who has not paid, with the number needed to tell them.
///
/// This is a chasing list, not a report. Each row answers the only two questions the collector has
/// standing at a door: how much is owed, and can I send the statement. The whole point is the button
/// that sends a PDF and a message together to the number the office already holds, so nobody has to
/// write the figure out by hand or ask the customer to come to the office for a piece of paper.
///
/// The list is deliberately not cached on the device. A stale list has the collector chasing someone
/// who paid ten minutes ago, which is worse than an honest 'you are offline'.
class UnpaidView extends StatefulWidget {
  final String zone;
  final String neighborhood;

  /// The neighborhoods this collector covers, as letters, so the chips mean here exactly what they
  /// mean on the readings and collection tabs.
  final List<String> allowedHoods;

  const UnpaidView({
    super.key,
    required this.zone,
    required this.neighborhood,
    this.allowedHoods = const [],
  });

  @override
  State<UnpaidView> createState() => UnpaidViewState();
}

class UnpaidViewState extends State<UnpaidView> {
  UnpaidList _list = UnpaidList.empty;
  bool _loading = false;
  String? _error;
  String _search = '';
  String? _selectedHood;
  bool _sending = false;
  double _exchangeRate = 0;
  bool _rateLoaded = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _loadExchangeRate();
  }

  @override
  void didUpdateWidget(covariant UnpaidView old) {
    super.didUpdateWidget(old);
    // The dashboard holds this in an IndexedStack, so a change of zone or neighborhoods arrives here
    // rather than by rebuilding the screen.
    if (old.zone != widget.zone || old.neighborhood != widget.neighborhood) {
      load();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _loadExchangeRate() async {
    if (_rateLoaded) return;
    try {
      final rate = await ApiService.getExchangeRate();
      if (mounted) setState(() { _exchangeRate = rate; _rateLoaded = true; });
    } catch (e) {
      // The statement still prints in dollars. Losing the pounds line is not worth an error screen.
      if (mounted) setState(() { _exchangeRate = 0; _rateLoaded = true; });
    }
  }

  static List<String> _letters(String raw) {
    return raw
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
  }

  List<String> get _hoods => _letters(widget.allowedHoods.join(','));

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

  void _onSearchChanged(String value) {
    setState(() => _search = value);
    // Waiting for a pause before asking the server: a collector typing 'علي' is four characters and
    // four requests otherwise, over a link that may be a single bar of signal.
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) load(silent: true);
    });
  }

  Future<void> load({bool silent = false}) async {
    if (!mounted) return;
    setState(() {
      if (!silent) _loading = true;
      _error = null;
      if (!silent) _list = UnpaidList.empty;
    });
    try {
      final data = await ApiService.getUnpaidCustomers(
        zone: widget.zone,
        neighborhoods: _hoodQuery,
        search: _search.trim(),
      );
      if (!mounted) return;
      setState(() { _list = data; _loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
        if (!silent) _list = UnpaidList.empty;
      });
    }
  }

  /// Sends the statement, then says plainly that WhatsApp was opened.
  ///
  /// No receipt is recorded as sent: this message is a reminder, not a collection, and writing it
  /// into the customer's account would change what they are shown as owing for having been chased.
  /// The collector's confirmation is what the screen shows, and nothing else.
  Future<void> _send(UnpaidCustomer c) async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      final bytes = await UnpaidReceipt.build(
        c,
        exchangeRate: _exchangeRate,
        officePhones: _officePhones(c.zone),
      );
      await WhatsAppShare.send(
        bytes: bytes,
        fileName: UnpaidReceipt.fileNameFor(c),
        message: UnpaidReceipt.messageFor(c, exchangeRate: _exchangeRate),
        phone: c.phone,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم فتح واتساب لإرسال إشعار الفاتورة إلى ${c.name}'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e is WhatsAppShareException ? e.message : e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// The same two numbers the office receipt carries, so the customer can reach whoever sent it.
  List<String> _officePhones(String zone) {
    return OfficeContacts.phonesFor(zone);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: RefreshIndicator(
        onRefresh: load,
        child: Column(
          children: [
            _buildHeader(),
            if (_hoods.isNotEmpty) _buildHoodChips(),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Column(
        children: [
          TextField(
            onChanged: _onSearchChanged,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'ابحث بالاسم أو رقم العداد أو الهاتف',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _search.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _debounce?.cancel();
                        setState(() => _search = '');
                        load();
                      },
                    ),
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 10),
          // The two counts at the top, because the one thing that stops a collector doing the job is
          // finding out halfway down the list that the number was never saved.
          Row(
            children: [
              Expanded(
                child: _stat('غير مسددين', '${_list.customers.length}', Icons.people_outline, Colors.blueGrey),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _stat(
                  'المبلغ المستحق',
                  '\$${round2(_list.total).toStringAsFixed(2)}',
                  Icons.payments_outlined,
                  Colors.red.shade700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _stat(
                  'بدون رقم',
                  '${_list.withoutPhone}',
                  Icons.phone_disabled,
                  _list.withoutPhone > 0 ? Colors.orange.shade800 : Colors.green,
                ),
              ),
            ],
          ),
          if (_list.withoutPhone > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'لا يمكن إرسال الإشعار إلى ${_list.withoutPhone} مشترك حتى يتم تسجيل رقم الهاتف من شاشة المشترك.',
                style: TextStyle(fontSize: 12, color: Colors.orange.shade900),
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
    );
  }

  Widget _stat(String label, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withOpacity(0.25)),
      ),
      child: Column(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(height: 2),
          FittedBox(
            child: Text(
              value,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: color),
            ),
          ),
          Text(label, style: const TextStyle(fontSize: 11, color: Colors.black54)),
        ],
      ),
    );
  }

  Widget _buildHoodChips() {
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (final hood in _hoods)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: FilterChip(
                label: Text(hood),
                selected: _selectedHood == hood,
                onSelected: (_) => _selectHood(hood),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return ListView(
        children: [
          const SizedBox(height: 80),
          Icon(Icons.cloud_off, size: 64, color: Colors.grey[400]),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.grey),
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: OutlinedButton.icon(
              onPressed: load,
              icon: const Icon(Icons.refresh),
              label: const Text('إعادة المحاولة'),
            ),
          ),
        ],
      );
    }
    if (_list.customers.isEmpty) {
      return ListView(
        children: [
          const SizedBox(height: 80),
          Icon(Icons.check_circle_outline, size: 64, color: Colors.green[300]),
          const SizedBox(height: 12),
          Text(
            _search.trim().isEmpty ? 'لا يوجد غير مسددين في هذا النطاق' : 'لا يوجد نتائج للبحث',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.grey),
          ),
        ],
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
      itemCount: _list.customers.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) => _buildRow(_list.customers[i]),
    );
  }

  Widget _buildRow(UnpaidCustomer c) {
    final sendable = c.canSend;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.name,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (c.meterNumber.isNotEmpty) 'عداد: ${c.meterNumber}',
                          if (c.ampere.isNotEmpty) c.ampere,
                          if (c.neighborhood.isNotEmpty) c.neighborhood,
                        ].join('  •  '),
                        style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '\$${c.totalDue.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.red.shade700,
                      ),
                    ),
                    if (_exchangeRate > 0)
                      Text(
                        '${(c.totalDue * _exchangeRate).round()} ل.ل',
                        style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            // The parts, so the collector can say the figure out loud without adding it up wrong:
            // the bill first, then what is behind.
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.blueGrey.shade50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                children: [
                  if (c.invoiceRemaining > 0.005)
                    _part('متبقي الفاتورة', c.invoiceRemaining, c.invoicePeriodLabel),
                  if (c.oldDebt > 0.005)
                    _part('دين سابق', c.oldDebt, c.oldDebtCount > 1 ? '${c.oldDebtCount} ديون' : ''),
                  if (c.installDue > 0.005) _part('التركيب', c.installDue, ''),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    // Disabled rather than failing silently: a number that cannot be sent to is a
                    // fact about the record, and the collector should see it before tapping.
                    onPressed: (sendable && !_sending) ? () => _send(c) : null,
                    icon: Icon(sendable ? Icons.send : Icons.phone_disabled, size: 18),
                    label: Text(sendable ? 'إرسال عبر واتساب' : 'لا يوجد رقم هاتف'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: sendable ? Colors.green.shade800 : Colors.grey,
                      side: BorderSide(color: sendable ? Colors.green.shade400 : Colors.grey.shade300),
                    ),
                  ),
                ),
              ],
            ),
            if (sendable)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  c.phone,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 11, color: Colors.grey[500]),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _part(String label, double amount, String note) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          if (note.isNotEmpty)
            Text(note, style: TextStyle(fontSize: 10, color: Colors.grey[500])),
          Text(
            '\$${amount.toStringAsFixed(2)}',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
