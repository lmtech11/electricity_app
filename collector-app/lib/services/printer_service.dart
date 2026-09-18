import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:screenshot/screenshot.dart';
import 'package:image/image.dart' as img;
import 'package:http/http.dart' as http;
import '../models/subscriber.dart';
import '../config/api_config.dart';
import 'auth_service.dart';

class PrinterService {
  PrinterService._();
  static final PrinterService _instance = PrinterService._();
  static PrinterService get instance => _instance;

  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  static const String _macKey = 'printer_mac';
  static const String _paperKey = 'paper_size';
  Generator? _generator;
  final ScreenshotController _screenshotController = ScreenshotController();

  int _printWidth = 250;
  int get printWidth => _printWidth;

  Future<void> setPaperSize(int width) async {
    _printWidth = width;
    await _storage.write(key: _paperKey, value: width.toString());
  }

  Future<void> _loadPaperSize() async {
    final val = await _storage.read(key: _paperKey);
    if (val != null) {
      _printWidth = int.tryParse(val) ?? 250;
    }
  }

  BluetoothInfo? _connectedDevice;
  BluetoothInfo? get connectedDevice => _connectedDevice;
  bool _connected = false;
  bool get isConnected => _connected;

  Future<void> init() async {
    try {
      await _loadPaperSize();
      final mac = await _storage.read(key: _macKey);
      if (mac == null || mac.isEmpty) return;
      final devices = await PrintBluetoothThermal.pairedBluetooths;
      for (final d in devices) {
        if (d.macAdress == mac) {
          await _connectByMac(d.macAdress);
          _connectedDevice = d;
          return;
        }
      }
    } catch (_) {}
  }

  Future<Generator> _getGenerator() async {
    if (_generator != null) return _generator!;
    final profile = await CapabilityProfile.load();
    _generator = Generator(PaperSize.mm80, profile, spaceBetweenRows: 0);
    return _generator!;
  }

