import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart' hide LicensePage;
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:vibration/vibration.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'all_data_page.dart';
import 'db.dart';
import 'join_page.dart';
import 'license_page.dart';
import 'license.dart';
import 'mode.dart';
import 'parkit_logo.dart';
import 'privacy_page.dart';
import 'plate.dart';
import 'profile.dart';
import 'profile_page.dart';
import 'scan_view.dart';
import 'slim_switch.dart';
import 'sync.dart';
import 'ui_scale.dart';
import 'visit_info.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await UiScale.load();
  // Desktop (for testing on your laptop) needs the FFI database factory.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  runApp(const ParkingApp());
}

void openHome(BuildContext c, Profile p) => Navigator.pushReplacement(
    c,
    MaterialPageRoute(
        builder: (_) => HomePage(mode: AppMode.host, profile: p)));

void openJoinHome(BuildContext c, Profile p) => Navigator.pushReplacement(
    c,
    MaterialPageRoute(
        builder: (_) => HomePage(mode: AppMode.join, profile: p)));

class ParkingApp extends StatelessWidget {
  const ParkingApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ParkIT',
      theme: ThemeData(
        colorSchemeSeed: Colors.indigo,
        useMaterial3: true,
        // slimmer rows for every switch / list tile
        listTileTheme: const ListTileThemeData(
          visualDensity: VisualDensity(vertical: -2),
        ),
        switchTheme: const SwitchThemeData(
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
      builder: (context, child) => ValueListenableBuilder<double>(
        valueListenable: UiScale.value,
        builder: (context, choice, _) {
        final mq = MediaQuery.of(context);
        const designW = 430.0; // layout width the app is designed for
        final base = mq.size.width < designW ? mq.size.width / designW : 1.0;
        final s = base * choice; // choice = multiplier on top of Auto
        final data = mq.copyWith(
          size: Size(mq.size.width / s, mq.size.height / s),
          padding: mq.padding / s,
          viewPadding: mq.viewPadding / s,
          viewInsets: mq.viewInsets / s,
          textScaler: mq.textScaler.clamp(
            minScaleFactor: 0.9,
            maxScaleFactor: 1.1,
          ),
        );
        final app = MediaQuery(data: data, child: child!);
        if (s == 1.0) return app;
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: 0,
            minHeight: 0,
            maxWidth: data.size.width,
            maxHeight: data.size.height,
            child: Transform.scale(
              scale: s,
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: data.size.width,
                height: data.size.height,
                child: app,
              ),
            ),
          ),
        );
        },
      ),
      home: const ModePage(),
    );
  }
}

class ModePage extends StatefulWidget {
  const ModePage({super.key});

  @override
  State<ModePage> createState() => _ModePageState();
}

