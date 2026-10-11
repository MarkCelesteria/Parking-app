import 'package:flutter/material.dart' hide LicensePage;
import 'package:flutter/services.dart';

import 'backup.dart';
import 'db.dart';
import 'license.dart';
import 'license_page.dart';
import 'mode.dart';
import 'expense.dart';
import 'plate.dart';
import 'expenses_page.dart';
import 'profile.dart';
import 'subscription_page.dart';

import 'dart:async';

class ProfilePage extends StatefulWidget {
  final void Function(BuildContext, Profile) onOpen;
  const ProfilePage({super.key, required this.onOpen});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _profiles = List<Profile?>.filled(99, null);
  DateTime? _lastBackup;

  /// Slots shown: at least 4, or up to the highest one in use.
  int get _shown {
    var m = 4;
    for (var i = 0; i < 99; i++) {
      if (_profiles[i] != null && i + 1 > m) m = i + 1;
    }
    if (m < 99 && !_profiles.take(m).contains(null)) m++;
    return m;
  }

  @override
  void initState() {
    super.initState();
    _load();
    _gate();
  }

  /// No valid license: go straight to the License screen, then continue here.
  Future<void> _gate() async {
    if (await LicenseService.valid() || !mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => LicensePage(
          onValid: (c) => Navigator.pushReplacement(
            c,
            MaterialPageRoute(
                builder: (_) => ProfilePage(onOpen: widget.onOpen)),
          ),
        ),
      ),
    );
  }

  Future<void> _load() async {
    for (var i = 0; i < 99; i++) {
      _profiles[i] = await ProfileStore.load(i + 1);
    }
    _lastBackup = await BackupService.last();
    if (mounted) setState(() {});
  }

  Future<void> _open(Profile p) async {
    await ModeStore.saveSlot(p.slot);
    await AppDb.instance.use(p);
    if (!mounted) return;
    if (await LicenseService.valid()) {
      if (mounted) widget.onOpen(context, p);
    } else if (mounted) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => LicensePage(onValid: (c) {
            Navigator.pop(c);
            if (mounted) widget.onOpen(context, p);
          }),
        ),
      );
    }
  }

  Future<void> _edit(int slot, Profile? cur) async {
    final p = await Navigator.push<Profile>(
      context,
      MaterialPageRoute(
          builder: (_) => ProfileFormPage(slot: slot, initial: cur)),
    );
    if (p == null) return;
    await ProfileStore.save(p);
    await _load();
  }

  void _say(String m) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(m)));

  Future<void> _backup() async {
    _say(await BackupService.backup());
    await _load();
  }

  /// Shown when there is data and no backup in the last 7 days.
  Widget _backupBanner() {
    final t = _lastBackup;
    final days = t == null ? null : DateTime.now().difference(t).inDays;
    if (days != null && days < 7) return const SizedBox.shrink();
    return Card(
      color: Colors.orange.shade100,
      child: ListTile(
        leading: const Icon(Icons.backup_outlined),
        title: Text(days == null
            ? 'No backup yet'
            : 'Last backup: $days days ago'),
        subtitle: const Text(
            'Save a backup so records survive a lost or reset phone.'),
        trailing:
            FilledButton(onPressed: _backup, child: const Text('Back up')),
      ),
    );
  }

  Future<void> _restore() async {
    final (f, err) = await BackupService.read();
    if (f == null) {
      if (err != null) _say(err);
      return;
    }
    if (!mounted) return;
    final d = f.at;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Restore backup?'),
        content: Text(
            'Backup of ${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} with: ${f.names.join(', ')}.\n\nThis replaces the current profiles and data in those slots.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Restore')),
        ],
      ),
    );
    if (ok != true) return;
    await BackupService.apply(f);
    await _load();
    _say('Restored ${f.slots.length} profile${f.slots.length == 1 ? '' : 's'}');
  }

  Future<void> _delete(Profile p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete "${p.name}"?'),
        content: const Text('This also erases all of its data.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          _CountdownDelete(onPressed: () => Navigator.pop(c, true)),
        ],
      ),
    );
    if (ok != true) return;
    await AppDb.instance.wipe(p.slot);
    await ProfileStore.delete(p.slot);
    await _load();
  }

  Widget _card(int slot, Profile? p) {
    if (p == null) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.add_circle_outline),
          title: Text('Profile $slot'),
          subtitle: const Text('Empty · tap to create'),
          onTap: () => _edit(slot, null),
        ),
      );
    }
    final price = p.price > 0 ? ' · ₱${p.price.toStringAsFixed(0)}' : '';
    return Card(
      child: ListTile(
        isThreeLine: true,
        titleAlignment: ListTileTitleAlignment.center,
        title: Text(p.name),
        subtitle: Text('${p.modeLabel}$price\n${p.fieldsLabel}'),
        onTap: () => _open(p),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
                icon: const Icon(Icons.edit), onPressed: () => _edit(slot, p)),
            IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _delete(p)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Host profiles'), actions: [
        IconButton(
            icon: const Icon(Icons.backup_outlined),
            tooltip: 'Backup',
            onPressed: _backup),
        IconButton(
            icon: const Icon(Icons.restore),
            tooltip: 'Restore',
            onPressed: _restore),
      ]),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_profiles.any((p) => p != null)) _backupBanner(),
          for (var i = 0; i < _shown; i++) _card(i + 1, _profiles[i]),
        ],
      ),
    );
  }
}

