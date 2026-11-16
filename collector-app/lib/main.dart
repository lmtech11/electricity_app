import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'services/auth_service.dart';
import 'services/sync_service.dart';
import 'screens/login_screen.dart';
import 'screens/dashboard_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await GoogleFonts.pendingFonts([GoogleFonts.notoSansArabic()]);
  // Open the local store and start listening for connectivity so queued field data can drain.
  await SyncService.instance.start();
  runApp(const MyApp());
}

/// Lets the app leave whatever screen is open when the server stops accepting our login.
final navigatorKey = GlobalKey<NavigatorState>();

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  @override
  void initState() {
    super.initState();
    AuthService.sessionExpired.addListener(_onSessionExpired);
  }

  @override
  void dispose() {
    AuthService.sessionExpired.removeListener(_onSessionExpired);
    super.dispose();
  }

  /// The login has expired: go back to the login screen from wherever the collector is.
  /// Queued readings and payments stay on the device and are sent after signing in again.
  void _onSessionExpired() {
    if (!AuthService.sessionExpired.value) return;
    navigatorKey.currentState?.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen(sessionExpired: true)),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: 'ادارة المولدات',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        primarySwatch: Colors.blue,
        primaryColor: const Color(0xFF0D47A1),
        scaffoldBackgroundColor: Colors.white,
        cardTheme: CardThemeData(elevation: 2, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
        appBarTheme: const AppBarTheme(backgroundColor: Color(0xFF0D47A1), foregroundColor: Colors.white, elevation: 0),
        dividerTheme: const DividerThemeData(space: 0),
      ),
      home: const AuthGate(),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _checking = true;
  bool _loggedIn = false;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    _checkAuth();
  }

  Future<void> _checkAuth() async {
    var loggedIn = await AuthService.isLoggedIn();
    var expired = false;
    if (loggedIn && await AuthService.isTokenExpired()) {
      // Expired while the app was closed: ask for the password now rather than opening the
      // dashboard and failing on the first request. Queued data is kept.
      await AuthService.expireSession();
      loggedIn = false;
      expired = true;
    }
    if (mounted) setState(() { _loggedIn = loggedIn; _expired = expired; _checking = false; });
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) return const Center(child: CircularProgressIndicator());
    if (_loggedIn) return const DashboardScreen();
    return LoginScreen(sessionExpired: _expired);
  }
}
