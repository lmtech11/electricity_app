import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../models/subscriber.dart';
import '../services/api_service.dart';
import '../services/ocr_service.dart';
import 'collect_screen.dart';

class ReadingScreen extends StatefulWidget {
  final Subscriber subscriber;
  const ReadingScreen({super.key, required this.subscriber});

  @override
  State<ReadingScreen> createState() => _ReadingScreenState();
}

class _ReadingScreenState extends State<ReadingScreen> {
  final _newReadingController = TextEditingController();
  final _picker = ImagePicker();
  XFile? _photo;
  double _oldReading = 0;
  double _consumption = 0;
  double _amountDue = 0;
  bool _saving = false;
  bool _ocrLoading = false;
  Map<String, dynamic>? _pricing;
  double _kwhRate = 0;

  @override
  void initState() {
    super.initState();
    if (widget.subscriber.lastReading != null) {
      _oldReading = (widget.subscriber.lastReading!['new_reading'] as num?)?.toDouble() ?? 0;
    } else {
      _oldReading = widget.subscriber.initialReading;
    }
    _loadPricing();
  }

  Future<void> _loadPricing() async {
    try {
      final pricingList = await ApiService.getPricing(widget.subscriber.zone ?? '');
      final ampereLabel = '${widget.subscriber.ampere.toInt()}A';
      for (final p in pricingList) {
        if (p['ampere'] == ampereLabel) {
          setState(() {
            _pricing = Map<String, dynamic>.from(p);
            _kwhRate = (p['kwh_rate'] as num?)?.toDouble() ?? 0;
          });
          break;
        }
      }
    } catch (_) {}
  }

  void _calculate() {
    final newReading = double.tryParse(_newReadingController.text) ?? 0;
    setState(() {
      _consumption = newReading > _oldReading ? newReading - _oldReading : 0;
      if (_pricing != null) {
        final monthlyRate = (_pricing!['monthly_rate'] as num?)?.toDouble() ?? 0;
        if (_kwhRate > 0 && monthlyRate > 0) {
          _amountDue = monthlyRate + (_consumption * _kwhRate);
        } else if (_kwhRate > 0) {
          _amountDue = _consumption * _kwhRate;
        } else {
          _amountDue = monthlyRate;
        }
      } else {
        _amountDue = _consumption * widget.subscriber.monthlyRate;
      }
    });
  }

