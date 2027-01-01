import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:permission_handler/permission_handler.dart';

import 'db.dart';
import 'profile.dart';
import 'settings.dart';
import 'plate.dart';
import 'visit_info.dart';

typedef DataRowMap = Map<String, Object?>;
final _db = AppDb.instance;
String cash(num cents) => '₱${(cents / 100).toStringAsFixed(2)}';
int? cents(String s) {
  final value = double.tryParse(s.trim());
  return value == null || !value.isFinite || value < 0 || value > 1e9
      ? null
      : (value * 100).round();
}

int discounted(int price, int discount, bool percent) =>
    (price - (percent ? (price * discount / 10000).round() : discount)).clamp(
      0,
      price,
    );
int get _now => DateTime.now().millisecondsSinceEpoch;
void _say(BuildContext c, String s) {
  if (c.mounted)
    ScaffoldMessenger.of(c)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(s)));
}

Future<String?> _ask(
  BuildContext context,
  String title, {
  bool money = false,
  String initial = '',
}) async {
  var text = initial;
  return showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: TextFormField(
        initialValue: text,
        autofocus: true,
        maxLength: 80,
        keyboardType: money
            ? const TextInputType.numberWithOptions(decimal: true)
            : TextInputType.text,
        textCapitalization: TextCapitalization.characters,
        onChanged: (s) => text = s,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(d),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (text.trim().isNotEmpty && (!money || cents(text) != null))
              Navigator.pop(d, text.trim());
          },
          child: const Text('Confirm'),
        ),
      ],
    ),
  );
}

Future<Visit?> collect(
  BuildContext context,
  Profile p,
  Visit visit, {
  double? price,
}) async {
  if (!p.canPay || visit.paid) return null;
  if (!p.usesCheckout) return _db.pay(visit, price: price);
  final base = ((price ?? dueNow(p, visit)) * 100).round();
  var method = 'Cash', discount = '', tender = '';
  var percent = false;
  final options = p.on('checkout') || p.on('shift');
  final qr = p.setting('qr');
  final charge = await showDialog<int>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (c, set) {
        final off = discount.isEmpty ? 0 : cents(discount);
        final amount = discounted(base, off ?? 0, percent);
        final paid = method != 'Cash' || tender.isEmpty
            ? amount
            : cents(tender);
        final ok =
            paid != null &&
            paid >= amount &&
            off != null &&
            off <= (percent ? 10000 : base);
        return AlertDialog(
          title: Text('Checkout · ${visit.plate}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(cash(amount), style: Theme.of(c).textTheme.headlineMedium),
                if (options) ...[
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    initialValue: method,
                    decoration: const InputDecoration(labelText: 'Paid by'),
                    items: [
                      for (final m in [
                        'Cash',
                        'GCash',
                        'Maya',
                        'Bank',
                        'Other',
                      ])
                        DropdownMenuItem(value: m, child: Text(m)),
                    ],
                    onChanged: (m) => set(() => method = m!),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Discount',
                      suffixIcon: TextButton(
                        onPressed: () => set(() => percent = !percent),
                        child: Text(percent ? '%' : '₱'),
                      ),
                    ),
                    onChanged: (v) => set(() => discount = v),
                  ),
                  if (method == 'Cash') ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: tender,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Received · ₱',
                        hintText: 'Exact amount',
                      ),
                      onChanged: (v) => set(() => tender = v),
                    ),
                    if (paid != null)
                      Text(
                        paid < amount
                            ? 'Insufficient cash'
                            : 'Change · ${cash(paid - amount)}',
                      ),
                  ],
                ],
                if (qr.isNotEmpty && (method != 'Cash' || !options)) ...[
                  Image.memory(base64Decode(qr), height: 180),
                  const Text(
                    'Check the transfer in your payment app before confirming.',
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: !ok ? null : () => Navigator.pop(d, amount),
              child: const Text('Confirm payment'),
            ),
          ],
        );
      },
    ),
  );
  if (charge == null) return null;
  final v = await _db.pay(
    visit,
    price: charge / 100,
    method: method,
    note: base == charge
        ? ''
        : 'Discount PHP ${((base - charge) / 100).toStringAsFixed(2)}',
  );
  if (identical(v, visit)) {
    _say(context, 'Record changed. Check its current payment.');
    return null;
  }
  if (p.on('receipts')) {
    final rows = await (await _db.store).query(
      'ledger',
      where: 'visit=? AND at=?',
      whereArgs: [v.id, v.paidAt],
      limit: 1,
    );
    if (rows.isNotEmpty && context.mounted)
      await _receipt(context, p, rows.first);
  }
  return v;
}