class ProfileFormPage extends StatefulWidget {
  final int slot;
  final Profile? initial;
  const ProfileFormPage({super.key, required this.slot, this.initial});

  @override
  State<ProfileFormPage> createState() => _ProfileFormPageState();
}

class _ProfileFormPageState extends State<ProfileFormPage> {
  late final _name =
      TextEditingController(text: widget.initial?.name ?? 'Profile ${widget.slot}');
  late final _n = TextEditingController(text: '${widget.initial?.n ?? 1}');
  late final _price = TextEditingController(text: _priceText());
  late final _tp = {
    for (final k in kVehicleTypes.keys)
      k: TextEditingController(text: () {
        final v = widget.initial?.typePrices[k];
        if (v == null) return '';
        return v == v.truncateToDouble() ? v.toInt().toString() : v.toString();
      }()),
  };
  late PayMode _mode = widget.initial?.mode ?? PayMode.day;
  late bool _scanTime = widget.initial?.scanTime ?? true;
  late bool _paidTime = widget.initial?.paidTime ?? true;
  late bool _color = widget.initial?.color ?? false;
  late bool _rev = widget.initial?.revenue ?? false;
  late bool _after = widget.initial?.pctAfterFixed ?? false;
  late List<Expense> _exp = [...?widget.initial?.expenses];
  late List<String> _ex = [...?widget.initial?.exempt];
  late Map<String, String> _wt = {...?widget.initial?.watch};
  late bool _hap = widget.initial?.haptic ?? true;
  late String _camRes = widget.initial?.camRes ?? 'medium';
  late bool _cp = widget.initial?.customPay ?? false;
  late bool _adv = widget.initial?.advance ?? false;
  late bool _sub = widget.initial?.subscription ?? false;
  late List<SubPlan> _plans = [...?widget.initial?.subPlans];

