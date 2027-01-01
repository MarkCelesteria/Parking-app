import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'expense.dart';
import 'plate.dart';

enum PayMode { day, hours }

const kVehicleTypes = <String, String>{
  'car': 'Car',
  'motorcycle': 'Motorcycle',
  'tricycle': 'Tricycle',
  'truck': 'Truck',
};

/// "10 pesos up to 30 minutes". With one rate it repeats for every started block.
class RateTier {
  final int minutes;
  final double price;
  const RateTier(this.minutes, this.price);

  Map<String, dynamic> toJson() => {'m': minutes, 'p': price};
  factory RateTier.fromJson(Map<String, dynamic> j) =>
      RateTier(j['m'] as int, (j['p'] as num).toDouble());
}

/// 30 -> "30 min", 60 -> "1 hour", 90 -> "1h 30m".
String minText(int m) {
  if (m < 60) return '$m min';
  if (m % 60 == 0) return '${m ~/ 60} hour${m == 60 ? '' : 's'}';
  return '${m ~/ 60}h ${m % 60}m';
}

/// A named extra charge the Host sets up (reservation, helmet...).
class ExtraItem {
  final String name;
  final double price;
  const ExtraItem(this.name, this.price);

  Map<String, dynamic> toJson() => {'name': name, 'price': price};
  factory ExtraItem.fromJson(Map<String, dynamic> j) =>
      ExtraItem((j['name'] as String?) ?? '', (j['price'] as num).toDouble());
}

/// One price section (e.g. "Section 1"): its own prices, picked on the scan screen.
class PriceSection {
  final int id;
  final String name;
  final double price; // default (Car) price
  final Map<String, double> typePrices; // other vehicle types (empty = default)
  final int minutes; // hourly: the length one price covers
  final Map<String, double>
  nightRates; // overnight ₱ per hour, per vehicle type
  const PriceSection({
    required this.id,
    required this.name,
    this.price = 0,
    this.typePrices = const {},
    this.minutes = 60,
    this.nightRates = const {},
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'price': price,
    'typePrices': typePrices,
    'minutes': minutes,
    'nightRates': nightRates,
  };

  factory PriceSection.fromJson(Map<String, dynamic> j) => PriceSection(
    id: j['id'] as int,
    name: (j['name'] as String?) ?? '',
    price: ((j['price'] as num?) ?? 0).toDouble(),
    typePrices: {
      for (final e in ((j['typePrices'] as Map?) ?? {}).entries)
        e.key as String: (e.value as num).toDouble(),
    },
    minutes: (j['minutes'] as int?) ?? 60,
    nightRates: {
      for (final e in ((j['nightRates'] as Map?) ?? {}).entries)
        e.key as String: (e.value as num).toDouble(),
    },
  );
}

class SubPlan {
  final String name; // optional
  final int n; // length, counted in [unit]s
  final String unit; // 'day' or 'month'
  final Map<String, double> prices; // vehicle type -> ₱ (missing = not offered)
  const SubPlan({
    required this.name,
    required this.n,
    this.unit = 'month',
    this.prices = const {},
  });

  String get length => '$n $unit${n == 1 ? '' : 's'}';
  String get label => name.isNotEmpty ? name : length;
  int get approxDays => unit == 'day' ? n : n * 30;

  Map<String, dynamic> toJson() => {
    'name': name,
    'n': n,
    'unit': unit,
    'prices': prices,
  };

  factory SubPlan.fromJson(Map<String, dynamic> j) => SubPlan(
    name: (j['name'] as String?) ?? '',
    n: (j['n'] ?? j['months']) as int,
    unit: (j['unit'] as String?) ?? 'month',
    prices: {
      for (final e in ((j['prices'] as Map?) ?? {}).entries)
        e.key as String: (e.value as num).toDouble(),
    },
  );
}

class Profile {
  // With no options, keep the 1.x profile behaviour.
  final Map<String, dynamic> options;
  bool on(String key) => options[key] == true;
  int number(String key, [int fallback = 0]) =>
      int.tryParse('${options[key]}') ?? fallback;
  String setting(String key, [String fallback = '']) =>
      options[key]?.toString() ?? fallback;
  bool get simple => on('simple');
  bool get canPay =>
      !simple && (!isJoin || (!on('scanOnly') && !on('noPrices')));
  bool get canRemove => !isJoin || !on('noDelete');
  bool get canBrowse => !isJoin || !on('noHistory');
  bool get showPrices => !simple && (!isJoin || !on('noPrices'));
  bool get usesCheckout =>
      !isJoin && !simple && (on('checkout') || on('receipts') || on('shift'));
  bool get hasTools =>
      !isJoin &&
      (on('parking') ||
          on('reports') ||
          on('audit') ||
          on('photo') ||
          usesCheckout ||
          on('reminders'));

