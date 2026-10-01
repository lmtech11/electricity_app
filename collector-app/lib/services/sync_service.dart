import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'api_service.dart';
import 'local_db.dart';

/// Drains the offline outbox to the server and tracks connectivity for the UI.
///
/// Write path: every mutation is persisted to the outbox *first*, then sent immediately. If the
/// send fails for a network reason the op simply stays queued, so nothing is ever lost when the
/// collector is in the field with no signal. Each op carries a stable `op_id` that the server
/// de-duplicates, so a replay after a timeout cannot double-charge a subscriber.
class SyncService extends ChangeNotifier with WidgetsBindingObserver {
  SyncService._();

  static final SyncService instance = SyncService._();

  static const _kReading = 'reading';
  static const _kCollect = 'collect';
  static const _kPayment = 'payment';
  static const _kDebtSettle = 'debt_settle';
  static const _kAnnualRead = 'annual_read';
  static const _kAnnualCollect = 'annual_collect';
  static const _kPhone = 'phone';

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Timer? _debounce;
  bool _started = false;
  bool _syncing = false;
  bool _online = true;
  int _pending = 0;
  int _failed = 0;
  String? _lastError;
  DateTime? _lastSyncAt;

  bool get isOnline => _online;
  bool get isSyncing => _syncing;
  int get pendingCount => _pending;
  int get failedCount => _failed;
  String? get lastError => _lastError;
  DateTime? get lastSyncAt => _lastSyncAt;
  bool get hasPending => _pending > 0;

