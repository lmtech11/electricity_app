import 'package:flutter/material.dart';
import '../services/api_service.dart';
import 'package:fl_chart/fl_chart.dart';
import '../widgets/month_year_filter.dart';

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;

class ZoneDashboardHome extends StatefulWidget {
  final String zoneName;
  const ZoneDashboardHome({super.key, required this.zoneName});

  @override
  State<ZoneDashboardHome> createState() => _ZoneDashboardHomeState();
}

class _ZoneDashboardHomeState extends State<ZoneDashboardHome> {
  Map<String, dynamic>? _stats;
  Map<String, dynamic>? _expenseSummary;
  bool _loading = true;
  String? _error;
  int? _filterMonth;
  int _filterYear = DateTime.now().year;

  String get _arabicZone => widget.zoneName == 'barouk' ? 'الباروك' : widget.zoneName == 'baissour' ? 'بيصور' : widget.zoneName;

  @override
  void initState() {
    super.initState();
    _load();
  }


  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
      _stats = null;
      _expenseSummary = null;
    });
    try {
      final results = await Future.wait([
        ApiService.getZoneDashboardStats(_arabicZone, month: _filterMonth, year: _filterYear),
        if (_filterMonth != null)
          ApiService.getExpenseSummary(_arabicZone, month: _filterMonth!, year: _filterYear)
        else
          Future.value(<String, dynamic>{'total_expenses': 0}),
      ]);
      if (mounted) {
        setState(() {
          _stats = results[0] as Map<String, dynamic>;
          _expenseSummary = results.length > 1 ? results[1] as Map<String, dynamic> : null;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
          _stats = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.error_outline,
                      size: 48,
                      color: Colors.red,
                    ),
                    const SizedBox(height: 16),
                    Text('خطأ: $_error', textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _load,
                      child: const Text('إعادة محاولة'),
                    ),
                  ],
                ),
              )
            : _stats == null
            ? const Center(child: Text('فشل تحميل البيانات'))
            : LayoutBuilder(
                builder: (ctx, constraints) {
                  final isDesktop = constraints.maxWidth >= 600;
                  return RefreshIndicator(
                    onRefresh: _load,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          MonthYearFilter(
                            initialMonth: _filterMonth, initialYear: _filterYear,
                            onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
                          ),
                          if (_filterMonth != null) _buildComparisonCard(),
                          if (isDesktop)
                            _buildDesktopStats()
                          else
                            _buildMobileStats(),
                          if (_expenseSummary != null && _toDouble(_expenseSummary!['total_expenses']) > 0) ...[
                            const SizedBox(height: 16),
                            _buildExpenseCard(),
                          ],
                          const SizedBox(height: 24),
                          Text(
                            'المحصّل حسب كل جابي في ${widget.zoneName}',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(height: 220, child: _buildChart()),
                          const SizedBox(height: 24),
                          const Text(
                            'آخر الفواتير',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (isDesktop)
                            _buildInvoicesTable()
                          else
                            _buildInvoicesList(),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }

  String _monthYearLabel() {
    if (_filterMonth == null) return '';
    return '${arabicMonths[_filterMonth! - 1]} $_filterYear';
  }

  Widget _buildComparisonCard() {
    final current = (_stats!['monthCollected'] as num?)?.toDouble() ?? 0;
    final last = (_stats!['lastMonthCollected'] as num?)?.toDouble() ?? 0;
    final diff = current - last;
    final isUp = diff >= 0;
    return Card(
      color: isUp ? Colors.green.shade50 : Colors.red.shade50,
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Icon(isUp ? Icons.trending_up : Icons.trending_down, color: isUp ? Colors.green : Colors.red, size: 32),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_monthYearLabel(), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 4),
            Text('\$${current.toStringAsFixed(2)}', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: isUp ? Colors.green : Colors.red)),
          ])),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('الشهر الماضي', style: TextStyle(color: Colors.grey[600], fontSize: 12)),
            Text('\$${last.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 4),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(isUp ? Icons.arrow_upward : Icons.arrow_downward, size: 16, color: isUp ? Colors.green : Colors.red),
              Text('${diff.abs().toStringAsFixed(2)}', style: TextStyle(color: isUp ? Colors.green : Colors.red, fontWeight: FontWeight.bold)),
            ]),
          ]),
        ]),
      ),
    );
  }

  Widget _buildExpenseCard() {
    final total = _toDouble(_expenseSummary!['total_expenses']);
    return Card(
      color: Colors.orange.shade50,
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          const Icon(Icons.build, color: Colors.orange, size: 32),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('إجمالي مصاريف ${_monthYearLabel()}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 4),
            Text('\$${total.toStringAsFixed(2)}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.orange)),
          ])),
        ]),
      ),
    );
  }

  Widget _buildDesktopStats() {
    final label = _monthYearLabel();
    final colLabel = label.isEmpty ? 'إجمالي المحصّل هذا الشهر' : 'إجمالي المحصّل ($label)';
    return Row(
      children: [
        Expanded(
          child: _statCard(
            colLabel,
            '\$${((_stats!['monthCollected'] ?? 0) as num).toStringAsFixed(2)}',
            Icons.monetization_on,
            Colors.green,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _statCard(
            'إجمالي الديون المفتوحة',
            '\$${((_stats!['openDebt'] ?? 0) as num).toStringAsFixed(2)}',
            Icons.warning,
            Colors.red,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _statCard(
            'عدد المشتركين النشطين',
            '${_stats!['activeSubscribers'] ?? 0}',
            Icons.people,
            Colors.blue,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _statCard(
            'عدد الجباة',
            '${_stats!['collectorCount'] ?? 0}',
            Icons.person,
            Colors.orange,
          ),
        ),
      ],
    );
  }

  Widget _buildMobileStats() {
    final label = _monthYearLabel();
    final colLabel = label.isEmpty ? 'إجمالي المحصّل' : 'المحصّل ($label)';
    final w = (MediaQuery.of(context).size.width - 44) / 2;
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        SizedBox(
          width: w,
          child: _statCard(
            colLabel,
            '\$${((_stats!['monthCollected'] ?? 0) as num).toStringAsFixed(2)}',
            Icons.monetization_on,
            Colors.green,
          ),
        ),
        SizedBox(
          width: w,
          child: _statCard(
            'الديون المفتوحة',
            '\$${((_stats!['openDebt'] ?? 0) as num).toStringAsFixed(2)}',
            Icons.warning,
            Colors.red,
          ),
        ),
        SizedBox(
          width: w,
          child: _statCard(
            'المشتركين النشطين',
            '${_stats!['activeSubscribers'] ?? 0}',
            Icons.people,
            Colors.blue,
          ),
        ),
        SizedBox(
          width: w,
          child: _statCard(
            'الجباة',
            '${_stats!['collectorCount'] ?? 0}',
            Icons.person,
            Colors.orange,
          ),
        ),
      ],
    );
  }

  Widget _statCard(String label, String value, IconData icon, Color color) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 20),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              value,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChart() {
    final collectorStats = (_stats!['collectorStats'] as List<dynamic>?) ?? [];
    if (collectorStats.isEmpty)
      return const Center(child: Text('لا توجد بيانات'));

    final colors = [
      const Color(0xFF0D47A1),
      const Color(0xFF1565C0),
      const Color(0xFF2196F3),
    ];
    final labels = <String>[];
    final values = <double>[];
    for (final c in collectorStats) {
      labels.add(c['collectorName'] ?? '');
      values.add(((c['collected'] as num?) ?? 0).toDouble());
    }
    if (values.isEmpty) return const Center(child: Text('لا توجد بيانات'));

    final maxY = values.reduce((a, b) => a > b ? a : b) * 1.2;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: BarChart(
          BarChartData(
            alignment: BarChartAlignment.spaceAround,
            maxY: maxY,
            barGroups: values
                .asMap()
                .entries
                .map(
                  (e) => BarChartGroupData(
                    x: e.key,
                    barRods: [
                      BarChartRodData(
                        toY: e.value,
                        color: colors[e.key % colors.length],
                        width: 48,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(4),
                        ),
                      ),
                    ],
                  ),
                )
                .toList(),
            titlesData: FlTitlesData(
              show: true,
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  getTitlesWidget: (v, m) {
                    final i = v.toInt();
                    return i < labels.length
                        ? Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              labels[i],
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          )
                        : const Text('');
                  },
                ),
              ),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(showTitles: true, reservedSize: 40),
              ),
              topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
              rightTitles: AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
            ),
            borderData: FlBorderData(show: false),
          ),
        ),
      ),
    );
  }

  Widget _buildInvoicesTable() {
    final invoices = (_stats!['recentInvoices'] as List<dynamic>?) ?? [];
    return Card(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          columns: const [
            DataColumn(label: Text('المشترك')),
            DataColumn(label: Text('الجابي')),
            DataColumn(label: Text('الإجمالي')),
            DataColumn(label: Text('المدفوع')),
            DataColumn(label: Text('الحالة')),
          ],
          rows: invoices
              .map(
                (i) => DataRow(
                  cells: [
                    DataCell(Text(i['subscriber_name'] ?? '')),
                    DataCell(Text(i['collector_name'] ?? '')),
                    DataCell(
                      Text('\$${((i['total'] as num?) ?? 0).toStringAsFixed(2)}'),
                    ),
                    DataCell(
                      Text('\$${((i['paid'] as num?) ?? 0).toStringAsFixed(2)}'),
                    ),
                    DataCell(_chip(i['status'])),
                  ],
                ),
              )
              .toList(),
        ),
      ),
    );
  }

  Widget _buildInvoicesList() {
    final invoices = (_stats!['recentInvoices'] as List<dynamic>?) ?? [];
    if (invoices.isEmpty) return const Center(child: Text('لا توجد فواتير'));
    return Column(
      children: invoices
          .map(
            (i) => Card(
              child: ListTile(
                title: Text(i['subscriber_name'] ?? ''),
                subtitle: Text('الجابي: ${i['collector_name'] ?? ''}'),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '\$${((i['total'] as num?) ?? 0).toStringAsFixed(2)}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    _chip(i['status']),
                  ],
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  Widget _chip(dynamic status) {
    final s = (status ?? '').toString().toLowerCase();
    final colors = {
      'paid': Colors.green,
      'pending': Colors.orange,
      'unpaid': Colors.red,
    };
    final labels = {
      'paid': 'مدفوعة',
      'pending': 'قيد الانتظار',
      'unpaid': 'لم تدفع',
    };
    return Chip(
      label: Text(labels[s] ?? status.toString()),
      backgroundColor: colors[s]?.withOpacity(0.2),
      labelStyle: TextStyle(color: colors[s]),
    );
  }
}
