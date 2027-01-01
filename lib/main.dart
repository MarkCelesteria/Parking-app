import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'settings.dart';
import 'app_updates.dart';
import 'operations.dart';
import 'plate_review.dart';
import 'practice.dart';
import 'backup.dart';

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:vibration/vibration.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'all_data_page.dart';
import 'db.dart';
import 'join_page.dart';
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
  await DevicePrefs.load();
  // Desktop (for testing on your laptop) needs the FFI database factory.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final appData = Platform.environment['LOCALAPPDATA'];
    if (Platform.isWindows && appData != null) {
      final folder = await Directory('$appData/ParkIT/Profiles')
          .create(recursive: true);
      await databaseFactory.setDatabasesPath(folder.path);
    }
  }
  final backupError = await BackupService.daily();
  runApp(const ParkingApp());
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(Updates.onOpen());
  });
  if (backupError != null)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _messenger.currentState?.showSnackBar(
        SnackBar(content: Text(backupError)),
      );
    });
}

void openHome(BuildContext c, Profile p) => Navigator.pushReplacement(
  c,
  MaterialPageRoute(
    builder: (_) => HomePage(mode: AppMode.host, profile: p),
  ),
);

void openJoinHome(BuildContext c, Profile p) => Navigator.pushReplacement(
  c,
  MaterialPageRoute(
    builder: (_) => HomePage(mode: AppMode.join, profile: p),
  ),
);
final _messenger = GlobalKey<ScaffoldMessengerState>();

class ParkingApp extends StatelessWidget {
  const ParkingApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: DevicePrefs.changes,
      builder: (context, _, __) => MaterialApp(
        scaffoldMessengerKey: _messenger,
        debugShowCheckedModeBanner: false,
        themeMode: switch (DevicePrefs.theme) {
          'dark' => ThemeMode.dark,
          'light' => ThemeMode.light,
          _ => ThemeMode.system,
        },
        darkTheme: ThemeData(
          colorSchemeSeed: const Color(0xff387fba),
          brightness: Brightness.dark,
          inputDecorationTheme: const InputDecorationTheme(
            border: OutlineInputBorder(),
          ),
          useMaterial3: true,
        ),
        title: 'ParkIT',
        theme: ThemeData(
          colorSchemeSeed: const Color(0xff075c71),
          scaffoldBackgroundColor: const Color(0xfff5f8fa),
          inputDecorationTheme: const InputDecorationTheme(
            border: OutlineInputBorder(),
          ),
          cardTheme: const CardThemeData(
            elevation: 0,
            margin: EdgeInsets.symmetric(vertical: 5),
          ),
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
            final base = mq.size.width < designW
                ? mq.size.width / designW
                : 1.0;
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
      ),
    );
  }
}

