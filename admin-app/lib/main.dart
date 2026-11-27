import 'dart:async';
import 'package:flutter/material.dart';
import 'router.dart';
import 'services/printer_service.dart';

void main() {
  FlutterError.onError = (details) {
    print('Flutter error: ${details.exception}');
    print(details.stack);
  };
  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    // Reconnect the office's thermal printer from the last paired device, so a receipt can be
    // printed straight from الفواتير or الديون without visiting the settings first. Waiting for the
    // first frame keeps the Bluetooth call off the startup path.
    unawaited(Future<void>.delayed(const Duration(milliseconds: 400), PrinterService.instance.init));
    runApp(const MyApp());
  }, (error, stack) {
    print('Fatal error: $error');
    print(stack);
  });
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late Future<bool> _authCheckFuture;

  @override
  void initState() {
    super.initState();
    _authCheckFuture = Future.delayed(const Duration(milliseconds: 500), () async {
      return true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'ادارة المولدات - الإدارة',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        primarySwatch: Colors.blue,
        primaryColor: const Color(0xFF0D47A1),
        scaffoldBackgroundColor: Colors.white,
        cardTheme: CardThemeData(
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0D47A1),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        dividerTheme: const DividerThemeData(space: 0),
      ),
      routerConfig: appRouter,
    );
  }
}
