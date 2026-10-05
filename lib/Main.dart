import 'dart:io';

import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'db.dart';
import 'mode.dart';
import 'plate.dart';
import 'scan_page.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Desktop (for testing on your laptop) needs the FFI database factory.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  final mode = await ModeStore.load();
  runApp(ParkingApp(mode));
}

class ParkingApp extends StatelessWidget {
  final AppMode? mode;
  const ParkingApp(this.mode, {super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Parking',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      home: mode == null ? const ModePage() : HomePage(mode: mode!),
    );
  }
}

class ModePage extends StatelessWidget {
  const ModePage({super.key});

  Future<void> _pick(BuildContext c, AppMode m) async {
    await ModeStore.save(m);
    if (!c.mounted) return;
    Navigator.pushReplacement(
        c, MaterialPageRoute(builder: (_) => HomePage(mode: m)));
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
  const HomePage({super.key, required this.mode});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _ctrl = TextEditingController();
  ScanOutcome? _last;
  List<Visit> _today = [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final list = await AppDb.instance.todayList();
    if (mounted) setState(() => _today = list);
  }

  Future<void> _scan() async {
    final plate = normalizePlate(_ctrl.text);
    if (plate.length < 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid plate number')),
      );
      return;
    }
    final out = await AppDb.instance.scan(plate);
    _ctrl.clear();
    if (mounted) setState(() => _last = out);
    await _refresh();
  }

  Future<void> _camera() async {
    final plate = await Navigator.push<String>(
        context, MaterialPageRoute(builder: (_) => const ScanPage()));
    if (!mounted || plate == null) return;
    _ctrl.text = plate;
    await _scan();
  }

  Future<void> _pay(Visit v) async {
    await AppDb.instance.markPaid(v.id);
    if (_last?.visit.id == v.id) {
      setState(() => _last = ScanOutcome(v.asPaid(), isNew: false));
    }
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final isHost = widget.mode == AppMode.host;
    final paidCount = _today.where((v) => v.paid).length;
    final unpaidCount = _today.length - paidCount;

    return Scaffold(
      appBar: AppBar(
        title: Text(isHost ? 'Parking · Host' : 'Parking · Join'),
        actions: [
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
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ctrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Plate number (camera scan comes later)',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _scan(),
                  ),
                ),
                const SizedBox(width: 12),
                FilledButton(onPressed: _scan, child: const Text('Scan')),
                IconButton(
                  icon: const Icon(Icons.photo_camera),
                  onPressed: _camera,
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
                ],
              ),
              const Divider(),
              Expanded(
                child: ListView.builder(
                  itemCount: _today.length,
                  itemBuilder: (_, i) {
                    final v = _today[i];
                    return ListTile(
                      title: Text(v.plate),
                      trailing: v.paid
                          ? const Chip(label: Text('PAID'))
                          : TextButton(
                              onPressed: () => _pay(v),
                              child: const Text('Mark paid'),
                            ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _resultCard(ScanOutcome out) {
    final v = out.visit;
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
            if (out.isNew && !v.paid) const Text('New plate added'),
            if (!v.paid)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FilledButton(
                  onPressed: () => _pay(v),
                  child: const Text('Mark paid'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}