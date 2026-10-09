import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'db.dart';
import 'plate.dart';
import 'profile.dart';
import 'visit_info.dart';
import 'stats_page.dart';
import 'vehicles_page.dart';

/// Host-only: records of ONE day at a time, with filters and plate search.
class AllDataPage extends StatefulWidget {
  final Profile profile;
  const AllDataPage({super.key, required this.profile});

  @override
  State<AllDataPage> createState() => _AllDataPageState();
}

class _AllDataPageState extends State<AllDataPage> {
  List<Visit> _rows = [];
  Set<String> _days = {};
  late String _day = AppDb.instance.today();
  String _q = '';
  String? _type;
  bool _unpaid = false;
  String? _color; // color key, '' = no color set
  TimeOfDay? _from, _to;

  Profile get _p => AppDb.instance.profile;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool _match(Visit v) {
    if (_type != null && v.vtype != _type) return false;
    if (_p.isJoin && _unpaid && v.paid) return false;
    if (_color != null && (v.color ?? '') != _color) return false;
    if (_from != null && _to != null) {
      final t = DateTime.fromMillisecondsSinceEpoch(v.scanAt);
      final m = t.hour * 60 + t.minute;
      final a = _from!.hour * 60 + _from!.minute;
      final b = _to!.hour * 60 + _to!.minute;
      if (a <= b ? (m < a || m > b) : (m < a && m > b)) return false;
    }
    return true;
  }

  Future<void> _load() async {
    final days = await AppDb.instance.daysWithData();
    final all = (_unpaid && !_p.isJoin) ? await AppDb.instance.allUnpaid(q: _q) : await AppDb.instance.visitsOn(_day, q: _q);
    final r = all.where(_match).toList();
    if (mounted) {
      setState(() {
        _days = days.toSet();
        _rows = r;
      });
    }
  }

  Future<void> _exportPdf() async {
    final doc = pw.Document();
    final rows = _rows;
    doc.addPage(pw.MultiPage(
      build: (_) => [
        pw.Text('${_p.name} - $_day (${rows.length} records)',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 8),
        pw.TableHelper.fromTextArray(
          headers: ['Plate', 'Details', 'Status'],
          data: [
            for (final v in rows)
              [
                v.plate,
                visitInfo(v, _p).replaceAll('₱', 'P'),
                v.paid ? 'PAID' : 'UNPAID',
              ],
          ],
        ),
      ],
    ));
    await Printing.layoutPdf(
      onLayout: (PdfPageFormat f) => doc.save(),
      name: 'parking_$_day.pdf',
    );
  }