class ModePage extends StatelessWidget {
  const ModePage({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget action(
      IconData icon,
      String label,
      String subtitle,
      Color color,
      Widget page,
    ) => Card(
      color: color,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () =>
            Navigator.push(context, MaterialPageRoute(builder: (_) => page)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              CircleAvatar(
                radius: 25,
                backgroundColor: cs.surface,
                child: Icon(icon, color: cs.primary),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(subtitle),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            tooltip: tr('General settings', 'Mga setting'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: () async {
              if (await DevicePrefs.authorize() && context.mounted) {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const GeneralSettings()),
                );
              }
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                children: [
                  ParkitLogo(size: 86, color: cs.primary),
                  Text.rich(
                    TextSpan(
                      style: const TextStyle(
                        fontSize: 40,
                        fontWeight: FontWeight.w800,
                      ),
                      children: [
                        const TextSpan(text: 'Park'),
                        TextSpan(
                          text: 'IT',
                          style: TextStyle(color: Colors.amber.shade700),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    tr('Parking made simple', 'Madaling pagtatala ng sasakyan'),
                  ),
                  const SizedBox(height: 32),
                  action(
                    Icons.qr_code_scanner,
                    tr('Host', 'Pangunahing telepono'),
                    tr(
                      'Scan plates and manage your records',
                      'Mag-scan at pamahalaan ang talaan',
                    ),
                    cs.primaryContainer,
                    const ProfilePage(onOpen: openHome),
                  ),
                  if (Platform.isAndroid)
                    action(
                      Icons.phonelink_ring_outlined,
                      tr('Join', 'Sumali'),
                      tr(
                        'Connect to a nearby Host',
                        'Kumonekta sa kalapit na Host',
                      ),
                      cs.secondaryContainer,
                      const JoinPage(onOpen: openJoinHome),
                    ),
                  const SizedBox(height: 24),
                  const UpdateLink(home: true),
                  TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const PrivacyPage()),
                    ),
                    child: Text(tr('Privacy & data', 'Pribasiya at datos')),
                  ),
                ],
              ),
            ),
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
  static const _holdSec = 1; // guard after manual edits or canceled dialogs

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

  final _newVisit = <int>{},
      _newVeh = <int>{}; // _newVeh: its vehicle was created by that scan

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

  TodaySummary _today = const TodaySummary();
  final _reloadPlates = ValueNotifier<int>(0);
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
    _scroll.addListener(() {
      if (_camOn &&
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
    _reloadPlates.dispose();
    _sleepTick.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onSync() {
    if (mounted) {
      _reloadPlates.value++;
      _refresh();
    }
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
            child: const Text('Deny'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Allow'),
          ),
        ],
      ),
    );
    return r == true;
  }

  Future<void> _openSync() async {
    if (!await DevicePrefs.authorize() || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => HostSyncPage(profile: _p)),
    );
  }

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
          'The host must be nearby. Your scans and paid marks are sent to it, then this phone is disconnected and its data removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('End sync'),
          ),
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
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const ModePage()),
      (_) => false,
    );
  }

  void _hold() => _holdUntil = DateTime.now().add(
    _p.on('continuous')
        ? const Duration(milliseconds: 300)
        : const Duration(seconds: _holdSec),
  );

  Future<void> _refresh() async {
    final list = await AppDb.instance.todaySummary();
    if (mounted) setState(() => _today = list);
  }

  void _toast(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  bool _scanning = false;
  bool get _editable => !_p.isJoin || !_p.on('noEdit');

  Future<void> _scan() async {
    final plate = normalizePlate(_ctrl.text);
    if (plate.isEmpty) {
      _toast('Enter a plate number');
      return;
    }
    await _record(plate, [], manual: true);
  }

  /// Hourly mode: scanning a vehicle that is already in asks for OUT (shows
  /// the time and fee); scanning one that already went out asks for IN again.
  Future<void> _timeAsk(ScanOutcome o) async {
    final v = o.visit;
    if (!_p.canPay || _p.mode != PayMode.hours || o.isNew || !mounted) return;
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
        content: Text(
          out
              ? 'In ${hm(v.scanAt)} · ${minText(mins)}'
                    '${_p.hasPrice ? '\nFee ₱${fee.toStringAsFixed(0)}' : ''}'
              : 'Already out at ${hm(v.paidAt!)}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('Cancel'),
          ),
          if (out && _p.customPay && _p.hasPrice)
            TextButton(
              onPressed: () => Navigator.pop(d, 'custom'),
              child: const Text('Custom'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(d, out ? 'out' : 'in'),
            child: Text(
              out
                  ? (_p.hasPrice ? 'Out ₱${fee.toStringAsFixed(0)}' : 'Out')
                  : 'In again',
            ),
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
    if (_p.on('voice')) {
      final warning = _p.watchNote(v.plate) != null
          ? 'Watch plate'
          : _p.simple
          ? 'Recorded'
          : v.paid
          ? 'Paid'
          : 'Unpaid';
      DevicePrefs.native
          .invokeMethod<void>(
            'speak',
            '${v.plate.split('').join(' ')}. $warning',
          )
          .catchError((_) {});
    }
    if (!_p.haptic || !Platform.isAndroid) return;
    if (_p.watchNote(v.plate) != null) {
      Vibration.vibrate(duration: 800);
    } else {
      _buzz(v.paid || _p.isExempt(v.plate) ? 1 : 2);
    }
  }

  /// Called by the camera for every confirmed plate.
  Future<String?> _onPlate(
    String plate,
    List<String> alts,
    Future<Uint8List> Function()? photo,
    bool review,
  ) => _record(plate, alts, photo: photo, review: review);

  Future<String?> _record(
    String plate,
    List<String> alts, {
    bool manual = false,
    Future<Uint8List> Function()? photo,
    bool review = false,
  }) async {
    if (_scanning) return null;
    _scanning = true;
    String? recorded;
    final activeSlot = _p.slot;
    try {
      _focus.unfocus();
      final db = AppDb.instance;
      if (_p.isJoin) SyncService.instance.resetAuto();
      final known = manual ? <String>{} : await db.savedReadings(plate, alts);
      final choices = <String>{plate, ...known, ...alts};
      if (!mounted || _p.slot != activeSlot) return null;
      if (!manual && (review || choices.length > 1 || _p.on('confirm'))) {
        final choice = await reviewPlate(
          context,
          plate,
          choices.toList(),
          saved: known,
        );
        if (choice == null || !mounted || _p.slot != activeSlot) return null;
        plate = choice;
      }
      final out = await db.scan(plate, exact: true, section: _sec);
      recorded = out.visit.plate;
      if (!mounted || _p.slot != activeSlot) return recorded;
      if (manual) _ctrl.clear();
      if (out.isNew) {
        _newVisit.add(out.visit.id);
        if (out.newVehicle) _newVeh.add(out.visit.id);
        if (manual && out.newVehicle) _reloadPlates.value++;
      } else {
        _newVisit.remove(out.visit.id);
        _newVeh.remove(out.visit.id);
      }
      setState(() {
        _last = out;
        _alts = _editable ? (choices..remove(out.visit.plate)).toList() : [];
      });
      _feedback(out.visit);
      if (out.isNew) {
        await db.audit('Recorded · $plate');
        if (photo != null && mounted && _p.slot == activeSlot) {
          try {
            final bytes = await photo();
            if (mounted && _p.slot == activeSlot) {
              await db.storePhoto(out.visit.id, bytes);
            }
          } catch (_) {
            if (mounted) _toast('Plate recorded. Photo could not be saved.');
          }
        }
      }
      if (!mounted || _p.slot != activeSlot) return recorded;
      await _timeAsk(out);
      if (mounted && _p.on('parking') && !_p.isJoin)
        await handleParking(context, _p, out.visit);
      await _refresh();
    } catch (e) {
      if (mounted) _toast('Could not complete scan · $e');
    } finally {
      _scanning = false;
      if (manual || recorded == null) {
        _hold();
      } else {
        // RepeatGuard handles a stationary car. Don't block the next vehicle.
        _holdUntil = DateTime.now().add(
          Duration(milliseconds: _p.on('continuous') ? 70 : 180),
        );
      }
    }
    return recorded;
  }

  Future<void> _pay(Visit v, {double? price}) async {
    if (!_p.canPay) return;
    final nv = await collect(context, _p, v, price: price);
    if (nv == null) return;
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
    final c = TextEditingController();
    final price = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Custom price · ${v.plate}'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Custom amount ₱ (0 = free)',
            hintText: 'Empty = ₱${dueNow(_p, v).toStringAsFixed(0)}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: const Text('Cancel'),
          ),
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
                  '${e.name} · ₱${e.price == e.price.truncateToDouble() ? e.price.toInt() : e.price}',
                ),
              ),
          ],
        ),
      );
      _hold();
      if (it == null) return;
      await _applyVisit(
        await AppDb.instance.addExtra(v, it.price, name: it.name),
      );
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
            onPressed: () => Navigator.pop(d),
            child: const Text('Cancel'),
          ),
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
    if (!_editable || !await DevicePrefs.authorize() || !mounted) return;
    _holdUntil = DateTime.now().add(const Duration(minutes: 2));
    final plate = TextEditingController(text: v.plate);
    final amt = TextEditingController(
      text: v.amount == 0
          ? ''
          : v.amount.toStringAsFixed(
              v.amount == v.amount.roundToDouble() ? 0 : 2,
            ),
    );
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
                if (_p.canPay && !_p.usesCheckout)
                  SlimSwitchTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Paid'),
                    value: paid,
                    onChanged: (x) => set(() => paid = x),
                  ),
                if (_p.canPay && !_p.usesCheckout && _p.hasPrice && paid)
                  TextField(
                    controller: amt,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Amount paid ₱',
                      hintText: v.paid
                          ? null
                          : 'Empty = ₱${_p.forSection(v.section).priceFor(type).toStringAsFixed(0)}',
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('Save'),
            ),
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
    if (_p.canPay && !_p.usesCheckout)
      cur = await AppDb.instance.editPay(cur, paid, a);
    await AppDb.instance.audit('Edited · ${v.plate} → ${cur.plate}');
    await _refresh();
    if (!mounted) return;
    final fresh = _today.recent.where((x) => x.id == cur.id);
    setState(
      () =>
          _last = ScanOutcome(fresh.isEmpty ? cur : fresh.first, isNew: false),
    );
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
    await AppDb.instance.audit('Type · ${v.plate} · $t');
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
    if (!_p.canRemove || !await DevicePrefs.authorize() || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Delete ${v.plate}?'),
        content: const Text(
          'Removes this scan record. Use it for mistaken scans.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete'),
          ),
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
    _reloadPlates.value++;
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
    if (mounted) _reloadPlates.value++;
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
    await AppDb.instance.audit('Corrected · ${v.plate} → ${fixed.plate}');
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
      _scanning ||
      _focus.hasFocus ||
      ModalRoute.of(context)?.isCurrent != true ||
      _editing != null ||
      DateTime.now().isBefore(_holdUntil) ||
      DateTime.now().isBefore(_scrollUntil);

  @override
  Widget build(BuildContext context) {
    final isHost = widget.mode == AppMode.host;
    final editing = _editing != null;
    final paidCount = _today.paid;
    final unpaidCount = _today.count - paidCount;
    final total = _today.amount;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isHost ? _p.name : '${tr("Join", "Kasama")} · ${_p.name}',
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (_p.hasTools)
            IconButton(
              icon: const Icon(Icons.dashboard_outlined),
              tooltip: 'Tools',
              onPressed: () async {
                if (!await DevicePrefs.authorize() || !mounted) return;
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => OperationsPage(profile: _p),
                  ),
                );
                if (mounted) {
                  setState(() => _last = null);
                  await _refresh();
                }
              },
            ),
          if (Platform.isAndroid)
            ValueListenableBuilder<bool>(
              valueListenable: SyncService.instance.hostOn,
              builder: (_, on, __) => IconButton(
                icon: Icon(
                  isHost
                      ? (on
                            ? Icons.bluetooth_connected
                            : Icons.bluetooth_disabled)
                      : Icons.sync,
                ),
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
                  builder: (_) => const ProfilePage(onOpen: openHome),
                ),
              ),
            ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                if (!_p.simple && _p.sectionPricing && _p.sections.isNotEmpty)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final s in _p.sections)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(s.name),
                              selected: _sec == s.id,
                              onSelected: (_) =>
                                  setState(() => _section = s.id),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (!Platform.isAndroid)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.science_outlined),
                      title: const Text('Practice scanning'),
                      subtitle: const Text(
                        'Try a photo or sample plate without changing records.',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PracticePage(profile: _p),
                        ),
                      ),
                    ),
                  )
                else
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => setState(() => _camOn = !_camOn),
                    child: SizedBox(
                      height: 48, // fixed, so the row doesn't grow when the torch button appears
                      child: Row(
                        children: [
                          Icon(_camOn ? Icons.videocam : Icons.videocam_off),
                          const SizedBox(width: 8),
                          Text(tr('Camera', 'Kamera')),
                          if (_camOn)
                            IconButton(
                              icon: Icon(
                                _torch ? Icons.flash_on : Icons.flash_off,
                              ),
                              onPressed: () => setState(() => _torch = !_torch),
                            ),
                          const Spacer(),
                          SlimSwitch(
                            value: _camOn,
                            onChanged: (v) => setState(() {
                              _camOn = v;
                              if (!v) _last = null;
                            }),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (_camOn)
                  ScanView(
                    reloadPlates: _reloadPlates,
                    onPlate: _onPlate,
                    isPaused: _paused,
                    torch: _torch,
                    sleepOn: _sleepTick,
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ctrl,
                        focusNode: _focus,
                        textCapitalization: TextCapitalization.characters,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.pin_outlined),
                          labelText: editing
                              ? 'Edit plate number'
                              : tr('Plate number', 'Numero ng plaka'),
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
                      child: Text(editing ? 'Confirm' : tr('Save', 'Itala')),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  alignment: Alignment.topCenter,
                  child: _last == null
                      ? const SizedBox(width: double.infinity)
                      : SizedBox(
                          width: double.infinity,
                          child: _resultCard(_last!),
                        ),
                ),
                const SizedBox(height: 16),
                if (_p.canBrowse) ...[
                  Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      Text('${tr("Today", "Ngayon")} · ${_today.count}'),
                      if (_p.simple) ...[
                        Text('${tr("Cars", "Kotse")} · ${_today.cars}'),
                        Text(
                          '${tr("Motorcycles", "Motor")} · ${_today.motorcycles}',
                        ),
                      ] else ...[
                        Text('Paid $paidCount · Unpaid $unpaidCount'),
                        if (_p.showPrices && _p.hasPrice && !DevicePrefs.locked)
                          Text('₱${total.toStringAsFixed(2)}'),
                      ],
                    ],
                  ),
                  const Divider(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        tr('Recent', 'Kamakailan'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.list_alt),
                        label: Text(tr('View all data', 'Lahat ng tala')),
                        onPressed: () async {
                          if (!await DevicePrefs.authorize() || !mounted)
                            return;
                          _sleepTick.value++;
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => AllDataPage(profile: _p),
                            ),
                          ).then((_) {
                            setState(() => _last = null);
                            _refresh();
                          });
                        },
                      ),
                    ],
                  ),
                  for (final v in _today.recent) _tile(v),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(Visit v) {
    final info = visitInfo(v, _p);
    return ListTile(
      leading: _p.color
          ? colorDot(v.color)
          : Icon(kVehicleIcons[v.vtype] ?? Icons.directions_car_outlined),
      onTap: () {
        setState(() {
          _alts = [];
          _last = ScanOutcome(v, isNew: false);
        });
        _scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      },
      title: Text(v.plate),
      subtitle: info.isEmpty ? null : Text(info),
      onLongPress: _p.canPay && v.paid && _p.extraPay && _p.hasPrice
          ? () => _extra(v)
          : _editable && !DevicePrefs.locked && !_p.isJoin
          ? () => _startEdit(v)
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_p.canPay)
            v.paid
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_p.extraPay && _p.hasPrice)
                        IconButton(
                          icon: const Icon(
                            Icons.local_offer_outlined,
                            size: 18,
                            color: Colors.black45,
                          ),
                          tooltip: 'Extra payment',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _extra(v),
                        ),
                      const Chip(label: Text('PAID')),
                    ],
                  )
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
    if (!await DevicePrefs.authorize() || !mounted) return;
    final r = await reviewPlate(context, v.plate, [v.plate, ..._alts]);
    _hold();
    if (r == v.plate) return;
    if (r == null) return;
    final fixed = await _fixPlate(v, r);
    await AppDb.instance.audit('Corrected · ${v.plate} → ${fixed.plate}');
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
    final colors = Theme.of(context).colorScheme;
    final color = _p.simple
        ? colors.primaryContainer
        : _p.isExempt(v.plate)
        ? colors.secondaryContainer
        : v.paid
        ? colors.tertiaryContainer
        : colors.errorContainer;
    return Card(
      color: color,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            InkWell(
              onTap: !_editable ? null : () => _pickAlt(v),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      v.plate,
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (_editable) const Icon(Icons.edit, size: 18),
                ],
              ),
            ),
            if (_p.simple)
              Text(
                out.isNew
                    ? tr('Recorded', 'Naitala')
                    : tr('Already recorded today', 'Naitala na ngayon'),
              )
            else
              Text(
                _p.isExempt(v.plate)
                    ? 'EXEMPT'
                    : v.paid
                    ? 'PAID'
                    : 'UNPAID',
                style: const TextStyle(fontSize: 20),
              ),
            if (info.isNotEmpty) Text(info),
            if (_p.watchNote(v.plate) != null)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.red.shade700,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  _p.watchNote(v.plate)!.isEmpty
                      ? '⚠ WATCH PLATE'
                      : '⚠ WATCH: ${_p.watchNote(v.plate)}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            if (out.isNew && !v.paid) const Text('New plate added'),
            if (_p.subscription && !v.paid && !_p.isExempt(v.plate))
              _EndedNote(key: ValueKey(v.id), plate: v.plate),
            if (_p.canPay && _p.canBrowse && !_p.isExempt(v.plate))
              UnpaidBadge(visit: v, profile: _p, onChanged: _applyVisit),
            if (_editable)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 6,
                  children: [
                    if (_p.simple)
                      for (final t in ['car', 'motorcycle'])
                        ChoiceChip(
                          avatar: Icon(kVehicleIcons[t], size: 20),
                          label: Text(
                            t == 'car'
                                ? tr('Car', 'Kotse')
                                : tr('Motorcycle', 'Motor'),
                          ),
                          selected: v.vtype == t,
                          onSelected: (_) => _setVtype(v, t),
                        )
                    else
                      for (final e in kVehicleTypes.entries)
                        VehicleIcon(
                          type: e.key,
                          selected: v.vtype == e.key,
                          onSelected: (_) => _setVtype(v, e.key),
                        ),
                  ],
                ),
              ),
            if (_p.color && _editable)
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
                  if (_editable && (!_p.isJoin || AppDb.instance.canDelete(v)))
                    OutlinedButton(
                      onPressed: () => _editDialog(v),
                      child: const Text('Edit'),
                    ),
                  if (_p.canPay && v.paid && _p.extraPay && _p.hasPrice)
                    OutlinedButton(
                      onPressed: () => _extra(v),
                      child: const Text('Extra ₱'),
                    ),
                  if (_p.canPay && !v.paid)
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
            fontSize: 13,
          ),
        ),
      );
    },
  );
}
