import 'dart:convert';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// On-device store for offline operation.
///
/// Two responsibilities:
///  1. [cacheZoneSubscribers] / [cachedZoneSubscribers] - the last good server snapshot of a
///     collector's zone, so the dashboard still renders with no connectivity.
///  2. [enqueue] / [pendingOps] - the outbox. Every write is persisted here *before* the network
///     is attempted, then drained by SyncService. Each op carries a client-generated op_id that
///     the server de-duplicates, so a replay can never double-charge.
class LocalDb {
  LocalDb._();

  static final LocalDb instance = LocalDb._();

  Database? _db;

  Future<Database> get db async {
    if (_db != null) return _db!;
    final dir = await getApplicationDocumentsDirectory();
    final path = '${dir.path}/collector_local.db';
    _db = await openDatabase(
      path,
      version: 1,
      onCreate: (d, _) async {
        await d.execute('''
          CREATE TABLE subscribers_cache (
            id INTEGER PRIMARY KEY,
            payload TEXT NOT NULL,
            zone TEXT,
            fetched_at INTEGER NOT NULL
          )
        ''');
        await d.execute('CREATE INDEX idx_cache_zone ON subscribers_cache(zone)');
        await d.execute('''
          CREATE TABLE outbox (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            op_id TEXT NOT NULL UNIQUE,
            kind TEXT NOT NULL,
            payload TEXT NOT NULL,
            photo_path TEXT,
            created_at INTEGER NOT NULL,
            attempts INTEGER NOT NULL DEFAULT 0,
            last_error TEXT
          )
        ''');
        await d.execute('CREATE INDEX idx_outbox_created ON outbox(created_at)');
        await d.execute('''
          CREATE TABLE kv (
            key TEXT PRIMARY KEY,
            value TEXT
          )
        ''');
      },
    );
    return _db!;
  }

  // ---------------------------------------------------------------- subscriber cache

  Future<void> cacheZoneSubscribers(String zone, List<dynamic> subscribers) async {
    final d = await db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await d.transaction((txn) async {
      await txn.delete('subscribers_cache', where: 'zone = ?', whereArgs: [zone]);
      final batch = txn.batch();
      for (final s in subscribers) {
        if (s is! Map) continue;
        final id = s['id'];
        if (id is! num) continue;
        batch.insert('subscribers_cache', {
          'id': id.toInt(),
          'payload': jsonEncode(s),
          'zone': zone,
          'fetched_at': now,
        });
      }
      await batch.commit(noResult: true);
    });
    await setMeta('last_sync_at', now.toString());
  }

  Future<List<dynamic>> cachedZoneSubscribers(String zone) async {
    final d = await db;
    final rows = await d.query('subscribers_cache', where: 'zone = ?', whereArgs: [zone]);
    final out = <dynamic>[];
    for (final r in rows) {
      try {
        out.add(jsonDecode(r['payload'] as String));
      } catch (_) {}
    }
    return out;
  }

  Future<int?> lastSyncAt() async {
    final v = await getMeta('last_sync_at');
    return v == null ? null : int.tryParse(v);
  }

  // ---------------------------------------------------------------- outbox

  /// Persist a queued operation. Returns the op_id used for server de-duplication.
  Future<String> enqueue({
    required String kind,
    required Map<String, dynamic> payload,
    String? photoPath,
    String? opId,
  }) async {
    final d = await db;
    final id = opId ?? _newOpId();
    await d.insert('outbox', {
      'op_id': id,
      'kind': kind,
      'payload': jsonEncode(payload),
      'photo_path': photoPath,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'attempts': 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return id;
  }

  Future<List<Map<String, dynamic>>> pendingOps() async {
    final d = await db;
    return d.query('outbox', orderBy: 'created_at ASC, id ASC');
  }

  Future<int> pendingCount() async {
    final d = await db;
    final r = await d.rawQuery('SELECT COUNT(*) as c FROM outbox');
    return (r.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<void> markAttempt(String opId, String? error) async {
    final d = await db;
    await d.rawUpdate(
      'UPDATE outbox SET attempts = attempts + 1, last_error = ? WHERE op_id = ?',
      [error, opId],
    );
  }

  Future<void> markPayload(String opId, Map<String, dynamic> payload) async {
    final d = await db;
    await d.update('outbox', {'payload': jsonEncode(payload)}, where: 'op_id = ?', whereArgs: [opId]);
  }

  Future<void> removeOp(String opId) async {
    final d = await db;
    await d.delete('outbox', where: 'op_id = ?', whereArgs: [opId]);
  }

  /// Drop an op the server permanently rejected so it cannot block the queue forever.
  Future<void> quarantineOp(String opId, String error) async {
    final d = await db;
    await d.update('outbox', {'attempts': 999, 'last_error': error}, where: 'op_id = ?', whereArgs: [opId]);
  }

  Future<void> clearOutbox() async {
    final d = await db;
    await d.delete('outbox');
  }

  // ---------------------------------------------------------------- meta

  Future<void> setMeta(String key, String value) async {
    final d = await db;
    await d.insert('kv', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<String?> getMeta(String key) async {
    final d = await db;
    final rows = await d.query('kv', where: 'key = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  /// Wipe everything. Called on logout so a different collector never sees stale data.
  Future<void> clearAll() async {
    final d = await db;
    await d.delete('outbox');
    await d.delete('subscribers_cache');
    await d.delete('kv');
  }

  static String _newOpId() {
    final now = DateTime.now().microsecondsSinceEpoch;
    final rnd = DateTime.now().hashCode.abs().toRadixString(36);
    return 'op_${now}_$rnd';
  }
}