  Future<void> _openPlans() => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => SubscriptionPage(plans: _plans)),
      ).then((_) => setState(() {}));
  late bool _xp = widget.initial?.extraPay ?? false;
  late bool _multi = widget.initial?.multiRate ?? false;
  String _rt = 'car'; // vehicle type being edited
  late final Map<String, List<RateTier>> _trates = {
    for (final e in (widget.initial?.typeRates ?? {}).entries)
      e.key: [...e.value]
  };
  List<RateTier> get _rates =>
      _rt == 'car' ? _carRates : (_trates[_rt] ??= []);
  late List<RateTier> _carRates = () {
    final i = widget.initial;
    if (i == null) return <RateTier>[];
    if (i.rates.isNotEmpty) return [...i.rates];
    // old hourly profile: "price per N hours" becomes the first rate
    if (i.mode == PayMode.hours && i.price > 0) {
      return [RateTier(i.n * 60, i.price)];
    }
    return <RateTier>[];
  }();

  String _num(double v) =>
      v == v.truncateToDouble() ? v.toInt().toString() : v.toString();

  String _rateText(RateTier r) => _multi
      ? '₱${_num(r.price)} · up to ${minText(r.minutes)}'
      : '₱${_num(r.price)} per ${minText(r.minutes)}';

  Future<void> _editRate(int? i) async {
    final cur = i == null ? null : _rates[i];
    var unit = cur != null && cur.minutes % 60 == 0 ? 'hour' : 'min';
    final len = TextEditingController(
        text: cur == null ? '' : '${unit == 'hour' ? cur.minutes ~/ 60 : cur.minutes}');
    final price = TextEditingController(
        text: cur == null || cur.price == 0 ? '' : _num(cur.price));
    final r = await showDialog<RateTier>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text(cur == null ? 'Add rate' : 'Edit rate'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: len,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                      labelText: _multi ? 'Up to (length)' : 'Per (length)'),
                ),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'min', label: Text('Minutes')),
                    ButtonSegment(value: 'hour', label: Text('Hours')),
                  ],
                  selected: {unit},
                  onSelectionChanged: (s) => setD(() => unit = s.first),
                ),
                TextField(
                  controller: price,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Price ₱'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final m = (int.tryParse(len.text.trim()) ?? 0) *
                    (unit == 'hour' ? 60 : 1);
                final p = double.tryParse(price.text.trim()) ?? 0;
                if (m < 1 || m > 7 * 24 * 60 || p <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Enter the length and a price')));
                  return;
                }
                Navigator.pop(d, RateTier(m, p));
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
        _rates.add(r);
      } else {
        _rates[i] = r;
      }
      if (_multi) _rates.sort((a, b) => a.minutes.compareTo(b.minutes));
    });
  }
  int get _keepM => widget.initial?.keepMonths ?? 1;
  late final _keep = TextEditingController(
      text: '${_keepM % 12 == 0 ? _keepM ~/ 12 : _keepM}');
  late String _keepUnit = _keepM % 12 == 0 ? 'years' : 'months';

  String _priceText() {
    final p = widget.initial?.price ?? 0;
    if (p == 0) return '';
    return p == p.truncateToDouble() ? p.toInt().toString() : p.toString();
  }

  Future<void> _addPlate({required bool watch}) async {
    final pc = TextEditingController();
    final nc = TextEditingController();
    var perm = true;
    var until = DateTime.now().add(const Duration(days: 30));
    String fmt(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(watch ? 'Add watch plate' : 'Add exempt plate'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: pc,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(labelText: 'Plate'),
            ),
            if (!watch)
              StatefulBuilder(
                builder: (c2, set) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Permanent'),
                      value: perm,
                      onChanged: (v) => set(() => perm = v),
                    ),
                    if (!perm)
                      TextButton.icon(
                        icon: const Icon(Icons.event),
                        label: Text('Until ${fmt(until)}'),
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
            if (watch)
              TextField(
                controller: nc,
                decoration:
                    const InputDecoration(labelText: 'Reason (optional)'),
              ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Add')),
        ],
      ),
    );
    final plate = normalizePlate(pc.text);
    if (ok != true || plate.isEmpty) return;
    setState(() {
      if (watch) {
        _wt[plate] = nc.text.trim();
      } else {
        _ex.removeWhere((e) => e.split('|').first == plate);
        _ex.add(perm ? plate : '$plate|${fmt(until)}');
      }
    });
  }

  Future<void> _editExpense(int? i) async {
    final r = await showDialog<Expense>(
      context: context,
      builder: (_) => ExpenseDialog(initial: i == null ? null : _exp[i]),
    );
    if (r == null) return;
    setState(() {
      if (i == null) {
        _exp.add(r);
      } else {
        _exp[i] = r;
      }
    });
  }

  void _save() {
    final name = _name.text.trim();
    final n = int.tryParse(_n.text.trim()) ?? 0;
    final hourly = _mode == PayMode.hours;
    if (name.isEmpty || (_mode != PayMode.day && !hourly && n < 1)) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter a name and a valid number')));
      return;
    }
    Navigator.pop(
      context,
      Profile(
        slot: widget.slot,
        name: name,
        mode: _mode,
        n: _mode == PayMode.day || hourly ? 1 : n,
        price: hourly ? 0 : double.tryParse(_price.text.trim()) ?? 0,
        typePrices: hourly
            ? const {}
            : {
                for (final e in _tp.entries)
                  if (double.tryParse(e.value.text.trim()) != null)
                    e.key: double.parse(e.value.text.trim()),
              },
        multiRate: hourly && _multi,
        rates: hourly ? _carRates : const [],
        typeRates: hourly
            ? {
                for (final e in _trates.entries)
                  if (e.value.isNotEmpty) e.key: e.value
              }
            : const {},
        scanTime: hourly || _scanTime,
        paidTime: _paidTime,
        color: _color,
        revenue: _rev,
        pctAfterFixed: _after,
        expenses: _exp,
        exempt: _ex,
        watch: _wt,
        haptic: _hap,
        camRes: _camRes,
        customPay: _cp,
        advance: _adv,
        subscription: _sub,
        subPlans: _plans,
        extraPay: _xp,
        keepMonths: (int.tryParse(_keep.text.trim()) ?? 1).clamp(1, 999).toInt() *
            (_keepUnit == 'years' ? 12 : 1),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Profile ${widget.slot}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(
                labelText: 'Name', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          const Text('Payment mode'),
          const SizedBox(height: 8),
          SegmentedButton<PayMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: PayMode.day, label: Text('Per day')),
              ButtonSegment(value: PayMode.hours, label: Text('Hourly')),
            ],
            selected: {_mode},
            onSelectionChanged: (s) => setState(() => _mode = s.first),
          ),
          if (_mode == PayMode.hours) ...[
            const SizedBox(height: 8),
            const Text(
                'First scan = IN. Scan again to take OUT and get the price.'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final e in kVehicleTypes.entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: _rt == e.key,
                    onSelected: (_) => setState(() => _rt = e.key),
                  ),
              ],
            ),
            if (_rt != 'car')
              const Text('Empty = uses the Car rates',
                  style: TextStyle(fontSize: 12)),
            if (!_multi)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.schedule),
                title: Text(_rates.isEmpty
                    ? (_rt == 'car'
                        ? 'No rate yet (time only). Tap to set'
                        : 'Uses Car rates. Tap to set its own')
                    : _rateText(_rates.first)),
                subtitle: _rates.isEmpty
                    ? null
                    : const Text('Every started block is charged'),
                trailing: const Icon(Icons.edit),
                onTap: () => _editRate(_rates.isEmpty ? null : 0),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Multiple rates'),
              subtitle: const Text('e.g. ₱10 up to 30 min, ₱15 up to 1 hour...'),
              value: _multi,
              onChanged: (v) => setState(() {
                _multi = v;
                if (v) {
                  for (final l in [_carRates, ..._trates.values]) {
                    l.sort((a, b) => a.minutes.compareTo(b.minutes));
                  }
                }
              }),
            ),
            if (_multi) ...[
              for (var i = 0; i < _rates.length; i++)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.schedule),
                  title: Text(_rateText(_rates[i])),
                  onTap: () => _editRate(i),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => setState(() => _rates.removeAt(i)),
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.add),
                  label: const Text('Add rate'),
                  onPressed: () => _editRate(null),
                ),
              ),
              if (_rates.isNotEmpty)
                Text(
                    'After ${minText(_rates.last.minutes)}, ₱${_num(_rates.last.price)} is added for every extra ${minText(_rates.last.minutes)}.',
                    style: const TextStyle(fontSize: 12)),
            ],
          ] else ...[
            if (_mode != PayMode.day) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _n,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Days per subscription',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _price,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Default price per payment ₱ (optional)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          const SizedBox(height: 8),
          SwitchListTile(
            title: const Text('Record scan time'),
            subtitle: _mode == PayMode.hours
                ? const Text('Always on in hourly mode')
                : null,
            value: _mode == PayMode.hours || _scanTime,
            onChanged: _mode == PayMode.hours
                ? null
                : (v) => setState(() => _scanTime = v),
          ),
          SwitchListTile(
            title: Text(_mode == PayMode.hours
                ? 'Record out time'
                : 'Record payment time'),
            value: _paidTime,
            onChanged: (v) => setState(() => _paidTime = v),
          ),
          SwitchListTile(
            title: const Text('Vehicle color'),
            value: _color,
            onChanged: (v) => setState(() => _color = v),
          ),
          if (_mode != PayMode.hours) ...[
            const SizedBox(height: 16),
            const Text('Price per vehicle type (empty = default price)'),
            const SizedBox(height: 8),
            for (final e in kVehicleTypes.entries)
              if (e.key != 'car')
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextField(
                    controller: _tp[e.key],
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: '${e.value} ₱',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
            const Text('Car uses the default price.'),
          ],
          const SizedBox(height: 16),
          ExpansionTile(
            title: const Text('Advanced'),
            initiallyExpanded: _rev,
            children: [
              SwitchListTile(
                title: const Text('Subscription'),
                subtitle: const Text('Vehicles with a subscription don\'t pay'),
                value: _sub,
                onChanged: (v) {
                  setState(() => _sub = v);
                  if (v) _openPlans();
                },
              ),
              if (_sub)
                ListTile(
                  title: Text('Manage subscriptions (${_plans.length})'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openPlans,
                ),
              SwitchListTile(
                title: const Text('Advance payment'),
                subtitle: const Text('Scans use a vehicle\'s prepaid balance'),
                value: _adv,
                onChanged: (v) => setState(() => _adv = v),
              ),
              SwitchListTile(
                title: const Text('Custom price on payment'),
                subtitle:
                    const Text('Shows a "Custom ₱" button to set the amount'),
                value: _cp,
                onChanged: (v) => setState(() => _cp = v),
              ),
              SwitchListTile(
                title: const Text('Extra payment'),
                subtitle: const Text(
                    'Shows an "Extra ₱" button to add money, even if paid'),
                value: _xp,
                onChanged: (v) => setState(() => _xp = v),
              ),
              SwitchListTile(
                title: const Text('Vibrate on scan'),
                subtitle: const Text('1 buzz paid · 2 unpaid · 3 watch plate'),
                value: _hap,
                onChanged: (v) => setState(() => _hap = v),
              ),
              ListTile(
                title: const Text('Exempt plates (never charged)'),
                trailing: IconButton(
                  icon: const Icon(Icons.add),
                  onPressed: () => _addPlate(watch: false),
                ),
              ),
              for (final p in _ex)
                ListTile(
                  dense: true,
                  title: Text(p.split('|').first),
                  subtitle: Text(p.contains('|')
                      ? 'Until ${p.split('|')[1]}'
                      : 'Permanent'),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => setState(() => _ex.remove(p)),
                  ),
                ),
              ListTile(
                title: const Text('Watch plates (red warning)'),
                trailing: IconButton(
                  icon: const Icon(Icons.add),
                  onPressed: () => _addPlate(watch: true),
                ),
              ),
              for (final e in _wt.entries)
                ListTile(
                  dense: true,
                  title: Text(e.key),
                  subtitle: e.value.isEmpty ? null : Text(e.value),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => setState(() => _wt.remove(e.key)),
                  ),
                ),
              ListTile(
                title: const Text('Camera resolution'),
                subtitle: const Text('Lower is faster, higher reads small text better'),
                trailing: DropdownButton<String>(
                  value: _camRes,
                  items: const [
                    DropdownMenuItem(value: 'low', child: Text('Low')),
                    DropdownMenuItem(value: 'medium', child: Text('Medium')),
                    DropdownMenuItem(value: 'high', child: Text('High')),
                  ],
                  onChanged: (v) => setState(() => _camRes = v ?? 'medium'),
                ),
              ),
              ListTile(
                title: const Text('Keep data for'),
                subtitle: const Text('Older data is deleted once a month'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 48,
                      child: TextField(
                        controller: _keep,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      ),
                    ),
                    const SizedBox(width: 8),
                    DropdownButton<String>(
                      value: _keepUnit,
                      items: const [
                        DropdownMenuItem(value: 'months', child: Text('months')),
                        DropdownMenuItem(value: 'years', child: Text('years')),
                      ],
                      onChanged: (v) => setState(() => _keepUnit = v ?? 'months'),
                    ),
                  ],
                ),
              ),
              const Divider(),
              SwitchListTile(
                title: const Text('Enable total revenue'),
                subtitle: const Text('Track expenses like rent'),
                value: _rev,
                onChanged: (v) => setState(() => _rev = v),
              ),
              if (_rev) ...[
                ListTile(
                  title: const Text('Expenses'),
                  trailing: IconButton(
                    icon: const Icon(Icons.add),
                    onPressed: () => _editExpense(null),
                  ),
                ),
                for (var i = 0; i < _exp.length; i++)
                  ListTile(
                    title: Text(_exp[i].name),
                    subtitle: Text(expenseLabel(_exp[i])),
                    onTap: () => _editExpense(i),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => setState(() => _exp.removeAt(i)),
                    ),
                  ),
                SwitchListTile(
                  title: const Text('Percentage after fixed costs'),
                  subtitle: const Text('Off = percentage of gross revenue'),
                  value: _after,
                  onChanged: (v) => setState(() => _after = v),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }
}

/// Delete button that stays disabled for 5 seconds, counting down.
class _CountdownDelete extends StatefulWidget {
  final VoidCallback onPressed;
  const _CountdownDelete({required this.onPressed});

  @override
  State<_CountdownDelete> createState() => _CountdownDeleteState();
}

class _CountdownDeleteState extends State<_CountdownDelete> {
  int _left = 5;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_left <= 1) t.cancel();
      setState(() => _left--);
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FilledButton(
        onPressed: _left > 0 ? null : widget.onPressed,
        child: Text(_left > 0 ? 'Delete ($_left)' : 'Delete'),
      );
}