import 'settings.dart' show tr;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'profile.dart';

/// Create the subscriptions a Host can give to vehicles: length in days or
/// months, and a price per vehicle type (empty price = not offered).
/// Edits the given list in place; the profile form saves it.
class SubscriptionPage extends StatefulWidget {
  final List<SubPlan> plans;
  const SubscriptionPage({super.key, required this.plans});

  @override
  State<SubscriptionPage> createState() => _SubscriptionPageState();
}

class _SubscriptionPageState extends State<SubscriptionPage> {
  List<SubPlan> get _l => widget.plans;

  String _peso(double x) => '₱${x == x.truncateToDouble() ? x.toInt() : x}';

  String _info(SubPlan s) {
    final p = [
      for (final e in kVehicleTypes.entries)
        if (s.prices.containsKey(e.key))
          '${e.value} ${_peso(s.prices[e.key]!)}',
    ];
    return '${s.length} · ${p.join(' · ')}';
  }

  Future<void> _edit(int? i) async {
    final cur = i == null ? null : _l[i];
    final name = TextEditingController(text: cur?.name ?? '');
    final len = TextEditingController(text: cur == null ? '' : '${cur.n}');
    var unit = cur?.unit ?? 'month';
    final price = {
      for (final k in kVehicleTypes.keys)
        k: TextEditingController(
          text: () {
            final v = cur?.prices[k];
            if (v == null) return '';
            return v == v.truncateToDouble()
                ? v.toInt().toString()
                : v.toString();
          }(),
        ),
    };
    final r = await showDialog<SubPlan>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(cur == null ? 'New subscription' : 'Edit subscription'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: InputDecoration(
                    labelText: tr('Name (optional)', 'Pangalan (opsyonal)'),
                  ),
                ),
                TextField(
                  controller: len,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(labelText: tr('Length', 'Tagal')),
                ),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: 'day',
                      label: Text(tr('Days', 'Araw')),
                    ),
                    ButtonSegment(
                      value: 'month',
                      label: Text(tr('Months', 'Buwan')),
                    ),
                  ],
                  selected: {unit},
                  onSelectionChanged: (s) => setD(() => unit = s.first),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    tr(
                      'Price per vehicle type (empty = not offered)',
                      'Presyo kada uri ng sasakyan (blangko kung wala)',
                    ),
                  ),
                ),
                for (final e in kVehicleTypes.entries)
                  TextField(
                    controller: price[e.key],
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(labelText: '${e.value} ₱'),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: Text(tr('Cancel', 'Kanselahin')),
            ),
            FilledButton(
              onPressed: () {
                final m = int.tryParse(len.text.trim()) ?? 0;
                final pr = {
                  for (final e in price.entries)
                    if (double.tryParse(e.value.text.trim()) != null)
                      e.key: double.parse(e.value.text.trim()),
                };
                if (m < 1 || m > (unit == 'day' ? 3650 : 120) || pr.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        tr(
                          'Enter the length and at least one price',
                          'Ilagay ang tagal at kahit isang presyo',
                        ),
                      ),
                    ),
                  );
                  return;
                }
                Navigator.pop(
                  d,
                  SubPlan(name: name.text.trim(), n: m, unit: unit, prices: pr),
                );
              },
              child: Text(tr('Save', 'I-save')),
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
      _l.sort((a, b) => a.approxDays.compareTo(b.approxDays));
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Subscriptions', 'Mga suskripsiyon')),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: tr('Add', 'Idagdag'),
            onPressed: () => _edit(null),
          ),
        ],
      ),
      body: _l.isEmpty
          ? Center(
              child: Text(
                tr(
                  'No subscriptions yet. Tap + to add one.',
                  'Wala pang suskripsiyon. Pindutin ang + para magdagdag.',
                ),
              ),
            )
          : ListView(
              children: [
                for (var i = 0; i < _l.length; i++)
                  ListTile(
                    leading: const Icon(Icons.card_membership_outlined),
                    title: Text(_l[i].label),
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
