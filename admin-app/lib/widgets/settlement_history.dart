import 'package:flutter/material.dart';
import '../services/api_service.dart';

/// The تسوية log for one collector, with a تراجع on every row.
///
/// A تسوية is money the office says it took out of a collector's balance. It is almost always
/// discovered within seconds — a double tap, or a zero typed where a figure should have been — and
/// it is only later, when the two of them are reconciling, that the mistake is found at all. So the
/// row has to be reversible from either moment, and reversing it has to be visible: dropping the row
/// puts the balance back, but the screen says so in words rather than leaving the admin to notice the
/// number moved.
class SettlementHistory {
  /// Opens the log. [onChanged] is called after a reversal so the calling screen can reload its
  /// balances; without it the dialog still works, the caller just shows the old figure behind it.
  ///
  /// [load] and [undo] exist for the tests: they default to the real service, and every caller
  /// passes nothing.
  static Future<void> show(
    BuildContext context, {
    required int collectorId,
    required String collectorName,
    VoidCallback? onChanged,
    Future<List<dynamic>> Function(int collectorId)? load,
    Future<void> Function(int collectorId, int settlementId)? undo,
  }) async {
    return showDialog<void>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: _HistoryDialog(
          collectorId: collectorId,
          collectorName: collectorName,
          onChanged: onChanged,
          load: load,
          undo: undo,
        ),
      ),
    );
  }
}

class _HistoryDialog extends StatefulWidget {
  final int collectorId;
  final String collectorName;
  final VoidCallback? onChanged;
  final Future<List<dynamic>> Function(int collectorId)? load;
  final Future<void> Function(int collectorId, int settlementId)? undo;

  const _HistoryDialog({
    required this.collectorId,
    required this.collectorName,
    this.onChanged,
    this.load,
    this.undo,
  });

  @override
  State<_HistoryDialog> createState() => _HistoryDialogState();
}

class _HistoryDialogState extends State<_HistoryDialog> {
  List<dynamic> _rows = [];
  bool _loading = true;
  String? _error;
  int? _undoing;

  Future<List<dynamic>> _fetch() {
    final custom = widget.load;
    if (custom != null) return custom(widget.collectorId);
    return ApiService.getCollectorSettlements(widget.collectorId);
  }

  Future<void> _revert(int id) {
    final custom = widget.undo;
    if (custom != null) return custom(widget.collectorId, id);
    return ApiService.undoCollectorSettlement(widget.collectorId, id);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final rows = await _fetch();
      if (!mounted) return;
      setState(() { _rows = rows; _loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _undo(dynamic row) async {
    final id = (row['id'] as num?)?.toInt();
    if (id == null || _undoing != null) return;

    final amount = ((row['amount'] as num?) ?? 0).toDouble();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تراجع عن التسوية'),
          content: Text(
            'سيتم استرجاع \$${amount.toStringAsFixed(2)} إلى رصيد '
            '${widget.collectorName}.\n\nهل أنت متأكد؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('تراجع'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;

    setState(() => _undoing = id);
    try {
      await _revert(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('تم استرجاع \$${amount.toStringAsFixed(2)} إلى رصيد ${widget.collectorName}'),
        backgroundColor: Colors.green,
      ));
      widget.onChanged?.call();
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e.toString().replaceFirst('Exception: ', '')),
        backgroundColor: Colors.red,
      ));
    } finally {
      if (mounted) setState(() => _undoing = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('تسويات ${widget.collectorName}'),
      content: SizedBox(
        width: double.maxFinite,
        child: _loading
            ? const Center(child: Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              ))
            : _error != null
                ? Center(child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(_error!, textAlign: TextAlign.center),
                  ))
                : _rows.isEmpty
                    ? const Center(child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('لا توجد تسويات'),
                      ))
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: _rows.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final row = _rows[i];
                          final id = (row['id'] as num?)?.toInt();
                          final amount = ((row['amount'] as num?) ?? 0).toDouble();
                          final when = (row['received_at'] ?? row['created_at'] ?? '').toString();
                          final note = (row['note'] ?? '').toString();
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                            leading: const Icon(Icons.receipt_long, size: 20, color: Colors.green),
                            title: Text(
                              '\$${amount.toStringAsFixed(2)}',
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(when, style: const TextStyle(fontSize: 11)),
                                if (note.isNotEmpty)
                                  Text(note, style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic)),
                              ],
                            ),
                            // A disabled button rather than no button: the admin should see that the
                            // row is reversible even while one reversal is in flight.
                            trailing: TextButton.icon(
                              onPressed: _undoing == null ? () => _undo(row) : null,
                              icon: _undoing == id
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.undo, size: 16),
                              label: const Text('تراجع'),
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.red.shade700,
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                          );
                        },
                      ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إغلاق'),
        ),
      ],
    );
  }
}
