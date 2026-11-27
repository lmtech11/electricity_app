import 'package:flutter/material.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:permission_handler/permission_handler.dart';
import '../services/printer_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _printerService = PrinterService.instance;
  List<BluetoothInfo> _devices = [];
  bool _scanning = false;
  bool _connecting = false;
  String? _statusMessage;
  bool _statusError = false;

  @override
  void initState() {
    super.initState();
    _refreshState();
  }

  Future<void> _refreshState() async {
    // init() reloads the saved paper width and reconnects the last paired device, so opening the
    // settings after a restart shows the real state instead of a blank "not connected".
    await _printerService.init();
    await _printerService.checkConnected();
    if (mounted) setState(() {});
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _statusMessage = null;
    });

    final granted = await _printerService.requestPermissions();
    if (!granted) {
      if (!mounted) return;
      final permanentlyDenied = await _printerService.isBluetoothScanPermanentlyDenied();
      if (permanentlyDenied) {
        await showDialog(
          context: context,
          builder: (ctx) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('صلاحية البلوتوث مطلوبة'),
              content: const Text('تم رفض صلاحية البلوتوث بشكل دائم. يرجى تفعيلها من إعدادات التطبيق.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
                ElevatedButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    openAppSettings();
                  },
                  child: const Text('فتح الإعدادات'),
                ),
              ],
            ),
          ),
        );
      } else {
        setState(() {
          _statusMessage = 'يرجى الموافقة على صلاحية البلوتوث للمتابعة';
          _statusError = true;
        });
      }
      setState(() => _scanning = false);
      return;
    }

    final devices = await _printerService.getBondedDevices();
    if (!mounted) return;
    setState(() {
      _devices = devices;
      _scanning = false;
      _statusMessage = devices.isEmpty ? 'لم يتم العثور على أي طابعة مقترنة' : 'تم العثور على ${devices.length} جهاز';
      _statusError = devices.isEmpty;
    });
  }

  Future<void> _connect(BluetoothInfo device) async {
    setState(() {
      _connecting = true;
      _statusMessage = 'جاري الاتصال بـ ${device.name}...';
      _statusError = false;
    });

    final ok = await _printerService.connect(device);
    if (!mounted) return;
    setState(() {
      _connecting = false;
      if (ok) {
        _statusMessage = 'تم الاتصال بـ ${device.name}';
        _statusError = false;
      } else {
        _statusMessage = 'فشل الاتصال بـ ${device.name}، حاول مرة أخرى';
        _statusError = true;
      }
    });
  }

  Future<void> _disconnect() async {
    await _printerService.disconnect();
    if (!mounted) return;
    setState(() {
      _statusMessage = 'تم قطع الاتصال';
      _statusError = false;
    });
  }

  Future<void> _printTest() async {
    setState(() {
      _statusMessage = 'جاري الطباعة...';
      _statusError = false;
    });

    final ok = await _printerService.printTest();
    if (!mounted) return;
    setState(() {
      if (ok) {
        _statusMessage = 'تم إرسال أمر الطباعة بنجاح';
        _statusError = false;
      } else {
        _statusMessage = 'فشلت الطباعة، تحقق من اتصال الطابعة';
        _statusError = true;
      }
    });
  }

  Widget _buildPaperSizeSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(children: [
              Icon(Icons.straighten, size: 28),
              SizedBox(width: 8),
              Text('حجم الورق', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: _paperSizeOption('58 مم', 190, 'مناسب للطابعات الصغيرة')),
              const SizedBox(width: 12),
              Expanded(child: _paperSizeOption('80 مم', 250, 'مناسب للطابعات الكبيرة')),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _paperSizeOption(String label, int width, String subtitle) {
    final selected = _printerService.printWidth == width;
    return InkWell(
      onTap: () async {
        await _printerService.setPaperSize(width);
        if (mounted) setState(() {});
      },
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF0D47A1).withOpacity(0.1) : Colors.grey[100],
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? const Color(0xFF0D47A1) : Colors.grey[300]!),
        ),
        child: Column(children: [
          Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off,
            color: selected ? const Color(0xFF0D47A1) : Colors.grey),
          const SizedBox(height: 4),
          Text(label, style: TextStyle(
            fontWeight: FontWeight.bold,
            color: selected ? const Color(0xFF0D47A1) : Colors.grey[700],
          )),
          Text(subtitle, style: TextStyle(fontSize: 10, color: Colors.grey[500]), textAlign: TextAlign.center),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('الإعدادات')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildPrinterSection(),
              const SizedBox(height: 16),
              _buildPaperSizeSection(),
              const SizedBox(height: 16),
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('إعدادات الأسعار متوفرة في صفحة الإعدادات داخل كل منطقة'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPrinterSection() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.print, size: 28),
                const SizedBox(width: 8),
                const Text('الطابعة', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: _printerService.isConnected ? Colors.green[50] : Colors.red[50],
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.circle, size: 10, color: _printerService.isConnected ? Colors.green : Colors.red),
                      const SizedBox(width: 4),
                      Text(
                        _printerService.isConnected
                            ? 'متصل: ${_printerService.connectedDevice?.name ?? ''}'
                            : 'غير متصلة',
                        style: TextStyle(
                          fontSize: 12,
                          color: _printerService.isConnected ? Colors.green[800] : Colors.red[800],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_statusMessage != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _statusError ? Colors.red[50] : Colors.green[50],
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _statusError ? Colors.red[200]! : Colors.green[200]!),
                ),
                child: Text(_statusMessage!, style: TextStyle(color: _statusError ? Colors.red[800] : Colors.green[800])),
              ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity, height: 48,
              child: ElevatedButton.icon(
                onPressed: _scanning ? null : _scan,
                icon: _scanning
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.bluetooth_searching),
                label: Text(_scanning ? 'جاري البحث...' : 'البحث عن طابعات'),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
              ),
            ),
            if (_devices.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text('الأجهزة المتاحة:', style: TextStyle(fontSize: 16)),
              const SizedBox(height: 8),
              ..._devices.map((d) => _buildDeviceTile(d)),
            ],
            if (_printerService.isConnected) ...[
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity, height: 48,
                child: OutlinedButton.icon(
                  onPressed: _printTest,
                  icon: const Icon(Icons.print),
                  label: const Text('طباعة صفحة تجربة', style: TextStyle(fontSize: 16)),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity, height: 48,
                child: OutlinedButton.icon(
                  onPressed: _disconnect,
                  icon: const Icon(Icons.bluetooth_disabled),
                  label: const Text('قطع الاتصال', style: TextStyle(fontSize: 16, color: Colors.red)),
                  style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.red)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDeviceTile(BluetoothInfo device) {
    final isThisDevice = _printerService.connectedDevice?.macAdress == device.macAdress;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        leading: Icon(isThisDevice ? Icons.bluetooth_connected : Icons.bluetooth, color: isThisDevice ? Colors.green : Colors.grey),
        title: Text(device.name, style: TextStyle(fontWeight: isThisDevice ? FontWeight.bold : FontWeight.normal)),
        subtitle: Text(device.macAdress),
        trailing: _connecting
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : isThisDevice
                ? const Chip(label: Text('متصل', style: TextStyle(color: Colors.white, fontSize: 11)), backgroundColor: Colors.green, padding: EdgeInsets.zero, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap)
                : null,
        onTap: isThisDevice || _connecting ? null : () => _connect(device),
      ),
    );
  }
}