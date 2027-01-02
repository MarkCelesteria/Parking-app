import 'settings.dart' show tr;

import 'package:flutter/material.dart';

import 'db.dart';
import 'profile.dart';
import 'expense.dart';
import 'plate.dart';
import 'visit_info.dart';
import 'sync.dart';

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
  int? _sel;
  String? _rFrom, _rTo; // custom range (yyyy-MM-dd); null = whole month
  Map<String, double> _sales = {};
  double _dSales = 0, _dAdv = 0;
  Map<String, double> _adv = {};
  List<Visit> _dv = [];
  late String _day = widget.day; // day shown in the day card
  Set<String> _days = {}; // days that have data
  List<Map<String, Object?>> _dx = [], _x = []; // extras: day card / month card
  List<Map<String, Object?>> _ceDay = [], _ceMonth = []; // custom expenses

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
    _days = (await AppDb.instance.daysWithData()).toSet();
    await _loadDay();
    _month = names.contains(want) ? want : (names.isEmpty ? null : names.first);
    await _loadMonth();
  }

  Future<void> _loadDay() async {
    final ym = _day.substring(0, 7);
    final v = await AppDb.instance.visitsOn(_day);
    final s = (await AppDb.instance.subSalesInMonth(ym))[_day] ?? 0.0;
    final a = (await AppDb.instance.advInMonth(ym))[_day] ?? 0.0;
    final x = (await AppDb.instance.extrasInMonth(ym))
        .where((r) => r['day'] == _day)
        .toList();
    final ce = (await AppDb.instance.dayExpensesInMonth(ym))
        .where((r) => r['day'] == _day)
        .toList();
    if (mounted) {
      setState(() {
        _ceDay = ce;
        _dv = v;
        _dSales = s;
        _dAdv = a;
        _dx = x;
      });
    }
  }

  Future<void> _pickDay() async {
    if (_days.isEmpty) return;
    final list = _days.toList()..sort();
    final init = _days.contains(_day) ? _day : list.last;
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(init),
      firstDate: DateTime.parse(list.first),
      lastDate: DateTime.parse(list.last),
      selectableDayPredicate: (x) =>
          _days.contains(ymd(x.millisecondsSinceEpoch)),
    );
    if (d == null) return;
    _day = ymd(d.millisecondsSinceEpoch);
    await _loadDay();
  }

  DateTime _u(String d) => DateTime.parse('${d}T00:00:00Z');

  String get _label => _rFrom != null ? '$_rFrom → $_rTo' : '$_month';

  Future<void> _loadMonth() async {
    var v = <Visit>[];
    var x = <Map<String, Object?>>[];
    var ce = <Map<String, Object?>>[];
    final s = <String, double>{}, a = <String, double>{};
    if (_rFrom != null && _rTo != null) {
      var m = DateTime(
        int.parse(_rFrom!.substring(0, 4)),
        int.parse(_rFrom!.substring(5, 7)),
        1,
      );
      final end = DateTime(
        int.parse(_rTo!.substring(0, 4)),
        int.parse(_rTo!.substring(5, 7)),
        1,
      );
      while (!m.isAfter(end)) {
        final ym = '${m.year}-${m.month.toString().padLeft(2, '0')}';
        v += await AppDb.instance.visitsInMonth(ym);
        s.addAll(await AppDb.instance.subSalesInMonth(ym));
        a.addAll(await AppDb.instance.advInMonth(ym));
        x += await AppDb.instance.extrasInMonth(ym);
        ce += await AppDb.instance.dayExpensesInMonth(ym);
        m = DateTime(m.year, m.month + 1, 1);
      }
      bool ok(String d) => d.compareTo(_rFrom!) >= 0 && d.compareTo(_rTo!) <= 0;
      v = v.where((e) => ok(e.day)).toList();
      s.removeWhere((k, _) => !ok(k));
      a.removeWhere((k, _) => !ok(k));
      x = x.where((r) => ok(r['day'] as String)).toList();
      ce = ce.where((r) => ok(r['day'] as String)).toList();
    } else if (_month != null) {
      v = await AppDb.instance.visitsInMonth(_month!);
      s.addAll(await AppDb.instance.subSalesInMonth(_month!));
      a.addAll(await AppDb.instance.advInMonth(_month!));
      x = await AppDb.instance.extrasInMonth(_month!);
      ce = await AppDb.instance.dayExpensesInMonth(_month!);
    }
    if (mounted) {
      setState(() {
        _v = v;
        _x = x;
        _ceMonth = ce;
        _sales = s;
        _adv = a;
        _sel = null;
      });
    }
  }

  Future<void> _pickRange() async {
    final names = _months.map((r) => r['m'] as String).toList()..sort();
    final first = names.isEmpty
        ? DateTime(2020)
        : DateTime.parse('${names.first}-01');
    final r = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: DateTime.now(),
      initialDateRange: _rFrom == null
          ? null
          : DateTimeRange(
              start: DateTime.parse(_rFrom!),
              end: DateTime.parse(_rTo!),
            ),
    );
    if (r == null) return;
    _rFrom = ymd(r.start.millisecondsSinceEpoch);
    _rTo = ymd(r.end.millisecondsSinceEpoch);
    await _loadMonth();
  }

  /// Expenses over a custom range: sums the per-day costs of every calendar day.
  CostResult _rangeCost(List<double> daily) {
    var fixed = 0.0, pct = 0.0;
    final names = <String, double>{};
    final start = _u(_rFrom!);
    for (var i = 0; i < daily.length; i++) {
      final day = start
          .add(Duration(days: i))
          .toIso8601String()
          .substring(0, 10);
      final c = _dayCost(day, daily[i]);
      fixed += c.fixed;
      pct += c.percent;
      for (final e in c.items) {
        names[e.key] = (names[e.key] ?? 0) + e.value;
      }
    }
    final rate = _p.expenses
        .where((e) => e.percent && e.start.compareTo(_rTo!) <= 0)
        .fold<double>(0, (a, e) => a + e.value / 100);
    final be = (_p.pctAfterFixed || rate >= 1) ? fixed : fixed / (1 - rate);
    return CostResult(
      fixed,
      pct,
      be,
      fixed / daily.length,
      names.entries.toList(),
    );
  }

  String _money(num x) => '₱${x.toStringAsFixed(0)}';

  CostResult _dayCost(String day, double earned) {
    final dt = DateTime.parse(day);
    final dim = DateTime(dt.year, dt.month + 1, 0).day;
    var fixed = 0.0, pct = 0.0;
    final items = <MapEntry<String, double>>[];
    final pctItems = <Expense>[];
    for (final e in _p.expenses) {
      if (e.start.compareTo(day) > 0) continue;
      if (e.percent) {
        pct += e.value / 100;
        pctItems.add(e);
        continue;
      }
      final perDay = switch (e.unit) {
        'day' => e.value / e.n,
        'year' => e.value / (e.n * 365),
        _ => e.value / (e.n * dim),
      };
      fixed += perDay;
      items.add(MapEntry(e.name, perDay));
    }
    final base = _p.pctAfterFixed
        ? (earned - fixed < 0 ? 0.0 : earned - fixed)
        : earned;
    for (final e in pctItems) {
      items.add(MapEntry(e.name, base * e.value / 100));
    }
    return CostResult(fixed, base * pct, 0, fixed, items);
  }

  /// Exempt on the day of the visit (permanent, or "until" not passed then).
  bool _exempt(Visit v) {
    final alts = lookalikes(v.plate);
    for (final e in _p.exempt) {
      final p = e.split('|');
      if ((p.length < 2 || p[1].compareTo(v.day) >= 0) && alts.contains(p[0])) {
        return true;
      }
    }
    return false;
  }

  /// Covered by a subscription: marked paid at scan, never paid by hand.
  bool _subbed(Visit v) =>
      v.paidUntil > 0 && v.paidAt == null && v.amount == 0 && !_exempt(v);

  bool _unpaid(Visit v) =>
      !_exempt(v) &&
      (v.paidUntil == 0 || (v.day == AppDb.instance.today() && !v.paid));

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

  /// A collapsible group: title and amount always visible, details on tap.
  Widget _group(
    String title,
    String value,
    List<Widget> rows, {
    Color? color,
    String? subtitle,
  }) => Theme(
    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
    child: ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      title: Row(
        children: [
          Expanded(child: Text(title)),
          Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      subtitle: subtitle == null ? null : Text(subtitle),
      children: rows,
    ),
  );

  Widget _row(
    String label,
    String value, {
    String sub = '',
    bool bold = false,
    Color? color,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontWeight: bold ? FontWeight.bold : FontWeight.normal,
            ),
          ),
        ),
        if (sub.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Text(
              sub,
              style: const TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ),
        Text(
          value,
          style: TextStyle(
            fontWeight: bold ? FontWeight.bold : FontWeight.normal,
            color: color,
          ),
        ),
      ],
    ),
  );

  List<Widget> _rowsW(List<(String, String, double)> rows) => rows.isEmpty
      ? [
          Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(tr('None', 'Wala')),
          ),
        ]
      : [for (final e in rows) _row(e.$1, _money(e.$3), sub: e.$2)];

  String _fmt(double x) =>
      x >= 10 ? x.toStringAsFixed(0) : x.toStringAsFixed(1);

  String _tn(String k) => kVehicleTypes[k] ?? k;

  /// Earned split. Regular, subscribed and exempt vehicles are kept apart,
  /// extras are taken out of the vehicle rows, [perDay] > 0 shows the average.
  List<(String, String, double)> _earnedRows(
    List<Visit> vs,
    double subs,
    double adv,
    List<Map<String, Object?>> extras, {
    int perDay = 0,
  }) {
    final reg = <String, int>{}, sub = <String, int>{}, ex = <String, int>{};
    final by = <String, double>{};
    for (final v in vs) {
      if (_exempt(v)) {
        ex[v.vtype] = (ex[v.vtype] ?? 0) + 1;
      } else if (_subbed(v)) {
        sub[v.vtype] = (sub[v.vtype] ?? 0) + 1;
      } else {
        reg[v.vtype] = (reg[v.vtype] ?? 0) + 1;
      }
      if (v.amount > 0) by[v.vtype] = (by[v.vtype] ?? 0) + v.amount;
    }
    final exType = <String, double>{};
    final exName = <String, (int, double)>{};
    for (final e in extras) {
      final s = (e['s'] as num).toDouble();
      final t = e['vtype'] as String, nm = e['name'] as String;
      exType[t] = (exType[t] ?? 0) + s;
      final o = exName[nm] ?? (0, 0.0);
      exName[nm] = (o.$1 + (e['n'] as int), o.$2 + s);
    }
    return [
      for (final k in reg.keys)
        (
          '${_tn(k)} (${reg[k]})',
          perDay > 0 ? '${_fmt(reg[k]! / perDay)}/day' : '',
          ((by[k] ?? 0.0) - (exType[k] ?? 0.0))
              .clamp(0.0, double.infinity)
              .toDouble(),
        ),
      for (final k in sub.keys) ('Subscribed · ${_tn(k)} (${sub[k]})', '', 0.0),
      for (final k in ex.keys) ('Exempt · ${_tn(k)} (${ex[k]})', '', 0.0),
      for (final e in exName.entries)
        ('${e.key} (${e.value.$1})', '', e.value.$2),
      if (subs > 0)
        (tr('Subscriptions sold', 'Nabayarang suskripsiyon'), '', subs),
      if (adv != 0) (tr('Advance', 'Pauna'), '', adv),
    ];
  }

  /// Unpaid vehicles, one row per vehicle type.
  List<(String, String, double)> _unpaidRows(List<Visit> un) {
    final cnt = <String, int>{};
    final money = <String, double>{};
    for (final v in un) {
      cnt[v.vtype] = (cnt[v.vtype] ?? 0) + 1;
      money[v.vtype] = (money[v.vtype] ?? 0) + v.due;
    }
    return [
      for (final k in cnt.keys) ('${_tn(k)} (${cnt[k]})', '', money[k] ?? 0.0),
    ];
  }

  Widget _netRow(double net) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 4),
    child: Row(
      children: [
        Expanded(child: Text(tr('Net', 'Neto'))),
        Text(
          _money(net),
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: net >= 0 ? Colors.green.shade700 : Colors.red.shade700,
          ),
        ),
        const SizedBox(width: 28),
      ],
    ),
  );

  List<Widget> _expRows(
    CostResult c,
    double earned, {
    bool month = false,
    int days = 0,
  }) {
    final net = earned - c.total;
    return [
      for (final e in c.items) _row(e.key, _money(e.value)),
      if (month) ...[
        _row(
          tr('Net per active day', 'Neto kada araw ng operasyon'),
          _money(days == 0 ? 0 : net / days),
          bold: true,
        ),
        _row(
          tr('Fixed costs per day', 'Takdang gastos kada araw'),
          _money(c.fixedPerDay),
          bold: true,
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            c.breakEven > earned
                ? 'Break-even: ${_money(c.breakEven - earned)} to go'
                : 'Past break-even by ${_money(earned - c.breakEven)}',
          ),
        ),
      ],
    ];
  }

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
                  Text(
                    h % 6 == 0 ? '$h' : '',
                    style: const TextStyle(fontSize: 10),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _line(List<double> daily, List<int> dom) {
    final col = Theme.of(context).colorScheme.primary;
    final n = daily.length;
    final mx = daily.fold<double>(0, (a, b) => b > a ? b : a);
    final sel = (_sel ?? daily.lastIndexWhere((e) => e > 0))
        .clamp(0, n - 1)
        .toInt();
    final label = _rFrom != null
        ? '${_u(_rFrom!).add(Duration(days: sel)).toIso8601String().substring(5, 10)} · ${_money(daily[sel])}'
        : 'Day ${sel + 1} · ${_money(daily[sel])}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Peak ${_money(mx)}', style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 4),
        LayoutBuilder(
          builder: (_, c) {
            void pick(double dx) {
              const pad = 12.0;
              final w = c.maxWidth - pad * 2;
              final i = n == 1 ? 0 : ((dx - pad) / w * (n - 1)).round();
              setState(() => _sel = i.clamp(0, n - 1).toInt());
            }

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => pick(d.localPosition.dx),
              onHorizontalDragStart: (d) => pick(d.localPosition.dx),
              onHorizontalDragUpdate: (d) => pick(d.localPosition.dx),
              child: SizedBox(
                height: 190,
                width: double.infinity,
                child: CustomPaint(
                  painter: _LinePainter(daily, col, sel, label, dom),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final days = _v.map((v) => v.day).toSet().length;
    final sales = _sales.values.fold<double>(0, (a, b) => a + b);
    final advTotal = _adv.values.fold<double>(0, (a, b) => a + b);
    final earned =
        _v.fold<double>(0, (a, v) => a + v.amount) + sales + advTotal;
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
    final inRange = _rFrom != null && _rTo != null;
    final dim = _month == null
        ? 0
        : inRange
        ? _u(_rTo!).difference(_u(_rFrom!)).inDays + 1
        : DateTime(
            int.parse(_month!.substring(0, 4)),
            int.parse(_month!.substring(5, 7)) + 1,
            0,
          ).day;
    int idx(String day) => inRange
        ? _u(day).difference(_u(_rFrom!)).inDays
        : int.parse(day.substring(8, 10)) - 1;
    final dom = [
      for (var i = 0; i < dim; i++)
        inRange ? _u(_rFrom!).add(Duration(days: i)).day : i + 1,
    ];
    final daily = List<double>.filled(dim, 0);
    final dEarned =
        _dv.fold<double>(0, (a, v) => a + v.amount) + _dSales + _dAdv;
    final dUn = _dv.where(_unpaid).toList();
    final dUnMoney = dUn.fold<double>(0, (a, v) => a + v.due);
    final dCost0 = _p.revenue ? _dayCost(_day, dEarned) : null;
    final ceDay = !_p.dayExp
        ? 0.0
        : _ceDay.fold<double>(0, (a, r) => a + (r['amount'] as num).toDouble());
    final dCost = (dCost0 != null && ceDay > 0)
        ? CostResult(
            dCost0.fixed,
            dCost0.percent + ceDay,
            0,
            dCost0.fixedPerDay,
            <MapEntry<String, double>>[
              ...dCost0.items,
              for (final r in _ceDay)
                MapEntry(r['name'] as String, (r['amount'] as num).toDouble()),
            ],
          )
        : dCost0;
    for (final v in _v) {
      final d = idx(v.day);
      if (d >= 0 && d < dim) daily[d] += v.amount;
    }
    for (final e in [..._sales.entries, ..._adv.entries]) {
      final d = idx(e.key);
      if (d >= 0 && d < dim) daily[d] += e.value;
    }
    final cost0 = (_p.revenue && _month != null)
        ? (inRange
              ? _rangeCost(daily)
              : monthCosts(_p.expenses, _p.pctAfterFixed, _month!, earned))
        : null;
    final ceMonth = !_p.dayExp
        ? 0.0
        : _ceMonth.fold<double>(
            0,
            (a, r) => a + (r['amount'] as num).toDouble(),
          );
    final cost = (cost0 != null && ceMonth > 0)
        ? CostResult(
            cost0.fixed,
            cost0.percent + ceMonth,
            cost0.breakEven + ceMonth,
            cost0.fixedPerDay,
            <MapEntry<String, double>>[
              ...cost0.items,
              MapEntry(tr('Daily expenses', 'Arawang gastos'), ceMonth),
            ],
          )
        : cost0;
    final green = Colors.green.shade700;
    final red = Colors.red.shade700;
    final orange = Colors.orange.shade800;

    return Scaffold(
      appBar: AppBar(title: Text(tr('Statistics', 'Estadistika'))),
      body: _month == null
          ? Center(child: Text(tr('No data', 'Walang datos')))
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                ValueListenableBuilder<List<OpenJoin>>(
                  valueListenable: SyncService.instance.openJoins,
                  builder: (_, l, __) => l.isEmpty
                      ? const SizedBox.shrink()
                      : _card(
                          'Sync',
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (final j in l)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.warning_amber,
                                        color: Colors.orange,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          "${j.name} hasn't exited the sync yet · since ${j.since}",
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.event, size: 18),
                        label: Text(tr('Choose date', 'Pumili ng petsa')),
                        onPressed: _days.isEmpty ? null : _pickDay,
                      ),
                      if (_day != AppDb.instance.today())
                        ActionChip(
                          label: Text(tr('Today', 'Ngayon')),
                          onPressed: () {
                            _day = AppDb.instance.today();
                            _loadDay();
                          },
                        ),
                    ],
                  ),
                ),
                _card(
                  _day == AppDb.instance.today()
                      ? tr('Today · $_day', 'Ngayon · $_day')
                      : _day,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${_dv.length} vehicles'),
                      const SizedBox(height: 4),
                      _group(
                        tr('Earned', 'Kinita'),
                        _money(dEarned),
                        _rowsW(_earnedRows(_dv, _dSales, _dAdv, _dx)),
                        color: green,
                      ),
                      _group(
                        'Unpaid',
                        '${dUn.length} · ${_money(dUnMoney)}',
                        _rowsW(_unpaidRows(dUn)),
                        color: red,
                      ),
                      if (dCost != null) ...[
                        _group(
                          'Expenses',
                          _money(dCost.total),
                          _expRows(dCost, dEarned),
                          color: orange,
                        ),
                        _netRow(dEarned - dCost.total),
                      ],
                      if (!_p.hasPrice)
                        Text(
                          tr(
                            'Set prices in the profile to track money.',
                            'Itakda muna ang presyo sa profile para masubaybayan ang pera.',
                          ),
                        ),
                    ],
                  ),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: InputChip(
                          avatar: const Icon(Icons.date_range, size: 18),
                          label: Text(
                            _rFrom == null
                                ? tr('Range', 'Saklaw')
                                : '$_rFrom → $_rTo',
                          ),
                          selected: _rFrom != null,
                          onPressed: _pickRange,
                          onDeleted: _rFrom == null
                              ? null
                              : () {
                                  _rFrom = _rTo = null;
                                  _loadMonth();
                                },
                        ),
                      ),
                      for (final r in _months)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text('${r['m']}'),
                            selected: _rFrom == null && _month == r['m'],
                            onSelected: (_) {
                              _rFrom = _rTo = null;
                              _month = r['m'] as String;
                              _loadMonth();
                            },
                          ),
                        ),
                    ],
                  ),
                ),
                _card(
                  tr('Summary · $_label', 'Buod · $_label'),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${_v.length} vehicles over $days days with data'),
                      const SizedBox(height: 4),
                      _group(tr('Earned', 'Kinita'), _money(earned), [
                        _row(
                          tr(
                            'Average per active day',
                            'Karaniwan bawat araw ng operasyon',
                          ),
                          _money(days == 0 ? 0 : earned / days),
                          bold: true,
                        ),
                        ..._rowsW(
                          _earnedRows(_v, sales, advTotal, _x, perDay: days),
                        ),
                      ], color: green),
                      _group(
                        'Unpaid',
                        '${un.length} · ${_money(unMoney)}',
                        _rowsW(_unpaidRows(un)),
                        color: red,
                      ),
                      if (cost != null) ...[
                        _group(
                          'Expenses',
                          _money(cost.total),
                          _expRows(cost, earned, month: true, days: days),
                          color: orange,
                        ),
                        _netRow(earned - cost.total),
                      ],
                      if (!_p.hasPrice)
                        Text(
                          tr(
                            'Set prices in the profile to track money.',
                            'Itakda muna ang presyo sa profile para masubaybayan ang pera.',
                          ),
                        ),
                    ],
                  ),
                ),
                _card(
                  tr(
                    'Average scans per hour · $_label',
                    'Karaniwang scan kada oras · $_label',
                  ),
                  _hist(scans),
                ),
                _card(
                  tr(
                    'Average payments per hour · $_label',
                    'Karaniwang bayad kada oras · $_label',
                  ),
                  _hist(pays),
                ),
                _card(
                  tr('Earnings per day · $_label', 'Kita kada araw · $_label'),
                  _line(daily, dom),
                ),
              ],
            ),
    );
  }
}