  final int slot; // 1..4 (0 = Join device default)
  final String name;
  final PayMode mode;
  final int n; // hours (hours mode) or days (subscription)
  final double price; // default price per payment, 0 = not tracked
  final Map<String, double> typePrices; // per vehicle type, overrides default
  final bool scanTime, paidTime, color;
  final bool revenue, pctAfterFixed;
  final bool notesOn, dayExp; // notes / custom daily expenses in All data
  final List<String> exempt;
  final Map<String, String> watch; // plate -> reason
  final bool haptic;
  final bool customPay;
  final bool advance;
  final bool subscription;
  final List<SubPlan> subPlans;
  final bool extraPay;
  final bool sectionPricing; // several price sections (tabs on the scan screen)
  final List<PriceSection> sections;
  final List<ExtraItem> extras;
  final List<Expense> expenses;
  final int keepMonths; // months of data kept
  final bool multiRate; // hourly: ladder of rates instead of one repeating rate
  final List<RateTier> rates; // hourly rates (first = the single rate)
  final Map<String, List<RateTier>> typeRates; // own rates per vehicle type
  final String camRes; // camera resolution: low, medium, high
  final bool pdfLogo; // logo on the PDF export
  final bool overnight;
  final int nightStart, nightEnd; // minutes after midnight
  final Map<String, double> nightRates; // ₱ per started hour, per vehicle type
  final Map<String, String> typeNames; // custom labels, profile form only

  const Profile({
    this.options = const {},
    required this.slot,
    required this.name,
    this.mode = PayMode.day,
    this.n = 1,
    this.price = 0,
    this.typePrices = const {},
    this.scanTime = true,
    this.paidTime = true,
    this.color = false,
    this.revenue = false,
    this.notesOn = true,
    this.dayExp = true,
    this.pctAfterFixed = false,
    this.expenses = const [],
    this.exempt = const [],
    this.watch = const {},
    this.haptic = true,
    this.customPay = false,
    this.advance = false,
    this.subscription = false,
    this.subPlans = const [],
    this.extraPay = false,
    this.sectionPricing = false,
    this.sections = const [],
    this.extras = const [],
    this.keepMonths = 1,
    this.multiRate = false,
    this.rates = const [],
    this.typeRates = const {},
    this.camRes = 'medium',
    this.pdfLogo = true,
    this.overnight = false,
    this.nightStart = 1320, // 10:00 PM
    this.nightEnd = 300, // 5:00 AM
    this.nightRates = const {},
    this.typeNames = const {},
  });

  factory Profile.join() =>
      const Profile(slot: 0, name: 'Join', scanTime: false, paidTime: false);

  String get dbName => 'parking_$slot.db';
  bool get isJoin => slot == 0;

  double priceFor(String vtype) => typePrices[vtype] ?? price;

  bool isExempt(String plate) {
    final n = DateTime.now();
    final today =
        '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
    for (final e in exempt) {
      final p = e.split('|');
      if ((p.length < 2 || p[1].compareTo(today) >= 0) &&
          lookalikes(plate).contains(p[0])) {
        return true;
      }
    }
    return false;
  }

  String? watchNote(String plate) {
    for (final a in lookalikes(plate)) {
      final n = watch[a];
      if (n != null) return n;
    }
    return null;
  }

  bool get hasPrice =>
      (sectionPricing &&
          sections.any(
            (s) => s.price > 0 || s.typePrices.values.any((p) => p > 0),
          )) ||
      price > 0 ||
      typePrices.values.any((p) => p > 0) ||
      (mode == PayMode.hours &&
          (rates.any((r) => r.price > 0) ||
              typeRates.values.any((l) => l.any((r) => r.price > 0))));

