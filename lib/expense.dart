import 'dart:math' as math;

class Expense {
  final String name;
  final bool percent; // true: value is % of revenue, false: value is ₱
  final double value;
  final int n; // every n units (fixed only)
  final String unit; // day, month, year
  final String start; // yyyy-MM-dd

  const Expense({
    required this.name,
    required this.value,
    required this.start,
    this.percent = false,
    this.n = 1,
    this.unit = 'month',
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'value': value,
        'start': start,
        'percent': percent,
        'n': n,
        'unit': unit,
      };

  factory Expense.fromJson(Map<String, dynamic> j) => Expense(
        name: j['name'] as String,
        value: (j['value'] as num).toDouble(),
        start: j['start'] as String,
        percent: j['percent'] as bool,
        n: j['n'] as int,
        unit: j['unit'] as String,
      );
}

class CostResult {
  final double fixed, percent, breakEven, fixedPerDay;
  final List<MapEntry<String, double>> items; // name -> pesos this months
  const CostResult(this.fixed, this.percent, this.breakEven, this.fixedPerDay,
      this.items);
  double get total => fixed + percent;
}

DateTime _d(String s) {
  final p = s.split('-').map(int.parse).toList();
  return DateTime.utc(p[0], p[1], p[2]);
}

/// Costs for month [ym] (yyyy-MM), counted up to today for the current month.
/// Fixed costs are spread per calendar day, so closed days don't distort them.
CostResult monthCosts(
    List<Expense> ex, bool afterFixed, String ym, double revenue) {
  final y = int.parse(ym.substring(0, 4)), m = int.parse(ym.substring(5, 7));
  final dim = DateTime.utc(y, m + 1, 0).day;
  final first = DateTime.utc(y, m, 1);
  var last = DateTime.utc(y, m, dim);
  final now = DateTime.now();
  final today = DateTime.utc(now.year, now.month, now.day);
  if (last.isAfter(today)) last = today;
  var fixed = 0.0, pct = 0.0;
  final items = <MapEntry<String, double>>[];
  final pctItems = <Expense>[];
  for (final e in ex) {
    var from = _d(e.start);
    if (from.isAfter(last)) continue;
    if (e.percent) {
      pct += e.value / 100;
      pctItems.add(e);
      continue;
    }
    if (from.isBefore(first)) from = first;
    final days = last.difference(from).inDays + 1;
    final perDay = switch (e.unit) {
      'day' => e.value / e.n,
      'year' => e.value / (e.n * 365),
      _ => e.value / (e.n * dim),
    };
    fixed += perDay * days;
    items.add(MapEntry(e.name, perDay * days));
  }
  final base = afterFixed ? math.max(0.0, revenue - fixed) : revenue;
  final percent = base * pct;
  for (final e in pctItems) {
    items.add(MapEntry(e.name, base * e.value / 100));
  }
  final elapsed = math.max(1, last.difference(first).inDays + 1);
  final be = (afterFixed || pct >= 1) ? fixed : fixed / (1 - pct);
  return CostResult(fixed, percent, be, fixed / elapsed, items);
}