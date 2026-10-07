import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'expense.dart';

enum PayMode { day, hours, subscription }

const kVehicleTypes = <String, String>{
  'car': 'Car',
  'motorcycle': 'Motorcycle',
  'tricycle': 'Tricycle',
  'truck': 'Truck',
};

class Profile {
  final int slot; // 1..4 (0 = Join device default)
  final String name;
  final PayMode mode;
  final int n; // hours (hours mode) or days (subscription)
  final double price; // default price per payment, 0 = not tracked
  final Map<String, double> typePrices; // per vehicle type, overrides default
  final bool scanTime, paidTime, color;
  final bool revenue, pctAfterFixed;
  final List<Expense> expenses;

  const Profile({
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
    this.pctAfterFixed = false,
    this.expenses = const [],
  });

  factory Profile.join() => const Profile(
      slot: 0, name: 'Join', scanTime: false, paidTime: false);

  String get dbName => 'parking_$slot.db';

  double priceFor(String vtype) => typePrices[vtype] ?? price;

  bool get hasPrice => price > 0 || typePrices.values.any((p) => p > 0);

  String get modeLabel => switch (mode) {
        PayMode.day => 'Per day',
        PayMode.hours => 'Per $n hour${n == 1 ? '' : 's'}',
        PayMode.subscription => 'Subscription $n day${n == 1 ? '' : 's'}',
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
        'pctAfterFixed': pctAfterFixed,
        'expenses': expenses.map((e) => e.toJson()).toList(),
      };

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
        slot: j['slot'] as int,
        name: j['name'] as String,
        mode: PayMode.values.firstWhere((m) => m.name == j['mode'],
            orElse: () => PayMode.day),
        n: j['n'] as int,
        price: (j['price'] as num).toDouble(),
        typePrices: {
          for (final e in ((j['typePrices'] as Map?) ?? {}).entries)
            e.key as String: (e.value as num).toDouble(),
        },
        scanTime: j['scanTime'] as bool,
        paidTime: j['paidTime'] as bool,
        color: j['color'] as bool,
        revenue: (j['revenue'] as bool?) ?? false,
        pctAfterFixed: (j['pctAfterFixed'] as bool?) ?? false,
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
      (await SharedPreferences.getInstance())
          .setString(_k(p.slot), jsonEncode(p.toJson()));

  static Future<void> delete(int slot) async =>
      (await SharedPreferences.getInstance()).remove(_k(slot));
}