  /// This profile with the prices of section [id] (itself if none applies).
  Profile forSection(int id) {
    if (!sectionPricing || id == 0) return this;
    final s = sections.where((x) => x.id == id).firstOrNull;
    if (s == null) return this;
    final hourly = mode == PayMode.hours;
    return Profile.fromJson({
      ...toJson(),
      'price': hourly ? 0.0 : s.price,
      'typePrices': hourly ? <String, double>{} : s.typePrices,
      'multiRate': false,
      'nightRates': s.nightRates,
      'rates': [
        if (hourly && s.price > 0) RateTier(s.minutes, s.price).toJson(),
      ],
      'typeRates': {
        if (hourly)
          for (final e in s.typePrices.entries)
            if (e.value > 0) e.key: [RateTier(s.minutes, e.value).toJson()],
      },
    });
  }

  /// Hourly fee for [mins] parked. Single rate: every started block is charged.
  /// Multiple rates: first rate that covers the time; past the last one, the
  /// last rate repeats for every extra block of its length.
  double feeFor(String vtype, int mins) {
    if (mins < 1) mins = 1;
    final own = typeRates[vtype];
    final base = (own != null && own.isNotEmpty) ? own : rates;
    if (base.isEmpty) return priceFor(vtype) * (mins / (n * 60)).ceil();
    final l = multiRate
        ? ([...base]..sort((a, b) => a.minutes.compareTo(b.minutes)))
        : [base.first];
    for (final r in l) {
      if (mins <= r.minutes) return r.price;
    }
    final last = l.last;
    return last.price +
        ((mins - last.minutes) / last.minutes).ceil() * last.price;
  }

  /// Hourly fee for a stay from [inMs] to [outMs]. Time inside the night window
  /// is charged per started hour at the overnight rate; the rest uses the
  /// normal rates.
  double feeBetween(String vtype, int inMs, int outMs) {
    final grace = number('grace');
    if (grace > 0 && outMs - inMs <= grace * 60000) return 0;
    final fee = _uncapped(vtype, inMs, outMs);
    final limit = number('cap');
    final days = ((outMs - inMs) / 86400000).ceil().clamp(1, 100000);
    return limit > 0 && fee > limit * days ? (limit * days).toDouble() : fee;
  }

  double _uncapped(String vtype, int inMs, int outMs) {
    final mins = ((outMs - inMs) / 60000).ceil().clamp(1, 1 << 30).toInt();
    final rate = nightRates[vtype] ?? 0;
    if (!overnight || rate <= 0 || nightStart == nightEnd) {
      return feeFor(vtype, mins);
    }
    final a = DateTime.fromMillisecondsSinceEpoch(inMs);
    var night = 0; // ms inside the window
    for (var i = -1; i <= (outMs - inMs) ~/ 86400000 + 1; i++) {
      final d0 = DateTime(a.year, a.month, a.day + i);
      final s = d0.add(Duration(minutes: nightStart)).millisecondsSinceEpoch;
      final e = d0
          .add(
            Duration(minutes: nightEnd + (nightEnd <= nightStart ? 1440 : 0)),
          )
          .millisecondsSinceEpoch;
      final lo = s > inMs ? s : inMs;
      final hi = e < outMs ? e : outMs;
      if (hi > lo) night += hi - lo;
    }
    final nMin = (night / 60000).ceil();
    final dMin = mins - nMin;
    final day = dMin > 0 ? feeFor(vtype, dMin) : 0.0;
    return day + (nMin / 60).ceil() * rate;
  }

  String get modeLabel => switch (mode) {
    PayMode.day => 'Per day',
    PayMode.hours => 'By time (in / out)',
  };

  String get fieldsLabel {
    final f = [
      if (scanTime) 'scan time',
      if (paidTime) 'paid time',
      if (color) 'color',
    ];
    return f.isEmpty ? 'plate only' : f.join(', ');
  }

