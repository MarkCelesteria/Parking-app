import 'settings.dart' show tr;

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

/// Fee to charge right now for [v] (hourly: by time parked, else the price).
double dueNow(Profile p, Visit v) {
  final q = p.forSection(v.section);
  return p.mode == PayMode.hours
      ? q.feeBetween(v.vtype, v.scanAt, DateTime.now().millisecondsSinceEpoch)
      : q.priceFor(v.vtype);
}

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
  parts.add(switch (v.vtype) {
    'motorcycle' => tr('Motorcycle', 'Motor'),
    'tricycle' => tr('Tricycle', 'Traysikel'),
    'truck' => tr('Truck', 'Trak'),
    _ => tr('Car', 'Kotse'),
  });
  if (p.simple) {
    if (p.scanTime) parts.add(hm(v.scanAt));
    return parts.join(' · ');
  }
  if (p.isExempt(v.plate)) parts.add(tr('exempt', 'libre'));
  if (p.scanTime) parts.add('${tr("in", "pasok")} ${hm(v.scanAt)}');
  if (p.mode == PayMode.hours) {
    if (v.paidAt != null) {
      parts.add('${tr("out", "labas")} ${hm(v.paidAt!)}');
      parts.add(
        minText(
          ((v.paidAt! - v.scanAt) / 60000).ceil().clamp(1, 1 << 30).toInt(),
        ),
      );
    }
  } else if (p.paidTime && v.paidAt != null) {
    parts.add('${tr("paid", "bayad")} ${hm(v.paidAt!)}');
  }
  if (v.paid && p.subscription && v.paidAt == null && !p.isExempt(v.plate)) {
    parts.add(
      v.subName == null
          ? 'subscribed until ${ymd(v.paidUntil)}'
          : 'subscribed to ${v.subName} until ${ymd(v.paidUntil)}',
    );
  }
  if (!v.paid && v.paidAt != null && p.mode != PayMode.day) {
    parts.add(tr('expired', 'tapos na'));
  }
  if (p.showPrices && p.hasPrice && v.amount > 0)
    parts.add('₱${v.amount.toStringAsFixed(0)}');
  return parts.join(' · ');
}

String payLabel(Profile p, Visit v) {
  final pv = dueNow(p, v);
  final price = pv > 0 ? ' · ₱${pv.toStringAsFixed(0)}' : '';
  return switch (p.mode) {
    PayMode.day => tr('Mark paid$price', 'Bayad na$price'),
    PayMode.hours => tr('Out$price', 'Labas$price'),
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
            Icon(
              kVehicleIcons[type] ?? Icons.directions_car,
              size: 28,
              color: selected
                  ? c
                  : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

String _peso(double x) => '₱${x.toStringAsFixed(0)}';

/// Tappable "Unpaid +x" note; opens the list of earlier unpaid days.
class UnpaidBadge extends StatelessWidget {
  final Visit visit;
  final Profile profile;
  final void Function(Visit)? onChanged;
  const UnpaidBadge({
    super.key,
    required this.visit,
    required this.profile,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final n = visit.owed;
    if (n <= 0) return const SizedBox.shrink();
    final unit = profile.mode == PayMode.day
        ? (n == 1 ? 'day' : 'days')
        : (n == 1 ? 'visit' : 'visits');
    final money = visit.owedAmt > 0 ? ' · ${_peso(visit.owedAmt)}' : '';
    return InkWell(
      onTap: onChanged == null
          ? null
          : () => showDialog(
              context: context,
              builder: (_) => UnpaidDialog(visit: visit, onChanged: onChanged!),
            ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          'Unpaid +$n $unit$money',
          style: TextStyle(
            color: Colors.red.shade900,
            fontWeight: FontWeight.bold,
            fontSize: 13,
            decoration: TextDecoration.underline,
          ),
        ),
      ),
    );
  }
}

class UnpaidDialog extends StatefulWidget {
  final Visit visit;
  final void Function(Visit) onChanged;
  const UnpaidDialog({super.key, required this.visit, required this.onChanged});

  @override
  State<UnpaidDialog> createState() => _UnpaidDialogState();
}

class _UnpaidDialogState extends State<UnpaidDialog> {
  late Visit _v = widget.visit;
  List<Visit> _rows = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await AppDb.instance.unpaidEarlier(_v);
    if (mounted) setState(() => _rows = r);
  }

  Future<void> _payOne(Visit row) async {
    final nv = await AppDb.instance.payOne(_v, row.id);
    widget.onChanged(nv);
    if (nv.owed <= 0) {
      if (mounted) Navigator.pop(context);
      return;
    }
    _v = nv;
    await _load();
  }

  Future<void> _payAll() async {
    final nv = await AppDb.instance.payDebts(_v);
    widget.onChanged(nv);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    const rowH = 48.0;
    final listed = _rows.fold<double>(0, (a, r) => a + r.due);
    final hidden = _v.owed - _rows.length;
    final hiddenMoney = _v.owedAmt - listed;
    return AlertDialog(
      title: Text('Unpaid · ${_v.plate}'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: rowH * 5),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final r in _rows)
                    SizedBox(
                      height: rowH,
                      child: Row(
                        children: [
                          Expanded(child: Text(r.day)),
                          if (r.due > 0) Text(_peso(r.due)),
                          TextButton(
                            onPressed: () => _payOne(r),
                            child: Text(tr('Mark paid', 'Markahang bayad')),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (hidden > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '+$hidden older (records already deleted)${hiddenMoney > 0 ? ' · ${_peso(hiddenMoney)}' : ''}',
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Close', 'Isara')),
        ),
        FilledButton(
          onPressed: _payAll,
          child: Text(
            _v.owedAmt > 0 ? 'Pay all · ${_peso(_v.owedAmt)}' : 'Pay all',
          ),
        ),
      ],
    );
  }
}
