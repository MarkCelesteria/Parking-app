import 'settings.dart' show tr;

import 'package:flutter/material.dart';

import 'db.dart';
import 'plate.dart';
import 'profile.dart';
import 'visit_info.dart';

/// Host-only: every known vehicle, with plate search. Tap one to set exempt,
/// watch list or advance payment.
class VehiclesPage extends StatefulWidget {
  const VehiclesPage({super.key});

  @override
  State<VehiclesPage> createState() => _VehiclesPageState();
}

class _VehiclesPageState extends State<VehiclesPage> {
  List<Map<String, Object?>> _rows = [];
  String _q = '';

  Profile get _p => AppDb.instance.profile;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await AppDb.instance.vehicleList(q: _q);
    if (mounted) setState(() => _rows = r);
  }

  String _two(int n) => n.toString().padLeft(2, '0');

  String _day(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

  /// Stored exempt entry of a plate: "PLATE" (permanent) or "PLATE|yyyy-MM-dd".
  String? _entry(String plate) {
    for (final e in _p.exempt) {
      if (e.split('|').first == plate) return e;
    }
    return null;
  }

  String _exemptText(String plate) {
    final e = _entry(plate);
    if (e == null) return tr('Not exempt', 'May singil');
    final parts = e.split('|');
    if (parts.length < 2) return 'Permanent';
    final gone = parts[1].compareTo(_day(DateTime.now())) < 0;
    return gone
        ? tr('Expired ${parts[1]}', 'Natapos ${parts[1]}')
        : tr('Until ${parts[1]}', 'Hanggang ${parts[1]}');
  }

  Widget _tag(String t, Color c) => Chip(
    label: Text(t, style: const TextStyle(fontSize: 11)),
    backgroundColor: c,
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
  );

  /// Saves new exempt / watch lists to the profile (used by scans right away).
  Future<void> _save({List<String>? ex, Map<String, String>? wt}) async {
    final p = _p;
    final np = Profile.fromJson({
      ...p.toJson(),
      'exempt': ex ?? p.exempt,
      'watch': wt ?? p.watch,
    });
    await ProfileStore.save(np);
    await AppDb.instance.use(np);
    if (mounted) setState(() {});
  }

  Future<void> _setExempt(String plate) async {
    final cur = _entry(plate);
    final r = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('Exempt · $plate'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, 'perm'),
            child: Text(tr('Permanent', 'Permanente')),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, 'until'),
            child: Text(tr('Until a date...', 'Hanggang petsa…')),
          ),
          if (cur != null)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, 'off'),
              child: Text(tr('Remove exemption', 'Alisin ang eksemsiyon')),
            ),
        ],
      ),
    );
    if (r == null || !mounted) return;
    final ex = _p.exempt.where((e) => e.split('|').first != plate).toList();
    if (r == 'perm') ex.add(plate);
    if (r == 'until') {
      final d = await showDatePicker(
        context: context,
        initialDate: DateTime.now().add(const Duration(days: 30)),
        firstDate: DateTime.now(),
        lastDate: DateTime(2100),
      );
      if (d == null) return;
      ex.add('$plate|${_day(d)}');
    }
    await _save(ex: ex);
  }

  Future<void> _setWatch(String plate) async {
    final c = TextEditingController(text: _p.watch[plate] ?? '');
    final r = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Watch · $plate'),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: InputDecoration(
            labelText: tr('Reason (optional)', 'Dahilan (opsyonal)'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: Text(tr('Cancel', 'Kanselahin')),
          ),
          if (_p.watch.containsKey(plate))
            TextButton(
              onPressed: () => Navigator.pop(d, '\u0000'),
              child: Text(tr('Remove', 'Alisin')),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(d, c.text.trim()),
            child: Text(tr('Save', 'I-save')),
          ),
        ],
      ),
    );
    if (r == null) return;
    final wt = {..._p.watch};
    if (r == '\u0000') {
      wt.remove(plate);
    } else {
      wt[plate] = r;
    }
    await _save(wt: wt);
  }

  Future<void> _advance(String plate, double bal) async {
    final c = TextEditingController();
    final r = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Advance · $plate'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Balance: ₱${bal.toStringAsFixed(0)}'),
            TextField(
              controller: c,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: tr('Amount to add ₱', 'Halagang idaragdag ₱'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: Text(tr('Cancel', 'Kanselahin')),
          ),
          if (bal > 0)
            TextButton(
              onPressed: () => Navigator.pop(d, -bal),
              child: Text(tr('Clear balance', 'Burahin ang balanse')),
            ),
          FilledButton(
            onPressed: () {
              final x = double.tryParse(c.text.trim());
              if (x != null && x > 0) Navigator.pop(d, x);
            },
            child: Text(tr('Add', 'Idagdag')),
          ),
        ],
      ),
    );
    if (r == null) return;
    await AppDb.instance.addAdvance(plate, r);
    await _load();
  }

  Future<void> _subscribe(String plate, String vt, int su) async {
    final opts = _p.subPlans.where((s) => s.prices.containsKey(vt)).toList();
    if (opts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No subscription for ${kVehicleTypes[vt] ?? vt} in the profile',
          ),
        ),
      );
      return;
    }
    final s = await showDialog<SubPlan>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text(
          '${su > 0 ? tr('Extend', 'Palawigin') : tr('Subscribe', 'Mag-subscribe')} · $plate',
        ),
        children: [
          for (final x in opts)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, x),
              child: Text('${x.label} · ₱${x.prices[vt]!.toStringAsFixed(0)}'),
            ),
        ],
      ),
    );
    if (s == null) return;
    await AppDb.instance.addSubscription(
      plate,
      s.n,
      s.unit,
      s.prices[vt]!,
      name: s.label,
    );
    await _load();
  }

  Future<void> _add() async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(tr('Add vehicle', 'Magdagdag ng sasakyan')),
        content: TextField(
          controller: c,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(labelText: tr('Plate', 'Plaka')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: Text(tr('Cancel', 'Kanselahin')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(tr('Add', 'Idagdag')),
          ),
        ],
      ),
    );
    final n = normalizePlate(c.text);
    if (ok != true || n.isEmpty) return;
    await AppDb.instance.ensureVehicle(matchPlate(n) ?? n);
    await _load();
  }

  Future<void> _open(Map<String, Object?> r) async {
    final plate = r['plate'] as String;
    final bal = (r['advance'] as num).toDouble();
    final su = _p.subscription ? await AppDb.instance.subUntil(plate) : 0;
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                plate,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.verified_user_outlined),
              title: Text(tr('Exempt', 'Libre')),
              subtitle: Text(_exemptText(plate)),
              onTap: () {
                Navigator.pop(c);
                _setExempt(plate);
              },
            ),
            ListTile(
              leading: const Icon(Icons.visibility_outlined),
              title: Text(tr('Watch list', 'Mga plaka na babantayan')),
              subtitle: Text(
                _p.watch.containsKey(plate)
                    ? (_p.watch[plate]!.isEmpty
                          ? tr('On the list', 'Nasa listahan')
                          : _p.watch[plate]!)
                    : tr('Not on the list', 'Wala sa listahan'),
              ),
              onTap: () {
                Navigator.pop(c);
                _setWatch(plate);
              },
            ),
            if (_p.subscription)
              ListTile(
                leading: const Icon(Icons.card_membership_outlined),
                title: Text(tr('Subscription', 'Suskripsiyon')),
                subtitle: Text(su > 0 ? 'Until ${ymd(su)}' : 'None'),
                onTap: () {
                  Navigator.pop(c);
                  _subscribe(plate, (r['vtype'] as String?) ?? 'car', su);
                },
              ),
            if (_p.advance)
              ListTile(
                leading: const Icon(Icons.savings_outlined),
                title: Text(tr('Advance payment', 'Paunang bayad')),
                subtitle: Text('Balance ₱${bal.toStringAsFixed(0)}'),
                onTap: () {
                  Navigator.pop(c);
                  _advance(plate, bal);
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tr('Vehicles (${_rows.length})', 'Mga sasakyan (${_rows.length})'),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: tr('Add vehicle', 'Magdagdag ng sasakyan'),
            onPressed: _add,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: TextField(
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(
                labelText: tr('Search plate', 'Hanapin ang plaka'),
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: (s) {
                _q = normalizePlate(s);
                _load();
              },
            ),
          ),
          Expanded(
            child: _rows.isEmpty
                ? Center(child: Text(tr('No vehicles', 'Walang sasakyan')))
                : ListView.builder(
                    itemCount: _rows.length,
                    itemBuilder: (_, i) {
                      final r = _rows[i];
                      final plate = r['plate'] as String;
                      final vt = (r['vtype'] as String?) ?? 'car';
                      final bal = (r['advance'] as num).toDouble();
                      final owed = r['owed_n'] as int;
                      final owedAmt = (r['owed_amt'] as num).toDouble();
                      final ls = r['last_scan'] as int;
                      final info = [
                        kVehicleTypes[vt] ?? 'Car',
                        if (ls > 0) 'last ${ymd(ls)}',
                        if (owed > 0)
                          'owes $owed${owedAmt > 0 ? ' · ₱${owedAmt.toStringAsFixed(0)}' : ''}',
                      ].join(' · ');
                      final su = (r['sub_until'] as int?) ?? 0;
                      final subName = r['sub_name'] as String?;
                      final tags = [
                        if (_p.subscription &&
                            su > DateTime.now().millisecondsSinceEpoch)
                          _tag(
                            'SUB${subName == null ? '' : ' · $subName'} · until ${ymd(su)}',
                            Colors.purple.shade100,
                          ),
                        if (_p.isExempt(plate))
                          _tag('EXEMPT', Colors.blue.shade100),
                        if (_p.watchNote(plate) != null)
                          _tag('WATCH', Colors.orange.shade100),
                        if (bal > 0)
                          _tag(
                            tr(
                              'Advance ₱${bal.toStringAsFixed(0)}',
                              'Pauna ₱${bal.toStringAsFixed(0)}',
                            ),
                            Colors.green.shade100,
                          ),
                      ];
                      return ListTile(
                        leading: Icon(
                          kVehicleIcons[vt] ?? Icons.directions_car,
                        ),
                        title: Text(plate),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(info),
                            if (tags.isNotEmpty)
                              Wrap(spacing: 4, children: tags),
                          ],
                        ),
                        onTap: () => _open(r),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
