import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../models/subscriber.dart';
import '../services/ocr_service.dart';
import '../services/sync_service.dart';
import '../utils/billing_period.dart';
import 'settings_screen.dart';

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
  bool _saving = false;
  bool _ocrLoading = false;
  bool _saved = false;
  late final BillingPeriod _period = BillingPeriod.forReading();
  /// Chosen reading day, always inside 25-30 of the period month.
  int _readingDay = DateTime.now().day.clamp(25, 30);

  @override
  void initState() {
    super.initState();
    if (widget.subscriber.lastReading != null) {
      _oldReading = (widget.subscriber.lastReading!['new_reading'] as num?)?.toDouble() ?? 0;
    } else {
      _oldReading = widget.subscriber.initialReading;
    }
  }

  // Meter photos average ~1.8 MB at full camera resolution and account for ~99% of the app's
  // mobile data. Downscaling at capture keeps the digits readable for OCR while cutting the
  // upload to roughly a tenth of the size.
  static const _photoMaxWidth = 1600.0;
  static const _photoMaxHeight = 1600.0;
  static const _photoQuality = 75;

  Future<void> _pickPhoto() async {
    final photo = await _picker.pickImage(
      source: ImageSource.camera,
      maxWidth: _photoMaxWidth,
      maxHeight: _photoMaxHeight,
      imageQuality: _photoQuality,
    );
    if (photo == null) return;
    await _processPhoto(photo);
  }

  Future<void> _pickPhotoFromGallery() async {
    final photo = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: _photoMaxWidth,
      maxHeight: _photoMaxHeight,
      imageQuality: _photoQuality,
    );
    if (photo == null) return;
    await _processPhoto(photo);
  }

  Future<void> _processPhoto(XFile photo) async {
    setState(() { _photo = photo; _ocrLoading = true; });

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('جاري قراءة العداد...'), duration: Duration(seconds: 2), backgroundColor: Colors.blue),
    );

    try {
      final detected = await extractMeterReading(photo.path);
      if (!mounted) return;
      setState(() => _ocrLoading = false);
      if (detected != null) {
        _showOcrDialog(detected);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('لم أتمكن من قراءة العداد، الرجاء الإدخال يدوياً'), backgroundColor: Colors.orange),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _ocrLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('لم أتمكن من قراءة العداد، الرجاء الإدخال يدوياً'), backgroundColor: Colors.orange),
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
              Text(detected, style: const TextStyle(fontSize: 36, fontWeight: FontWeight.bold, color: Color(0xFF0D47A1))),
            ],
          ),
          actions: [
            TextButton.icon(
              onPressed: () => Navigator.pop(ctx),
              icon: const Icon(Icons.close, color: Colors.red),
              label: const Text('لا، سأدخل يدوياً'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
              onPressed: () {
                Navigator.pop(ctx);
                _newReadingController.text = detected;
              },
              icon: const Icon(Icons.check),
              label: const Text('نعم صحيح'),
            ),
          ],
        ),
      ),
    );
  }

  /// القراءة تُسجَّل بين 25 و30 من شهر الفترة، مع تقييد بطول الشهر الحقيقي.
  List<int> get _allowedDays => _period.readingDays;

  Widget _buildReadingDayPicker() {
    final days = _allowedDays;
    final selected = _period.clampReadingDay(_readingDay);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('يوم أخذ القراءة', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
      const SizedBox(height: 6),
      Row(children: [
        for (final d in days) ...[
          Expanded(child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: InkWell(
              onTap: () => setState(() => _readingDay = d),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: d == selected ? const Color(0xFF0D47A1) : Colors.grey[200],
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: d == selected ? const Color(0xFF0D47A1) : Colors.grey[400]!),
                ),
                child: Text('$d', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: d == selected ? Colors.white : Colors.black87)),
              ),
            ),
          )),
        ],
      ]),
      const SizedBox(height: 4),
      Text('التاريخ المحفوظ: $selected/${_period.month}/${_period.year}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
    ]);
  }

  Future<void> _save() async {
    if (_photo == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يجب تصوير العداد قبل حفظ القراءة'), backgroundColor: Colors.red));
      return;
    }
    final newReading = double.tryParse(_newReadingController.text);
    if (newReading == null || newReading < _oldReading) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('القراءة الجديدة لا يمكن أن تكون أقل من القديمة'), backgroundColor: Colors.red));
      return;
    }
    setState(() => _saving = true);
    try {
      final day = _period.clampReadingDay(_readingDay);
      final dd = day.toString().padLeft(2, '0');
      final mm = _period.month.toString().padLeft(2, '0');
      // Queued on-device first, then sent. A collector with no signal still keeps the reading.
      final sent = await SyncService.instance.submitReading(
        subscriberId: widget.subscriber.id, oldReading: _oldReading, newReading: newReading,
        month: _period.month, year: _period.year,
        date: '$dd/$mm/${_period.year}',
        photo: _photo,
      );
      if (!mounted) return;
      setState(() { _saved = true; _saving = false; });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(sent ? 'تم حفظ القراءة بنجاح' : 'تم حفظ القراءة محلياً - سيتم إرسالها عند توفر الاتصال'),
        backgroundColor: sent ? Colors.green : Colors.orange,
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('قراءة العداد'),
          actions: [
            IconButton(
              icon: const Icon(Icons.settings),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
            ),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Card(
                color: const Color(0xFFE3F2FD),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.subscriber.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      if (widget.subscriber.meterNumber.isNotEmpty)
                        Text('عداد: ${widget.subscriber.meterNumber}', style: const TextStyle(fontSize: 14, color: Color(0xFF555555))),
                      Text('الامبيراج: ${widget.subscriber.ampere}', style: const TextStyle(fontSize: 14, color: Color(0xFF555555))),
                    ],
                  ),
                ),
              ),
              if (!_saved) ...[
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF3E0),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFFB74D)),
                  ),
                  child: Text(
                    'قراءة شهر: ${_period.label}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFFFF6F00)),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        const Icon(Icons.history, color: Color(0xFF0D47A1)),
                        const SizedBox(width: 8),
                        Text('العداد السابق: ${_oldReading.toStringAsFixed(0)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _newReadingController,
                  decoration: const InputDecoration(
                    labelText: 'العداد الحالي',
                    hintText: 'أدخل قراءة العداد الجديدة',
                    prefixIcon: Icon(Icons.bolt),
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textDirection: TextDirection.rtl,
                ),
                const SizedBox(height: 16),
                _buildReadingDayPicker(),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _ocrLoading ? null : _pickPhoto,
                        icon: _ocrLoading
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : Icon(_photo != null ? Icons.check_circle : Icons.camera_alt),
                        label: Text(_ocrLoading ? 'جارٍ المسح...' : (_photo != null ? 'تم تصوير العداد' : 'تصوير العداد *')),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _photo != null ? Colors.green : const Color(0xFF0D47A1),
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _ocrLoading ? null : _pickPhotoFromGallery,
                        icon: const Icon(Icons.photo_library_outlined),
                        label: const Text('رفع صورة من الجهاز'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_photo != null)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Stack(
                      children: [
                        Image.file(File(_photo!.path), height: 120, width: 160, fit: BoxFit.cover),
                        Positioned(top: 0, left: 0, child: IconButton(
                          icon: const Icon(Icons.close, color: Colors.red),
                          onPressed: () => setState(() => _photo = null),
                        )),
                      ],
                    ),
                  ),
                if (_photo == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('* صورة العداد إلزامية قبل حفظ القراءة', style: TextStyle(color: Colors.red, fontSize: 12)),
                  ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity, height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
                    onPressed: _saving ? null : _save,
                    child: _saving ? const CircularProgressIndicator(color: Colors.white) : const Text('حفظ القراءة', style: TextStyle(fontSize: 16)),
                  ),
                ),
              ],
              if (_saved) ...[
                const SizedBox(height: 24),
                Card(
                  color: const Color(0xFFE8F5E9),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        const Icon(Icons.check_circle, color: Colors.green, size: 48),
                        const SizedBox(height: 8),
                        const Text('تم حفظ القراءة', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.green)),
                        const SizedBox(height: 4),
                        Text('عداد قديم: ${_oldReading.toStringAsFixed(0)}', style: const TextStyle(fontSize: 14)),
                        Text('عداد جديد: ${_newReadingController.text}', style: const TextStyle(fontSize: 14)),
                        const SizedBox(height: 8),
                        const Text('سيتم إنشاء الفاتورة لاحقاً من قبل الإدارة', style: TextStyle(fontSize: 12, color: Colors.grey)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity, height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
                    onPressed: () => Navigator.pop(context),
                    child: const Text('العودة للقائمة', style: TextStyle(fontSize: 16)),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
