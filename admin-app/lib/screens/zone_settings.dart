import 'package:flutter/material.dart';
import '../services/api_service.dart';
import 'settings_screen.dart';

String formatLBP(double usdAmount, double exchangeRate) {
  final lbp = (usdAmount * exchangeRate).round();
  final s = lbp.toString();
  final buf = StringBuffer();
  int count = 0;
  for (int i = s.length - 1; i >= 0; i--) {
    if (count > 0 && count % 3 == 0) buf.write(',');
    buf.write(s[i]);
    count++;
  }
  return '${buf.toString().split('').reversed.join('')} ل.ل';
}

class ZoneSettings extends StatefulWidget {
  final String zoneName;
  const ZoneSettings({super.key, required this.zoneName});

  @override
  State<ZoneSettings> createState() => _ZoneSettingsState();
}

class _ZoneSettingsState extends State<ZoneSettings> {
  List<dynamic> _pricing = [];
  double _kwhRate = 0;
  double _exchangeRate = 89500;
  String? _exchangeRateUpdatedAt;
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
      final pricing = await ApiService.getPricing(_arabicZoneName);
      final kwhResult = await ApiService.getKwhRate(_arabicZoneName);
      _loadExchangeRate();
      if (mounted) setState(() {
        _pricing = pricing as List<dynamic>;
        _kwhRate = (kwhResult as Map<String, dynamic>)['kwh_rate'] ?? 0;
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadExchangeRate() async {
    try {
      final er = await ApiService.getExchangeRate();
      if (mounted) setState(() {
        _exchangeRate = (er['rate'] as num?)?.toDouble() ?? 89500;
        _exchangeRateUpdatedAt = er['updated_at'] as String?;
      });
    } catch (_) {}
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
                shrinkWrap: true,
                children: [
                  _buildPrinterLinkCard(),
                  const SizedBox(height: 24),
                  _buildPricingSection(),
                  const SizedBox(height: 24),
                  _buildExchangeRateSection(),
                ],
              ),
      ),
    );
  }

  Widget _buildPrinterLinkCard() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('الطابعة', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.print, size: 28),
            title: const Text('إعداد الطابعة', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            subtitle: const Text('البحث عن طابعات البلوتوث والاتصال بها لطباعة الفواتير'),
            trailing: const Icon(Icons.chevron_left),
            onTap: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              );
              if (mounted) setState(() {});
            },
          ),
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

  List<TableRow> _buildPricingRows() {
    final rows = <TableRow>[];
    bool showedSingleHeader = false;
    bool showedThreeHeader = false;
    for (final p in _pricing) {
      final ampere = (p['ampere'] as String?) ?? '';
      if (!ampere.startsWith('3×') && !showedSingleHeader) {
        showedSingleHeader = true;
        rows.add(TableRow(children: [
          TableCell(child: Padding(padding: const EdgeInsets.only(top: 12, bottom: 4), child: Text('--- أحادي ---', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.grey[500])))),
          const TableCell(child: SizedBox.shrink()),
          const TableCell(child: SizedBox.shrink()),
        ]));
      }
      if (ampere.startsWith('3×') && !showedThreeHeader) {
        showedThreeHeader = true;
        rows.add(TableRow(children: [
          TableCell(child: Padding(padding: const EdgeInsets.only(top: 12, bottom: 4), child: Text('--- ثلاثي ---', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.grey[500])))),
          const TableCell(child: SizedBox.shrink()),
          const TableCell(child: SizedBox.shrink()),
        ]));
      }
      final mr = (p['monthly_rate'] as num?)?.toDouble() ?? 0;
      rows.add(TableRow(children: [
        _pricingCell(p['ampere'] ?? ''),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _pricingCell('\$${mr.toStringAsFixed(2)}'),
          Text(formatLBP(mr, _exchangeRate), style: TextStyle(fontSize: 11, color: Colors.grey[600])),
        ]),
        IconButton(
          icon: const Icon(Icons.edit, size: 18),
          onPressed: () => _showEditPriceDialog(p),
        ),
      ]));
    }
    return rows;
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
                ..._buildPricingRows(),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            const Text('سعر الكيلوواط:', style: TextStyle(fontSize: 15)),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('\$${_kwhRate.toStringAsFixed(2)}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              Text(formatLBP(_kwhRate, _exchangeRate), style: TextStyle(fontSize: 11, color: Colors.grey[600])),
            ]),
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

  Widget _buildExchangeRateSection() {
    final formatted = _exchangeRate.toStringAsFixed(0);
    final withCommas = StringBuffer();
    int count = 0;
    for (int i = formatted.length - 1; i >= 0; i--) {
      if (count > 0 && count % 3 == 0) withCommas.write(',');
      withCommas.write(formatted[i]);
      count++;
    }
    final dispRate = withCommas.toString().split('').reversed.join('');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('سعر الصرف', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.currency_exchange, size: 24),
                    const SizedBox(width: 8),
                    Text('\$1 = $dispRate ل.ل', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.edit, size: 20),
                      onPressed: _showEditExchangeRateDialog,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'آخر تحديث: ${_exchangeRateUpdatedAt ?? 'غير معروف'}',
                  style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _showEditExchangeRateDialog() {
    final ctl = TextEditingController(text: _exchangeRate.toStringAsFixed(0));
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تحديث سعر الصرف'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: '\$1 = ل.ل',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              Text('مثال: 89500', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () async {
                final rate = double.tryParse(ctl.text);
                if (rate == null || rate <= 0) return;
                try {
                  await ApiService.updateExchangeRate(rate);
                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تحديث سعر الصرف بنجاح')));
                  }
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