  Future<bool> requestPermissions() async {
    try {
      final scanStatus = await Permission.bluetoothScan.status;
      final connectStatus = await Permission.bluetoothConnect.status;
      print('Permission status before request - scan: $scanStatus, connect: $connectStatus');

      final statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
      ].request();

      for (final entry in statuses.entries) {
        print('${entry.key} -> ${entry.value} (isGranted: ${entry.value.isGranted}, isPermanentlyDenied: ${entry.value.isPermanentlyDenied})');
      }

      final allGranted = statuses.values.every((s) => s.isGranted);
      if (!allGranted) {
        final anyPermanentlyDenied = statuses.values.any((s) => s.isPermanentlyDenied);
        print('Permissions not granted. Permanently denied: $anyPermanentlyDenied');
      }

      return allGranted;
    } catch (e) {
      print('requestPermissions error: $e');
      return false;
    }
  }

  Future<bool> isBluetoothScanPermanentlyDenied() async {
    try {
      final scan = await Permission.bluetoothScan.status;
      final connect = await Permission.bluetoothConnect.status;
      return scan.isPermanentlyDenied || connect.isPermanentlyDenied;
    } catch (_) {
      return false;
    }
  }

  Future<List<BluetoothInfo>> getBondedDevices() async {
    try {
      return await PrintBluetoothThermal.pairedBluetooths;
    } catch (_) {
      return [];
    }
  }

  Future<bool> connect(BluetoothInfo device) async {
    final ok = await _connectByMac(device.macAdress);
    if (ok) {
      _connectedDevice = device;
      await _storage.write(key: _macKey, value: device.macAdress);
    }
    return ok;
  }

  Future<bool> _connectByMac(String mac) async {
    try {
      final ok = await PrintBluetoothThermal.connect(macPrinterAddress: mac);
      if (ok) {
        await Future.delayed(const Duration(seconds: 1));
        _connected = true;
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> disconnect() async {
    try {
      await PrintBluetoothThermal.disconnect;
    } catch (_) {}
    _connectedDevice = null;
    _connected = false;
    await _storage.delete(key: _macKey);
  }

  Future<bool> checkConnected() async {
    try {
      _connected = await PrintBluetoothThermal.connectionStatus;
      return _connected;
    } catch (_) {
      _connected = false;
      return false;
    }
  }

  Future<bool> printTest() async {
    try {
      final connected = await PrintBluetoothThermal.connectionStatus;
      if (!connected) {
        throw Exception('الطابعة غير متصلة');
      }

      final now = DateTime.now();
      final dateStr = now.toString().substring(0, 19);

      final widget = _buildTestWidget(dateStr, _printWidth);
      return await _captureAndPrint(widget);
    } catch (e, s) {
      print('printTest ERROR: $e\n$s');
      return false;
    }
  }

  Future<bool> printReceipt(Map<String, dynamic> invoice, Subscriber subscriber,
      {String? specificError, double? exchangeRate}) async {
    try {
      final connected = await PrintBluetoothThermal.connectionStatus;
      if (!connected) {
        throw Exception('الطابعة غير متصلة، يرجى الاتصال أولاً من الإعدادات');
      }

      final er = exchangeRate ?? await _getExchangeRate();
      final data = _extractReceiptData(invoice, subscriber, er);
      final widget = _buildReceiptWidget(data, _printWidth);
      return await _captureAndPrint(widget);
    } on Exception catch (e, s) {
      print('printReceipt ERROR: ${e.toString()}\n$s');
      rethrow;
    } catch (e, s) {
      print('printReceipt ERROR: $e\n$s');
      throw Exception('حدث خطأ غير متوقع أثناء الطباعة');
    }
  }

  String _monthName(int month) {
    const names = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];
    return month >= 1 && month <= 12 ? names[month] : '';
  }

  _ReceiptData _extractReceiptData(Map<String, dynamic> invoice, Subscriber subscriber, double exchangeRate) {
    return _ReceiptData(
      zone: invoice['zone'] as String? ?? subscriber.zone ?? '',
      invoiceNumber: (invoice['invoice_number'] ?? invoice['id']).toString(),
      month: _monthName((invoice['month'] as num?)?.toInt() ?? DateTime.now().month),
      date: _formatDate(),
      subscriberName: subscriber.name,
      meterNumber: subscriber.meterNumber.isNotEmpty ? subscriber.meterNumber : subscriber.id.toString(),
      ampere: subscriber.ampere,
      newReading: (invoice['new_reading'] ?? 0).toStringAsFixed(0),
      oldReading: (invoice['old_reading'] ?? 0).toStringAsFixed(0),
      consumption: (invoice['consumption'] ?? 0).toStringAsFixed(0),
      kwhRate: (invoice['kwh_rate'] ?? 0).toDouble(),
      monthlyRate: (invoice['monthly_rate'] ?? 0).toDouble(),
      amountDue: '\$${(invoice['amount_due'] ?? invoice['total'] ?? 0).toStringAsFixed(2)}',
      discount: (invoice['discount'] ?? 0).toDouble(),
      previousDebt: (invoice['previous_debt'] ?? 0).toDouble(),
      remaining: (invoice['remaining'] ?? 0).toDouble(),
      exchangeRate: exchangeRate,
    );
  }

  String _formatDate() {
    final now = DateTime.now();
    return '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
  }

  double _totalFromAmountDue(_ReceiptData data) {
    return double.tryParse(data.amountDue.replaceFirst('\$', '')) ?? 0;
  }

  Widget _buildTestWidget(String dateStr, int width) {
    const labelStyle = TextStyle(fontSize: 13, fontFamily: 'Noto Sans Arabic');
    const titleStyle = TextStyle(fontSize: 22, fontWeight: FontWeight.bold, fontFamily: 'Noto Sans Arabic');
    const subtitleStyle = TextStyle(fontSize: 16, fontFamily: 'Noto Sans Arabic');
    const smallStyle = TextStyle(fontSize: 11, fontFamily: 'Noto Sans Arabic');

    return Container(
      width: width.toDouble(),
      color: Colors.white,
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('ادارة المولدات', textAlign: TextAlign.center, style: titleStyle),
          const Divider(thickness: 2),
          const Text('طباعة تجريبية', textAlign: TextAlign.center, style: subtitleStyle),
          const Divider(thickness: 2),
          const SizedBox(height: 8),
          const Text('تم الاتصال بنجاح', textAlign: TextAlign.center, style: subtitleStyle),
          const Text('الطابعة تعمل بشكل صحيح', textAlign: TextAlign.center, style: subtitleStyle),
          const SizedBox(height: 8),
          const Divider(thickness: 2),
          const SizedBox(height: 8),
          Row(
            textDirection: TextDirection.ltr,
            children: [
              Text('تاريخ التجربة: ', style: labelStyle),
              Text(dateStr, style: labelStyle),
            ],
          ),
          const SizedBox(height: 8),
          const Divider(thickness: 2),
          const SizedBox(height: 8),
          const Text('هاتف الصيانة: 76/864270', textAlign: TextAlign.center, style: labelStyle),
          const Text('هاتف الجباية: 70/688789', textAlign: TextAlign.center, style: labelStyle),
          const SizedBox(height: 4),
          const Text('Powered By LM Tech', textAlign: TextAlign.center, style: smallStyle),
          const Text('Thank you!', textAlign: TextAlign.center, style: smallStyle),
        ],
      ),
    );
  }

  Widget _buildReceiptWidget(_ReceiptData data, int width) {
    const labelStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.bold, fontFamily: 'Noto Sans Arabic');
    const valueStyle = TextStyle(fontSize: 13, fontFamily: 'Noto Sans Arabic');
    const valueBoldStyle = TextStyle(fontSize: 14, fontWeight: FontWeight.bold, fontFamily: 'Noto Sans Arabic');
    const titleStyle = TextStyle(fontSize: 20, fontWeight: FontWeight.bold, fontFamily: 'Noto Sans Arabic');
    const smallStyle = TextStyle(fontSize: 10, fontFamily: 'Noto Sans Arabic');

    Widget line(String label, String value, {TextStyle? valStyle}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          textDirection: TextDirection.rtl,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('$label: ', style: labelStyle),
            Text(value, style: valStyle ?? valueStyle, textDirection: TextDirection.ltr),
          ],
        ),
      );
    }

    Widget centerText(String text, {TextStyle? style}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Text(text, textAlign: TextAlign.center, style: style ?? smallStyle),
      );
    }

    return Container(
      width: width.toDouble(),
      color: Colors.white,
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(thickness: 2),
          line('الشهر', data.month),
          line('تاريخ الدفع', data.date),
          const Divider(thickness: 1),
          line('اسم المشترك', data.subscriberName),
          line('رقم العداد', data.meterNumber),
          line('الامبيراج', data.ampere),
          const Divider(thickness: 1),
          if (data.kwhRate > 0) line('سعر الكيلو', _formatLBP(data.kwhRate, data.exchangeRate)),
          if (data.monthlyRate > 0) line('رسم الاشتراك', _formatLBP(data.monthlyRate, data.exchangeRate)),
          if (data.kwhRate > 0 || data.monthlyRate > 0) const Divider(thickness: 1),
          line('العداد الحالي', data.newReading),
          line('العداد السابق', data.oldReading),
          line('الكيلوات المستهلكة', data.consumption),
          const Divider(thickness: 2),
          line('المجموع', _formatLBP(_totalFromAmountDue(data), data.exchangeRate), valStyle: valueBoldStyle),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              data.amountDue,
              textAlign: TextAlign.left,
              style: TextStyle(fontSize: 11, color: Colors.grey[700], fontFamily: 'Noto Sans Arabic'),
            ),
          ),
          if (data.discount > 0) line('الخصم', '-\$${data.discount.toStringAsFixed(2)}'),
          if (data.previousDebt > 0) line('دين سابق', '\$${data.previousDebt.toStringAsFixed(2)}'),
          if (data.remaining > 0.01) line('المتبقي (دين جديد)', '\$${data.remaining.toStringAsFixed(2)}'),
          const Divider(thickness: 2),
          const SizedBox(height: 6),
          centerText('هاتف الصيانة: 76/864270'),
          centerText('هاتف الجباية: 70/688789'),
          const SizedBox(height: 4),
          Text(
            'الرجاء دفع الفاتورة قبل العاشر من كل شهر. عذرا من كل مشترك لا يبادر في تسديد الفاتورة في الوقت المحدد سيتم قطع الاشتراك دون سابق انذار',
            textDirection: TextDirection.rtl,
            textAlign: TextAlign.center,
            softWrap: true,
            style: const TextStyle(fontSize: 10, height: 1.4, fontFamily: 'Noto Sans Arabic'),
          ),
          const SizedBox(height: 4),
          centerText('Powered By LM Tech', style: const TextStyle(fontSize: 10)),
          centerText('Thank you!', style: const TextStyle(fontSize: 10)),
        ],
      ),
    );
  }

  Future<bool> _captureAndPrint(Widget widget) async {
    try {
      final stopwatch = Stopwatch()..start();

      final pw = _printWidth.toDouble();
      final pngBytes = await _screenshotController.captureFromWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: Material(
            child: widget,
          ),
        ),
        delay: const Duration(milliseconds: 50),
        pixelRatio: 2.0,
        targetSize: Size(pw, 5000),
      );

      final screenshotMs = stopwatch.elapsedMilliseconds;
      print('Screenshot: ${screenshotMs}ms');
      stopwatch.reset();

      final decoded = img.decodePng(pngBytes);
      if (decoded == null) {
        throw Exception('فشل في معالجة صورة الفاتورة');
      }

      final trimmed = _trimImage(decoded);

      final gen = await _getGenerator();
      var bytes = <int>[];
      bytes += gen.image(trimmed);
      bytes += gen.feed(2);
      bytes += gen.cut();

      final processMs = stopwatch.elapsedMilliseconds;
      print('Image processing: ${processMs}ms');
      stopwatch.reset();

      final result = await PrintBluetoothThermal.writeBytes(bytes);
      if (!result) {
        throw Exception('فشل إرسال البيانات للطابعة');
      }

      final btMs = stopwatch.elapsedMilliseconds;
      print('Bluetooth write: ${btMs}ms');
      return result;
    } on Exception {
      rethrow;
    } catch (e, s) {
      print('_captureAndPrint ERROR: $e\n$s');
      throw Exception('حدث خطأ غير متوقع أثناء الطباعة');
    }
  }

  img.Image _trimImage(img.Image image) {
    int contentH = image.height;
    for (int y = image.height - 1; y >= 5; y--) {
      bool hasContent = false;
      for (int x = 0; x < image.width; x++) {
        final pixel = image.getPixel(x, y);
        if (pixel.r < 250 || pixel.g < 250 || pixel.b < 250) {
          hasContent = true;
          break;
        }
      }
      if (hasContent) break;
      contentH--;
    }

    if (contentH >= image.height - 3) return image;
    return img.copyCrop(image, x: 0, y: 0, width: image.width, height: contentH);
  }
}

