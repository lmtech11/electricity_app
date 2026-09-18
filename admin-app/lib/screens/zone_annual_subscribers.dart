import 'package:flutter/material.dart';
import '../services/api_service.dart';

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;
int _toInt(dynamic v) => int.tryParse(v?.toString() ?? '') ?? 0;
String _arabicZoneName(String slug) => slug == 'barouk' ? 'الباروك' : 'بيصور';

class ZoneAnnualSubscribers extends StatefulWidget {
  final String zoneName;
  const ZoneAnnualSubscribers({super.key, required this.zoneName});

  @override
  State<ZoneAnnualSubscribers> createState() => _ZoneAnnualSubscribersState();
}

class _ZoneAnnualSubscribersState extends State<ZoneAnnualSubscribers> {
  List<dynamic> _subscribers = [];
  List<String> _ampereOptions = [];
  bool _loading = true;
  int _filterYear = DateTime.now().year;
  int? _expandedId;

  String get _arabicZone => _arabicZoneName(widget.zoneName);

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        ApiService.getAnnualSubscribers(_arabicZone),
        ApiService.getPricing(_arabicZone),
      ]);
      if (mounted) setState(() {
        _subscribers = results[0] as List<dynamic>;
        final pricing = results[1] as List<dynamic>;
        _ampereOptions = pricing.map((p) => p['ampere'].toString()).toList()..sort();
        _loading = false;
      });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  int get _paidCount {
    return _subscribers.where((s) => _toInt(s['last_payment_year']) == _filterYear).length;
  }

  double get _paidTotal {
    double total = 0;
    for (final s in _subscribers) {
      if (_toInt(s['last_payment_year']) == _filterYear) {
        total += _toDouble(s['last_payment_amount']);
      }
    }
    return total;
  }

  double get _unpaidTotal {
    double total = 0;
    for (final s in _subscribers) {
      if (_toInt(s['last_payment_year']) != _filterYear) {
        total += _toDouble(s['yearly_amount']);
      }
    }
    return total;
  }

  void _showAddDialog() {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final addressCtrl = TextEditingController();
    final neighborhoodCtrl = TextEditingController();
    String? selectedAmpere;
    final amountCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة مشترك سنوي'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'الاسم', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: phoneCtrl, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'الهاتف', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: addressCtrl, decoration: const InputDecoration(labelText: 'العنوان', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: neighborhoodCtrl, decoration: const InputDecoration(labelText: 'الحي', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              decoration: const InputDecoration(labelText: 'الأمبير', border: OutlineInputBorder()),
              items: _ampereOptions.map((a) => DropdownMenuItem(value: a, child: Text(a))).toList(),
              onChanged: (v) => selectedAmpere = v,
            ),
            const SizedBox(height: 10),
            TextField(controller: amountCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المبلغ السنوي', border: OutlineInputBorder(), prefixText: '\$ ')),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () async {
              if (nameCtrl.text.trim().isEmpty || amountCtrl.text.isEmpty) return;
              try {
                await ApiService.addAnnualSubscriber(_arabicZone, {
                  'name': nameCtrl.text.trim(),
                  'phone': phoneCtrl.text.trim(),
                  'address': addressCtrl.text.trim(),
                  'neighborhood': neighborhoodCtrl.text.trim(),
                  'ampere': selectedAmpere,
                  'yearly_amount': double.parse(amountCtrl.text),
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (e) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ: $e')));
              }
            }, child: const Text('حفظ')),
          ],
        ),
      ),
    );
  }

  void _showEditDialog(dynamic sub) {
    final nameCtrl = TextEditingController(text: sub['name'] ?? '');
    final phoneCtrl = TextEditingController(text: sub['phone'] ?? '');
    final addressCtrl = TextEditingController(text: sub['address'] ?? '');
    final neighborhoodCtrl = TextEditingController(text: sub['neighborhood'] ?? '');
    String? selectedAmpere = sub['ampere'];
    final amountCtrl = TextEditingController(text: _toDouble(sub['yearly_amount']).toStringAsFixed(2));

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تعديل مشترك سنوي'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'الاسم', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: phoneCtrl, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'الهاتف', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: addressCtrl, decoration: const InputDecoration(labelText: 'العنوان', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: neighborhoodCtrl, decoration: const InputDecoration(labelText: 'الحي', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              value: selectedAmpere,
              decoration: const InputDecoration(labelText: 'الأمبير', border: OutlineInputBorder()),
              items: _ampereOptions.map((a) => DropdownMenuItem(value: a, child: Text(a))).toList(),
              onChanged: (v) => selectedAmpere = v,
            ),
            const SizedBox(height: 10),
            TextField(controller: amountCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المبلغ السنوي', border: OutlineInputBorder(), prefixText: '\$ ')),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () async {
              if (nameCtrl.text.trim().isEmpty || amountCtrl.text.isEmpty) return;
              try {
                await ApiService.updateAnnualSubscriber(sub['id'], {
                  'name': nameCtrl.text.trim(),
                  'phone': phoneCtrl.text.trim(),
                  'address': addressCtrl.text.trim(),
                  'neighborhood': neighborhoodCtrl.text.trim(),
                  'ampere': selectedAmpere,
                  'yearly_amount': double.parse(amountCtrl.text),
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (e) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ: $e')));
              }
            }, child: const Text('حفظ')),
          ],
        ),
      ),
    );
  }

  void _showPayDialog(dynamic sub) {
    final amountCtrl = TextEditingController(text: _toDouble(sub['yearly_amount']).toStringAsFixed(2));
    final dateCtrl = TextEditingController(text: '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}');
    final yearCtrl = TextEditingController(text: _filterYear.toString());
    final notesCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('تسجيل دفعة - ${sub['name']}'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: amountCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المبلغ المدفوع', border: OutlineInputBorder(), prefixText: '\$ ')),
            Text('(افتراضي = المبلغ السنوي)', style: TextStyle(fontSize: 11, color: Colors.grey[500])),
            const SizedBox(height: 10),
            TextField(controller: dateCtrl, decoration: const InputDecoration(labelText: 'تاريخ الدفع (YYYY-MM-DD)', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: yearCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'السنة', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: notesCtrl, decoration: const InputDecoration(labelText: 'ملاحظات', border: OutlineInputBorder())),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () async {
              if (amountCtrl.text.isEmpty || yearCtrl.text.isEmpty) return;
              try {
                await ApiService.payAnnualSubscriber(sub['id'], {
                  'amount_paid': double.parse(amountCtrl.text),
                  'payment_date': dateCtrl.text,
                  'year': int.parse(yearCtrl.text),
                  'notes': notesCtrl.text,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (e) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ: $e')));
              }
            }, child: const Text('حفظ')),
          ],
        ),
      ),
    );
  }

  Future<void> _showPaymentHistory(dynamic sub) async {
    List<dynamic>? history;
    try {
      history = await ApiService.getAnnualSubscriberHistory(sub['id']);
    } catch (_) {}
    if (!mounted || history == null) return;

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('سجل الدفعات - ${sub['name']}'),
          content: SizedBox(
            width: double.maxFinite,
            child: history!.isEmpty
              ? const Text('لا توجد دفعات مسجلة')
              : ListView(
                  shrinkWrap: true,
                  children: history!.map((p) => ListTile(
                    dense: true,
                    title: Text('السنة ${p['year']} - \$${_toDouble(p['amount_paid']).toStringAsFixed(2)}'),
                    subtitle: Text('${p['payment_date'] ?? ''}${p['notes'] != null ? ' | ${p['notes']}' : ''}'),
                  )).toList(),
                ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _buildSummary(),
                  const SizedBox(height: 12),
                  Row(children: [
                    SizedBox(
                      width: 120,
                      child: TextField(
                        decoration: const InputDecoration(labelText: 'السنة', border: OutlineInputBorder(), isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                        keyboardType: TextInputType.number,
                        controller: TextEditingController(text: _filterYear.toString()),
                        onSubmitted: (v) { _filterYear = int.tryParse(v) ?? _filterYear; _load(); },
                      ),
                    ),
                    const Spacer(),
                    ElevatedButton.icon(
                      onPressed: _showAddDialog,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('إضافة مشترك سنوي'),
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  if (_subscribers.isEmpty)
                    const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('لا توجد اشتراكات سنوية', style: TextStyle(color: Colors.grey))))
                  else
                    ...(_subscribers.map((s) => _buildSubscriberCard(s))),
                ]),
              ),
            ),
    ),
  );

  Widget _buildSummary() {
    return Card(
      color: const Color(0xFF0D47A1).withOpacity(0.05),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('الاشتراكات السنوية', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const Divider(),
          _summaryRow('عدد المشتركين:', _subscribers.length.toString()),
          _summaryRow('المدفوع هذا العام:', '\$${_paidTotal.toStringAsFixed(2)}'),
          _summaryRow('غير المدفوع:', '\$${_unpaidTotal.toStringAsFixed(2)}'),
        ]),
      ),
    );
  }

  Widget _summaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(label, style: const TextStyle(fontSize: 14)),
        Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
      ]),
    );
  }

  Widget _buildSubscriberCard(dynamic sub) {
    final subId = sub['id'];
    final paidThisYear = _toInt(sub['last_payment_year']) == _filterYear;
    final isExpanded = _expandedId == subId;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          onTap: () => setState(() => _expandedId = isExpanded ? null : subId),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(sub['name'] ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
                Icon(isExpanded ? Icons.expand_less : Icons.expand_more, color: Colors.grey),
              ]),
              const SizedBox(height: 4),
              Text('الأمبير: ${sub['ampere'] ?? '-'}    الحي: ${sub['neighborhood'] ?? '-'}', style: TextStyle(fontSize: 13, color: Colors.grey[700])),
              const SizedBox(height: 2),
              Text('المبلغ السنوي: \$${_toDouble(sub['yearly_amount']).toStringAsFixed(2)}', style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 2),
              if (paidThisYear) ...[
                Text('آخر دفعة: ${sub['last_payment_date'] ?? ''}', style: TextStyle(fontSize: 13, color: Colors.grey[700])),
                Text('✅ مدفوع $_filterYear', style: const TextStyle(fontSize: 13, color: Colors.green)),
              ] else
                const Text('🔴 غير مدفوع', style: TextStyle(fontSize: 13, color: Colors.red)),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            IconButton(icon: const Icon(Icons.edit, size: 20, color: Color(0xFF0D47A1)), onPressed: () => _showEditDialog(sub)),
            IconButton(icon: const Icon(Icons.payment, size: 20, color: Colors.green), onPressed: () => _showPayDialog(sub)),
            IconButton(icon: const Icon(Icons.history, size: 20, color: Colors.orange), onPressed: () => _showPaymentHistory(sub)),
            IconButton(icon: const Icon(Icons.delete, size: 20, color: Colors.red), onPressed: () async {
              final confirm = await showDialog<bool>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
                title: const Text('حذف'), content: const Text('هل أنت متأكد؟'),
                actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف'))],
              )));
              if (confirm == true) { try { await ApiService.deleteAnnualSubscriber(subId); _load(); } catch (_) {} }
            }),
          ]),
        ),
        if (isExpanded) ...[
          const Divider(height: 1),
          _buildPaymentHistory(sub),
        ],
      ]),
    );
  }

  Widget _buildPaymentHistory(dynamic sub) {
    return FutureBuilder<List<dynamic>>(
      future: ApiService.getAnnualSubscriberHistory(sub['id']),
      builder: (ctx, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
        }
        final history = snapshot.data ?? [];
        if (history.isEmpty) {
          return const Padding(padding: EdgeInsets.all(12), child: Text('لا توجد دفعات مسجلة', style: TextStyle(color: Colors.grey)));
        }
        return Padding(
          padding: const EdgeInsets.all(8),
          child: Column(children: [
            Row(children: [
              Expanded(child: Text('السنة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.grey[700]))),
              Expanded(child: Text('المبلغ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.grey[700]))),
              Expanded(child: Text('التاريخ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.grey[700]))),
            ]),
            const Divider(height: 8),
            ...history.map((p) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Expanded(child: Text('${p['year']}', style: const TextStyle(fontSize: 12))),
                Expanded(child: Text('\$${_toDouble(p['amount_paid']).toStringAsFixed(2)}', style: const TextStyle(fontSize: 12))),
                Expanded(child: Text('${p['payment_date'] ?? ''}', style: const TextStyle(fontSize: 12))),
              ]),
            )),
          ]),
        );
      },
    );
  }
}
