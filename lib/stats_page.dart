import 'package:flutter/material.dart';

import 'db.dart';
import 'profile.dart';
import 'expense.dart';
import 'visit_info.dart';

class StatsPage extends StatefulWidget {
  final Profile profile;
  final String day; // opens on this day's month if it has data
  const StatsPage({super.key, required this.profile, required this.day});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  List<Visit> _v = [];
  List<Map<String, Object?>> _months = [];
  String? _month;

  Profile get _p => widget.profile;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final m = await AppDb.instance.monthTotals();
    final names = m.map((r) => r['m'] as String).toList();
    final want = widget.day.substring(0, 7);
    _months = m;
    _month = names.contains(want)
        ? want
        : (names.isEmpty ? null : names.first);
    await _loadMonth();
  }

  Future<void> _loadMonth() async {
    final v = _month == null
        ? <Visit>[]
        : await AppDb.instance.visitsInMonth(_month!);
    if (mounted) setState(() => _v = v);
  }

  String _money(num x) => '₱${x.toStringAsFixed(0)}';

  bool _unpaid(Visit v) =>
      v.paidUntil == 0 || (v.day == AppDb.instance.today() && !v.paid);

  Widget _card(String title, Widget child) => Card(
        margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 18)),
              const SizedBox(height: 12),
              child,
            ],
          ),
        ),
      );

  Widget _big(String label, String value, {Color? color}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label),
            Text(value,
                style: TextStyle(
                    fontSize: 30, fontWeight: FontWeight.bold, color: color)),
          ],
        ),
      );

  String _fmt(double x) => x >= 10 ? x.toStringAsFixed(0) : x.toStringAsFixed(1);

  Widget _hist(List<double> c) {
    final mx = c.fold<double>(0, (a, b) => a > b ? a : b);
    final col = Theme.of(context).colorScheme.primary;
    return SizedBox(
      height: 190,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var h = 0; h < 24; h++)
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (c[h] > 0)
                    Text(_fmt(c[h]), style: const TextStyle(fontSize: 8)),
                  Container(
                    height: mx == 0 ? 0 : 130 * c[h] / mx,
                    margin: const EdgeInsets.symmetric(horizontal: 1),
                    color: col,
                  ),
                  Text(h % 6 == 0 ? '$h' : '',
                      style: const TextStyle(fontSize: 10)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final days = _v.map((v) => v.day).toSet().length;
    final earned = _v.fold<double>(0, (a, v) => a + v.amount);
    final un = _v.where(_unpaid).toList();
    final unMoney = un.fold<double>(0, (a, v) => a + v.due);
    final scans = List.filled(24, 0.0);
    final pays = List.filled(24, 0.0);
    for (final v in _v) {
      scans[DateTime.fromMillisecondsSinceEpoch(v.scanAt).hour]++;
      if (v.paidAt != null) {
        pays[DateTime.fromMillisecondsSinceEpoch(v.paidAt!).hour]++;
      }
    }
    if (days > 0) {
      for (var h = 0; h < 24; h++) {
        scans[h] /= days;
        pays[h] /= days;
      }
    }
    double ms(Map<String, Object?> r) => (r['s'] as num).toDouble();
    final cost = (_p.revenue && _month != null)
        ? monthCosts(_p.expenses, _p.pctAfterFixed, _month!, earned)
        : null;
    final mMax = _months.fold<double>(0, (a, r) => ms(r) > a ? ms(r) : a);

    return Scaffold(
      appBar: AppBar(title: const Text('Statistics')),
      body: _month == null
          ? const Center(child: Text('No data'))
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    children: [
                      for (final r in _months)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text('${r['m']}'),
                            selected: _month == r['m'],
                            onSelected: (_) {
                              _month = r['m'] as String;
                              _loadMonth();
                            },
                          ),
                        ),
                    ],
                  ),
                ),
                _card(
                  'Summary · $_month',
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _big('Earned', _money(earned),
                          color: Colors.green.shade700),
                      _big('Average per active day',
                          _money(days == 0 ? 0 : earned / days)),
                      _big('Unpaid', '${un.length} · ${_money(unMoney)}',
                          color: Colors.red.shade700),
                      Text('${_v.length} vehicles over $days days with data'),
                      if (cost != null) ...[
                        const Divider(),
                        _big('Expenses', _money(cost.total),
                            color: Colors.orange.shade800),
                        for (final e in cost.items)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(children: [
                              Expanded(child: Text(e.key)),
                              Text(_money(e.value)),
                            ]),
                          ),
                        if (cost.items.isNotEmpty) const SizedBox(height: 8),
                        _big('Net', _money(earned - cost.total),
                            color: earned - cost.total >= 0
                                ? Colors.green.shade700
                                : Colors.red.shade700),
                        Text(
                            'Net per active day: ${_money(days == 0 ? 0 : (earned - cost.total) / days)}'),
                        Text(
                            'Fixed costs: ${_money(cost.fixedPerDay)} per day'),
                        Text(cost.breakEven > earned
                            ? 'Break-even: ${_money(cost.breakEven - earned)} to go'
                            : 'Past break-even by ${_money(earned - cost.breakEven)}'),
                      ],
                      if (!_p.hasPrice)
                        const Text(
                            'Set prices in the profile to track money.'),
                    ],
                  ),
                ),
                _card('Average scans per hour · $_month', _hist(scans)),
                _card('Average payments per hour · $_month', _hist(pays)),
                _card(
                  'Earnings per month',
                  Column(
                    children: [
                      for (final r in _months)
                        InkWell(
                          onTap: () {
                            _month = r['m'] as String;
                            _loadMonth();
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text('${r['m']}',
                                        style: TextStyle(
                                            fontWeight: _month == r['m']
                                                ? FontWeight.bold
                                                : FontWeight.normal)),
                                    const Spacer(),
                                    Text(
                                        '${_money(ms(r))} · avg ${_money(ms(r) / (r['n'] as int))}/day'),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                LinearProgressIndicator(
                                  minHeight: 8,
                                  value: mMax == 0 ? 0 : ms(r) / mMax,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}