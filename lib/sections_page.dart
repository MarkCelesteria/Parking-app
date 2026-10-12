import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'profile.dart';

/// Create the price sections (Section 1, Section 2...). Each has its own prices:
/// a default (Car) price and one per other vehicle type; hourly also has the
/// length one price covers. Edits the given list in place.
class SectionsPage extends StatefulWidget {
  final PayMode mode;
  final List<PriceSection> sections;
  const SectionsPage({super.key, required this.mode, required this.sections});

  @override
  State<SectionsPage> createState() => _SectionsPageState();
}

class _SectionsPageState extends State<SectionsPage> {
  List<PriceSection> get _l => widget.sections;
  bool get _hourly => widget.mode == PayMode.hours;

  String _n(double x) => x == x.truncateToDouble() ? x.toInt().toString() : x.toString();

  String _info(PriceSection s) {
    final p = <String>[
      if (s.price > 0) 'Car ₱${_n(s.price)}',
      for (final e in kVehicleTypes.entries)
        if (e.key != 'car' && s.typePrices.containsKey(e.key))
          '${e.value} ₱${_n(s.typePrices[e.key]!)}',
    ];
    final per = _hourly ? 'per ${minText(s.minutes)} · ' : '';
    return p.isEmpty ? 'No price yet' : '$per${p.join(' · ')}';
  }

  Future<void> _edit(int? i) async {
    final cur = i == null ? null : _l[i];
    final name = TextEditingController(text: cur?.name ?? 'Section ${_l.length + 1}');
    final m = cur?.minutes ?? 60;
    var unit = m % 60 == 0 ? 'hour' : 'min';
    final len = TextEditingController(text: '${m % 60 == 0 ? m ~/ 60 : m}');
    final price = TextEditingController(
        text: cur == null || cur.price == 0 ? '' : _n(cur.price));
    final tp = {
      for (final k in kVehicleTypes.keys)
        if (k != 'car')
          k: TextEditingController(
              text: cur?.typePrices[k] == null ? '' : _n(cur!.typePrices[k]!)),
    };
    final r = await showDialog<PriceSection>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(cur == null ? 'New section' : 'Edit section'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
                if (_hourly) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('Charge per'),
                      SizedBox(
                        width: 56,
                        child: TextField(
                          controller: len,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        ),
                      ),
                      SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: 'min', label: Text('Min')),
                          ButtonSegment(value: 'hour', label: Text('Hours')),
                        ],
                        selected: {unit},
                        onSelectionChanged: (s) => setD(() => unit = s.first),
                      ),
                    ],
                  ),
                ],
                TextField(
                  controller: price,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                      labelText: _hourly ? 'Default price per block ₱' : 'Default price ₱'),
                ),
                const SizedBox(height: 12),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Price per vehicle type (empty = default price)'),
                ),
                for (final e in kVehicleTypes.entries)
                  if (e.key != 'car')
                    TextField(
                      controller: tp[e.key],
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(labelText: '${e.value} ₱'),
                    ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final p = double.tryParse(price.text.trim()) ?? 0;
                final t = {
                  for (final e in tp.entries)
                    if ((double.tryParse(e.value.text.trim()) ?? 0) > 0)
                      e.key: double.parse(e.value.text.trim()),
                };
                final mins = (int.tryParse(len.text.trim()) ?? 0) *
                    (unit == 'hour' ? 60 : 1);
                if (name.text.trim().isEmpty ||
                    (p <= 0 && t.isEmpty) ||
                    (_hourly && mins < 1)) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Enter a name and at least one price')));
                  return;
                }
                final id = cur?.id ??
                    (_l.isEmpty ? 1 : _l.map((s) => s.id).reduce(math.max) + 1);
                Navigator.pop(
                    d,
                    PriceSection(
                        id: id,
                        name: name.text.trim(),
                        price: p,
                        typePrices: t,
                        minutes: _hourly ? mins : 60));
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (r == null) return;
    setState(() {
      if (i == null) {
        _l.add(r);
      } else {
        _l[i] = r;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sections'),
        actions: [
          IconButton(
              icon: const Icon(Icons.add),
              tooltip: 'Add',
              onPressed: () => _edit(null)),
        ],
      ),
      body: _l.isEmpty
          ? const Center(child: Text('No sections yet. Tap + to add one.'))
          : ListView(
              children: [
                for (var i = 0; i < _l.length; i++)
                  ListTile(
                    leading: const Icon(Icons.layers_outlined),
                    title: Text(_l[i].name),
                    subtitle: Text(_info(_l[i])),
                    onTap: () => _edit(i),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => setState(() => _l.removeAt(i)),
                    ),
                  ),
              ],
            ),
    );
  }
}