  Future<void> _pickPhoto() async {
    final photo = await _picker.pickImage(source: ImageSource.camera);
    if (photo == null) return;
    setState(() { _photo = photo; _ocrLoading = true; });

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('جاري قراءة العداد... ⏳'), duration: Duration(seconds: 2), backgroundColor: Colors.blue),
    );

    try {
      final detected = await extractMeterReading(photo.path);
      if (!mounted) return;
      setState(() => _ocrLoading = false);

      if (detected != null) {
        _showOcrDialog(detected);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('لم أتمكن من قراءة العداد، الرجاء الإدخال يدوياً'),
            backgroundColor: Colors.orange,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _ocrLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('لم أتمكن من قراءة العداد، الرجاء الإدخال يدوياً'),
          backgroundColor: Colors.orange,
        ),
      );
    }
  }

  void _showOcrDialog(String detected) {
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('قراءة العداد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_photo != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(File(_photo!.path), height: 200, fit: BoxFit.cover),
                ),
              const SizedBox(height: 16),
              const Text('الرقم المُكتَشف:'),
              const SizedBox(height: 8),
              Text(detected, style: const TextStyle(fontSize: 36, fontWeight: FontWeight.bold, color: Color(0xFF1B5E20))),
            ],
          ),
          actions: [
            TextButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
              },
              icon: const Icon(Icons.close, color: Colors.red),
              label: const Text('❌ لا، سأدخل يدوياً'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1B5E20), foregroundColor: Colors.white),
              onPressed: () {
                Navigator.pop(ctx);
                _newReadingController.text = detected;
                _calculate();
              },
              icon: const Icon(Icons.check),
              label: const Text('✅ نعم صحيح'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    final newReading = double.tryParse(_newReadingController.text);
    if (newReading == null || newReading <= _oldReading) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('القراءة الجديدة يجب أن تكون أكبر من القديمة'), backgroundColor: Colors.red));
      return;
    }
    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      final reading = await ApiService.saveReading(
        subscriberId: widget.subscriber.id, oldReading: _oldReading, newReading: newReading,
        month: now.month, year: now.year,
        date: '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}',
        photo: _photo,
      );
      final invoice = await ApiService.createInvoice(reading['id'], widget.subscriber.id, (reading['amount_due'] as num).toDouble());
      if (!mounted) return;
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => CollectScreen(invoice: invoice, subscriber: widget.subscriber)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('قراءة العداد')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Card(
                color: const Color(0xFFE8F5E9),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.subscriber.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      Text('العنوان: ${widget.subscriber.address ?? widget.subscriber.zone ?? ''}'),
                      Text('المنطقة: ${widget.subscriber.zone ?? ''}'),
                      Text(_pricing != null ? 'السعر الشهري: \$${(_pricing!['monthly_rate'] as num?)?.toStringAsFixed(2) ?? '0.00'}' : 'السعر: \$${widget.subscriber.monthlyRate.toStringAsFixed(2)} / وحدة'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      const Icon(Icons.history, color: Color(0xFF1B5E20)),
                      const SizedBox(width: 8),
                      Text('العداد القديم: ${_oldReading.toStringAsFixed(0)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _newReadingController,
                decoration: const InputDecoration(labelText: 'العداد الجديد', prefixIcon: Icon(Icons.bolt), border: OutlineInputBorder()),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => _calculate(),
                textDirection: TextDirection.rtl,
              ),
              const SizedBox(height: 16),
              Card(
                color: const Color(0xFFFFF3E0),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      _calcRow('الاستهلاك', '${_consumption.toStringAsFixed(0)} وحدة'),
                      const Divider(),
                      _calcRow('المبلغ المستحق', '\$${_amountDue.toStringAsFixed(2)}'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  ElevatedButton.icon(
                    onPressed: _ocrLoading ? null : _pickPhoto,
                    icon: _ocrLoading
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.camera_alt),
                    label: Text(_ocrLoading ? 'جارٍ المسح...' : 'تصوير العداد'),
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.grey[200]),
                  ),
                  const SizedBox(width: 12),
                  if (_photo != null)
                    Expanded(
                      child: Stack(
                        children: [
                          Image.file(File(_photo!.path), height: 80, fit: BoxFit.cover),
                          Positioned(top: 0, left: 0, child: IconButton(
                            icon: const Icon(Icons.close, color: Colors.red),
                            onPressed: () => setState(() => _photo = null),
                          )),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Card(
                color: const Color(0xFFE3F2FD),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('ملخص الفاتورة', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      const Divider(),
                      _calcRow('العداد القديم', _oldReading.toStringAsFixed(0)),
                      _calcRow('العداد الجديد', _newReadingController.text.isEmpty ? '0' : _newReadingController.text),
                      _calcRow('الاستهلاك', '${_consumption.toStringAsFixed(0)} وحدة'),
                      if (_kwhRate > 0) _calcRow('سعر الكيلوواط', '\$${_kwhRate.toStringAsFixed(2)}'),
                      if (_pricing != null) _calcRow('السعر الشهري', '\$${(_pricing!['monthly_rate'] as num?)?.toStringAsFixed(2) ?? '0.00'}'),
                      if (_pricing == null) _calcRow('سعر الوحدة', '\$${widget.subscriber.monthlyRate.toStringAsFixed(2)}'),
                      const Divider(),
                      _calcRow('المبلغ المستحق', '\$${_amountDue.toStringAsFixed(2)}'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity, height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1B5E20), foregroundColor: Colors.white),
                  onPressed: _saving ? null : _save,
                  child: _saving ? const CircularProgressIndicator(color: Colors.white) : const Text('حفظ القراءة', style: TextStyle(fontSize: 16)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _calcRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(label, style: const TextStyle(fontSize: 16)), Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold))]),
    );
  }
}
