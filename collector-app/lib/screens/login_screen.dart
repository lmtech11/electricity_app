import 'package:flutter/material.dart';
import '../services/auth_service.dart';
import '../services/local_db.dart';
import '../services/sync_service.dart';
import 'dashboard_screen.dart';

class LoginScreen extends StatefulWidget {
  /// Shown because the server stopped accepting the saved login, not because the collector
  /// signed out. Their unsent work is still on the device.
  final bool sessionExpired;

  const LoginScreen({super.key, this.sessionExpired = false});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _loading = false;
  String? _previousName;
  int _pending = 0;

  @override
  void initState() {
    super.initState();
    if (widget.sessionExpired) _loadExpiredInfo();
  }

  Future<void> _loadExpiredInfo() async {
    final name = await AuthService.getUserName();
    final pending = await LocalDb.instance.pendingCount();
    if (mounted) setState(() { _previousName = name; _pending = pending; });
  }

  Future<void> _login() async {
    if (_phoneController.text.isEmpty || _passwordController.text.isEmpty) {
      _showError('يرجى إدخال رقم الهاتف وكلمة المرور');
      return;
    }
    setState(() => _loading = true);
    try {
      final result = await AuthService.authenticate(_phoneController.text, _passwordController.text);
      if (result['user']['role'] != 'collector') {
        _showError('هذا الحساب ليس لجابي');
        return;
      }
      // Queued readings and payments belong to whoever recorded them. If a different collector
      // signs in on this device, sending them would book that work to the wrong person.
      final newId = result['user']['id'].toString();
      final previousId = await AuthService.getUserId();
      if (previousId != null && previousId != newId) {
        final pending = await LocalDb.instance.pendingCount();
        if (pending > 0) {
          final previousName = await AuthService.getUserName() ?? '';
          if (!mounted) return;
          final discard = await _confirmDiscard(pending, previousName);
          if (discard != true) return;
        }
        // A different collector: start clean so they never see the previous one's data.
        await SyncService.instance.logoutCleanup();
        await AuthService.logout();
      }
      await AuthService.saveSession(result);
      // Send anything recorded under the expired login now that we can.
      SyncService.instance.syncNow();
      if (!mounted) return;
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const DashboardScreen()));
    } catch (e) {
      _showError(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<bool?> _confirmDiscard(int pending, String previousName) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('عمليات لجابي آخر'),
          content: Text(
            'يوجد $pending عملية لم تُرسل سجّلها الجابي $previousName على هذا الجهاز.\n'
            'لإرسالها يجب أن يسجّل $previousName الدخول بحسابه.\n'
            'المتابعة بحساب آخر تحذفها نهائياً.',
            style: const TextStyle(height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
              child: const Text('حذف العمليات والمتابعة'),
            ),
          ],
        ),
      ),
    );
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: Colors.red));
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.electrical_services, size: 80, color: Color(0xFF0D47A1)),
                const SizedBox(height: 16),
                const Text('ادارة المولدات', style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: Color(0xFF0D47A1))),
                const SizedBox(height: 8),
                const Text('تطبيق الجابي', style: TextStyle(fontSize: 16, color: Colors.grey)),
                const SizedBox(height: 32),
                if (widget.sessionExpired) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      border: Border.all(color: Colors.orange.shade300),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'انتهت صلاحية تسجيل الدخول${_previousName != null && _previousName!.isNotEmpty ? ' ($_previousName)' : ''}. '
                      'يرجى تسجيل الدخول مرة أخرى.'
                      '${_pending > 0 ? '\nيوجد $_pending عملية محفوظة على الجهاز وسيتم إرسالها بعد الدخول.' : ''}',
                      style: TextStyle(color: Colors.orange.shade900, height: 1.5),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                TextField(
                  controller: _phoneController,
                  decoration: const InputDecoration(labelText: 'رقم الهاتف', prefixIcon: Icon(Icons.phone), border: OutlineInputBorder()),
                  keyboardType: TextInputType.phone,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.left,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _passwordController,
                  decoration: const InputDecoration(labelText: 'كلمة المرور', prefixIcon: Icon(Icons.lock), border: OutlineInputBorder()),
                  obscureText: true,
                  textDirection: TextDirection.rtl,
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity, height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
                    onPressed: _loading ? null : _login,
                    child: _loading ? const CircularProgressIndicator(color: Colors.white) : const Text('دخول', style: TextStyle(fontSize: 18)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
