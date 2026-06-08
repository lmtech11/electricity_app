import 'package:flutter/material.dart';
import '../services/api_service.dart';

class ZoneSettings extends StatefulWidget {
  final String zoneName;
  const ZoneSettings({super.key, required this.zoneName});

  @override
  State<ZoneSettings> createState() => _ZoneSettingsState();
}

class _ZoneSettingsState extends State<ZoneSettings> {
  List<dynamic> _pricing = [];
  double _kwhRate = 0;
  bool _loading = true;

  String get _arabicZoneName => widget.zoneName == 'barouk' ? 'الباروك' : widget.zoneName == 'baissour' ? 'بيصور' : widget.zoneName;

  @override
  void initState() { super.initState(); _load(); }

  @override
  void didChangeDependencies() { super.didChangeDependencies(); _load(); }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        ApiService.getPricing(_arabicZoneName),
        ApiService.getKwhRate(_arabicZoneName),
      ]);
      if (mounted) setState(() {
        _pricing = results[0] as List<dynamic>;
        _kwhRate = (results[1] as Map<String, dynamic>)['kwh_rate'] ?? 0;
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [_buildPricingSection()],
              ),
      ),
    );
  }

  Widget _buildPricingSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('التسعير', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Table(
              columnWidths: const {0: FlexColumnWidth(), 1: FlexColumnWidth(), 2: FixedColumnWidth(50)},
              children: [
                TableRow(children: [
                  _pricingHeader('الأمبير'),
                  _pricingHeader('السعر الشهري'),
                  const SizedBox(),
                ]),
                ..._pricing.map((p) => TableRow(children: [
                  _pricingCell(p['ampere'] ?? ''),
                  _pricingCell('\$${(p['monthly_rate'] as num?)?.toStringAsFixed(2) ?? '0.00'}'),
                  IconButton(
                    icon: const Icon(Icons.edit, size: 18),
                    onPressed: () => _showEditPriceDialog(p),
                  ),
                ])),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            const Text('سعر الكيلوواط:', style: TextStyle(fontSize: 15)),
            const SizedBox(width: 8),
            Text('\$${_kwhRate.toStringAsFixed(2)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(width: 4),
            Text(_kwhRate > 0 ? '' : '(0 = غير مفعّل)', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
            const Spacer(),
            IconButton(
              icon: const Icon(Icons.edit, size: 18),
              onPressed: () => _showEditKwhDialog(),
            ),
          ],
        ),
      ],
    );
  }

  Widget _pricingHeader(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(text, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
    );
  }

  Widget _pricingCell(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(text, style: const TextStyle(fontSize: 14)),
    );
  }

  void _showEditPriceDialog(Map<String, dynamic> pricing) {
    final ctl = TextEditingController(text: (pricing['monthly_rate'] as num?)?.toStringAsFixed(2) ?? '0');
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('تعديل سعر ${pricing['ampere']}'),
          content: TextField(
            controller: ctl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'السعر الشهري',
              prefixText: '\$ ',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final rate = double.tryParse(ctl.text);
                if (rate == null || rate < 0) return;
                try {
                  await ApiService.updatePricing(_arabicZoneName, pricing['ampere'], rate);
                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ السعر بنجاح')));
                } catch (e) {
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ: $e')));
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  void _showEditKwhDialog() {
    final ctl = TextEditingController(text: _kwhRate.toStringAsFixed(2));
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تعديل سعر الكيلوواط'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'سعر الكيلوواط',
                  prefixText: '\$ ',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Text('(0 = إلغاء تفعيل الحساب بالكيلوواط)', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final rate = double.tryParse(ctl.text);
                if (rate == null || rate < 0) return;
                try {
                  await ApiService.updateKwhRate(_arabicZoneName, rate);
                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ سعر الكيلوواط بنجاح')));
                } catch (e) {
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ: $e')));
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }
}