Future<void> _receipt(BuildContext c, Profile p, DataRowMap row) async {
  final lines = [
    p.setting('brand').isEmpty ? p.name : p.setting('brand'),
    if (p.setting('address').isNotEmpty) p.setting('address'),
    'ParkIT #${row["id"]} · ${row["plate"]}',
    '${ymd(row["at"] as int)}  ${hm(row["at"] as int)}',
    'PHP ${((row["cents"] as int) / 100).toStringAsFixed(2)}  ${row["method"]}',
    if (row['note'] != '') row['note'].toString(),
  ];
  final action = await showDialog<String>(
    context: c,
    builder: (d) => AlertDialog(
      title: const Text('Payment record'),
      content: Text(lines.join('\n')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(d),
          child: const Text('Done'),
        ),
        if (Platform.isAndroid)
          TextButton(
            onPressed: () => Navigator.pop(d, 'print'),
            child: const Text('Bluetooth'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(d, 'pdf'),
          child: const Text('Share PDF'),
        ),
      ],
    ),
  );
  if (action == null) return;
  try {
    if (action == 'pdf') {
      final doc = pw.Document();
      doc.addPage(
        pw.Page(
          build: (_) => pw.Column(
            children: [
              if (p.setting('logo').isNotEmpty)
                pw.Image(
                  pw.MemoryImage(base64Decode(p.setting('logo'))),
                  height: 64,
                ),
              for (final line in lines)
                pw.Padding(
                  padding: const pw.EdgeInsets.all(5),
                  child: pw.Text(line),
                ),
            ],
          ),
        ),
      );
      await Printing.sharePdf(
        bytes: await doc.save(),
        filename: 'ParkIT-${row["id"]}.pdf',
      );
    } else {
      await Permission.bluetoothConnect.request();
      final devices =
          await DevicePrefs.native.invokeMapMethod<String, String>(
            'printers',
          ) ??
          {};
      if (devices.isEmpty) {
        _say(c, 'Pair a Bluetooth ESC/POS printer in Android settings first.');
        return;
      }
      if (!c.mounted) return;
      final address = await showDialog<String>(
        context: c,
        builder: (d) => SimpleDialog(
          title: const Text('Choose printer'),
          children: [
            for (final e in devices.entries)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(d, e.key),
                child: Text(e.value),
              ),
          ],
        ),
      );
      if (address != null)
        await DevicePrefs.native.invokeMethod('print', {
          'address': address,
          'text':
              lines
                  .map((l) => l.replaceAll(RegExp(r'[^ -~]'), ' '))
                  .join('\n') +
              '\n\n\n\n',
        });
    }
  } catch (_) {
    _say(c, 'Could not send the receipt. Try again from Tools.');
  }
}

List<String> parkingSpaces(String config) {
  final spaces = <String>{};
  for (final zone in config.split(',')) {
    final parts = zone.split(':');
    if (parts.length != 2) continue;
    final name = normalizePlate(parts.first);
    final n = int.tryParse(parts.last.trim()) ?? 0;
    if (name.isEmpty) continue;
    for (var i = 1; i <= n && spaces.length < 1000; i++) {
      spaces.add('$name$i');
    }
  }
  return spaces.isEmpty
      ? List.generate(20, (i) => 'A${i + 1}')
      : spaces.toList();
}

Future<void> _assign(String space, String plate, String state) async {
  final d = await _db.store;
  if (state == 'free') {
    await d.delete('spaces', where: 'space=?', whereArgs: [space]);
  } else {
    await d.transaction((t) async {
      final conflict = await t.query(
        'spaces',
        where: 'space=? AND plate<>?',
        whereArgs: [space, plate],
      );
      if (conflict.isNotEmpty) throw StateError('Space occupied');
      await t.delete('spaces', where: 'plate=?', whereArgs: [plate]);
      await t.insert('spaces', {
        'space': space,
        'plate': plate,
        'state': state,
        'at': _now,
      });
    });
  }
  await _db.audit('$state · $plate · $space');
}

