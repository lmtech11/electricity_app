import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'services/auth_service.dart';
import 'screens/login_screen.dart';
import 'screens/zone_selection_screen.dart';
import 'screens/zone_dashboard_screen.dart';
import 'screens/collector_detail_page.dart';
import 'screens/subscriber_detail_page.dart';

final GlobalKey<NavigatorState> _rootKey = GlobalKey<NavigatorState>(debugLabel: 'root');

final GoRouter appRouter = GoRouter(
  navigatorKey: _rootKey,
  initialLocation: '/select-zone',
  redirect: (context, state) async {
    final loggedIn = await AuthService.isLoggedIn();
    final isLogin = state.matchedLocation == '/login';
    if (!loggedIn && !isLogin) return '/login';
    if (loggedIn && isLogin) return '/select-zone';
    return null;
  },
  routes: [
    GoRoute(path: '/login', builder: (_, __) => const LoginScreen()),
    GoRoute(path: '/select-zone', builder: (_, __) => const ZoneSelectionScreen()),
    GoRoute(
      path: '/admin/:zoneName',
      builder: (_, state) => ZoneDashboardScreen(zoneName: state.pathParameters['zoneName']!),
    ),
    GoRoute(
      path: '/admin/:zoneName/collectors/:id',
      builder: (_, state) {
        final id = int.parse(state.pathParameters['id']!);
        final name = state.uri.queryParameters['name'] ?? '';
        final zone = state.uri.queryParameters['zone'] ?? state.pathParameters['zoneName']!;
        final month = int.tryParse(state.uri.queryParameters['month'] ?? '');
        final year = int.tryParse(state.uri.queryParameters['year'] ?? '');
        return CollectorDetailPage(
          collectorId: id,
          collectorName: name,
          zone: zone,
          month: month,
          year: year,
        );
      },
    ),
    GoRoute(
      path: '/admin/:zoneName/subscribers/:id',
      builder: (_, state) {
        final id = int.parse(state.pathParameters['id']!);
        return SubscriberDetailPage(subscriberId: id);
      },
    ),
  ],
);