  Future<void> _pay(Visit v) async {
    double? price;
    if (_p.customPay && _p.hasPrice) {
      final c = TextEditingController();
      final t = await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('Custom price · ${v.plate}'),
          content: TextField(
            controller: c,
            autofocus: true,
            keyboardType:
                const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
                labelText: 'Custom amount ₱ (0 = free)',
                hintText:
                    'Empty = ₱${_p.priceFor(v.vtype).toStringAsFixed(0)}'),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(d),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final s = c.text.trim();
                if (s.isEmpty || double.tryParse(s) != null) {
                  Navigator.pop(d, s);
                }
              },
              child: const Text('Mark paid'),
            ),
          ],
        ),
      );
      if (t == null) return;
      if (t.isNotEmpty) price = double.parse(t);
    }
    await AppDb.instance.pay(v, price: price);
    await _load();
  }

  Future<void> _pickDay() async {
    if (_days.isEmpty || _p.isJoin) return;
    final list = _days.toList()..sort();
    final init = _days.contains(_day) ? _day : list.last;
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(init),
      firstDate: DateTime.parse(list.first),
      lastDate: DateTime.parse(list.last),
      selectableDayPredicate: (x) =>
          _days.contains(ymd(x.millisecondsSinceEpoch)),
    );
    if (d == null) return;
    _day = ymd(d.millisecondsSinceEpoch);
    _unpaid = false;
    _load();
  }

  Future<void> _pickTime() async {
    final a = await showTimePicker(
        context: context,
        initialTime: _from ?? const TimeOfDay(hour: 0, minute: 0),
        helpText: 'From');
    if (a == null || !mounted) return;
    final b = await showTimePicker(
        context: context,
        initialTime: _to ?? const TimeOfDay(hour: 23, minute: 59),
        helpText: 'To');
    if (b == null) return;
    _from = a;
    _to = b;
    _load();
  }

  Future<String?> _choose(String title, Map<String, Widget> opts) =>
      showDialog<String>(
        context: context,
        builder: (c) => SimpleDialog(
          title: Text(title),
          children: [
            for (final e in opts.entries)
              SimpleDialogOption(
                  onPressed: () => Navigator.pop(c, e.key), child: e.value),
          ],
        ),
      );

  Future<void> _pickType() async {
    final r = await _choose('Vehicle type', {
      for (final e in kVehicleTypes.entries)
        e.key: Row(children: [
          Icon(kVehicleIcons[e.key]),
          const SizedBox(width: 12),
          Text(e.value),
        ]),
    });
    if (r == null) return;
    _type = r;
    _load();
  }

  Future<void> _pickColor() async {
    final r = await _choose('Color', {
      '': Row(children: [
        colorDot(null),
        const SizedBox(width: 12),
        const Text('No color'),
      ]),
      for (final k in kVehicleColors.keys)
        k: Row(children: [
          colorDot(k),
          const SizedBox(width: 12),
          Text(k),
        ]),
    });
    if (r == null) return;
    _color = r;
    _load();
  }

  Widget _chip(String label, bool active, VoidCallback onTap,
      {VoidCallback? onClear}) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InputChip(
        label: Text(label),
        selected: active,
        onPressed: onTap,
        onDeleted: active && onClear != null ? onClear : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('All data (${_rows.length})'),
        actions: _p.isJoin ? [] : [
          IconButton(
            icon: const Icon(Icons.bar_chart),
            tooltip: 'Statistics',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => StatsPage(
                    profile: _p,
                    day: _unpaid ? AppDb.instance.today() : _day),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.directions_car),
            tooltip: 'Vehicles',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const VehiclesPage()),
            ).then((_) => setState(() {})),
          ),
          IconButton(
            icon: const Icon(Icons.picture_as_pdf),
            tooltip: 'Export PDF',
            onPressed: _rows.isEmpty ? null : _exportPdf,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: TextField(
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Search plate',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: (s) {
                _q = normalizePlate(s);
                _load();
              },
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                _chip(
                  (_unpaid && !_p.isJoin) ? 'All days' : _day == AppDb.instance.today() ? 'Today' : _day,
                  true,
                  _pickDay,
                ),
                _chip(
                  _type == null ? 'Type' : (kVehicleTypes[_type] ?? _type!),
                  _type != null,
                  _pickType,
                  onClear: () {
                    _type = null;
                    _load();
                  },
                ),
                _chip('Unpaid', _unpaid, () { _unpaid = !_unpaid; _load(); }),
                if (_p.scanTime)
                  _chip(
                    _from == null
                        ? 'Time'
                        : '${_from!.format(context)} - ${_to!.format(context)}',
                    _from != null,
                    _pickTime,
                    onClear: () {
                      _from = null;
                      _to = null;
                      _load();
                    },
                  ),
                if (_p.color)
                  _chip(
                    _color == null
                        ? 'Color'
                        : (_color!.isEmpty ? 'No color' : _color!),
                    _color != null,
                    _pickColor,
                    onClear: () {
                      _color = null;
                      _load();
                    },
                  ),
              ],
            ),
          ),
          Expanded(
            child: _rows.isEmpty
                ? const Center(child: Text('No records'))
                : ListView.builder(
                    itemCount: _rows.length,
                    itemBuilder: (_, i) {
                      final v = _rows[i];
                      return ListTile(
                        title: Text(v.plate),
                        subtitle: Text(_unpaid ? '${v.day}  ${visitInfo(v, _p)}' : visitInfo(v, _p)),
                        trailing: (v.paid || (v.day != AppDb.instance.today() && v.paidUntil > 0))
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
      ),
    );
  }
}