Future<void> handleParking(BuildContext c, Profile p, Visit v) async {
  final rows = await (await _db.store).query('spaces');
  final current = rows.where((r) => r['plate'] == v.plate).firstOrNull;
  final gate = p.setting('gate', 'ask');
  final free = parkingSpaces(p.setting('zones'))
      .where((s) => !rows.any((r) => r['space'] == s))
      .toList();
  if (!c.mounted) return;
  String? chosen;
  if (gate == 'out') {
    if (current == null) {
      _say(c, 'No space assigned to ${v.plate}');
      return;
    }
    chosen = 'Exit';
  } else if (current?['state'] == 'Reserved') {
    chosen = current!['space'] as String;
  } else if (gate == 'in') {
    if (current != null) {
      _say(c, 'Already in ${current["space"]}');
      return;
    }
    chosen = free.firstOrNull;
    if (chosen == null) {
      _say(c, 'Lot full · visit recorded without a space');
      return;
    }
  } else {
    chosen = await showModalBottomSheet<String>(
      context: c,
      showDragHandle: true,
      builder: (d) => SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '${v.plate} · ${current?["space"] ?? "Choose space"}',
              style: Theme.of(d).textTheme.titleLarge,
            ),
            if (current != null)
              FilledButton(
                onPressed: () => Navigator.pop(d, 'Exit'),
                child: const Text('Release space'),
              ),
            Text('${free.length} available'),
            Wrap(
              spacing: 8,
              children: [
                for (final s in free)
                  ActionChip(
                    label: Text(s),
                    onPressed: () => Navigator.pop(d, s),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
  if (chosen == null) return;
  final exit = chosen == 'Exit';
  final space = exit ? current!['space'] as String : chosen;
  await _assign(space, v.plate, exit ? 'free' : 'Parked');
  _say(c, '${v.plate} · $space ${exit ? "released" : "assigned"}');
}

class OperationsPage extends StatefulWidget {
  final Profile profile;
  const OperationsPage({super.key, required this.profile});
  @override
  State<OperationsPage> createState() => _OperationsState();
}

class _OperationsState extends State<OperationsPage> {
  Profile get p => widget.profile;
  List<DataRowMap> spaces = [],
      ledger = [],
      shifts = [],
      events = [],
      photos = [],
      subs = [];
  List<Visit> visits = [];
  String search = '';
  bool loading = true;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final d = await _db.store;
    if (p.on('parking')) spaces = await d.query('spaces');
    if (p.on('audit'))
      events = await d.query('activity', orderBy: 'id DESC', limit: 250);
    if (p.usesCheckout) ledger = await d.query('ledger', orderBy: 'id DESC');
    if (p.on('shift')) shifts = await d.query('shifts', orderBy: 'id DESC');
    if (p.on('reports')) visits = await _db.allVisits();
    if (p.on('reminders'))
      subs = await d.query(
        'subs',
        where: 'until BETWEEN ? AND ?',
        whereArgs: [_now, _now + 7 * 86400000],
        orderBy: 'until',
      );
    if (p.on('photo'))
      photos = await d.rawQuery(
        'SELECT ph.visit,ve.plate,v.day FROM photos ph JOIN visits v ON v.id=ph.visit JOIN vehicles ve ON ve.id=v.vehicle_id ORDER BY v.id DESC LIMIT 100',
      );
    if (mounted) setState(() => loading = false);
  }

  Future<void> spaceDialog(String space, DataRowMap? r) async {
    if (r == null) {
      final name = await _ask(context, 'Reserve $space for plate');
      if (name == null || normalizePlate(name).isEmpty) return;
      final plate = normalizePlate(name);
      if (spaces.any((r) => r['plate'] == plate)) {
        _say(context, 'Plate already has a space');
        return;
      }
      await _assign(space, plate, 'Reserved');
    } else {
      final result = await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('$space · ${r["plate"]}'),
          content: Text('${r["state"]} since ${hm(r["at"] as int)}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('Cancel'),
            ),
            if (r['state'] == 'Reserved')
              TextButton(
                onPressed: () => Navigator.pop(d, 'Parked'),
                child: const Text('Arrived'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(d, 'free'),
              child: const Text('Release'),
            ),
          ],
        ),
      );
      if (result == null) return;
      await _assign(space, r['plate'] as String, result);
    }
    await _load();
  }

  Widget parking() {
    final map = {for (final row in spaces) row['space'] as String: row};
    final slots = {...parkingSpaces(p.setting('zones')), ...map.keys};
    final cs = Theme.of(context).colorScheme;
    final limit = p.number('overstay');
    final overdue = spaces.where(
      (r) =>
          limit > 0 &&
          r['state'] == 'Parked' &&
          _now - (r['at'] as int) > limit * 60000,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${slots.length - map.length} free · ${spaces.where((r) => r["state"] == "Parked").length} parked · ${spaces.where((r) => r["state"] == "Reserved").length} reserved',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (overdue.isNotEmpty)
          Text(
            'Overstay · ${overdue.map((r) => r["space"]).join(", ")}',
            style: TextStyle(color: cs.error),
          ),
        const SizedBox(height: 10),
        TextField(
          decoration: const InputDecoration(
            labelText: 'Find plate or space',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (v) => setState(() => search = normalizePlate(v)),
        ),
        const SizedBox(height: 8),
        const Text('Tap an empty space to reserve it.'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final s in slots)
              if (s.contains(search) ||
                  '${map[s]?["plate"] ?? ""}'.contains(search))
                SizedBox(
                  width: 90,
                  child: FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      backgroundColor: map[s] == null
                          ? cs.surfaceContainerHighest
                          : map[s]!['state'] == 'Reserved'
                          ? cs.tertiaryContainer
                          : cs.primaryContainer,
                      foregroundColor: cs.onSurface,
                      padding: const EdgeInsets.all(8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => spaceDialog(s, map[s]),
                    child: Column(
                      children: [
                        Text(s),
                        FittedBox(child: Text('${map[s]?["plate"] ?? "Free"}')),
                        if (map[s]?['state'] == 'Reserved')
                          const Text(
                            'Reserved',
                            style: TextStyle(fontSize: 10),
                          ),
                      ],
                    ),
                  ),
                ),
          ],
        ),
      ],
    );
  }

  int expected(DataRowMap s) =>
      (s['opening'] as int) +
      ledger
          .where(
            (r) =>
                r['method'] == 'Cash' &&
                (r['at'] as int) >= (s['start'] as int),
          )
          .fold<int>(0, (n, r) => n + (r['cents'] as int));
  Future<void> shift(DataRowMap? current) async {
    final input = await _ask(
      context,
      current == null ? 'Opening cash · ₱' : 'Counted cash · ₱',
      money: true,
    );
    if (input == null) return;
    final db = await _db.store;
    if (current == null) {
      await db.insert('shifts', {'start': _now, 'opening': cents(input)});
      await _db.audit('Shift opened');
    } else {
      final total = expected(current);
      await db.update(
        'shifts',
        {'end': _now, 'expected': total, 'counted': cents(input)},
        where: 'id=? AND end IS NULL',
        whereArgs: [current['id']],
      );
      await _db.audit(
        'Shift closed · difference ${cash(cents(input)! - total)}',
      );
    }
    await _load();
  }

  Future<void> refund(DataRowMap r) async {
    final reason = await _ask(
      context,
      'Refund ${cash(r["cents"] as int)} · reason',
    );
    if (reason == null) return;
    final d = await _db.store;
    await d.transaction((t) async {
      if ((await t.query(
        'ledger',
        where: 'refund=?',
        whereArgs: [r['id']],
      )).isNotEmpty)
        return;
      await t.insert('ledger', {
        'at': _now,
        'visit': r['visit'],
        'plate': r['plate'],
        'cents': -(r['cents'] as int),
        'method': r['method'],
        'note': reason,
        'refund': r['id'],
      });
    });
    await _db.audit('Refund · ${r["plate"]} · $reason');
    await _load();
  }

  Widget payments() {
    final open = shifts.where((r) => r['end'] == null).firstOrNull;
    final reversed = ledger.map((r) => r['refund']).toSet();
    return Column(
      children: [
        if (p.on('shift')) ...[
          const Text(
            'Drawer totals include cash payments and refunds recorded at this Host checkout. Count other collections separately.',
          ),
          ListTile(
            title: Text(
              open == null
                  ? 'No open shift'
                  : 'Expected · ${cash(expected(open))}',
            ),
            trailing: FilledButton(
              onPressed: () => shift(open),
              child: Text(open == null ? 'Open shift' : 'Close shift'),
            ),
          ),
          for (final s in shifts.where((r) => r['end'] != null).take(5))
            ListTile(
              title: Text(
                'Closed ${ymd(s["end"] as int)} · ${hm(s["end"] as int)}',
              ),
              subtitle: Text(
                'Expected ${cash(s["expected"] as int)} · Counted ${cash(s["counted"] as int)}',
              ),
              trailing: Text(
                cash((s['counted'] as int) - (s['expected'] as int)),
              ),
            ),
        ],
        const Text(
          'Refunds are separate ledger entries. Original visit amounts remain in gross reports.',
        ),
        for (final r in ledger.take(150))
          ListTile(
            title: Text('${r["plate"]} · ${cash(r["cents"] as int)}'),
            subtitle: Text(
              '${ymd(r["at"] as int)} · ${r["method"]} · ${reversed.contains(r["id"]) ? "Refunded" : r["note"]}',
            ),
            onTap: () => _receipt(context, p, r),
            trailing:
                (r['cents'] as int) > 0 &&
                    !reversed.contains(r['id']) &&
                    r['method'] != 'Advance'
                ? TextButton(
                    onPressed: () => refund(r),
                    child: const Text('Refund'),
                  )
                : null,
          ),
        if (ledger.isEmpty)
          const ListTile(title: Text('No checkout payments yet')),
      ],
    );
  }

  Widget reports() {
    final today = _db.today();
    final previous = ymd(_now - 86400000);
    final dates = <String, int>{};
    final counts = <String, int>{};
    final hours = <int, int>{};
    final plates = <String, int>{};
    var unpaid = 0;
    for (final v in visits) {
      dates.update(
        v.day,
        (n) => n + (v.amount * 100).round(),
        ifAbsent: () => (v.amount * 100).round(),
      );
      counts.update(v.day, (n) => n + 1, ifAbsent: () => 1);
      final h = DateTime.fromMillisecondsSinceEpoch(v.scanAt).hour;
      hours.update(h, (n) => n + 1, ifAbsent: () => 1);
      plates.update(v.plate, (n) => n + 1, ifAbsent: () => 1);
      if (v.day == today && !v.paid) unpaid++;
    }
    final top = plates.entries.where((e) => e.value > 1).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final peak = hours.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final goal = p.number('goal') * 100;
    final total = dates[today] ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Today · ${counts[today] ?? 0} visits',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text('Yesterday · ${counts[previous] ?? 0} visits'),
        if (!p.simple) ...[
          Text(
            'Visit payments · ${cash(total)} today · ${cash(dates[previous] ?? 0)} yesterday',
          ),
          Text('Unpaid today · $unpaid'),
          if (goal > 0) ...[
            Text('Daily goal · ${cash(goal)}'),
            LinearProgressIndicator(
              value: (total / goal).clamp(0, 1).toDouble(),
            ),
          ],
        ],
        const Divider(),
        if (peak.isNotEmpty)
          Text(
            'Peak arrival hour · ${peak.first.key}:00 · ${peak.first.value} visits',
          ),
        const SizedBox(height: 10),
        const Text('Repeat visits · all retained records'),
        for (final e in top.take(5))
          ListTile(
            dense: true,
            title: Text(e.key),
            trailing: Text('${e.value} visits'),
          ),
        if (top.isEmpty) const Text('No repeat visits yet'),
        Wrap(
          spacing: 8,
          children: [
            for (final format in ['CSV', 'Excel'])
              OutlinedButton.icon(
                icon: const Icon(Icons.download),
                label: Text(format),
                onPressed: visits.isEmpty
                    ? null
                    : () async {
                        try {
                          final xlsx = format == 'Excel';
                          final content = exportVisits(visits, p.simple, xlsx);
                          final path = await FilePicker.platform.saveFile(
                            fileName: 'ParkIT-$today.${xlsx ? "xlsx" : "csv"}',
                            bytes: content,
                          );
                          if (path != null) {
                            if (Platform.isWindows ||
                                Platform.isLinux ||
                                Platform.isMacOS)
                              await File(path).writeAsBytes(content);
                            if (mounted) _say(context, 'Export saved');
                          }
                        } catch (e) {
                          if (mounted)
                            _say(context, 'Could not save report · $e');
                        }
                      },
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget panel(String title, IconData icon, Widget Function() body) => Card(
      child: ExpansionTile(
        key: PageStorageKey(title),
        leading: Icon(icon),
        title: Text(title),
        childrenPadding: const EdgeInsets.all(12),
        children: [Builder(builder: (_) => body())],
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tools'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (p.on('parking'))
                  panel('Parking spaces', Icons.local_parking, parking),
                if (p.usesCheckout)
                  panel('Checkout history', Icons.receipt_long, payments),
                if (p.on('reports'))
                  panel('Dashboard and exports', Icons.insights, reports),
                if (p.on('reminders') && !p.simple)
                  panel(
                    'Expiring this week · ${subs.length}',
                    Icons.notifications_outlined,
                    () => Column(
                      children: [
                        if (subs.isEmpty) const Text('No upcoming renewals'),
                        for (final s in subs)
                          ListTile(
                            title: Text('${s["plate"]}'),
                            trailing: Text(ymd(s['until'] as int)),
                          ),
                      ],
                    ),
                  ),
                if (p.on('photo'))
                  panel(
                    'Plate photos',
                    Icons.photo_library_outlined,
                    () => Column(
                      children: [
                        if (photos.isEmpty) const Text('No saved photos'),
                        for (final r in photos)
                          ListTile(
                            title: Text('${r["plate"]} · ${r["day"]}'),
                            onTap: () async {
                              final photo = await (await _db.store).query(
                                'photos',
                                where: 'visit=?',
                                whereArgs: [r['visit']],
                              );
                              if (!mounted || photo.isEmpty) return;
                              await showDialog(
                                context: context,
                                builder: (_) => Dialog(
                                  child: Image.memory(
                                    photo.first['jpeg'] as Uint8List,
                                  ),
                                ),
                              );
                            },
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (d) => AlertDialog(
                                    title: const Text('Delete photo?'),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(d),
                                        child: const Text('Cancel'),
                                      ),
                                      FilledButton(
                                        onPressed: () => Navigator.pop(d, true),
                                        child: const Text('Delete'),
                                      ),
                                    ],
                                  ),
                                );
                                if (ok == true) {
                                  await (await _db.store).delete(
                                    'photos',
                                    where: 'visit=?',
                                    whereArgs: [r['visit']],
                                  );
                                  await _load();
                                }
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                if (p.on('audit'))
                  panel(
                    'Activity log',
                    Icons.history,
                    () => Column(
                      children: [
                        if (events.isEmpty) const Text('No activity yet'),
                        for (final e in events)
                          ListTile(
                            title: Text('${e["detail"]}'),
                            subtitle: Text(
                              '${ymd(e["at"] as int)} ${hm(e["at"] as int)} · ${e["actor"]}',
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}

Uint8List exportVisits(List<Visit> visits, bool simple, bool xlsx) {
  final rows = <List<Object>>[
    [
      'Date',
      'Time',
      'Plate',
      'Type',
      if (!simple) ...['Amount PHP', 'Payment time'],
    ],
    for (final v in visits)
      [
        v.day,
        hm(v.scanAt),
        v.plate,
        v.vtype,
        if (!simple) ...[v.amount, if (v.paidAt != null) hm(v.paidAt!) else ''],
      ],
  ];
  if (!xlsx) {
    String cell(Object v) {
      var s = v.toString().replaceAll('"', '""');
      if (v is String && RegExp(r'^[\s=+@-]').hasMatch(s)) s = "'$s";
      return '"$s"';
    }

    return Uint8List.fromList(
      utf8.encode(
        '\ufeff${rows.map((r) => r.map(cell).join(",")).join("\r\n")}',
      ),
    );
  }
  const sheet = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
  const rel =
      'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
  const pkg = 'http://schemas.openxmlformats.org/package/2006/relationships';
  const mime = 'application/vnd.openxmlformats-officedocument.spreadsheetml';
  final zip = Archive();
  void add(String name, String data) {
    zip.addFile(ArchiveFile.string(name, data));
  }

  add(
    '[Content_Types].xml',
    '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="$mime.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="$mime.worksheet+xml"/></Types>',
  );
  add(
    '_rels/.rels',
    '<Relationships xmlns="$pkg"><Relationship Id="r1" Type="$rel/officeDocument" Target="xl/workbook.xml"/></Relationships>',
  );
  add(
    'xl/workbook.xml',
    '<workbook xmlns="$sheet" xmlns:r="$rel"><sheets><sheet name="Visits" sheetId="1" r:id="r1"/></sheets></workbook>',
  );
  add(
    'xl/_rels/workbook.xml.rels',
    '<Relationships xmlns="$pkg"><Relationship Id="r1" Type="$rel/worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
  );
  final xml = StringBuffer('<worksheet xmlns="$sheet"><sheetData>');
  for (final row in rows) {
    xml.write('<row>');
    for (final v in row) {
      xml.write(
        v is num
            ? '<c><v>$v</v></c>'
            : '<c t="inlineStr"><is><t>${htmlEscape.convert(v.toString())}</t></is></c>',
      );
    }
    xml.write('</row>');
  }
  add('xl/worksheets/sheet1.xml', '$xml</sheetData></worksheet>');
  return Uint8List.fromList(ZipEncoder().encode(zip));
}