class _LinePainter extends CustomPainter {
  final List<double> v; // one entry per calendar day, 0 = no data
  final Color color;
  final int sel;
  final String label;
  final List<int> dom; // day-of-month of each point
  _LinePainter(this.v, this.color, this.sel, this.label, this.dom);

  TextPainter _tp(String s, double size, Color c, {bool bold = false}) =>
      TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(
            fontSize: size,
            color: c,
            fontWeight: bold ? FontWeight.bold : FontWeight.normal,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final n = v.length;
    if (n == 0) return;
    const pad = 12.0, top = 22.0, bottom = 18.0;
    final w = size.width - pad * 2;
    final h = size.height - top - bottom;
    final mx = v.fold<double>(0, (a, b) => b > a ? b : a);
    double x(int i) => pad + (n == 1 ? w / 2 : w * i / (n - 1));
    double y(double val) => top + h - (mx == 0 ? 0 : h * val / mx);

    canvas.drawLine(
      Offset(pad, top + h),
      Offset(pad + w, top + h),
      Paint()
        ..color = Colors.black26
        ..strokeWidth = 1,
    );
    for (var i = 0; i < n; i++) {
      final d = dom[i];
      if (i == 0 || d % 5 == 0) {
        final t = _tp('$d', 10, Colors.black54);
        t.paint(canvas, Offset(x(i) - t.width / 2, top + h + 3));
      }
    }

    final path = Path()..moveTo(x(0), y(v[0]));
    for (var i = 1; i < n; i++) {
      path.lineTo(x(i), y(v[i]));
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
    final dot = Paint()..color = color;
    for (var i = 0; i < n; i++) {
      if (v[i] > 0) canvas.drawCircle(Offset(x(i), y(v[i])), 3, dot);
    }

    final sx = x(sel);
    final dash = Paint()
      ..color = const Color(0x80FFC107)
      ..strokeWidth = 2;
    for (var yy = top; yy < top + h; yy += 8) {
      canvas.drawLine(
        Offset(sx, yy),
        Offset(sx, (yy + 4 > top + h) ? top + h : yy + 4),
        dash,
      );
    }
    canvas.drawCircle(Offset(sx, y(v[sel])), 5, dot);
    final t = _tp(label, 12, Colors.black87, bold: true);
    final lx = (sx - t.width / 2).clamp(0.0, size.width - t.width).toDouble();
    t.paint(canvas, Offset(lx, 2));
  }

  @override
  bool shouldRepaint(_LinePainter o) => true;
}
