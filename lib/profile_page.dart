import 'package:flutter/material.dart';

import 'settings.dart';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup.dart';
import 'db.dart';
import 'mode.dart';
import 'expense.dart';
import 'expenses_page.dart';
import 'profile.dart';
import 'subscription_page.dart';
import 'plates_page.dart';
import 'extra_page.dart';
import 'slim_switch.dart';
import 'all_data_page.dart';

import 'dart:async';
import 'dart:convert';

class ProfilePage extends StatefulWidget {
  final void Function(BuildContext, Profile) onOpen;
  const ProfilePage({super.key, required this.onOpen});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _profiles = List<Profile?>.filled(99, null);
  DateTime? _lastBackup;
  DateTime? _snooze; // banner hidden until this time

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
  }

  Future<void> _load() async {
    for (var i = 0; i < 99; i++) {
      _profiles[i] = await ProfileStore.load(i + 1);
    }
    _lastBackup = await BackupService.last();
    final ms = (await SharedPreferences.getInstance()).getInt('backup_snooze');
    _snooze = ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    if (mounted) setState(() {});
  }

  Future<void> _open(Profile p) async {
    await ModeStore.saveSlot(p.slot);
    await AppDb.instance.use(p);
    if (!mounted) return;
    widget.onOpen(context, p);
  }

  Future<void> _edit(int slot, Profile? cur) async {
    if (!await DevicePrefs.authorize() || !mounted) return;
    final p = await Navigator.push<Profile>(
      context,
      MaterialPageRoute(
        builder: (_) => ProfileFormPage(slot: slot, initial: cur),
      ),
    );
    if (p == null) return;
    await ProfileStore.save(p);
    await _load();
  }

  void _say(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> _backup() async {
    if (!await DevicePrefs.authorize() || !mounted) return;
    _say(await BackupService.backup());
    await _load();
  }

  Future<void> _snoozeBackup() async {
    final until = DateTime.now().add(const Duration(days: 7));
    await (await SharedPreferences.getInstance()).setInt(
      'backup_snooze',
      until.millisecondsSinceEpoch,
    );
    if (mounted) setState(() => _snooze = until);
  }

  /// Shown when there is data and no backup in the last 7 days.
  Widget _backupBanner() {
    final t = _lastBackup;
    final days = t == null ? null : DateTime.now().difference(t).inDays;
    if (days != null && days < 7) return const SizedBox.shrink();
    final sn = _snooze;
    if (sn != null && sn.isAfter(DateTime.now())) {
      return const SizedBox.shrink();
    }
    return Card(
      color: Colors.orange.shade100,
      child: ListTile(
        leading: const Icon(Icons.backup_outlined),
        title: Text(
          days == null ? 'No backup yet' : 'Last backup: $days days ago',
        ),
        subtitle: const Text(
          'Save a backup so records survive a lost or reset phone.',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton(onPressed: _backup, child: const Text('Back up')),
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: 'Remind me in 7 days',
              onPressed: _snoozeBackup,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _restore() async {
    if (!await DevicePrefs.authorize() || !mounted) return;
    final (f, err) = await BackupService.read();
    if (f == null) {
      if (err != null) _say(err);
      return;
    }
    if (!mounted) return;
    if (_lastBackup == null && _profiles.any((p) => p != null)) {
      final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('No current backup'),
          content: const Text(
            'This phone has no saved backup of its current data. Restoring replaces it for good.\n\nCancel and use Backup first if you want to keep it.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Restore anyway'),
            ),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }
    final d = f.at;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Restore backup?'),
        content: Text(
          'Backup of ${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} with: ${f.names.join(', ')}.\n\nThis replaces the current profiles and data in those slots.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await BackupService.apply(f);
    await _load();
    _say('Restored ${f.slots.length} profile${f.slots.length == 1 ? '' : 's'}');
  }

  Future<void> _delete(Profile p) async {
    if (!await DevicePrefs.authorize() || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete "${p.name}"?'),
        content: const Text('This also erases all of its data.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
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
          title: Text(tr('New profile $slot', 'Bagong profile $slot')),
          subtitle: Text(
            tr('Tap to create a profile', 'Pindutin para gumawa ng profile'),
          ),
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
        subtitle: Text(
          p.simple
              ? tr('Vehicle log', 'Talaan ng sasakyan')
              : '${p.modeLabel}$price\n${p.fieldsLabel}',
        ),
        onTap: () => _open(p),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.edit),
              onPressed: () => _edit(slot, p),
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _delete(p),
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
        title: Text(tr('Choose a profile', 'Pumili ng profile')),
        actions: [
          IconButton(
            icon: const Icon(Icons.backup_outlined),
            tooltip: 'Backup',
            onPressed: _backup,
          ),
          IconButton(
            icon: const Icon(Icons.restore),
            tooltip: 'Restore',
            onPressed: _restore,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              tr(
                'Each profile has its own vehicle records. Tap a name to start.',
                'Hiwalay ang talaan ng bawat profile. Pindutin ang pangalan para magsimula.',
              ),
            ),
          ),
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
  Future<void> _exportAndReset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete all visits?'),
        content: const Text(
          'The visits are saved as a PDF first, then deleted from the app.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          _CountdownDelete(onPressed: () => Navigator.pop(c, true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await AppDb.instance.use(widget.initial!);
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            AllDataPage(profile: widget.initial!, resetOnOpen: true),
      ),
    );
  }

  late final _name = TextEditingController(
    text: widget.initial?.name ?? 'Profile ${widget.slot}',
  );
  late final _n = TextEditingController(text: '${widget.initial?.n ?? 1}');
  late final _price = TextEditingController(text: _priceText());
  late final _tp = {
    for (final k in kVehicleTypes.keys)
      k: TextEditingController(
        text: () {
          final i = widget.initial;
          final v = (i != null && i.mode == PayMode.hours && !i.multiRate)
              ? (i.typeRates[k]?.isNotEmpty == true
                    ? i.typeRates[k]!.first.price
                    : null)
              : i?.typePrices[k];
          if (v == null) return '';
          return v == v.truncateToDouble()
              ? v.toInt().toString()
              : v.toString();
        }(),
      ),
  };
  late final Map<String, String> _tn = {...?widget.initial?.typeNames};

  late final Map<String, dynamic> _options = widget.initial == null
      ? {'simple': true, 'noDelete': true, 'scanOnly': true, 'noHistory': true}
      : {...widget.initial!.options};
  bool get _simple => _options['simple'] == true;
  late PayMode _mode = widget.initial?.mode ?? PayMode.day;
  late bool _scanTime = widget.initial?.scanTime ?? true;
  late bool _paidTime = widget.initial?.paidTime ?? true;
  late bool _color = widget.initial?.color ?? false;
  late bool _rev = widget.initial?.revenue ?? false;
  late bool _notesOn = widget.initial?.notesOn ?? false;
  late bool _dayExp = widget.initial?.dayExp ?? true;
  late bool _after = widget.initial?.pctAfterFixed ?? false;
  late List<Expense> _exp = [...?widget.initial?.expenses];
  late List<String> _ex = [...?widget.initial?.exempt];
  late Map<String, String> _wt = {...?widget.initial?.watch};
  late bool _hap = widget.initial?.haptic ?? true;
  late String _camRes = widget.initial?.camRes ?? 'medium';
  late bool _pdfLogo = widget.initial?.pdfLogo ?? true;
  late bool _cp = widget.initial?.customPay ?? false;
  late bool _adv = widget.initial?.advance ?? false;
  late List<SubPlan> _plans = [...?widget.initial?.subPlans];

  Future<void> _openPlans() => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => SubscriptionPage(plans: _plans)),
  ).then((_) => setState(() {}));
  late bool _xp = widget.initial?.extraPay ?? false;
  late List<ExtraItem> _extras = [...?widget.initial?.extras];

  Future<void> _openExtras() => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => ExtraPage(items: _extras)),
  ).then((_) => setState(() {}));
  late bool _multi = widget.initial?.multiRate ?? false;
  late bool _night = widget.initial?.overnight ?? false;
  late int _nStart = widget.initial?.nightStart ?? 1320;
  late int _nEnd = widget.initial?.nightEnd ?? 300;
  late final Map<String, TextEditingController> _nr = {
    for (final k in kVehicleTypes.keys)
      k: TextEditingController(
        text: () {
          final v = widget.initial?.nightRates[k];
          return v == null ? '' : _num(v);
        }(),
      ),
  };

  Future<void> _pickNight(bool start) async {
    final cur = start ? _nStart : _nEnd;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60),
    );
    if (t == null) return;
    setState(() {
      if (start) {
        _nStart = t.hour * 60 + t.minute;
      } else {
        _nEnd = t.hour * 60 + t.minute;
      }
    });
  }

  String _rt = 'car'; // vehicle type being edited
  late final Map<String, List<RateTier>> _trates = {
    for (final e in (widget.initial?.typeRates ?? {}).entries)
      e.key: [...e.value],
  };
  List<RateTier> get _rates => _rt == 'car' ? _carRates : (_trates[_rt] ??= []);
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

  late bool _secOn = widget.initial?.sectionPricing ?? false;
  late List<PriceSection> _secs = [...?widget.initial?.sections];

  bool get _secDay => _secOn; // sections work in per-day and hourly

  // the selected section's fields (edited inline, committed on tab change/save)
  int _secSel = 0;
  final _sName = TextEditingController();
  final _sPrice = TextEditingController();
  final _sLen = TextEditingController(text: '1');
  String _sUnit = 'hour';

  int get _sMinutes {
    final n = int.tryParse(_sLen.text.trim()) ?? 0;
    return (n < 1 ? 1 : n) * (_sUnit == 'hour' ? 60 : 1);
  }

  late final _sTp = {
    for (final k in kVehicleTypes.keys)
      if (k != 'car') k: TextEditingController(),
  };
  late final _sNr = {
    for (final k in kVehicleTypes.keys) k: TextEditingController(),
  };

  void _loadSec() {
    if (_secs.isEmpty) return;
    if (_secSel >= _secs.length) _secSel = _secs.length - 1;
    final s = _secs[_secSel];
    _sName.text = s.name;
    _sPrice.text = s.price > 0 ? _num(s.price) : '';
    _sUnit = s.minutes % 60 == 0 ? 'hour' : 'min';
    _sLen.text = '${s.minutes % 60 == 0 ? s.minutes ~/ 60 : s.minutes}';
    for (final e in _sTp.entries) {
      final p = s.typePrices[e.key];
      e.value.text = p == null ? '' : _num(p);
    }
    for (final e in _sNr.entries) {
      final p = s.nightRates[e.key];
      e.value.text = p == null ? '' : _num(p);
    }
  }

  void _commitSec() {
    if (_secs.isEmpty || _secSel >= _secs.length) return;
    final s = _secs[_secSel];
    _secs[_secSel] = PriceSection(
      id: s.id,
      name: _sName.text.trim().isEmpty ? s.name : _sName.text.trim(),
      price: _pd(_sPrice),
      typePrices: {
        for (final e in _sTp.entries)
          if (_pd(e.value) > 0) e.key: _pd(e.value),
      },
      minutes: _mode == PayMode.hours ? _sMinutes : s.minutes,
      nightRates: {
        for (final e in _sNr.entries)
          if (_pd(e.value) > 0) e.key: _pd(e.value),
      },
    );
  }

  /// Tabs (+ a "+" tab), section name, then the section's prices.
  List<Widget> _sectionEditor() {
    final hourly = _mode == PayMode.hours;
    return [
      const SizedBox(height: 12),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < _secs.length; i++)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(
                    i == _secSel && _sName.text.trim().isNotEmpty
                        ? _sName.text.trim()
                        : _secs[i].name,
                  ),
                  selected: i == _secSel,
                  onSelected: (_) => _selectSec(i),
                ),
              ),
            ActionChip(
              label: const Icon(Icons.add, size: 18),
              tooltip: 'Add section',
              onPressed: _addSec,
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _sName,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: 'Section name',
          border: const OutlineInputBorder(),
          suffixIcon: IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Delete section',
            onPressed: _secs.length > 1 ? _deleteSec : null,
          ),
        ),
      ),
      if (hourly) ...[
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('Charge per'),
            SizedBox(
              width: 64,
              child: TextField(
                controller: _sLen,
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
              selected: {_sUnit},
              onSelectionChanged: (s) => setState(() => _sUnit = s.first),
            ),
          ],
        ),
        const Text(
          'Every started block is charged',
          style: TextStyle(fontSize: 12),
        ),
      ],
      const SizedBox(height: 12),
      TextField(
        controller: _sPrice,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: hourly ? 'Car ₱ per block' : 'Car ₱',
          border: const OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 12),
      for (final e in kVehicleTypes.entries)
        if (e.key != 'car')
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextField(
              controller: _sTp[e.key],
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: '${e.value} ₱',
                border: const OutlineInputBorder(),
              ),
            ),
          ),
      const Text('Empty = same as Car.', style: TextStyle(fontSize: 12)),
      if (hourly && _night) ...[
        const SizedBox(height: 12),
        const Text('Overnight ₱ per hour (empty = no overnight rate)'),
        const SizedBox(height: 8),
        for (final e in kVehicleTypes.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextField(
              controller: _sNr[e.key],
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: '${e.value} overnight ₱',
                border: const OutlineInputBorder(),
              ),
            ),
          ),
      ],
    ];
  }

  void _selectSec(int i) => setState(() {
    _commitSec();
    _secSel = i;
    _loadSec();
  });

  void _addSec() => setState(() {
    _commitSec();
    var id = 1;
    for (final s in _secs) {
      if (s.id >= id) id = s.id + 1;
    }
    _secs.add(
      PriceSection(
        id: id,
        name: 'Section ${_secs.length + 1}',
        minutes: _mode == PayMode.hours ? _sMinutes : 60,
      ),
    );
    _secSel = _secs.length - 1;
    _loadSec();
  });

  void _deleteSec() => setState(() {
    _secs.removeAt(_secSel);
    _secSel = 0;
    _loadSec();
  });

  // hourly, single rate: one length for every vehicle type
  int get _hMin => _carRates.isNotEmpty ? _carRates.first.minutes : 60;
  late final _hLen = TextEditingController(
    text: '${_hMin % 60 == 0 ? _hMin ~/ 60 : _hMin}',
  );
  late String _hUnit = _hMin % 60 == 0 ? 'hour' : 'min';

  int get _hMinutes {
    final n = int.tryParse(_hLen.text.trim()) ?? 0;
    return (n < 1 ? 1 : n) * (_hUnit == 'hour' ? 60 : 1);
  }

  double _pd(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  /// Price fields -> rate ladder (when "Multiple rates" is turned on).
  void _fieldsToLadder() {
    final m = _hMinutes;
    if (_carRates.isEmpty && _pd(_price) > 0) {
      _carRates = [RateTier(m, _pd(_price))];
    }
    for (final e in _tp.entries) {
      if (_pd(e.value) > 0 && (_trates[e.key] ?? []).isEmpty) {
        _trates[e.key] = [RateTier(m, _pd(e.value))];
      }
    }
  }

  /// Rate ladder -> price fields (when "Multiple rates" is turned off).
  void _ladderToFields() {
    if (_carRates.isNotEmpty) {
      final m = _carRates.first.minutes;
      _price.text = _num(_carRates.first.price);
      _hUnit = m % 60 == 0 ? 'hour' : 'min';
      _hLen.text = '${m % 60 == 0 ? m ~/ 60 : m}';
    }
    for (final e in _tp.entries) {
      final l = _trates[e.key];
      if (l != null && l.isNotEmpty) e.value.text = _num(l.first.price);
    }
  }

  /// Section pricing turned on: the original prices become Section 1.
  void _seedSection1() {
    if (_secs.isNotEmpty) return;
    var price = _pd(_price);
    var mins = _hMinutes;
    final tp = <String, double>{
      for (final e in _tp.entries)
        if (_pd(e.value) > 0) e.key: _pd(e.value),
    };
    if (_mode == PayMode.hours && _multi) {
      // a rate ladder can't live in a section: use its first rates
      price = _carRates.isNotEmpty ? _carRates.first.price : 0;
      mins = _carRates.isNotEmpty ? _carRates.first.minutes : 60;
      tp
        ..clear()
        ..addAll({
          for (final e in _trates.entries)
            if (e.value.isNotEmpty) e.key: e.value.first.price,
        });
    }
    _secs.add(
      PriceSection(
        id: 1,
        name: 'Section 1',
        price: price,
        typePrices: tp,
        minutes: mins,
        nightRates: {
          for (final e in _nr.entries)
            if (_pd(e.value) > 0) e.key: _pd(e.value),
        },
      ),
    );
  }

  /// Section pricing turned off: Section 1 goes back into the price fields.
  void _section1ToFields() {
    _commitSec();
    if (_secs.isEmpty || (_mode == PayMode.hours && _multi)) return;
    final s = _secs.first;
    _price.text = s.price > 0 ? _num(s.price) : '';
    for (final e in _tp.entries) {
      final p = s.typePrices[e.key];
      e.value.text = p == null ? '' : _num(p);
    }
    for (final e in _nr.entries) {
      final p = s.nightRates[e.key];
      e.value.text = p == null ? '' : _num(p);
    }
    if (_mode == PayMode.hours) {
      _hUnit = s.minutes % 60 == 0 ? 'hour' : 'min';
      _hLen.text = '${s.minutes % 60 == 0 ? s.minutes ~/ 60 : s.minutes}';
    }
  }

  String _rateText(RateTier r) => _multi
      ? '₱${_num(r.price)} · up to ${minText(r.minutes)}'
      : '₱${_num(r.price)} per ${minText(r.minutes)}';

  Future<void> _editRate(int? i) async {
    final cur = i == null ? null : _rates[i];
    var unit = cur != null && cur.minutes % 60 == 0 ? 'hour' : 'min';
    final len = TextEditingController(
      text: cur == null
          ? ''
          : '${unit == 'hour' ? cur.minutes ~/ 60 : cur.minutes}',
    );
    final price = TextEditingController(
      text: cur == null || cur.price == 0 ? '' : _num(cur.price),
    );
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
                    labelText: _multi ? 'Up to (length)' : 'Per (length)',
                  ),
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
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(labelText: 'Price ₱'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final m =
                    (int.tryParse(len.text.trim()) ?? 0) *
                    (unit == 'hour' ? 60 : 1);
                final p = double.tryParse(price.text.trim()) ?? 0;
                if (m < 1 || m > 7 * 24 * 60 || p <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Enter the length and a price'),
                    ),
                  );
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
    text: '${_keepM % 12 == 0 ? _keepM ~/ 12 : _keepM}',
  );
  late String _keepUnit = _keepM % 12 == 0 ? 'years' : 'months';

  String _priceText() {
    final i = widget.initial;
    final p =
        (i != null &&
            i.mode == PayMode.hours &&
            !i.multiRate &&
            i.rates.isNotEmpty)
        ? i.rates.first.price
        : i?.price ?? 0;
    if (p == 0) return '';
    return p == p.truncateToDouble() ? p.toInt().toString() : p.toString();
  }

  Future<void> _openExempt() => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => PlatesPage.exempt(list: _ex)),
  ).then((_) => setState(() {}));

  Future<void> _openWatch() => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => PlatesPage.watch(map: _wt)),
  ).then((_) => setState(() {}));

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

  String _base = ''; // the form as it was opened, to detect unsaved changes

  @override
  void initState() {
    super.initState();
    if (_secOn && _secs.isEmpty) _seedSection1();
    _loadSec();
    _base = jsonEncode(_collect().toJson());
  }

  Future<void> _tryExit() async {
    if (jsonEncode(_collect().toJson()) == _base) {
      Navigator.pop(context);
      return;
    }
    final r = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Save changes?'),
        content: const Text('You have unsaved changes in this profile.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, 'stay'),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, 'discard'),
            child: const Text("Don't save"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, 'save'),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (r == 'save') _save();
    if (r == 'discard') Navigator.pop(context);
  }

  void _save() {
    final n = int.tryParse(_n.text.trim()) ?? 0;
    if (_name.text.trim().isEmpty ||
        (_mode != PayMode.day && _mode != PayMode.hours && n < 1)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a name and a valid number')),
      );
      return;
    }
    Navigator.pop(context, _collect());
  }

  Profile _collect() {
    _commitSec();
    final name = _name.text.trim();
    final n = int.tryParse(_n.text.trim()) ?? 0;
    final hourly = _mode == PayMode.hours;
    return Profile(
      options: {..._options},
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
      overnight: hourly && _night,
      nightStart: _nStart,
      nightEnd: _nEnd,
      nightRates: {
        for (final e in _nr.entries)
          if (_pd(e.value) > 0) e.key: _pd(e.value),
      },
      rates: !hourly
          ? const []
          : _multi
          ? _carRates
          : (_pd(_price) > 0 ? [RateTier(_hMinutes, _pd(_price))] : const []),
      typeRates: !hourly
          ? const {}
          : _multi
          ? {
              for (final e in _trates.entries)
                if (e.value.isNotEmpty) e.key: e.value,
            }
          : {
              for (final e in _tp.entries)
                if (_pd(e.value) > 0)
                  e.key: [RateTier(_hMinutes, _pd(e.value))],
            },
      typeNames: {..._tn},
      scanTime: hourly || _scanTime,
      paidTime: _paidTime,
      color: _color,
      revenue: _rev,
      notesOn: _notesOn,
      dayExp: _dayExp,
      pctAfterFixed: _after,
      expenses: _exp,
      exempt: _ex,
      watch: _wt,
      haptic: _hap,
      camRes: _camRes,
      pdfLogo: _pdfLogo,
      customPay: _cp,
      advance: _adv,
      subscription: _plans.isNotEmpty,
      subPlans: _plans,
      extraPay: _xp,
      sectionPricing: _secDay,
      sections: _secs,
      extras: _extras,
      keepMonths:
          (int.tryParse(_keep.text.trim()) ?? 1).clamp(1, 999).toInt() *
          (_keepUnit == 'years' ? 12 : 1),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _tryExit();
    },
    child: _form(context),
  );

  Widget _form(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Profile ${widget.slot}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'Name',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: SwitchListTile(
              title: Text(tr('Vehicle log only', 'Talaan lang ng sasakyan')),
              subtitle: Text(
                tr(
                  'Just record plates and vehicle types. Turn off to set rates and collect payments.',
                  'Plaka at uri lang. I-off para makapagtakda ng presyo.',
                ),
              ),
              value: _simple,
              onChanged: (v) => setState(() => _options['simple'] = v),
            ),
          ),
          ExpansionTile(
            leading: const Icon(Icons.tune),
            title: Text(tr('Optional features', 'Iba pang opsyon')),
            subtitle: const Text('Scanner, Join settings, spaces and reports'),
            children: [OptionsEditor(options: _options, simple: _simple)],
          ),
          const SizedBox(height: 12),
          if (!_simple) ...[
            const Text('Payment mode'),
            const SizedBox(height: 8),
            if (widget.initial == null || widget.initial!.simple)
              SegmentedButton<PayMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: PayMode.day, label: Text('Per day')),
                  ButtonSegment(value: PayMode.hours, label: Text('Hourly')),
                ],
                selected: {_mode},
                onSelectionChanged: widget.initial != null
                    ? null
                    : (s) => setState(() => _mode = s.first),
              )
            else
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.lock_outline),
                title: Text(_mode == PayMode.hours ? 'Hourly' : 'Per day'),
                subtitle: const Text(
                  "Can't be changed after the profile is created. Create a new profile to use another mode.",
                ),
              ),
            if (_mode == PayMode.hours) ...[
              const SizedBox(height: 8),
              const Text(
                'First scan = IN. Scan again to take OUT and get the price.',
              ),
              if (_secDay)
                ..._sectionEditor()
              else ...[
                const SizedBox(height: 8),
                if (_multi) ...[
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
                    const Text(
                      'Empty = uses the Car rates',
                      style: TextStyle(fontSize: 12),
                    ),
                ] else ...[
                  Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('Charge per'),
                      SizedBox(
                        width: 64,
                        child: TextField(
                          controller: _hLen,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                        ),
                      ),
                      SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: 'min', label: Text('Min')),
                          ButtonSegment(value: 'hour', label: Text('Hours')),
                        ],
                        selected: {_hUnit},
                        onSelectionChanged: (s) =>
                            setState(() => _hUnit = s.first),
                      ),
                    ],
                  ),
                  const Text(
                    'Every started block is charged',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _price,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Car ₱ per block',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text('Price per vehicle type (empty = same as Car)'),
                  const SizedBox(height: 8),
                  for (final e in kVehicleTypes.entries)
                    if (e.key != 'car')
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: TextField(
                          controller: _tp[e.key],
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: '${e.value} ₱',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                ],
                SlimSwitchTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Multiple rates'),
                  subtitle: const Text(
                    'e.g. ₱10 up to 30 min, ₱15 up to 1 hour...',
                  ),
                  value: _multi,
                  onChanged: (v) => setState(() {
                    if (v) {
                      _fieldsToLadder();
                    } else {
                      _ladderToFields();
                    }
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
                      style: const TextStyle(fontSize: 12),
                    ),
                ],
              ], // end of !_secOn
              SlimSwitchTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Overnight rate'),
                subtitle: const Text(
                  'A different ₱ per hour during night hours',
                ),
                value: _night,
                onChanged: (v) => setState(() => _night = v),
              ),
              if (_night) ...[
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _pickNight(true),
                        child: Text(
                          'From ${TimeOfDay(hour: _nStart ~/ 60, minute: _nStart % 60).format(context)}',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _pickNight(false),
                        child: Text(
                          'To ${TimeOfDay(hour: _nEnd ~/ 60, minute: _nEnd % 60).format(context)}',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final e in kVehicleTypes.entries)
                  if (!_secOn)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: TextField(
                        controller: _nr[e.key],
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: '${e.value} overnight ₱ per hour',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                Text(
                  _secOn
                      ? 'Overnight rates are set in each section.'
                      : 'Empty = no overnight rate for that vehicle.',
                  style: const TextStyle(fontSize: 12),
                ),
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
              if (!_secDay) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _price,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Car ₱',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                for (final e in kVehicleTypes.entries)
                  if (e.key != 'car')
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: TextField(
                        controller: _tp[e.key],
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: '${e.value} ₱',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                const Text(
                  'Empty = same as Car.',
                  style: TextStyle(fontSize: 12),
                ),
              ] else if (_secs.isNotEmpty) ...[
                ..._sectionEditor(),
              ],
            ],
            const SizedBox(height: 8),
            if (_mode == PayMode.day || _mode == PayMode.hours)
              SlimSwitchTile(
                title: const Text('Multiple section pricing'),
                subtitle: const Text(
                  'Each section has its own prices, chosen on the scan screen. Section 1 is your original price.',
                ),
                value: _secOn,
                onChanged: (v) => setState(() {
                  if (v) {
                    _seedSection1();
                    _secSel = 0;
                    _loadSec();
                  } else {
                    _section1ToFields();
                  }
                  _secOn = v;
                }),
              ),
          ],
          SlimSwitchTile(
            title: const Text('Record scan time'),
            subtitle: _mode == PayMode.hours
                ? const Text('Always on in hourly mode')
                : null,
            value: _mode == PayMode.hours || _scanTime,
            onChanged: _mode == PayMode.hours
                ? null
                : (v) => setState(() => _scanTime = v),
          ),
          if (!_simple)
            SlimSwitchTile(
              title: Text(
                _mode == PayMode.hours
                    ? 'Record out time'
                    : 'Record payment time',
              ),
              value: _paidTime,
              onChanged: (v) => setState(() => _paidTime = v),
            ),
          SlimSwitchTile(
            title: const Text('Vehicle color'),
            value: _color,
            onChanged: (v) => setState(() => _color = v),
          ),
          const SizedBox(height: 16),
          ExpansionTile(
            title: const Text('Advanced'),
            children: [
              if (!_simple)
                ExpansionTile(
                  leading: const Icon(Icons.payments_outlined),
                  title: const Text('Payments'),
                  children: [
                    ListTile(
                      title: Text('Subscriptions (${_plans.length})'),
                      subtitle: const Text(
                        "Vehicles with a subscription don't pay",
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _openPlans,
                    ),
                    SlimSwitchTile(
                      title: const Text('Advance payment'),
                      subtitle: const Text(
                        "Scans use a vehicle's prepaid balance",
                      ),
                      value: _adv,
                      onChanged: (v) => setState(() => _adv = v),
                    ),
                    SlimSwitchTile(
                      title: const Text('Custom price on payment'),
                      subtitle: const Text(
                        'Shows a "Custom ₱" button to set the amount',
                      ),
                      value: _cp,
                      onChanged: (v) => setState(() => _cp = v),
                    ),
                    SlimSwitchTile(
                      title: const Text('Extra payment'),
                      subtitle: const Text(
                        'Shows an "Extra ₱" button with your own extra payments',
                      ),
                      value: _xp,
                      onChanged: (v) {
                        setState(() => _xp = v);
                        if (v) _openExtras();
                      },
                    ),
                    if (_xp)
                      ListTile(
                        title: Text(
                          'Manage extra payments (${_extras.length})',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _openExtras,
                      ),
                  ],
                ),
              ExpansionTile(
                leading: const Icon(Icons.verified_user_outlined),
                title: const Text('Plate lists'),
                children: [
                  ListTile(
                    title: Text('Exempt plates (${_ex.length})'),
                    subtitle: const Text('Never charged'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _openExempt,
                  ),
                  ListTile(
                    title: Text('Watch plates (${_wt.length})'),
                    subtitle: const Text('Red warning when scanned'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _openWatch,
                  ),
                ],
              ),
              ExpansionTile(
                leading: const Icon(Icons.qr_code_scanner),
                title: const Text('Scanning'),
                children: [
                  SlimSwitchTile(
                    title: const Text('Vibrate on scan'),
                    subtitle: const Text(
                      '1 buzz paid · 2 unpaid · 3 watch plate',
                    ),
                    value: _hap,
                    onChanged: (v) => setState(() => _hap = v),
                  ),
                  ListTile(
                    title: const Text('Camera resolution'),
                    subtitle: const Text(
                      'Lower is faster, higher reads small text better',
                    ),
                    trailing: DropdownButton<String>(
                      value: _camRes,
                      items: const [
                        DropdownMenuItem(value: 'low', child: Text('Low')),
                        DropdownMenuItem(
                          value: 'medium',
                          child: Text('Medium'),
                        ),
                        DropdownMenuItem(value: 'high', child: Text('High')),
                      ],
                      onChanged: (v) => setState(() => _camRes = v ?? 'medium'),
                    ),
                  ),
                ],
              ),
              ExpansionTile(
                leading: const Icon(Icons.bar_chart),
                title: const Text('Data & revenue'),
                children: [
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
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        DropdownButton<String>(
                          value: _keepUnit,
                          items: const [
                            DropdownMenuItem(
                              value: 'months',
                              child: Text('months'),
                            ),
                            DropdownMenuItem(
                              value: 'years',
                              child: Text('years'),
                            ),
                          ],
                          onChanged: (v) =>
                              setState(() => _keepUnit = v ?? 'months'),
                        ),
                      ],
                    ),
                  ),
                  SlimSwitchTile(
                    title: const Text('Logo on PDF export'),
                    subtitle: const Text(
                      'Off = report without the ParkIT logo',
                    ),
                    value: _pdfLogo,
                    onChanged: (v) => setState(() => _pdfLogo = v),
                  ),
                  SlimSwitchTile(
                    title: const Text('Enable total revenue'),
                    subtitle: const Text('Track expenses like rent'),
                    value: _rev,
                    onChanged: (v) => setState(() => _rev = v),
                  ),
                  SlimSwitchTile(
                    title: const Text('Notes'),
                    subtitle: const Text(
                      'Add notes per day in All data (kept 1 month)',
                    ),
                    value: _notesOn,
                    onChanged: (v) => setState(() => _notesOn = v),
                  ),
                  if (_rev)
                    SlimSwitchTile(
                      title: const Text('Custom daily expenses'),
                      subtitle: const Text(
                        'Add one-off expenses per day in All data',
                      ),
                      value: _dayExp,
                      onChanged: (v) => setState(() => _dayExp = v),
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
                    SlimSwitchTile(
                      title: const Text('Percentage after fixed costs'),
                      subtitle: const Text('Off = percentage of gross revenue'),
                      value: _after,
                      onChanged: (v) => setState(() => _after = v),
                    ),
                  ],
                ],
              ),
            ],
          ),
          if (widget.initial != null) ...[
            const SizedBox(height: 40),
            ExpansionTile(
              title: const Text('Reset records'),
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.red.shade700,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _exportAndReset,
                  icon: const Icon(Icons.delete_forever),
                  label: const Text('Save visits as PDF, then delete them'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: FilledButton(onPressed: _save, child: const Text('Save')),
        ),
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