class _ModePageState extends State<ModePage> {
  LicenseStatus? _st;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await LicenseService.status();
    if (mounted) setState(() => _st = s);
  }

  Widget _badge(String t, Color bg, Color fg) => Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration:
            BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
        child: Text(t,
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.bold, color: fg)),
      );

  Widget? _hostBadge() {
    final s = _st;
    if (s == null) return null;
    if (!s.ok) {
      return _badge(s.text == 'Not licensed' ? 'License required' : s.text,
          Colors.red.shade100, Colors.red.shade900);
    }
    final m = RegExp(r'\((\d+) day').firstMatch(s.text);
    if (m != null) {
      return _badge('Trial: ${m[1]} day${m[1] == '1' ? '' : 's'} left',
          Colors.amber.shade200, Colors.black87);
    }
    return _badge('Licensed', Colors.green.shade100, Colors.green.shade900);
  }

  Widget _card(
      {required IconData icon,
      required String title,
      required String sub,
      required Color color,
      Widget? badge,
      VoidCallback? onTap}) {
    return Card(
      elevation: 0,
      color: onTap == null ? Theme.of(context).colorScheme.surfaceVariant : color,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Opacity(
          opacity: onTap == null ? 0.6 : 1,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: Colors.white.withOpacity(0.7),
                  child: Icon(onTap == null ? Icons.lock_outline : icon,
                      size: 30),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: const TextStyle(
                              fontSize: 22, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 2),
                      Text(sub),
                      if (badge != null) badge,
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final licensed = _st?.ok ?? false;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: PopupMenuButton<double>(
                  icon: const Icon(Icons.format_size, size: 20),
                  tooltip: 'Screen size',
                  onSelected: UiScale.set,
                  itemBuilder: (_) {
                    final cur = UiScale.value.value;
                    final opts = {
                      1.15: 'Large',
                      1.0: 'Auto (default)',
                      0.9: 'Small',
                      0.8: 'Smaller',
                      0.7: 'Tiny',
                      0.6: 'Tiniest',
                    };
                    return [
                      for (final o in opts.entries)
                        CheckedPopupMenuItem<double>(
                          value: o.key,
                          checked: (cur - o.key).abs() < 0.001,
                          child: Text(o.value),
                        ),
                    ];
                  },
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, bc) => SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: bc.maxHeight),
                      child: Center(
                        child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ParkitLogo(size: 96, color: cs.primary),
                    const SizedBox(height: 8),
                    Text.rich(
                      TextSpan(
                        style: const TextStyle(
                            fontSize: 38, fontWeight: FontWeight.bold),
                        children: [
                          const TextSpan(text: 'Park'),
                          TextSpan(
                              text: 'IT',
                              style: TextStyle(color: Colors.amber.shade700)),
                        ],
                      ),
                    ),
                    const Text('Scan. Track. Collect.'),
                    const SizedBox(height: 6),
                    Text(
                      'The more you use it, the faster and more accurate it gets.',
                      textAlign: TextAlign.center,
                      style:
                          TextStyle(fontSize: 12, color: Colors.grey.shade600),
                    ),
                    const SizedBox(height: 32),
                    _card(
                      icon: Icons.qr_code_scanner,
                      title: 'Host',
                      sub: licensed
                          ? 'Main phone: scan, collect, view data'
                          : 'Needs a license first',
                      color: cs.primaryContainer,
                      badge: _hostBadge(),
                      onTap: licensed
                          ? () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) =>
                                        const ProfilePage(onOpen: openHome)),
                              ).then((_) => _load())
                          : null,
                    ),
                    const SizedBox(height: 12),
                    _card(
                      icon: Icons.bluetooth_searching,
                      title: 'Join',
                      sub: 'Helper phone: sync with a Host',
                      color: cs.secondaryContainer,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) =>
                                const JoinPage(onOpen: openJoinHome)),
                      ),
                    ),
                  ],
                ),
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              const SizedBox(height: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.amber,
                  foregroundColor: Colors.black87,
                ),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const LicensePage()),
                ).then((_) => _load()),
                icon: const Icon(Icons.vpn_key, size: 18),
                label: const Text('License'),
              ),
              TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const PrivacyPage()),
                ),
                child: const Text('Privacy & data'),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  final AppMode mode;
  final Profile profile;
  const HomePage({super.key, required this.mode, required this.profile});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _holdSec = 1; // camera pauses this long after a scan

  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  ScanOutcome? _lastRaw;
  Timer? _lastTimer;
  List<String> _alts = [];
  int _section = 0; // selected price section (tab above the camera)

  int get _sec {
    if (!_p.sectionPricing || _p.sections.isEmpty) return 0;
    return _p.sections.any((s) => s.id == _section)
        ? _section
        : _p.sections.first.id;
  }
  final _newVisit = <int>{}, _newVeh = <int>{}; // _newVeh: its vehicle was created by that scan

  ScanOutcome? get _last => _lastRaw;
  set _last(ScanOutcome? o) {
    _lastTimer?.cancel();
    _lastRaw = o;
    if (o != null) {
      _lastTimer = Timer(const Duration(seconds: 30), () {
        if (mounted) setState(() => _lastRaw = null);
      });
    }
  }
  List<Visit> _today = [];
  bool _camOn = false;
  final _sleepTick = ValueNotifier<int>(0); // bump = camera goes idle
  bool _torch = false;
  Visit? _editing; // non-null = editing this record's plate
  int? _recolorId; // show the color choices again for this visit id
  DateTime _holdUntil = DateTime(2000);
  DateTime _scrollUntil = DateTime(2000); // OCR paused while scrolling
  final _scroll = ScrollController();

  Profile get _p => AppDb.instance.profile;

  @override
  void initState() {
    super.initState();
    if (widget.mode == AppMode.host) {
      SyncService.instance.askAccept = _askJoin;
      SyncService.instance.loadOpen(_p.slot);
    } else {
      SyncService.instance.startAuto();
    }
    SyncService.instance.changes.addListener(_onSync);
    _scroll.addListener(() { if (_camOn &&
          _scroll.position.userScrollDirection != ScrollDirection.idle) {
        _sleepTick.value++;
      }
    });
    _refresh();
  }

  @override
  void dispose() {
    SyncService.instance.changes.removeListener(_onSync);
    _lastTimer?.cancel();
    SyncService.instance.askAccept = null;
    if (widget.mode == AppMode.host) {
      SyncService.instance.stopHost();
    } else {
      SyncService.instance.stopAuto();
    }
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onSync() {
    if (mounted) _refresh();
  }

  Future<bool> _askJoin(String name) async {
    if (!mounted) return false;
    final r = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Allow "$name"?'),
        content: const Text('This device wants to sync with this profile.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Deny')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Allow')),
        ],
      ),
    );
    return r == true;
  }

  Future<void> _openSync() => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => HostSyncPage(profile: _p)),
      );

  Future<void> _syncNow() async {
    _toast('Looking for the host...');
    final ok = await SyncService.instance.syncNow();
    if (!mounted) return;
    _toast(ok ? 'Synced' : SyncService.instance.status.value);
  }
  Future<void> _endSync() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('End sync?'),
        content: const Text(
            'The host must be nearby. Your scans and paid marks are sent to it, then this phone is disconnected and its data removed.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('End sync')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    _toast('Looking for the host...');
    final ok = await SyncService.instance.endSync();
    if (!mounted) return;
    if (!ok) {
      _toast('Host not reachable. Sync not ended.');
      return;
    }
    Navigator.pushAndRemoveUntil(context,
        MaterialPageRoute(builder: (_) => const ModePage()), (_) => false);
  }

  void _hold() => _holdUntil = DateTime.now().add(const Duration(seconds: _holdSec));

  Future<void> _refresh() async {
    final list = await AppDb.instance.todayList();
    if (mounted) setState(() => _today = list);
  }

  void _toast(String msg) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _scan() async {
    final plate = normalizePlate(_ctrl.text);
    if (plate.isEmpty) {
      _toast('Enter a plate number');
      return;
    }
    _focus.unfocus();
    _alts = [];
    if (_p.isJoin) SyncService.instance.resetAuto();
    final out =
        await AppDb.instance.scan(plate, exact: true, section: _sec);
    _feedback(out.visit);
    _ctrl.clear();
    if (mounted) setState(() => _last = out);
    await _timeAsk(out);
    await _refresh();
  }

  /// Hourly mode: scanning a vehicle that is already in asks for OUT (shows
  /// the time and fee); scanning one that already went out asks for IN again.
  Future<void> _timeAsk(ScanOutcome o) async {
    final v = o.visit;
    if (_p.mode != PayMode.hours || o.isNew || !mounted) return;
    if (v.paid && v.paidAt == null) return; // exempt / subscribed
    _holdUntil = DateTime.now().add(const Duration(minutes: 2)); // camera waits
    final out = !v.paid;
    final mins = ((DateTime.now().millisecondsSinceEpoch - v.scanAt) / 60000)
        .ceil()
        .clamp(1, 1 << 30)
        .toInt();
    final fee = dueNow(_p, v);
    final r = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('${out ? 'Time out' : 'Time in again'} · ${v.plate}'),
        content: Text(out
            ? 'In ${hm(v.scanAt)} · ${minText(mins)}'
                '${_p.hasPrice ? '\nFee ₱${fee.toStringAsFixed(0)}' : ''}'
            : 'Already out at ${hm(v.paidAt!)}.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          if (out && _p.customPay && _p.hasPrice)
            TextButton(
                onPressed: () => Navigator.pop(d, 'custom'),
                child: const Text('Custom')),
          FilledButton(
            onPressed: () => Navigator.pop(d, out ? 'out' : 'in'),
            child: Text(out
                ? (_p.hasPrice ? 'Out ₱${fee.toStringAsFixed(0)}' : 'Out')
                : 'In again'),
          ),
        ],
      ),
    );
    _hold();
    if (r == 'out') await _pay(v);
    if (r == 'custom') await _customPay(v);
    if (r == 'in') {
      final nv = await AppDb.instance.reIn(v);
      if (mounted) setState(() => _last = ScanOutcome(nv, isNew: false));
    }
  }

  Future<void> _buzz(int n) async {
    for (var i = 0; i < n; i++) {
      Vibration.vibrate(duration: 100);
      if (i < n - 1) await Future.delayed(const Duration(milliseconds: 300));
    }
  }

  void _feedback(Visit v) {
    if (!_p.haptic) return;
    if (_p.watchNote(v.plate) != null) {
      Vibration.vibrate(duration: 800);
    } else {
      _buzz(v.paid || _p.isExempt(v.plate) ? 1 : 2);
    }
  }

  /// Called by the camera for every confirmed plate.
  Future<void> _onPlate(String plate, List<String> alts) async {
    _hold();
    _focus.unfocus();
    if (_p.isJoin) SyncService.instance.resetAuto();
    final had = await AppDb.instance.hasVehicle(plate);
    final out = await AppDb.instance.scan(plate, section: _sec);
    // picker: saved vehicles that look like the read, then the other readings
    final sim = await AppDb.instance.similarVehicles(plate);
    final all = <String>{...sim, plate, ...alts}..remove(out.visit.plate);
    if (out.isNew) {
      _newVisit.add(out.visit.id);
      if (!had) _newVeh.add(out.visit.id);
    } else {
      // this scan hit a record that already existed: never replace it
      _newVisit.remove(out.visit.id);
      _newVeh.remove(out.visit.id);
    }
    if (mounted) setState(() { _last = out; _alts = all.toList(); });
    _feedback(out.visit);
    await _timeAsk(out);
    await _refresh();
  }

  Future<void> _pay(Visit v, {double? price}) async {
    final nv = await AppDb.instance.pay(v, price: price);
    _hold();
    if (!mounted) return;
    setState(() {
      if (_last?.visit.id == v.id) _last = ScanOutcome(nv, isNew: false);
      if (_editing?.id == v.id) _editing = nv;
    });
    await _refresh();
  }

  Future<void> _payTap(Visit v) =>
    _p.customPay && _p.hasPrice ? _customPay(v) : _pay(v);

  Future<void> _customPay(Visit v) async {
    _holdUntil = DateTime.now().add(const Duration(minutes: 2)); // camera waits
    final c =
        TextEditingController();
    final price = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Custom price · ${v.plate}'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: 'Custom amount ₱ (0 = free)', 
          hintText: 'Empty = ₱${dueNow(_p, v).toStringAsFixed(0)}'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final t = c.text.trim(); 
              final x = t.isEmpty ? dueNow(_p, v) : double.tryParse(t);
              if (x != null && x >= 0) Navigator.pop(d, x);
            },
            child: const Text('Mark paid'),
          ),
        ],
      ),
    );
    _hold();
    if (price != null) await _pay(v, price: price);
  }

  Future<void> _extra(Visit v) async {
    _holdUntil = DateTime.now().add(const Duration(minutes: 2));
    if (_p.extras.isNotEmpty) {
      final it = await showDialog<ExtraItem>(
        context: context,
        builder: (d) => SimpleDialog(
          title: Text('Extra payment · ${v.plate}'),
          children: [
            for (final e in _p.extras)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(d, e),
                child: Text(
                    '${e.name} · ₱${e.price == e.price.truncateToDouble() ? e.price.toInt() : e.price}'),
              ),
          ],
        ),
      );
      _hold();
      if (it == null) return;
      await _applyVisit(
          await AppDb.instance.addExtra(v, it.price, name: it.name));
      return;
    }
    final c = TextEditingController();
    final x = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Extra payment · ${v.plate}'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Amount ₱'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final n = double.tryParse(c.text.trim());
              if (n != null && n > 0) Navigator.pop(d, n);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    _hold();
    if (x == null) return;
    await _applyVisit(await AppDb.instance.addExtra(v, x));
  }

  Future<void> _editDialog(Visit v) async {
    _holdUntil = DateTime.now().add(const Duration(minutes: 2));
    final plate = TextEditingController(text: v.plate);
    final amt = TextEditingController(
        text: v.amount == 0 ? '' : v.amount.toStringAsFixed(v.amount == v.amount.roundToDouble() ? 0 : 2));
    var paid = v.paid;
    var type = v.vtype;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('Edit record'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: plate,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(labelText: 'Plate'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: type,
                  decoration: const InputDecoration(labelText: 'Vehicle type'),
                  items: [
                    for (final e in kVehicleTypes.entries)
                      DropdownMenuItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (x) => set(() => type = x ?? type),
                ),
                SlimSwitchTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Paid'),
                  value: paid,
                  onChanged: (x) => set(() => paid = x),
                ),
                if (_p.hasPrice && paid)
                  TextField(
                    controller: amt,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                        labelText: 'Amount paid ₱',
                        hintText: v.paid
                            ? null
                            : 'Empty = ₱${_p.forSection(v.section).priceFor(type).toStringAsFixed(0)}'),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(d, true),
                child: const Text('Save')),
          ],
        ),
      ),
    );
    _hold();
    if (ok != true) return;
    final np = normalizePlate(plate.text);
    if (np.isEmpty) {
      _toast('Enter a plate number');
      return;
    }
    var cur = v;
    if (np != v.plate) {
      cur = await _fixPlate(cur, np);
      if (cur.id != v.id) {
        // different record now: show it as it is
        await _refresh();
        if (mounted) setState(() => _last = ScanOutcome(cur, isNew: false));
        return;
      }
    }
    if (type != cur.vtype) cur = await AppDb.instance.setVtype(cur, type);
    final t = amt.text.trim();
    final a = t.isEmpty
        ? (paid && !cur.paid
            ? _p.forSection(cur.section).priceFor(type)
            : cur.amount)
        : (double.tryParse(t) ?? cur.amount);
    cur = await AppDb.instance.editPay(cur, paid, a);
    await _refresh();
    if (!mounted) return;
    final fresh = _today.where((x) => x.id == cur.id);
    setState(() => _last =
        ScanOutcome(fresh.isEmpty ? cur : fresh.first, isNew: false));
  }

  Future<void> _applyVisit(Visit nv) async {
    _hold();
    if (!mounted) return;
    setState(() {
      if (_last?.visit.id == nv.id) {
        _last = ScanOutcome(nv, isNew: _last!.isNew);
      }
      if (_editing?.id == nv.id) _editing = nv;
    });
    await _refresh();
  }

  Future<void> _setColor(Visit v, String c) async {
    final nv = await AppDb.instance.setColor(v, c);
    _recolorId = null;
    _hold();
    if (!mounted) return;
    setState(() {
      if (_last?.visit.id == v.id) {
        _last = ScanOutcome(nv, isNew: _last!.isNew);
      }
      if (_editing?.id == v.id) _editing = nv;
    });
    await _refresh();
  }

  Future<void> _setVtype(Visit v, String t) async {
    final nv = await AppDb.instance.setVtype(v, t);
    _hold();
    if (!mounted) return;
    setState(() {
      if (_last?.visit.id == v.id) {
        _last = ScanOutcome(nv, isNew: _last!.isNew);
      }
      if (_editing?.id == v.id) _editing = nv;
    });
    await _refresh();
  }

  Future<void> _delete(Visit v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete ${v.plate}?'),
        content: const Text('Removes this scan record. Use it for mistaken scans.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    if (!await AppDb.instance.deleteVisit(v.id)) {
      _toast('Already synced or existing vehicle: cannot delete');
      await _refresh();
      return;
    }
    if (!mounted) return;
    setState(() {
      if (_last?.visit.id == v.id) _last = null;
      if (_editing?.id == v.id) {
        _editing = null;
        _ctrl.clear();
      }
    });
    await _refresh();
  }

  /// Fixes a plate. Only what this session's scan just created (a misread) can
  /// be replaced; a vehicle or visit that already existed is never overridden.
  Future<Visit> _fixPlate(Visit v, String np) async {
    final db = AppDb.instance;
    final exists = await db.hasVehicle(np, exact: true);
    final Visit r;
    if (_newVisit.contains(v.id)) {
      // misread vehicle -> replaced; existing vehicle -> kept as it is
      r = await db.updatePlate(v, np, keepOld: !_newVeh.contains(v.id));
      if (r.id != v.id) {
        _toast('Already scanned today');
        _newVisit.remove(v.id);
        _newVeh.remove(v.id);
      } else if (exists) {
        _newVeh.remove(v.id);
      } else {
        _newVeh.add(v.id);
      }
    } else {
      // the visit already existed: leave it, the new plate gets its own record
      final o = await db.scan(np, exact: true);
      if (o.isNew) {
        _newVisit.add(o.visit.id);
        if (!exists) _newVeh.add(o.visit.id);
      }
      r = o.visit;
    }
    return r;
  }

  void _startEdit(Visit v) {
    setState(() {
      _editing = v;
      _ctrl.text = v.plate;
      _ctrl.selection = TextSelection.collapsed(offset: v.plate.length);
    });
    _focus.requestFocus();
  }

  void _cancelEdit() {
    setState(() => _editing = null);
    _ctrl.clear();
    _focus.unfocus();
  }

  Future<void> _confirmEdit() async {
    final v = _editing;
    if (v == null) return;
    final plate = normalizePlate(_ctrl.text);
    if (plate.isEmpty) {
      _toast('Enter a plate number');
      return;
    }
    final fixed = await _fixPlate(v, plate);
    _ctrl.clear();
    _focus.unfocus();
    if (mounted) {
      setState(() {
        _last = ScanOutcome(fixed, isNew: false);
        _editing = null;
      });
    }
    await _refresh();
  }

  bool _paused() =>
      _editing != null ||
      DateTime.now().isBefore(_holdUntil) ||
      DateTime.now().isBefore(_scrollUntil);

  @override
  Widget build(BuildContext context) {
    final isHost = widget.mode == AppMode.host;
    final editing = _editing != null;
    final paidCount = _today.where((v) => v.paid).length;
    final unpaidCount = _today.length - paidCount;
    final total = _today.fold<double>(0, (s, v) => s + v.amount);

    return Scaffold(
      appBar: AppBar(
        title: Text(isHost ? 'Host · ${_p.name}' : 'Join'),
        actions: [
          ValueListenableBuilder<bool>(
            valueListenable: SyncService.instance.hostOn,
            builder: (_, on, __) => IconButton(
              icon: Icon(isHost
                  ? (on ? Icons.bluetooth_connected : Icons.bluetooth_disabled)
                  : Icons.sync),
              tooltip: isHost ? 'Sync' : 'Sync now',
              onPressed: isHost ? _openSync : _syncNow,
            ),
          ),
          if (!isHost)
            IconButton(
              icon: const Icon(Icons.logout),
              tooltip: 'End sync',
              onPressed: _endSync,
            ),
          if (isHost)
            IconButton(
              icon: const Icon(Icons.people),
              tooltip: 'Profiles',
              onPressed: () => Navigator.pushReplacement(
                context,
                MaterialPageRoute(
                    builder: (_) => const ProfilePage(onOpen: openHome)),
              ),
            ),
        ],
      ),
      body: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            if (_p.sectionPricing && _p.sections.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final s in _p.sections)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(s.name),
                        selected: _sec == s.id,
                        onSelected: (_) => setState(() => _section = s.id),
                      ),
                    ),
                ]),
              ),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _camOn = !_camOn),
              child: SizedBox(
                height: 48, // fixed, so the row doesn't grow when the torch button appears
                child: Row(
                  children: [
                    Icon(_camOn ? Icons.videocam : Icons.videocam_off),
                    const SizedBox(width: 8),
                    const Text('Camera'),
                    if (_camOn)
                      IconButton(
                        icon: Icon(_torch ? Icons.flash_on : Icons.flash_off),
                        onPressed: () => setState(() => _torch = !_torch),
                      ),
                    const Spacer(),
                    SlimSwitch(
                      value: _camOn,
                      onChanged: (v) => setState(() { _camOn = v; if (!v) _last = null; }),
                    ),
                  ],
                ),
              ),
            ),
            if (_camOn)
              ScanView(
                  onPlate: _onPlate,
                  isPaused: _paused,
                  torch: _torch,
                  sleepOn: _sleepTick),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ctrl,
                    focusNode: _focus,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: editing
                          ? 'Edit plate number'
                          : 'Plate number (manual)',
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => editing ? _confirmEdit() : _scan(),
                  ),
                ),
                if (editing)
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: _cancelEdit,
                  ),
                const SizedBox(width: 4),
                FilledButton(
                  onPressed: editing ? _confirmEdit : _scan,
                  child: Text(editing ? 'Confirm' : 'Scan'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_last != null) SizedBox(width: double.infinity, child: _resultCard(_last!)),
            const SizedBox(height: 16),
            ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Today: ${_today.length}'),
                  Text('Paid: $paidCount   Unpaid: $unpaidCount'),
                  if (_p.hasPrice) Text('₱${total.toStringAsFixed(0)}'),
                ],
              ),
              const Divider(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(left: 12),
                    child: Text('Recent', style: TextStyle(fontSize: 16)),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.list_alt),
                    label: const Text('View all data'),
                    onPressed: () {
                      _sleepTick.value++;
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => AllDataPage(profile: _p)),
                      ).then((_) { setState(() => _last = null); _refresh(); });
                    },
                  ),
                ],
              ),
              for (final v in _today.take(10)) _tile(v),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tile(Visit v) {
    final info = visitInfo(v, _p);
    return ListTile(
      leading: _p.color ? colorDot(v.color) : null,
      title: Text(v.plate),
      subtitle: info.isEmpty ? null : Text(info),
      onLongPress: v.paid && _p.extraPay && _p.hasPrice ? () => _extra(v) : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          v.paid
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  if (_p.extraPay && _p.hasPrice)
                    IconButton(
                      icon: const Icon(Icons.local_offer_outlined,
                          size: 18, color: Colors.black45),
                      tooltip: 'Extra payment',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _extra(v),
                    ),
                  const Chip(label: Text('PAID')),
                ])
              : TextButton(
                  onPressed: () => _payTap(v),
                  child: Text(payLabel(_p, v)),
                ),
          if (AppDb.instance.canDelete(v))
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: 'Delete',
            visualDensity: VisualDensity.compact,
            onPressed: () => _delete(v),
          ),
        ],
      ),
    );
  }

  Widget _colorView(Visit v) {
    final c = v.color;
    if (c == null || _recolorId == v.id) return _colorRow(v);
    return InkWell(
      onTap: () {
        _hold();
        setState(() => _recolorId = v.id);
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          colorDot(c, size: 24),
          const SizedBox(width: 8),
          Text(c[0].toUpperCase() + c.substring(1)),
          const SizedBox(width: 4),
          const Icon(Icons.edit, size: 14),
        ],
      ),
    );
  }

  Widget _colorRow(Visit v) => Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final e in kVehicleColors.entries)
            GestureDetector(
              onTap: () => _setColor(v, e.key),
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: e.value,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: v.color == e.key ? Colors.indigo : Colors.black26,
                    width: v.color == e.key ? 3 : 1,
                  ),
                ),
              ),
            ),
        ],
      );

  Future<void> _pickAlt(Visit v) async {
    _holdUntil = DateTime.now().add(const Duration(minutes: 2));
    final r = await showDialog<String>(
      context: context,
      builder: (d) => SimpleDialog(
        title: const Text('Other readings'),
        children: [
          for (final a in _alts)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(d, a),
              child: Text(a, style: const TextStyle(fontSize: 20)),
            ),
        ],
      ),
    );
    _hold();
    if (r == null) return;
    final fixed = await _fixPlate(v, r);
    if (mounted) {
      setState(() {
        _last = ScanOutcome(fixed, isNew: false);
        _alts = [];
      });
    }
    await _refresh();
  }

  Widget _resultCard(ScanOutcome out) {
    final v = out.visit;
    final info = visitInfo(v, _p);
    final color = _p.isExempt(v.plate) ? Colors.blue.shade100 : v.paid ? Colors.green.shade100 : Colors.red.shade100;
    return Card(
      color: color,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            InkWell(
              onTap: _alts.isEmpty ? null : () => _pickAlt(v),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(v.plate,
                      style: const TextStyle(
                          fontSize: 32, fontWeight: FontWeight.bold)),
                  if (_alts.isNotEmpty) const Icon(Icons.edit, size: 18),
                ],
              ),
            ),
            Text(
              _p.isExempt(v.plate) ? 'EXEMPT' : v.paid ? 'PAID' : 'UNPAID',
              style: const TextStyle(fontSize: 20),
            ),
            if (info.isNotEmpty) Text(info),
            if (_p.watchNote(v.plate) != null)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.red.shade700,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  _p.watchNote(v.plate)!.isEmpty
                      ? '⚠ WATCH PLATE'
                      : '⚠ WATCH: ${_p.watchNote(v.plate)}',
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.bold),
                ),
              ),
            if (out.isNew && !v.paid) const Text('New plate added'),
            if (_p.subscription && !v.paid && !_p.isExempt(v.plate))
              _EndedNote(key: ValueKey(v.id), plate: v.plate),
            if (!_p.isExempt(v.plate))
              UnpaidBadge(visit: v, profile: _p, onChanged: _applyVisit),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 6,
                children: [
                  for (final e in kVehicleTypes.entries)
                    VehicleIcon(
                      type: e.key,
                      selected: v.vtype == e.key,
                      onSelected: (_) => _setVtype(v, e.key),
                    ),
                ],
              ),
            ),
            if (_p.color)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _colorView(v),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (AppDb.instance.canDelete(v))
                  OutlinedButton(
                    onPressed: () => _editDialog(v),
                    child: const Text('Edit'),
                  ),
                  if (v.paid && _p.extraPay && _p.hasPrice)
                    OutlinedButton(
                      onPressed: () => _extra(v),
                      child: const Text('Extra ₱'),
                    ),
                  if (!v.paid)
                    FilledButton(
                      onPressed: () => _payTap(v),
                      child: Text(payLabel(_p, v)),
                    ),
                  if (AppDb.instance.canDelete(v))
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: 'Delete',
                    onPressed: () => _delete(v),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EndedNote extends StatefulWidget {
  final String plate;
  const _EndedNote({super.key, required this.plate});

  @override
  State<_EndedNote> createState() => _EndedNoteState();
}

class _EndedNoteState extends State<_EndedNote> {
  late final Future<int> _f = AppDb.instance.subEnded(widget.plate);

  @override
  Widget build(BuildContext context) => FutureBuilder<int>(
        future: _f,
        builder: (_, s) {
          final u = s.data ?? 0;
          if (u <= 0) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Subscription ended ${ymd(u)}',
              style: TextStyle(
                  color: Colors.orange.shade900,
                  fontWeight: FontWeight.bold,
                  fontSize: 13),
            ),
          );
        },
      );
}