  Map<String, dynamic> toJson() => {
    'options': options,
    'slot': slot,
    'name': name,
    'mode': mode.name,
    'n': n,
    'price': price,
    'typePrices': typePrices,
    'scanTime': scanTime,
    'paidTime': paidTime,
    'color': color,
    'revenue': revenue,
    'notesOn': notesOn,
    'dayExp': dayExp,
    'pctAfterFixed': pctAfterFixed,
    'exempt': exempt,
    'watch': watch,
    'haptic': haptic,
    'customPay': customPay,
    'advance': advance,
    'subscription': subscription,
    'subPlans': subPlans.map((s) => s.toJson()).toList(),
    'extraPay': extraPay,
    'sectionPricing': sectionPricing,
    'sections': sections.map((s) => s.toJson()).toList(),
    'extras': extras.map((e) => e.toJson()).toList(),
    'keepMonths': keepMonths,
    'camRes': camRes,
    'pdfLogo': pdfLogo,
    'overnight': overnight,
    'nightStart': nightStart,
    'nightEnd': nightEnd,
    'nightRates': nightRates,
    'typeNames': typeNames,
    'multiRate': multiRate,
    'rates': rates.map((r) => r.toJson()).toList(),
    'typeRates': {
      for (final e in typeRates.entries)
        e.key: e.value.map((r) => r.toJson()).toList(),
    },
    'expenses': expenses.map((e) => e.toJson()).toList(),
  };

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
    options: Map<String, dynamic>.from((j['options'] as Map?) ?? const {}),
    slot: j['slot'] as int,
    name: j['name'] as String,
    mode: PayMode.values.firstWhere(
      (m) => m.name == j['mode'],
      orElse: () => PayMode.day,
    ),
    n: j['n'] as int,
    price: (j['price'] as num).toDouble(),
    typePrices: {
      for (final e in ((j['typePrices'] as Map?) ?? {}).entries)
        e.key as String: (e.value as num).toDouble(),
    },
    scanTime: (j['scanTime'] as bool) || j['mode'] == 'hours',
    paidTime: j['paidTime'] as bool,
    color: j['color'] as bool,
    revenue: (j['revenue'] as bool?) ?? false,
    notesOn: (j['notesOn'] as bool?) ?? true,
    dayExp: (j['dayExp'] as bool?) ?? true,
    pctAfterFixed: (j['pctAfterFixed'] as bool?) ?? false,
    exempt: [for (final e in ((j['exempt'] as List?) ?? [])) e as String],
    watch: {
      for (final e in ((j['watch'] as Map?) ?? {}).entries)
        e.key as String: e.value as String,
    },
    haptic: (j['haptic'] as bool?) ?? true,
    customPay: (j['customPay'] as bool?) ?? false,
    advance: (j['advance'] as bool?) ?? false,
    subscription: (j['subscription'] as bool?) ?? false,
    subPlans: [
      for (final e in ((j['subPlans'] as List?) ?? []))
        SubPlan.fromJson(e as Map<String, dynamic>),
    ],
    extraPay: (j['extraPay'] as bool?) ?? false,
    sectionPricing: (j['sectionPricing'] as bool?) ?? false,
    sections: [
      for (final e in ((j['sections'] as List?) ?? []))
        PriceSection.fromJson(e as Map<String, dynamic>),
    ],
    extras: [
      for (final e in ((j['extras'] as List?) ?? []))
        ExtraItem.fromJson(e as Map<String, dynamic>),
    ],
    keepMonths: (j['keepMonths'] as int?) ?? 1,
    camRes: (j['camRes'] as String?) ?? 'medium',
    pdfLogo: (j['pdfLogo'] as bool?) ?? true,
    overnight: (j['overnight'] as bool?) ?? false,
    nightStart: (j['nightStart'] as int?) ?? 1320,
    nightEnd: (j['nightEnd'] as int?) ?? 300,
    nightRates: {
      for (final e in ((j['nightRates'] as Map?) ?? {}).entries)
        e.key as String: (e.value as num).toDouble(),
    },
    typeNames: {
      for (final e in ((j['typeNames'] as Map?) ?? {}).entries)
        e.key as String: e.value as String,
    },
    multiRate: (j['multiRate'] as bool?) ?? false,
    rates: [
      for (final e in ((j['rates'] as List?) ?? []))
        RateTier.fromJson(e as Map<String, dynamic>),
    ],
    typeRates: {
      for (final t in ((j['typeRates'] as Map?) ?? {}).entries)
        t.key as String: [
          for (final e in (t.value as List))
            RateTier.fromJson(e as Map<String, dynamic>),
        ],
    },
    expenses: [
      for (final e in ((j['expenses'] as List?) ?? []))
        Expense.fromJson(e as Map<String, dynamic>),
    ],
  );
}

class ProfileStore {
  static String _k(int slot) => 'profile_$slot';

  static Future<Profile?> load(int slot) async {
    final s = (await SharedPreferences.getInstance()).getString(_k(slot));
    if (s == null) return null;
    return Profile.fromJson(jsonDecode(s) as Map<String, dynamic>);
  }

  static Future<void> save(Profile p) async =>
      (await SharedPreferences.getInstance()).setString(
        _k(p.slot),
        jsonEncode(p.toJson()),
      );

  static Future<void> delete(int slot) async =>
      (await SharedPreferences.getInstance()).remove(_k(slot));
}
