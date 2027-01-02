import 'settings.dart' show tr;

import 'package:flutter/material.dart';

import 'plate.dart';
import 'slim_switch.dart';

/// Exempt plates (never charged, permanent or until a date) or watch plates
/// (red warning with an optional reason). Edits the given list / map in
/// place; the profile form saves it.
class PlatesPage extends StatefulWidget {
  final List<String>? exempt; // "PLATE" or "PLATE|yyyy-MM-dd"
  final Map<String, String>? watch; // plate -> reason
  const PlatesPage.exempt({super.key, required List<String> list})
    : exempt = list,
      watch = null;
  const PlatesPage.watch({super.key, required Map<String, String> map})
    : watch = map,
      exempt = null;

  @override
  State<PlatesPage> createState() => _PlatesPageState();
}

class _PlatesPageState extends State<PlatesPage> {
  bool get _watch => widget.watch != null;

  String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _add() async {
    final pc = TextEditingController();
    final nc = TextEditingController();
    var perm = true;
    var until = DateTime.now().add(const Duration(days: 30));
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          _watch
              ? tr('Add watch plate', 'Magdagdag ng babantayang plaka')
              : tr('Add exempt plate', 'Magdagdag ng libreng plaka'),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: pc,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(labelText: tr('Plate', 'Plaka')),
            ),
            if (!_watch)
              StatefulBuilder(
                builder: (c2, set) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SlimSwitchTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('Permanent', 'Permanente')),
                      value: perm,
                      onChanged: (v) => set(() => perm = v),
                    ),
                    if (!perm)
                      TextButton.icon(
                        icon: const Icon(Icons.event),
                        label: Text('Until ${_fmt(until)}'),
                        onPressed: () async {
                          final d = await showDatePicker(
                            context: c2,
                            initialDate: until,
                            firstDate: DateTime.now(),
                            lastDate: DateTime(2100),
                          );
                          if (d != null) set(() => until = d);
                        },
                      ),
                  ],
                ),
              ),
            if (_watch)
              TextField(
                controller: nc,
                decoration: InputDecoration(
                  labelText: tr('Reason (optional)', 'Dahilan (opsyonal)'),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Cancel', 'Kanselahin')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Add', 'Idagdag')),
          ),
        ],
      ),
    );
    final plate = normalizePlate(pc.text);
    if (ok != true || plate.isEmpty) return;
    setState(() {
      if (_watch) {
        widget.watch![plate] = nc.text.trim();
      } else {
        final l = widget.exempt!;
        l.removeWhere((e) => e.split('|').first == plate);
        l.add(perm ? plate : '$plate|${_fmt(until)}');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ex = widget.exempt;
    final wt = widget.watch;
    final empty = _watch ? wt!.isEmpty : ex!.isEmpty;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _watch
              ? tr('Watch plates', 'Mga plaka na babantayan')
              : tr('Exempt plates', 'Mga libreng plaka'),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: tr('Add', 'Idagdag'),
            onPressed: _add,
          ),
        ],
      ),
      body: empty
          ? Center(
              child: Text(
                _watch
                    ? tr(
                        'No watch plates yet. Tap + to add one.',
                        'Wala pang plaka. Pindutin ang + para magdagdag.',
                      )
                    : tr(
                        'No exempt plates yet. Tap + to add one.',
                        'Wala pang libreng plaka. Pindutin ang + para magdagdag.',
                      ),
              ),
            )
          : ListView(
              children: [
                if (_watch)
                  for (final e in wt!.entries)
                    ListTile(
                      leading: const Icon(Icons.visibility_outlined),
                      title: Text(e.key),
                      subtitle: e.value.isEmpty ? null : Text(e.value),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => setState(() => wt.remove(e.key)),
                      ),
                    )
                else
                  for (final p in ex!)
                    ListTile(
                      leading: const Icon(Icons.verified_user_outlined),
                      title: Text(p.split('|').first),
                      subtitle: Text(
                        p.contains('|')
                            ? 'Until ${p.split('|')[1]}'
                            : 'Permanent',
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => setState(() => ex.remove(p)),
                      ),
                    ),
              ],
            ),
    );
  }
}
