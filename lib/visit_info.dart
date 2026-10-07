import 'package:flutter/material.dart';

import 'db.dart';
import 'profile.dart';

const kVehicleColors = <String, Color>{
  'white': Color(0xFFFFFFFF),
  'black': Color(0xFF212121),
  'gray': Color(0xFF9E9E9E),
  'red': Color(0xFFE53935),
  'blue': Color(0xFF1E88E5),
  'green': Color(0xFF43A047),
  'yellow': Color(0xFFFDD835),
  'brown': Color(0xFF795548),
};

String _two(int n) => n.toString().padLeft(2, '0');

String hm(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${_two(t.hour)}:${_two(t.minute)}';
}

String ymd(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${t.year}-${_two(t.month)}-${_two(t.day)}';
}

/// One-line details of a visit, based on what the profile records.
String visitInfo(Visit v, Profile p) {
  final parts = <String>[];
  parts.add(kVehicleTypes[v.vtype] ?? 'Car');
  if (p.isExempt(v.plate)) parts.add('exempt');
  if (p.scanTime) parts.add('in ${hm(v.scanAt)}');
  if (p.paidTime && v.paidAt != null) parts.add('paid ${hm(v.paidAt!)}');
  if (v.paid && p.mode == PayMode.hours) parts.add('until ${hm(v.paidUntil)}');
  if (v.paid && p.mode == PayMode.subscription) {
    parts.add('valid to ${ymd(v.paidUntil)}');
  }
  if (!v.paid && v.paidAt != null && p.mode != PayMode.day) {
    parts.add('expired');
  }
  if (p.hasPrice && v.amount > 0) parts.add('₱${v.amount.toStringAsFixed(0)}');
  return parts.join(' · ');
}

String payLabel(Profile p, String vtype) {
  final pv = p.priceFor(vtype);
  final price = pv > 0 ? ' · ₱${pv.toStringAsFixed(0)}' : '';
  return switch (p.mode) {
    PayMode.day => 'Mark paid$price',
    PayMode.hours => 'Pay ${p.n}h$price',
    PayMode.subscription => 'Subscribe ${p.n}d$price',
  };
}

Widget colorDot(String? key, {double size = 16}) => kVehicleColors[key] == null
    ? Icon(Icons.block, size: size + 4, color: Colors.black38)
    : _dot(key, size);

Widget _dot(String? key, double size) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: kVehicleColors[key] ?? Colors.transparent,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.black26),
      ),
    );

const kVehicleIcons = <String, IconData>{
  'car': Icons.directions_car,
  'motorcycle': Icons.two_wheeler,
  'tricycle': Icons.electric_rickshaw,
  'truck': Icons.local_shipping,
};

/// Dot on top, icon below. Whole thing is tappable, no visible button.
class VehicleIcon extends StatelessWidget {
  final String type;
  final bool selected;
  final void Function(bool) onSelected;
  const VehicleIcon({
    super.key,
    required this.type,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.primary;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onSelected(true),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? c : Colors.transparent,
                border: Border.all(color: selected ? c : Colors.black38),
              ),
            ),
            const SizedBox(height: 6),
            Icon(kVehicleIcons[type] ?? Icons.directions_car,
                size: 28, color: selected ? c : Colors.black45),
          ],
        ),
      ),
    );
  }
}

/// Small "Unpaid +x" note for earlier unpaid visits of the same plate.
class UnpaidBadge extends StatelessWidget {
  final Visit visit;
  final Profile profile;
  const UnpaidBadge({super.key, required this.visit, required this.profile});

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Visit>>(
        future: AppDb.instance.unpaidBefore(visit),
        builder: (_, s) {
          final l = s.data;
          if (l == null || l.isEmpty) return const SizedBox.shrink();
          final total =
              l.fold<double>(0, (a, v) => a + profile.priceFor(v.vtype));
          final n = l.length;
          final unit = profile.mode == PayMode.day
              ? (n == 1 ? 'day' : 'days')
              : (n == 1 ? 'visit' : 'visits');
          final money = total > 0 ? ' · ₱${total.toStringAsFixed(0)}' : '';
          return Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Unpaid +$n $unit$money',
              style: TextStyle(
                  color: Colors.red.shade900,
                  fontWeight: FontWeight.bold,
                  fontSize: 13),
            ),
          );
        },
      );
}