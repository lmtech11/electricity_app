import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:screenshot/screenshot.dart';
import 'package:image/image.dart' as img;
import '../utils/bidi.dart';

/// Bluetooth thermal printing for the office.
///
/// Ported from the collector app so both print the same paper: the receipt is laid out as a
/// widget, captured to an image and pushed to the printer, because the ESC/POS Arabic shaping is
/// what the bundled fonts handle. The office has no Subscriber model, so the subscriber details
/// arrive as plain fields rather than an object.
class PrinterService {
  PrinterService._();
  static final PrinterService _instance = PrinterService._();
  static PrinterService get instance => _instance;

  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  static const String _macKey = 'admin_printer_mac';
  static const String _paperKey = 'admin_paper_size';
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
      final statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
      ].request();
      return statuses.values.every((s) => s.isGranted);
    } catch (_) {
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

  Future<bool> printTest({double exchangeRate = 89500}) async {
    try {
      final connected = await PrintBluetoothThermal.connectionStatus;
      if (!connected) throw Exception('الطابعة غير متصلة');

      final now = DateTime.now();
      final dateStr = now.toString().substring(0, 19);
      final widget = _buildTestWidget(dateStr, _printWidth);
      return await _captureAndPrint(widget);
    } catch (e, s) {
      print('printTest ERROR: $e\n$s');
      return false;
    }
  }

  /// A plain monthly invoice receipt: this month's bill, what was handed over, what is left.
  Future<bool> printInvoiceReceipt({
    required Map<String, dynamic> invoice,
    required double exchangeRate,
  }) async {
    return _printData(
      _ReceiptData(
        zone: (invoice['zone'] ?? '').toString(),
        month: monthName((invoice['month'] as num?)?.toInt() ?? 0),
        monthNum: (invoice['month'] as num?)?.toInt() ?? 0,
        date: formatDate(),
        subscriberName: (invoice['subscriber_name'] ?? '').toString(),
        meterNumber: (invoice['meter_number'] ?? invoice['subscriber_id'] ?? '').toString(),
        ampere: (invoice['ampere'] ?? '').toString(),
        newReading: toDouble(invoice['new_reading']).toStringAsFixed(0),
        oldReading: toDouble(invoice['old_reading']).toStringAsFixed(0),
        consumption: toDouble(invoice['consumption']).toStringAsFixed(0),
        kwhRate: toDouble(invoice['kwh_rate']),
        monthlyRate: toDouble(invoice['monthly_rate']),
        amountDue: toDouble(invoice['total']),
        discount: toDouble(invoice['discount']),
        remaining: toDouble(invoice['total']) - toDouble(invoice['paid']),
        paid: toDouble(invoice['paid']),
        exchangeRate: exchangeRate,
      ),
    );
  }

  /// Invoice plus the arrears taken at the same visit, in the order the money is actually taken.
  Future<bool> printCombinedReceipt({
    required Map<String, dynamic> invoice,
    required Map<String, dynamic> customer,
    required double exchangeRate,
    required double paidAmount,
    required double remainingTotal,
    List<({double amount, int originalMonth})> debtLines = const [],
  }) async {
    final oldDebt = toDouble(customer['old_debt_total']);
    return _printData(
      _ReceiptData(
        zone: (customer['zone'] ?? invoice['zone'] ?? '').toString(),
        month: monthName((invoice['month'] as num?)?.toInt() ?? 0),
        monthNum: (invoice['month'] as num?)?.toInt() ?? 0,
        date: formatDate(),
        subscriberName: (customer['subscriber_name'] ?? invoice['subscriber_name'] ?? '').toString(),
        meterNumber: (customer['meter_number'] ?? invoice['meter_number'] ?? customer['subscriber_id'] ?? '').toString(),
        ampere: (customer['ampere'] ?? invoice['ampere'] ?? '').toString(),
        newReading: toDouble(invoice['new_reading']).toStringAsFixed(0),
        oldReading: toDouble(invoice['old_reading']).toStringAsFixed(0),
        consumption: toDouble(invoice['consumption']).toStringAsFixed(0),
        kwhRate: toDouble(invoice['kwh_rate']),
        monthlyRate: toDouble(invoice['monthly_rate']),
        amountDue: toDouble(invoice['total']),
        discount: toDouble(invoice['discount']),
        remaining: remainingTotal,
        paid: paidAmount,
        exchangeRate: exchangeRate,
        debtTotal: oldDebt,
        combinedDue: toDouble(customer['total_due']),
        debtLines: debtLines,
      ),
    );
  }

  /// Arrears only: the customer has no unpaid invoice, so there is no invoice line on the paper.
  /// [debtTotalBefore] is the whole amount that was owed before this payment, which is what the
  /// "المجموع" line means here, and [remainingTotal] what is left after it.
  Future<bool> printDebtReceipt({
    required Map<String, dynamic> customer,
    required double exchangeRate,
    required double debtTotalBefore,
    required double paidAmount,
    required double remainingTotal,
    List<({double amount, int originalMonth})> debtLines = const [],
  }) async {
    return _printData(
      _ReceiptData(
        zone: (customer['zone'] ?? '').toString(),
        month: '',
        monthNum: 0,
        date: formatDate(),
        subscriberName: (customer['subscriber_name'] ?? '').toString(),
        meterNumber: (customer['meter_number'] ?? customer['subscriber_id'] ?? '').toString(),
        ampere: (customer['ampere'] ?? '').toString(),
        newReading: '',
        oldReading: '',
        consumption: '',
        kwhRate: 0,
        monthlyRate: 0,
        amountDue: 0,
        discount: 0,
        remaining: remainingTotal,
        paid: paidAmount,
        exchangeRate: exchangeRate,
        debtOnly: true,
        debtTotal: debtTotalBefore,
        combinedDue: debtTotalBefore,
        debtLines: debtLines,
      ),
    );
  }

  Future<bool> _printData(_ReceiptData data) async {
    try {
      final connected = await PrintBluetoothThermal.connectionStatus;
      if (!connected) {
        throw Exception('الطابعة غير متصلة، يرجى الاتصال أولاً من الإعدادات');
      }
      final widget = _buildReceiptWidget(data, _printWidth);
      return await _captureAndPrint(widget);
    } on Exception {
      rethrow;
    } catch (e, s) {
      print('print ERROR: $e\n$s');
      throw Exception('حدث خطأ غير متوقع أثناء الطباعة');
    }
  }

  static double toDouble(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? 0;
  }

  static String monthName(int month) {
    const names = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];
    return month >= 1 && month <= 12 ? names[month] : '';
  }

  static String formatDate() {
    final now = DateTime.now();
    return '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
  }

  static String formatLbp(double usdAmount, double exchangeRate) {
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

  static (String, String) phonesFor(String zone) {
    if (zone == 'بيصور') {
      return ('81/484652', '71/328022 / 03/719130');
    }
    return ('76/864270', '70/688789');
  }

  Widget _buildTestWidget(String dateStr, int width) {
    const labelStyle = TextStyle(fontSize: 14, fontFamily: 'Noto Sans Arabic', color: Colors.black, fontWeight: FontWeight.bold);
    const titleStyle = TextStyle(fontSize: 22, fontWeight: FontWeight.bold, fontFamily: 'Noto Sans Arabic', color: Colors.black);
    const subtitleStyle = TextStyle(fontSize: 16, fontFamily: 'Noto Sans Arabic', color: Colors.black);
    const smallStyle = TextStyle(fontSize: 11, fontFamily: 'Noto Sans Arabic', color: Colors.black);

    return Container(
      width: width.toDouble(),
      color: Colors.white,
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('ادارة المولدات', textAlign: TextAlign.center, style: titleStyle),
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
          Text(labelledLtr('هاتف الصيانة', '76/864270'), textAlign: TextAlign.center, style: labelStyle),
          Text(labelledLtr('هاتف الجباية', '70/688789'), textAlign: TextAlign.center, style: labelStyle),
          const SizedBox(height: 4),
          const Text('Powered By LM Tech', textAlign: TextAlign.center, style: smallStyle),
          const Text('Thank you!', textAlign: TextAlign.center, style: smallStyle),
        ],
      ),
    );
  }

  Widget _buildReceiptWidget(_ReceiptData data, int width) {
    const labelStyle = TextStyle(fontSize: 14, fontWeight: FontWeight.bold, fontFamily: 'Noto Sans Arabic', color: Colors.black);
    const valueStyle = TextStyle(fontSize: 13, fontFamily: 'Noto Sans Arabic', color: Colors.black);
    const smallStyle = TextStyle(fontSize: 11, fontFamily: 'Noto Sans Arabic', color: Colors.black);
    const lbpStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.bold, fontFamily: 'Noto Sans Arabic', color: Colors.black);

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

    Widget _rateLine(String label, double usd, double er) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          textDirection: TextDirection.rtl,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('$label: ', style: labelStyle),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('\$${usd.toStringAsFixed(2)}', style: valueStyle, textDirection: TextDirection.ltr),
                Text(formatLbp(usd, er), style: lbpStyle),
              ],
            ),
          ],
        ),
      );
    }

    Widget _amountBlock(String label, double usd, double er) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          textDirection: TextDirection.rtl,
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('$label: ', style: labelStyle),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '\$${usd.toStringAsFixed(2)}',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.black, fontFamily: 'Noto Sans Arabic'),
                  textDirection: TextDirection.ltr,
                ),
                Text(formatLbp(usd, er), style: lbpStyle),
              ],
            ),
          ],
        ),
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
          if (data.debtOnly) ...[
            centerText('سند دين', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, fontFamily: 'Noto Sans Arabic', color: Colors.red)),
            const Divider(thickness: 1),
          ],
          if (!data.debtOnly) line('الشهر', data.month),
          line('تاريخ الدفع', data.date),
          const Divider(thickness: 1),
          line('اسم المشترك', data.subscriberName),
          line('رقم العداد', data.meterNumber),
          line('الامبيراج', data.ampere),
          const Divider(thickness: 2),
          if (data.debtOnly) ...[
            // No invoice to collect against, so the whole bill is the arrears. المجموع is what was
            // owed before this payment, and دين سابق itemises it by month when the server said which
            // periods were cleared, so the customer can see each bill they paid off.
            _amountBlock('المجموع', data.combinedDue, data.exchangeRate),
            if (data.debtLines.isEmpty)
              _amountBlock('دين سابق', data.debtTotal, data.exchangeRate)
            else
              for (final d in data.debtLines)
                _amountBlock('دين سابق ${monthName(d.originalMonth)}', d.amount, data.exchangeRate),
            _amountBlock('المدفوع', data.paid, data.exchangeRate),
            if (data.remaining > 0.01) _amountBlock('دين جديد', data.remaining, data.exchangeRate),
          ] else ...[
            _rateLine('سعر الكيلو', data.kwhRate, data.exchangeRate),
            _rateLine('اشتراك شهري', data.monthlyRate, data.exchangeRate),
            const Divider(thickness: 1),
            line('العداد الحالي', data.newReading),
            line('العداد السابق', data.oldReading),
            line('الكيلوات المستهلكة', data.consumption),
            const Divider(thickness: 2),
            // The office collects the current month first and then whatever the customer still owes
            // from before, so the receipt is laid out as the total, then what it was made of, then
            // what was handed over, then what is left. That matches the order the money is taken.
            // The discount describes the invoice, and the arrears sit beside the invoice whatever
            // the invoice itself looks like, so a bill carrying both shows both.
            if (data.discount > 0) ...[
              _amountBlock('المجموع', data.amountDue + data.discount, data.exchangeRate),
              line('الخصم', '-\$${data.discount.toStringAsFixed(2)}'),
              _amountBlock('المجموع بعد الخصم', data.amountDue, data.exchangeRate),
            ],
            if (data.discount <= 0 && data.combinedDue > 0.005) ...[
              _amountBlock('المجموع', data.combinedDue, data.exchangeRate),
              _amountBlock('فاتورة شهر ${monthName(data.monthNum)}', data.amountDue, data.exchangeRate),
              if (data.debtTotal > 0.005) ...[
                _amountBlock('دين سابق', data.debtTotal, data.exchangeRate),
                // One line per period when the server told us which months were cleared, so a
                // customer paying several old bills can see each one. Falls back to the single
                // figure above.
                for (final d in data.debtLines)
                  _amountBlock('دين سابق ${monthName(d.originalMonth)}', d.amount, data.exchangeRate),
              ],
            ],
            if (data.discount <= 0 && data.combinedDue <= 0.005)
              // A plain invoice receipt: nothing old was chased, so it keeps "المجموع" as before.
              _amountBlock('المجموع', data.amountDue, data.exchangeRate),
            if (data.discount > 0 && data.combinedDue > 0.005) ...[
              if (data.debtTotal > 0.005) ...[
                _amountBlock('دين سابق', data.debtTotal, data.exchangeRate),
                for (final d in data.debtLines)
                  _amountBlock('دين سابق ${monthName(d.originalMonth)}', d.amount, data.exchangeRate),
              ],
              _amountBlock('الإجمالي', data.combinedDue, data.exchangeRate),
            ],
            _amountBlock('المدفوع', data.paid, data.exchangeRate),
            if (data.remaining > 0.01) _amountBlock('دين جديد', data.remaining, data.exchangeRate),
          ],
          const Divider(thickness: 2),
          const SizedBox(height: 6),
          centerText(labelledLtr('هاتف الصيانة', phonesFor(data.zone).$1)),
          centerText(labelledLtr('هاتف الجباية', phonesFor(data.zone).$2)),
          const SizedBox(height: 4),
          Text(
            'الرجاء دفع الفاتورة قبل العاشر من كل شهر. عذرا من كل مشترك لا يبادر في تسديد الفاتورة في الوقت المحدد سيتم قطع الاشتراك دون سابق انذار',
            textDirection: TextDirection.rtl,
            textAlign: TextAlign.center,
            softWrap: true,
            style: const TextStyle(fontSize: 11, height: 1.4, fontFamily: 'Noto Sans Arabic', color: Colors.black),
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

      stopwatch.reset();

      final result = await PrintBluetoothThermal.writeBytes(bytes);
      if (!result) {
        throw Exception('فشل إرسال البيانات للطابعة');
      }
      return result;
    } on Exception {
      rethrow;
    } catch (e, s) {
      print('_captureAndPrint ERROR: $e\n$s');
      throw Exception('حدث خطأ غير متوقع أثناء الطباعة');
    }
  }

  /// The capture is a fixed tall box, so the bottom is blank paper. Cutting it off stops the
  /// printer feeding several blank lines before the cut.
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

class _ReceiptData {
  final String zone;
  final String month;
  /// The month as a number, kept alongside the name so a line can be labelled "فاتورة شهر ايلول"
  /// rather than repeating the name that is already printed in the header.
  final int monthNum;
  final String date;
  final String subscriberName;
  final String meterNumber;
  final String ampere;
  final String newReading;
  final String oldReading;
  final String consumption;
  final double kwhRate;
  final double monthlyRate;
  final double amountDue;
  final double discount;
  final double remaining;
  final double paid;
  final double exchangeRate;
  final bool debtOnly;
  final double debtTotal;
  final double combinedDue;

  /// The old debts taken at the same time, one entry per period, so the receipt can itemise them
  /// rather than showing a single unexplained "old debt" figure.
  final List<({double amount, int originalMonth})> debtLines;

  _ReceiptData({
    required this.zone,
    required this.month,
    required this.monthNum,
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
    required this.remaining,
    this.paid = 0,
    this.exchangeRate = 89500,
    this.debtOnly = false,
    this.debtTotal = 0,
    this.combinedDue = 0,
    this.debtLines = const [],
  });
}