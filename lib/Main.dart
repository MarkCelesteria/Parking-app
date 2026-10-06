import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'all_data_page.dart';
import 'db.dart';
import 'mode.dart';
import 'plate.dart';
import 'profile.dart';
import 'profile_page.dart';
import 'scan_view.dart';
import 'visit_info.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Desktop (for testing on your laptop) needs the FFI database factory.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  final mode = await ModeStore.load();
  Profile? profile;
  if (mode == AppMode.host) {
    final slot = await ModeStore.loadSlot();
    if (slot != null) profile = await ProfileStore.load(slot);
  } else if (mode == AppMode.join) {
    profile = Profile.join();
  }
  if (profile != null) await AppDb.instance.use(profile);
  runApp(ParkingApp(mode, profile));
}

void openHome(BuildContext c, Profile p) => Navigator.pushReplacement(
    c,
    MaterialPageRoute(
        builder: (_) => HomePage(mode: AppMode.host, profile: p)));

class ParkingApp extends StatelessWidget {
  final AppMode? mode;
  final Profile? profile;
  const ParkingApp(this.mode, this.profile, {super.key});

  @override
  Widget build(BuildContext context) {
    final Widget home;
    if (mode == null) {
      home = const ModePage();
    } else if (profile == null) {
      home = const ProfilePage(onOpen: openHome);
    } else {
      home = HomePage(mode: mode!, profile: profile!);
    }
    return MaterialApp(
      title: 'Parking',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      home: home,
    );
  }
}

class ModePage extends StatelessWidget {
  const ModePage({super.key});

  Future<void> _pick(BuildContext c, AppMode m) async {
    await ModeStore.save(m);
    if (!c.mounted) return;
    if (m == AppMode.host) {
      Navigator.pushReplacement(c,
          MaterialPageRoute(builder: (_) => const ProfilePage(onOpen: openHome)));
    } else {
      final pr = Profile.join();
      await AppDb.instance.use(pr);
      if (!c.mounted) return;
      Navigator.pushReplacement(
          c, MaterialPageRoute(builder: (_) => HomePage(mode: m, profile: pr)));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Choose mode')),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton(
                  onPressed: () => _pick(context, AppMode.host),
                  child: const Text('Host (licensed)')),
              const SizedBox(height: 16),
              OutlinedButton(
                  onPressed: () => _pick(context, AppMode.join),
                  child: const Text('Join')),
            ],
          ),
        ),
      );
}

class HomePage extends StatefulWidget {
  final AppMode mode;
  final Profile profile;
  const HomePage({super.key, required this.mode, required this.profile});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _holdSec = 4; // camera pauses this long after a scan

  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  ScanOutcome? _last;
  List<Visit> _today = [];
  bool _camOn = false;
  Visit? _editing; // non-null = editing this record's plate
  DateTime _holdUntil = DateTime(2000);

  Profile get _p => widget.profile;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _hold() =>
      _holdUntil = DateTime.now().add(const Duration(seconds: _holdSec));

  Future<void> _refresh() async {
    final list = await AppDb.instance.todayList();
    if (mounted) setState(() => _today = list);
  }

  void _toast(String msg) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(msg)));

  Future<void> _scan() async {
    final plate = normalizePlate(_ctrl.text);
    if (plate.length < 4) {
      _toast('Enter a valid plate number');
      return;
    }
    final out = await AppDb.instance.scan(plate);
    _ctrl.clear();
    if (mounted) setState(() => _last = out);
    await _refresh();
  }

  /// Called by the camera for every confirmed plate.
  Future<void> _onPlate(String plate) async {
    HapticFeedback.mediumImpact();
    _hold();
    final out = await AppDb.instance.scan(plate);
    if (mounted) setState(() => _last = out);
    await _refresh();
  }

  Future<void> _pay(Visit v) async {
    final nv = await AppDb.instance.pay(v);
    _hold();
    if (!mounted) return;
    setState(() {
      if (_last?.visit.id == v.id) _last = ScanOutcome(nv, isNew: false);
      if (_editing?.id == v.id) _editing = nv;
    });
    await _refresh();
  }

  Future<void> _setColor(Visit v, String c) async {
    final nv = await AppDb.instance.setColor(v, c);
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
    if (plate.length < 4) {
      _toast('Enter a valid plate number');
      return;
    }
    final fixed = await AppDb.instance.updatePlate(v, plate);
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

  bool _paused() => _editing != null || DateTime.now().isBefore(_holdUntil);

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
          IconButton(
            icon: const Icon(Icons.swap_horiz),
            onPressed: () async {
              await ModeStore.clear();
              if (!mounted) return;
              Navigator.pushReplacement(context,
                  MaterialPageRoute(builder: (_) => const ModePage()));
            },
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Icon(_camOn ? Icons.videocam : Icons.videocam_off),
                const SizedBox(width: 8),
                const Text('Camera'),
                const Spacer(),
                Switch(
                  value: _camOn,
                  onChanged: (v) => setState(() => _camOn = v),
                ),
              ],
            ),
            if (_camOn) ScanView(onPlate: _onPlate, isPaused: _paused),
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
            if (_last != null) _resultCard(_last!),
            const SizedBox(height: 16),
            if (isHost) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Today: ${_today.length}'),
                  Text('Paid: $paidCount   Unpaid: $unpaidCount'),
                  if (_p.price > 0) Text('₱${total.toStringAsFixed(0)}'),
                ],
              ),
              const Divider(),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  icon: const Icon(Icons.list_alt),
                  label: const Text('Recent 10 · View all data'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => AllDataPage(profile: _p)),
                  ).then((_) => _refresh()),
                ),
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
      trailing: v.paid
          ? const Chip(label: Text('PAID'))
          : TextButton(
              onPressed: () => _pay(v),
              child: Text(payLabel(_p)),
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

  Widget _resultCard(ScanOutcome out) {
    final v = out.visit;
    final info = visitInfo(v, _p);
    final color = v.paid ? Colors.green.shade100 : Colors.red.shade100;
    return Card(
      color: color,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(
              v.plate,
              style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
            ),
            Text(
              v.paid ? 'PAID' : 'UNPAID',
              style: const TextStyle(fontSize: 20),
            ),
            if (info.isNotEmpty) Text(info),
            if (out.isNew && !v.paid) const Text('New plate added'),
            if (_p.color)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _colorRow(v),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton(
                    onPressed: () => _startEdit(v),
                    child: const Text('Edit'),
                  ),
                  if (!v.paid) ...[
                    const SizedBox(width: 12),
                    FilledButton(
                      onPressed: () => _pay(v),
                      child: Text(payLabel(_p)),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}