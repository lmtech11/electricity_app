import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:screenshot/screenshot.dart';
import 'package:image/image.dart' as img;
import '../models/subscriber.dart';
import '../config/api_config.dart';
import '../utils/bidi.dart';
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

  Future<bool> printDebtReceipt({required Subscriber subscriber, required double exchangeRate, required double totalDebt, double paidDebt = 0}) async {
    try {
      final connected = await PrintBluetoothThermal.connectionStatus;
      if (!connected) {
        throw Exception('الطابعة غير متصلة، يرجى الاتصال أولاً من الإعدادات');
      }
      final data = _ReceiptData(
        zone: subscriber.zone ?? '',
        invoiceNumber: '',
        month: '',
        monthNum: 0,
        date: _formatDate(),
        subscriberName: subscriber.name,
        meterNumber: subscriber.meterNumber.isNotEmpty ? subscriber.meterNumber : subscriber.id.toString(),
        ampere: subscriber.ampere,
        newReading: '',
        oldReading: '',
        consumption: '',
        kwhRate: 0,
        monthlyRate: 0,
        amountDue: totalDebt,
        discount: 0,
        previousDebt: 0,
        remaining: totalDebt,
        exchangeRate: exchangeRate,
        debtOnly: true,
        debtTotal: totalDebt,
        debtPaid: paidDebt,
      );
      final widget = _buildReceiptWidget(data, _printWidth);
      return await _captureAndPrint(widget);
    } on Exception catch (e, s) {
      print('printDebtReceipt ERROR: ${e.toString()}\n$s');
      rethrow;
    } catch (e, s) {
      print('printDebtReceipt ERROR: $e\n$s');
      throw Exception('حدث خطأ غير متوقع أثناء الطباعة');
    }
  }

  Future<bool> printCombinedReceipt({
    required Map<String, dynamic> invoice,
    required Subscriber subscriber,
    required double exchangeRate,
    required double debtTotal,
    required double installValue,
    required double combinedDue,
    required double paidAmount,
    required double remainingTotal,
    List<({double amount, int originalMonth})> debtLines = const [],
  }) async {
    try {
      final connected = await PrintBluetoothThermal.connectionStatus;
      if (!connected) {
        throw Exception('الطابعة غير متصلة، يرجى الاتصال أولاً من الإعدادات');
      }
      final data = _ReceiptData(
        zone: invoice['zone'] as String? ?? subscriber.zone ?? '',
        invoiceNumber: (invoice['invoice_number'] ?? invoice['id']).toString(),
        month: _monthName((invoice['month'] as num?)?.toInt() ?? DateTime.now().month),
        monthNum: (invoice['month'] as num?)?.toInt() ?? DateTime.now().month,
        date: _formatDate(),
        subscriberName: subscriber.name,
        meterNumber: subscriber.meterNumber.isNotEmpty ? subscriber.meterNumber : subscriber.id.toString(),
        ampere: subscriber.ampere,
        newReading: (invoice['new_reading'] ?? 0).toStringAsFixed(0),
        oldReading: (invoice['old_reading'] ?? 0).toStringAsFixed(0),
        consumption: (invoice['consumption'] ?? 0).toStringAsFixed(0),
        kwhRate: _toDouble(invoice['kwh_rate'] ?? invoice['kwhRate'] ?? 0),
        monthlyRate: _toDouble(invoice['monthly_rate'] ?? invoice['monthlyRate'] ?? 0),
        amountDue: _toDouble(invoice['total'] ?? invoice['amount_due'] ?? 0),
        discount: _toDouble(invoice['discount']),
        previousDebt: 0,
        remaining: remainingTotal,
        paid: paidAmount,
        exchangeRate: exchangeRate,
        debtTotal: debtTotal,
        installValue: installValue,
        combinedDue: combinedDue,
        debtLines: debtLines,
      );
      final widget = _buildReceiptWidget(data, _printWidth);
      return await _captureAndPrint(widget);
    } on Exception catch (e, s) {
      print('printCombinedReceipt ERROR: ${e.toString()}\n$s');
      rethrow;
    } catch (e, s) {
      print('printCombinedReceipt ERROR: $e\n$s');
      throw Exception('حدث خطأ غير متوقع أثناء الطباعة');
    }
  }

  String _monthName(int month) {
    const names = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];
    return month >= 1 && month <= 12 ? names[month] : '';
  }

  double _toDouble(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? 0;
  }

  _ReceiptData _extractReceiptData(Map<String, dynamic> invoice, Subscriber subscriber, double exchangeRate) {
    return _ReceiptData(
      zone: invoice['zone'] as String? ?? subscriber.zone ?? '',
      invoiceNumber: (invoice['invoice_number'] ?? invoice['id']).toString(),
      month: _monthName((invoice['month'] as num?)?.toInt() ?? DateTime.now().month),
      monthNum: (invoice['month'] as num?)?.toInt() ?? DateTime.now().month,
      date: _formatDate(),
      subscriberName: subscriber.name,
      meterNumber: subscriber.meterNumber.isNotEmpty ? subscriber.meterNumber : subscriber.id.toString(),
      ampere: subscriber.ampere,
      newReading: (invoice['new_reading'] ?? 0).toStringAsFixed(0),
      oldReading: (invoice['old_reading'] ?? 0).toStringAsFixed(0),
      consumption: (invoice['consumption'] ?? 0).toStringAsFixed(0),
      kwhRate: _toDouble(invoice['kwh_rate'] ?? invoice['kwhRate'] ?? 0),
      monthlyRate: _toDouble(invoice['monthly_rate'] ?? invoice['monthlyRate'] ?? 0),
      amountDue: _toDouble(invoice['total'] ?? invoice['amount_due'] ?? 0),
      discount: _toDouble(invoice['discount']),
      previousDebt: _toDouble(invoice['previous_debt']),
      remaining: _toDouble(invoice['remaining']),
      paid: _toDouble(invoice['paid']),
      exchangeRate: exchangeRate,
    );
  }

  Future<bool> printAnnualReceipt({
    required String zone,
    required String subscriberName,
    required String meterNumber,
    required String ampere,
    required String neighborhood,
    required String startDate,
    required double monthlyRate,
    required double yearlyAmount,
    required double paid,
    required double remaining,
    required int year,
    double exchangeRate = 89500,
  }) async {
    try {
      final connected = await PrintBluetoothThermal.connectionStatus;
      if (!connected) {
        throw Exception('الطابعة غير متصلة، يرجى الاتصال أولاً من الإعدادات');
      }
      final er = exchangeRate > 0 ? exchangeRate : await _getExchangeRate();
      final widget = _buildAnnualReceiptWidget(
        zone: zone,
        subscriberName: subscriberName,
        meterNumber: meterNumber,
        ampere: ampere,
        neighborhood: neighborhood,
        startDate: startDate,
        monthlyRate: monthlyRate,
        yearlyAmount: yearlyAmount,
        paid: paid,
        remaining: remaining,
        year: year,
        exchangeRate: er,
        width: _printWidth,
      );
      return await _captureAndPrint(widget);
    } on Exception catch (e, s) {
      print('printAnnualReceipt ERROR: ${e.toString()}\n$s');
      rethrow;
    } catch (e, s) {
      print('printAnnualReceipt ERROR: $e\n$s');
      throw Exception('حدث خطأ غير متوقع أثناء الطباعة');
    }
  }

  Widget _buildAnnualReceiptWidget({
    required String zone,
    required String subscriberName,
    required String meterNumber,
    required String ampere,
    required String neighborhood,
    required String startDate,
    required double monthlyRate,
    required double yearlyAmount,
    required double paid,
    required double remaining,
    required int year,
    required double exchangeRate,
    required int width,
  }) {
    const labelStyle = TextStyle(fontSize: 14, fontWeight: FontWeight.bold, fontFamily: 'Noto Sans Arabic', color: Colors.black);
    const valueStyle = TextStyle(fontSize: 13, fontFamily: 'Noto Sans Arabic', color: Colors.black);
    const smallStyle = TextStyle(fontSize: 11, fontFamily: 'Noto Sans Arabic', color: Colors.black);
    const lbpStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.bold, fontFamily: 'Noto Sans Arabic', color: Colors.black);

    Widget line(String label, String value, {TextStyle? valStyle, bool ltr = true}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          textDirection: TextDirection.rtl,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('$label: ', style: labelStyle),
            Text(value, style: valStyle ?? valueStyle, textDirection: ltr ? TextDirection.ltr : TextDirection.rtl),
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

    Widget _amountBlock(String label, double usd) {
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
                Text(_formatLBP(usd, exchangeRate), style: lbpStyle),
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
          centerText('اشتراك سنوي', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, fontFamily: 'Noto Sans Arabic', color: Colors.black)),
          const Divider(thickness: 1),
          line('السنة', year.toString(), ltr: false),
          line('تاريخ الدفع', _formatDate()),
          const Divider(thickness: 1),
          line('اسم المشترك', subscriberName, ltr: false),
          line('رقم العداد', meterNumber),
          line('الامبيراج', ampere),
          if (neighborhood.isNotEmpty) line('الحي', neighborhood, ltr: false),
          if (startDate.isNotEmpty) line('بداية الاشتراك', startDate, ltr: false),
          const Divider(thickness: 2),
          _amountBlock('المبلغ السنوي', yearlyAmount),
          if (monthlyRate > 0) _amountBlock('الرسم الشهري', monthlyRate),
          _amountBlock('المدفوع', paid),
          _amountBlock('المتبقي', remaining),
          const Divider(thickness: 2),
          const SizedBox(height: 6),
          centerText(_phoneLine(_phonesFor(zone).$1, 'هاتف الصيانة')),
          centerText(_phoneLine(_phonesFor(zone).$2, 'هاتف الجباية')),
          const SizedBox(height: 4),
          Text(
            'عذرا من كل مشترك لا يبادر في تسديد الاشتراك السنوي في الوقت المحدد سيتم قطع الاشتراك دون سابق انذار',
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

  String _formatDate() {
    final now = DateTime.now();
    return '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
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
                Text(_formatLBP(usd, er), style: lbpStyle),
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
                Text(_formatLBP(usd, er), style: lbpStyle),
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
          line('الشهر', data.month),
          line('تاريخ الدفع', data.date),
          const Divider(thickness: 1),
          line('اسم المشترك', data.subscriberName),
          line('رقم العداد', data.meterNumber),
          line('الامبيراج', data.ampere),
          const Divider(thickness: 2),
          if (data.debtOnly) ...[
            _amountBlock('إجمالي الديون', data.debtTotal + data.debtPaid, data.exchangeRate),
            line('المدفوع', '\$${data.debtPaid.toStringAsFixed(2)}'),
            _amountBlock('المتبقي', data.debtTotal, data.exchangeRate),
          ] else ...[
            _rateLine('سعر الكيلو', data.kwhRate, data.exchangeRate),
            _rateLine('اشتراك شهري', data.monthlyRate, data.exchangeRate),
            const Divider(thickness: 1),
            line('العداد الحالي', data.newReading),
            line('العداد السابق', data.oldReading),
            line('الكيلوات المستهلكة', data.consumption),
            const Divider(thickness: 2),
            // The office collects the current month first and then whatever the customer still owes from
            // before, so the receipt is laid out as the total, then what it was made of, then what
            // was handed over, then what is left. That matches the order the money is actually taken.
            // The discount describes the invoice, and the arrears sit beside the invoice whatever
            // the invoice itself looks like, so a bill carrying both shows both.
            if (data.discount > 0) ...[
              _amountBlock('المجموع', data.amountDue + data.discount, data.exchangeRate),
              line('الخصم', '-\$${data.discount.toStringAsFixed(2)}'),
              _amountBlock('المجموع بعد الخصم', data.amountDue, data.exchangeRate),
            ],
            if (data.discount <= 0 && data.combinedDue > 0.005) ...[
              // المجموع comes first and the two parts sit under it, so the customer sees the whole
              // bill for this visit broken into this month and the arrears, rather than one figure
              // that looks like a single month's charge.
              _amountBlock('المجموع', data.combinedDue, data.exchangeRate),
              _amountBlock('فاتورة شهر ${_monthName(data.monthNum)}', data.amountDue, data.exchangeRate),
              if (data.debtTotal > 0.005) ...[
                _amountBlock('دين سابق', data.debtTotal, data.exchangeRate),
                // One line per period when the server told us which months were cleared, so a customer
                // paying several old bills can see each one. Falls back to the single figure above.
                for (final d in data.debtLines)
                  _amountBlock('دين سابق ${_monthName(d.originalMonth)}', d.amount, data.exchangeRate),
              ],
              if (data.installValue > 0.005) _amountBlock('التركيب', data.installValue, data.exchangeRate),
            ],
            if (data.discount <= 0 && data.combinedDue <= 0.005)
              // A plain invoice receipt: nothing old was chased, so it keeps "المجموع" as before.
              _amountBlock('المجموع', data.amountDue, data.exchangeRate),
            if (data.discount > 0 && data.combinedDue > 0.005) ...[
              if (data.debtTotal > 0.005) ...[
                _amountBlock('دين سابق', data.debtTotal, data.exchangeRate),
                for (final d in data.debtLines)
                  _amountBlock('دين سابق ${_monthName(d.originalMonth)}', d.amount, data.exchangeRate),
              ],
              if (data.installValue > 0.005) _amountBlock('التركيب', data.installValue, data.exchangeRate),
              _amountBlock('الإجمالي', data.combinedDue, data.exchangeRate),
            ],
          _amountBlock('المدفوع', data.paid, data.exchangeRate),
          if (data.remaining > 0.01) _amountBlock('دين جديد', data.remaining, data.exchangeRate),
          ],
          const Divider(thickness: 2),
          const SizedBox(height: 6),
          centerText(_phoneLine(_phonesFor(data.zone).$1, 'هاتف الصيانة')),
          centerText(_phoneLine(_phonesFor(data.zone).$2, 'هاتف الجباية')),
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

  String _phoneLine(String numbers, String label) {
    return '$label: ${ltrIsolate(numbers)}';
  }

  (String, String) _phonesFor(String zone) {
    if (zone == 'بيصور') {
      return ('81/484652', '71/328022 / 03/719130');
    }
    return ('76/864270', '70/688789');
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
    final res = await authHttp.get(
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
  final double previousDebt;
  final double remaining;
  final double paid;
  final double exchangeRate;
  final bool debtOnly;
  final double debtTotal;
  final double debtPaid;
  final double installValue;
  final double combinedDue;

  /// The old debts taken at the same time, one entry per period, so the receipt can itemise them
  /// rather than showing a single unexplained "old debt" figure.
  final List<({double amount, int originalMonth})> debtLines;

  double get finalTotal => amountDue + previousDebt;

  _ReceiptData({
    required this.zone,
    required this.invoiceNumber,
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
    required this.previousDebt,
    required this.remaining,
    this.paid = 0,
    this.exchangeRate = 89500,
    this.debtOnly = false,
    this.debtTotal = 0,
    this.debtPaid = 0,
    this.installValue = 0,
    this.combinedDue = 0,
    this.debtLines = const [],
  });
}