  Future<void> start() async {
    if (_started) return;
    _started = true;

    WidgetsBinding.instance.addObserver(this);

    final results = await Connectivity().checkConnectivity();
    _online = _hasNetwork(results);
    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      final online = _hasNetwork(results);
      final changed = online != _online;
      _online = online;
      if (changed && online) {
        // Connectivity came back: flush immediately (debounced to avoid a burst on flapping).
        _debounce?.cancel();
        _debounce = Timer(const Duration(seconds: 2), () => syncNow());
      }
      notifyListeners();
    });

    await _refreshCounts();
  }

  static bool _hasNetwork(List<ConnectivityResult> results) =>
      results.isNotEmpty && !results.every((r) => r == ConnectivityResult.none);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // The collector was in the field; flush whatever accumulated.
      if (hasPending) syncNow();
    }
  }

  Future<void> _refreshCounts() async {
    _pending = await LocalDb.instance.pendingCount();
    final ts = await LocalDb.instance.lastSyncAt();
    _lastSyncAt = ts == null ? null : DateTime.fromMillisecondsSinceEpoch(ts);
    notifyListeners();
  }

  // ------------------------------------------------------------------ public write API

  /// Submit a meter reading. Queued first, then sent. Returns true if it reached the server.
  Future<bool> submitReading({
    required int subscriberId,
    required double oldReading,
    required double newReading,
    required int month,
    required int year,
    String? date,
    XFile? photo,
  }) async {
    final opId = await LocalDb.instance.enqueue(
      kind: _kReading,
      payload: {
        'subscriber_id': subscriberId,
        'old_reading': oldReading,
        'new_reading': newReading,
        'month': month,
        'year': year,
        if (date != null) 'date': date,
      },
      photoPath: photo == null ? null : await persistPhoto(photo),
    );
    return _trySendReading(opId);
  }

  Future<bool> _trySendReading(String opId) async {
    final ops = await LocalDb.instance.pendingOps();
    final op = ops.firstWhere((o) => o['op_id'] == opId, orElse: () => <String, dynamic>{});
    if (op.isEmpty) return true;
    final p = jsonDecode(op['payload'] as String) as Map<String, dynamic>;
    final photoPath = op['photo_path'] as String?;
    try {
      await ApiService.saveReading(
        subscriberId: p['subscriber_id'] as int,
        oldReading: (p['old_reading'] as num).toDouble(),
        newReading: (p['new_reading'] as num).toDouble(),
        month: p['month'] as int,
        year: p['year'] as int,
        date: p['date'] as String?,
        photo: photoPath == null ? null : XFile(photoPath),
        clientOpId: opId,
      );
      await LocalDb.instance.removeOp(opId);
      _lastError = null;
      await _refreshCounts();
      return true;
    } on NetworkException {
      await _refreshCounts();
      return false;
    } on ApiException catch (e) {
      if (e.isAuthError) {
        _lastError = 'انتهت صلاحية الجلسة - سجل الدخول مرة أخرى';
        await _refreshCounts();
        return false;
      }
      await LocalDb.instance.quarantineOp(opId, e.message);
      _lastError = e.message;
      await _refreshCounts();
      return false;
    }
  }

  /// Combined invoice + debt collection. Returns the server payload, or null when the payment
  /// was only queued offline and the UI should fall back to an optimistic local state.
  Future<Map<String, dynamic>?> submitCollectPayment(int subscriberId, int invoiceId, double amount) async {
    final opId = await LocalDb.instance.enqueue(
      kind: _kCollect,
      payload: {'subscriber_id': subscriberId, 'invoice_id': invoiceId, 'amount': amount},
    );
    return _runOp(opId, (p) => ApiService.collectPayment(
          p['subscriber_id'] as int,
          p['invoice_id'] as int,
          (p['amount'] as num).toDouble(),
          clientOpId: p['__op_id'] as String?,
        ));
  }

  /// Payment against a single existing invoice. Returns the updated invoice, or null if queued.
  Future<Map<String, dynamic>?> submitPayment(int invoiceId, int subscriberId, double amount) async {
    final opId = await LocalDb.instance.enqueue(
      kind: _kPayment,
      payload: {'invoice_id': invoiceId, 'subscriber_id': subscriberId, 'amount': amount},
    );
    return _runOp(opId, (p) => ApiService.recordPayment(
          p['invoice_id'] as int,
          p['subscriber_id'] as int,
          (p['amount'] as num).toDouble(),
          clientOpId: p['__op_id'] as String?,
        ));
  }

  /// Debt settlement. Returns the server payload, or null if queued offline.
  Future<Map<String, dynamic>?> submitDebtSettlement(int subscriberId, double amount) async {
    final opId = await LocalDb.instance.enqueue(
      kind: _kDebtSettle,
      payload: {'subscriber_id': subscriberId, 'amount': amount},
    );
    return _runOp(opId, (p) => ApiService.settleSubscriberDebts(
          p['subscriber_id'] as int,
          (p['amount'] as num).toDouble(),
          clientOpId: p['__op_id'] as String?,
        ));
  }

  /// Annual counter reading. Returns the server payload, or null if queued offline.
  Future<Map<String, dynamic>?> submitAnnualRead(int id, Map<String, dynamic> data) async {
    final opId = await LocalDb.instance.enqueue(kind: _kAnnualRead, payload: {'id': id, ...data});
    return _runOp(opId, (p) => ApiService.submitAnnualReading(p['id'] as int, {
          'counter': p['counter'],
          'client_op_id': p['__op_id'] as String?,
        }));
  }

  /// Annual subscription payment. Returns the server payload, or null if queued offline.
  Future<Map<String, dynamic>?> submitAnnualPayment(int id, Map<String, dynamic> data) async {
    final opId = await LocalDb.instance.enqueue(kind: _kAnnualCollect, payload: {'id': id, ...data});
    return _runOp(opId, (p) => ApiService.collectAnnualPayment(p['id'] as int, {
          'amount_paid': p['amount_paid'],
          'payment_date': p['payment_date'],
          'year': p['year'],
          'notes': p['notes'],
          'client_op_id': p['__op_id'] as String?,
        }));
  }

  /// Phone number edit. Returns the server payload, or null if queued offline.
  Future<Map<String, dynamic>?> submitPhoneUpdate(int subscriberId, String phone) async {
    final opId = await LocalDb.instance.enqueue(
      kind: _kPhone,
      payload: {'subscriber_id': subscriberId, 'phone': phone},
    );
    return _runOp(opId, (p) => ApiService.updateSubscriberPhone(
          p['subscriber_id'] as int,
          (p['phone'] as String),
        ));
  }

  /// True when the last op the server actually saw was refused, as opposed to never reaching it.
  ///
  /// [submitPayment] returns null both when the op is queued for later and when the server
  /// rejected it, which used to let the collect screen treat a refusal as a queued payment and
  /// print a receipt for money that was never taken. Callers must check this to tell the two
  /// apart; it is reset on every attempt.
  bool _lastOpRejected = false;
  bool get lastOperationRejected => _lastOpRejected;

  /// Sends a single queued op. Returns the server payload on success, or null when the op could
  /// not be delivered yet (still offline / auth error) and therefore remains queued. A
  /// permanently rejected op is quarantined so the drain stops retrying it forever.
  Future<Map<String, dynamic>?> _runOp(
    String opId,
    Future<dynamic> Function(Map<String, dynamic> payload) send,
  ) async {
    final ops = await LocalDb.instance.pendingOps();
    final op = ops.firstWhere((o) => o['op_id'] == opId, orElse: () => <String, dynamic>{});
    // Cleared before any early return, so a previous rejection is never mistaken for this one's.
    _lastOpRejected = false;
    if (op.isEmpty) return const {};
    final p = jsonDecode(op['payload'] as String) as Map<String, dynamic>;
    p['__op_id'] = opId;
    try {
      final res = await send(p);
      await LocalDb.instance.removeOp(opId);
      _lastError = null;
      await _refreshCounts();
      if (res is Map) return res.cast<String, dynamic>();
      return const {};
    } on NetworkException {
      // Never reached the server: still queued, so this is not a rejection.
      _lastOpRejected = false;
      await _refreshCounts();
      return null;
    } on ApiException catch (e) {
      // The server refused it. Nothing was collected, so callers must not treat it as paid.
      _lastOpRejected = true;
      if (e.isAuthError) {
        _lastError = 'انتهت صلاحية الجلسة - سجل الدخول مرة أخرى';
      } else {
        await LocalDb.instance.quarantineOp(opId, e.message);
        _lastError = e.message;
      }
      await _refreshCounts();
      return null;
    }
  }

  // ------------------------------------------------------------------ drain

  /// Flush every queued operation in submission order. Safe to call repeatedly.
  Future<void> syncNow() async {
    if (_syncing) return;
    _syncing = true;
    _lastError = null;
    notifyListeners();
    try {
      final ops = await LocalDb.instance.pendingOps();
      var sent = 0;
      for (final op in ops) {
        final opId = op['op_id'] as String;
        final kind = op['kind'] as String;
        if (((op['attempts'] as num?)?.toInt() ?? 0) >= 999) {
          _failed++;
          continue; // permanently rejected earlier; needs human attention
        }
        final p = jsonDecode(op['payload'] as String) as Map<String, dynamic>;
        p['__op_id'] = opId;
        try {
          switch (kind) {
            case _kReading:
              await ApiService.saveReading(
                subscriberId: p['subscriber_id'] as int,
                oldReading: (p['old_reading'] as num).toDouble(),
                newReading: (p['new_reading'] as num).toDouble(),
                month: p['month'] as int,
                year: p['year'] as int,
                date: p['date'] as String?,
                photo: op['photo_path'] == null
                    ? null
                    : XFile(op['photo_path'] as String),
                clientOpId: opId,
              );
              break;
            case _kCollect:
              await ApiService.collectPayment(
                p['subscriber_id'] as int,
                p['invoice_id'] as int,
                (p['amount'] as num).toDouble(),
                clientOpId: opId,
              );
              break;
            case _kPayment:
              await ApiService.recordPayment(
                p['invoice_id'] as int,
                p['subscriber_id'] as int,
                (p['amount'] as num).toDouble(),
                clientOpId: opId,
              );
              break;
            case _kDebtSettle:
              await ApiService.settleSubscriberDebts(
                p['subscriber_id'] as int,
                (p['amount'] as num).toDouble(),
                clientOpId: opId,
              );
              break;
            case _kAnnualRead:
              await ApiService.submitAnnualReading(p['id'] as int, {
                'counter': p['counter'],
                'client_op_id': opId,
              });
              break;
            case _kAnnualCollect:
              await ApiService.collectAnnualPayment(p['id'] as int, {
                'amount_paid': p['amount_paid'],
                'payment_date': p['payment_date'],
                'year': p['year'],
                'notes': p['notes'],
                'client_op_id': opId,
              });
              break;
            case _kPhone:
              await ApiService.updateSubscriberPhone(
                p['subscriber_id'] as int,
                p['phone'] as String,
              );
              break;
            default:
              await LocalDb.instance.removeOp(opId);
          }
          await LocalDb.instance.removeOp(opId);
          sent++;
        } on NetworkException {
          // Still offline: stop and keep the rest queued for the next attempt.
          await LocalDb.instance.markAttempt(opId, 'offline');
          break;
        } on ApiException catch (e) {
          if (e.isAuthError) {
            _lastError = 'انتهت صلاحية الجلسة - سجل الدخول مرة أخرى';
            await LocalDb.instance.markAttempt(opId, 'auth');
            break;
          }
          await LocalDb.instance.quarantineOp(opId, e.message);
        } catch (e) {
          await LocalDb.instance.markAttempt(opId, e.toString());
        }
      }
      if (sent > 0) {
        _lastSyncAt = DateTime.now();
        await LocalDb.instance.setMeta('last_sync_at', DateTime.now().millisecondsSinceEpoch.toString());
      }
    } finally {
      _syncing = false;
      await _refreshCounts();
    }
  }

  /// Copy a captured meter photo into app-private storage so a queued reading can still
  /// upload it hours later (the OS cache dir holding the XFile is not guaranteed to survive).
  Future<String> persistPhoto(XFile photo) async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/photos');
    if (!dir.existsSync()) await dir.create(recursive: true);
    final name = 'meter_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final target = File('${dir.path}/$name');
    await File(photo.path).copy(target.path);
    return target.path;
  }

  Future<void> logoutCleanup() async {
    await LocalDb.instance.clearAll();
    _pending = 0;
    _failed = 0;
    _lastSyncAt = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _connSub?.cancel();
    _debounce?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
