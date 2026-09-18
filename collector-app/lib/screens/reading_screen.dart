import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../models/subscriber.dart';
import '../services/api_service.dart';
import '../services/ocr_service.dart';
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

  @override
  void initState() {
    super.initState();
    if (widget.subscriber.lastReading != null) {
      _oldReading = (widget.subscriber.lastReading!['new_reading'] as num?)?.toDouble() ?? 0;
    } else {
      _oldReading = widget.subscriber.initialReading;
    }
  }

  Future<void> _pickPhoto() async {
    final photo = await _picker.pickImage(source: ImageSource.camera);
    if (photo == null) return;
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
      final now = DateTime.now();
      await ApiService.saveReading(
        subscriberId: widget.subscriber.id, oldReading: _oldReading, newReading: newReading,
        month: now.month, year: now.year,
        date: '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}',
        photo: _photo,
      );
      if (!mounted) return;
      setState(() { _saved = true; _saving = false; });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ القراءة بنجاح'), backgroundColor: Colors.green));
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
                Row(
                  children: [
                    ElevatedButton.icon(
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