String _formatLBP(double usdAmount, double exchangeRate) {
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

double? _cachedExchangeRate;
DateTime? _lastExchangeFetch;

Future<double> _getExchangeRate() async {
  if (_cachedExchangeRate != null && _lastExchangeFetch != null &&
      DateTime.now().difference(_lastExchangeFetch!).inHours < 24) {
    return _cachedExchangeRate!;
  }
  try {
    final token = await AuthService.getToken();
    final res = await http.get(
      Uri.parse('${ApiConfig.baseUrl}/api/exchange-rate'),
      headers: {'Authorization': 'Bearer $token'},
    );
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body);
      _cachedExchangeRate = (data['rate'] as num).toDouble();
      _lastExchangeFetch = DateTime.now();
      return _cachedExchangeRate!;
    }
  } catch (_) {}
  return 89500;
}

class _ReceiptData {
  final String zone;
  final String invoiceNumber;
  final String month;
  final String date;
  final String subscriberName;
  final String meterNumber;
  final String ampere;
  final String newReading;
  final String oldReading;
  final String consumption;
  final double kwhRate;
  final double monthlyRate;
  final String amountDue;
  final double discount;
  final double previousDebt;
  final double remaining;
  final double exchangeRate;

  _ReceiptData({
    required this.zone,
    required this.invoiceNumber,
    required this.month,
    required this.date,
    required this.subscriberName,
    required this.meterNumber,
    required this.ampere,
    required this.newReading,
    required this.oldReading,
    required this.consumption,
    required this.kwhRate,
    required this.monthlyRate,
    required this.amountDue,
    required this.discount,
    required this.previousDebt,
    required this.remaining,
    this.exchangeRate = 89500,
  });
}
