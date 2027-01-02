import 'settings.dart' show tr;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart' show PdfColor, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:file_picker/file_picker.dart';

import 'db.dart';
import 'operations.dart';
import 'parkit_logo.dart';
import 'plate.dart';
import 'profile.dart';
import 'visit_info.dart';
import 'stats_page.dart';
import 'vehicles_page.dart';

// ------------------------------------------------------------------ PDF look

final _ink = PdfColor.fromHex('#263238');
final _amber = PdfColor.fromHex('#FFA000');
final _grey = PdfColor.fromHex('#78909C');
final _soft = PdfColor.fromHex('#F4F6F8');
final _headGray = PdfColor.fromHex('#E3E6E9');
final _line = PdfColor.fromHex('#CFD8DC');
final _green = PdfColor.fromHex('#2E7D32');
final _red = PdfColor.fromHex('#C62828');

const _mon = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const _monFull = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// 2026-10-05 -> "5 Oct 2026"
String _nice(String d) =>
    '${int.parse(d.substring(8, 10))} ${_mon[int.parse(d.substring(5, 7)) - 1]} ${d.substring(0, 4)}';

/// 2026-10 -> "October 2026"
String _monthName(String ym) =>
    '${_monFull[int.parse(ym.substring(5, 7)) - 1]} ${ym.substring(0, 4)}';

/// 1250 -> "1,250", 1250.5 -> "1,250.50"
String _num(double x) {
  final s = x.abs().toStringAsFixed(x == x.roundToDouble() ? 0 : 2);
  final p = s.split('.');
  final w = p[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return '${x < 0 ? '-' : ''}$w${p.length > 1 ? '.${p[1]}' : ''}';
}

// the standard PDF font has no peso sign, so amounts are written as PHP
String _php(double x) => 'PHP ${_num(x)}';

String _stamp() {
  final n = DateTime.now();
  String t(int x) => x.toString().padLeft(2, '0');
  return '${n.day} ${_mon[n.month - 1]} ${n.year} ${t(n.hour)}:${t(n.minute)}';
}

PdfColor _statusColor(String s) => switch (s) {
  'PAID' => _green,
  'UNPAID' => _red,
  _ => _grey,
};

class _Col {
  final String head;
  final double flex;
  final bool right;
  final String Function(Visit) cell;
  const _Col(this.head, this.flex, this.right, this.cell);
}

/// Table with a dark header row (repeated on every page) and zebra rows.
/// [total] = the last row is a bold totals row.
pw.Widget _grid(
  List<String> head,
  List<double> flex,
  List<bool> right,
  List<List<String>> rows, {
  int statusCol = -1,
  bool total = false,
}) {
  pw.Widget cell(String t, int c, {bool bold = false, PdfColor? color}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
        child: pw.Text(
          t,
          textAlign: right[c] ? pw.TextAlign.right : pw.TextAlign.left,
          style: pw.TextStyle(
            fontSize: 9,
            fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            color: color,
          ),
        ),
      );

  return pw.Table(
    columnWidths: {
      for (var i = 0; i < flex.length; i++) i: pw.FlexColumnWidth(flex[i]),
    },
    border: pw.TableBorder(
      horizontalInside: pw.BorderSide(color: _line, width: 0.5),
      bottom: pw.BorderSide(color: _line, width: 0.5),
    ),
    children: [
      pw.TableRow(
        repeat: true,
        decoration: pw.BoxDecoration(color: _headGray),
        children: [
          for (var c = 0; c < head.length; c++)
            cell(head[c], c, bold: true, color: _ink),
        ],
      ),
      for (var r = 0; r < rows.length; r++)
        pw.TableRow(
          decoration: (total && r == rows.length - 1)
              ? pw.BoxDecoration(
                  border: pw.Border(top: pw.BorderSide(color: _ink, width: 1)),
                )
              : null,
          children: [
            for (var c = 0; c < head.length; c++)
              cell(
                rows[r][c],
                c,
                bold: total && r == rows.length - 1,
                color: c == statusCol ? _statusColor(rows[r][c]) : null,
              ),
          ],
        ),
    ],
  );
}

// -------------------------------------------------------------------- page

/// Host-only: records of ONE day at a time, with filters and plate search.
class AllDataPage extends StatefulWidget {
  final Profile profile;
  final bool resetOnOpen; // from the profile form: save PDF, then delete visits
  const AllDataPage({
    super.key,
    required this.profile,
    this.resetOnOpen = false,
  });

  @override
  State<AllDataPage> createState() => _AllDataPageState();
}

class _AllDataPageState extends State<AllDataPage> {
  List<Visit> _rows = [];
  int _total = 0, _generation = 0;
  bool _fetching = false;
  Timer? _debounce;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _generation++;
    _debounce?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Set<String> _days = {};
  late String _day = AppDb.instance.today();
  String _q = '';
  String? _type;
  bool _unpaid = false;
  String? _color; // color key, '' = no color set
  TimeOfDay? _from, _to;
  List<Map<String, Object?>> _notes = [];
  List<Map<String, Object?>> _exp = [];

  Profile get _p => AppDb.instance.profile;

  // in "Unpaid / all days" mode, notes belong to today
  String get _noteDay =>
      (_unpaid && !_p.isJoin) ? AppDb.instance.today() : _day;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_next);
    _load();
    if (widget.resetOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _exportAndResetRun();
        if (mounted) Navigator.pop(context);
      });
    }
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<({List<Visit> rows, int? total})> _page([Visit? before]) =>
      AppDb.instance.visitPage(
        day: _day,
        q: _q,
        unpaid: _unpaid,
        type: _type,
        color: _color,
        from: _from == null ? null : _from!.hour * 60 + _from!.minute,
        to: _to == null ? null : _to!.hour * 60 + _to!.minute,
        before: before,
      );

  Future<void> _next() async {
    if (!mounted ||
        _fetching ||
        _rows.isEmpty ||
        _rows.length >= _total ||
        !_scroll.hasClients ||
        _scroll.position.extentAfter > 600)
      return;
    final gen = _generation;
    _fetching = true;
    try {
      final page = await _page(_rows.last);
      if (!mounted || gen != _generation) return;
      setState(() {
        if (page.rows.isEmpty) _total = _rows.length;
        _rows.addAll(page.rows);
      });
    } finally {
      if (gen == _generation) _fetching = false;
    }
  }

  Future<void> _load() async {
    _debounce?.cancel();
    final gen = ++_generation;
    _fetching = true;
    final page = await _page();
    if (!mounted || gen != _generation) return;
    final days = await AppDb.instance.daysWithData();
    final notes = await AppDb.instance.notesOn(_noteDay);
    final exps = await AppDb.instance.dayExpensesOn(_noteDay);
    if (!mounted || gen != _generation) return;
    setState(() {
      _fetching = false;
      _days = days.toSet();
      _rows = page.rows;
      _total = page.total!;
      _notes = notes;
      _exp = exps;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _next());
  }

  // ------------------------------------------------------------ PDF export

  /// Exempt on the day of the visit (permanent, or "until" not passed then).
  bool _exemptOn(Visit v) {
    final alts = lookalikes(v.plate);
    for (final e in _p.exempt) {
      final p = e.split('|');
      if ((p.length < 2 || p[1].compareTo(v.day) >= 0) && alts.contains(p[0])) {
        return true;
      }
    }
    return false;
  }

  bool _paidV(Visit v) =>
      v.day == AppDb.instance.today() ? v.paid : v.paidUntil > 0;

  bool _subbed(Visit v) =>
      v.paidUntil > 0 && v.paidAt == null && v.amount == 0 && !_exemptOn(v);

  String _status(Visit v) => _exemptOn(v)
      ? 'EXEMPT'
      : _subbed(v)
      ? 'SUBSCRIBED'
      : _paidV(v)
      ? 'PAID'
      : 'UNPAID';

  /// yyyy-MM of every month from [a] to [b] (both yyyy-MM-dd).
  Iterable<String> _months(String a, String b) sync* {
    var m = DateTime(
      int.parse(a.substring(0, 4)),
      int.parse(a.substring(5, 7)),
      1,
    );
    final end = DateTime(
      int.parse(b.substring(0, 4)),
      int.parse(b.substring(5, 7)),
      1,
    );
    while (!m.isAfter(end)) {
      yield '${m.year}-${m.month.toString().padLeft(2, '0')}';
      m = DateTime(m.year, m.month + 1, 1);
    }
  }

  /// Asks: whole month, one day or a date range. Returns (from, to, label).
  Future<(String, String, String)?> _pickPeriod() async {
    if (_days.isEmpty) {
      _toast(tr('No records to export', 'Walang talang mailuluwas'));
      return null;
    }
    final list = _days.toList()..sort();
    final first = DateTime.parse(list.first);
    final last = DateTime.parse(list.last);
    final how = await _choose('Export PDF', {
      'month': Row(
        children: [
          Icon(Icons.calendar_month),
          SizedBox(width: 12),
          Text(tr('Whole month', 'Buong buwan')),
        ],
      ),
      'day': Row(
        children: [
          Icon(Icons.today),
          SizedBox(width: 12),
          Text(tr('One day', 'Isang araw')),
        ],
      ),
      'range': Row(
        children: [
          Icon(Icons.date_range),
          SizedBox(width: 12),
          Text(tr('Date range', 'Saklaw ng petsa')),
        ],
      ),
    });
    if (how == null || !mounted) return null;

    if (how == 'month') {
      final months = await AppDb.instance.monthTotals();
      if (!mounted) return null;
      final ym = await showDialog<String>(
        context: context,
        builder: (c) => SimpleDialog(
          title: Text(tr('Choose month', 'Pumili ng buwan')),
          children: [
            for (final m in months)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(c, m['m'] as String),
                child: Text(
                  '${_monthName(m['m'] as String)}  (${m['n']} days)',
                ),
              ),
          ],
        ),
      );
      if (ym == null) return null;
      return ('$ym-01', '$ym-31', _monthName(ym));
    }

    if (how == 'day') {
      final d = await showDatePicker(
        context: context,
        initialDate: DateTime.parse(_days.contains(_day) ? _day : list.last),
        firstDate: first,
        lastDate: last,
        selectableDayPredicate: (x) =>
            _days.contains(ymd(x.millisecondsSinceEpoch)),
      );
      if (d == null) return null;
      final k = ymd(d.millisecondsSinceEpoch);
      return (k, k, _nice(k));
    }

    var start = last.subtract(const Duration(days: 6));
    if (start.isBefore(first)) start = first;
    final r = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDateRange: DateTimeRange(start: start, end: last),
    );
    if (r == null) return null;
    final a = ymd(r.start.millisecondsSinceEpoch);
    final b = ymd(r.end.millisecondsSinceEpoch);
    return (a, b, a == b ? _nice(a) : '${_nice(a)} to ${_nice(b)}');
  }

  /// From the profile form: warn, save ALL visits as a PDF, then delete them.
  Future<void> _exportAndResetRun() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          tr(
            'Save as PDF and delete all visits?',
            'I-save bilang PDF at burahin lahat ng pagbisita?',
          ),
        ),
        content: const Text(
          'All visits of this profile are saved as a PDF file, then deleted from the app.\n\n'
          'A PDF cannot be imported back. After this, the deleted visits can NEVER be recovered digitally from the app, so keep the PDF safe.\n\n'
          'Vehicles, subscriptions, advance balances and sales records stay.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(tr('Cancel', 'Kanselahin')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(tr('Save PDF and delete', 'I-save ang PDF at burahin')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final visits = await AppDb.instance.allVisits();
    if (visits.isEmpty) {
      _toast(tr('No visits to delete', 'Walang pagbisitang buburahin'));
      return;
    }
    visits.sort((a, b) {
      final c = a.day.compareTo(b.day);
      return c != 0 ? c : a.scanAt.compareTo(b.scanAt);
    });
    final from = visits.first.day, to = visits.last.day;
    final subs = <String, double>{}, adv = <String, double>{};
    for (final ym in _months(from, to)) {
      subs.addAll(await AppDb.instance.subSalesInMonth(ym));
      adv.addAll(await AppDb.instance.advInMonth(ym));
    }
    _toast(tr('Creating PDF...', 'Ginagawa ang PDF…'));
    final doc = await _buildPdf(
      '${_nice(from)} to ${_nice(to)}',
      visits,
      subs,
      adv,
    );
    final bytes = await doc.save();
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'Save visits PDF',
      fileName: 'parkit_${from}_to_$to.pdf',
      bytes: bytes,
      type: FileType.any,
    );
    if (path == null) {
      _toast(
        tr(
          'PDF not saved. Visits were not deleted.',
          'Hindi na-save ang PDF. Nananatili ang mga pagbisita.',
        ),
      );
      return;
    }
    await AppDb.instance.resetVisits(AppDb.instance.profile.slot);
    _toast(
      tr(
        'PDF saved. Visits deleted.',
        'Na-save ang PDF at nabura ang mga pagbisita.',
      ),
    );
  }

  Future<void> _exportPdf() async {
    final pick = await _pickPeriod();
    if (pick == null || !mounted) return;
    final (from, to, label) = pick;

    final visits = <Visit>[];
    final subs = <String, double>{}, adv = <String, double>{};
    for (final ym in _months(from, to)) {
      visits.addAll(await AppDb.instance.visitsInMonth(ym));
      subs.addAll(await AppDb.instance.subSalesInMonth(ym));
      adv.addAll(await AppDb.instance.advInMonth(ym));
    }
    bool inRange(String d) => d.compareTo(from) >= 0 && d.compareTo(to) <= 0;
    visits.removeWhere((v) => !inRange(v.day));
    subs.removeWhere((k, _) => !inRange(k));
    adv.removeWhere((k, _) => !inRange(k));
    if (visits.isEmpty) {
      if (mounted)
        _toast(tr('No records in this period', 'Walang tala sa panahong ito'));
      return;
    }
    visits.sort((a, b) {
      final c = a.day.compareTo(b.day);
      return c != 0 ? c : a.scanAt.compareTo(b.scanAt);
    });

    final doc = await _buildPdf(label, visits, subs, adv);
    await Printing.layoutPdf(
      onLayout: (PdfPageFormat f) => doc.save(),
      name: 'parkit_${label.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}.pdf',
    );
  }

  Future<pw.Document> _buildPdf(
    String label,
    List<Visit> visits,
    Map<String, double> subs,
    Map<String, double> adv,
  ) async {
    final logo = _p.pdfLogo
        ? pw.MemoryImage(await parkitLogoPng(color: const Color(0xFF263238)))
        : null;
    final money = _p.hasPrice;
    final isHours = _p.mode == PayMode.hours;

    final status = {for (final v in visits) v.id: _status(v)};
    final days = <String, List<Visit>>{};
    for (final v in visits) {
      (days[v.day] ??= []).add(v);
    }
    int count(String s) => visits.where((v) => status[v.id] == s).length;
    final paidN = count('PAID');
    final unpaidN = count('UNPAID');
    final freeN = count('EXEMPT') + count('SUBSCRIBED');
    final visitMoney = visits.fold<double>(0, (a, v) => a + v.amount);
    final subMoney = subs.values.fold<double>(0, (a, b) => a + b);
    final advMoney = adv.values.fold<double>(0, (a, b) => a + b);
    final earned = visitMoney + subMoney + advMoney;
    final owed = visits
        .where((v) => status[v.id] == 'UNPAID')
        .fold<double>(0, (a, v) => a + v.due);

    // ---- pieces
    pw.Widget stat(String t, String value, {PdfColor? color}) => pw.Expanded(
      child: pw.Container(
        height: 48,
        padding: const pw.EdgeInsets.fromLTRB(10, 8, 8, 8),
        decoration: pw.BoxDecoration(
          color: _soft,
          border: pw.Border(left: pw.BorderSide(color: _amber, width: 3)),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.FittedBox(
              fit: pw.BoxFit.scaleDown,
              alignment: pw.Alignment.centerLeft,
              child: pw.Text(
                t.toUpperCase(),
                style: pw.TextStyle(
                  fontSize: 7,
                  color: _grey,
                  letterSpacing: 0.6,
                ),
              ),
            ),
            pw.SizedBox(height: 4),
            pw.FittedBox(
              fit: pw.BoxFit.scaleDown,
              alignment: pw.Alignment.centerLeft,
              child: pw.Text(
                value,
                style: pw.TextStyle(
                  fontSize: 14,
                  fontWeight: pw.FontWeight.bold,
                  color: color ?? _ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    pw.Widget heading(String t) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 18, bottom: 6),
      child: pw.Row(
        children: [
          pw.Container(width: 3, height: 11, color: _amber),
          pw.SizedBox(width: 6),
          pw.Text(
            t,
            style: pw.TextStyle(
              fontSize: 11,
              fontWeight: pw.FontWeight.bold,
              color: _ink,
            ),
          ),
        ],
      ),
    );

    final boxes = <pw.Widget>[
      stat('Records', '${visits.length}'),
      stat('Paid', '$paidN', color: _green),
      stat(
        'Unpaid',
        '$unpaidN${money && owed > 0 ? ' (${_php(owed)})' : ''}',
        color: unpaidN > 0 ? _red : _ink,
      ),
      if (freeN > 0) stat('Exempt / subscribed', '$freeN'),
      if (money) stat('Earned', _php(earned)),
    ];

    // earnings breakdown (only when there is more than visit money)
    final breakdown = <List<String>>[
      ['Parking and extras', _num(visitMoney)],
      if (subMoney != 0) ['Subscriptions sold', _num(subMoney)],
      if (advMoney != 0) ['Advance payments (net)', _num(advMoney)],
      ['Total earned', _num(earned)],
    ];

    // by vehicle type
    final typeRows = <List<String>>[];
    for (final e in kVehicleTypes.entries) {
      final l = visits.where((v) => v.vtype == e.key).toList();
      if (l.isEmpty) continue;
      typeRows.add([
        e.value,
        '${l.length}',
        if (money) _num(l.fold<double>(0, (a, v) => a + v.amount)),
      ]);
    }

    // per day
    final allDays = {...days.keys, ...subs.keys, ...adv.keys}.toList()..sort();
    final dayRows = <List<String>>[];
    for (final d in allDays) {
      final l = days[d] ?? const <Visit>[];
      int c(String s) => l.where((v) => status[v.id] == s).length;
      final e =
          l.fold<double>(0, (a, v) => a + v.amount) +
          (subs[d] ?? 0.0) +
          (adv[d] ?? 0.0);
      dayRows.add([
        _nice(d),
        '${l.length}',
        '${c('PAID')}',
        '${c('UNPAID')}',
        '${c('EXEMPT') + c('SUBSCRIBED')}',
        if (money) _num(e),
      ]);
    }
    dayRows.add([
      'Total',
      '${visits.length}',
      '$paidN',
      '$unpaidN',
      '$freeN',
      if (money) _num(earned),
    ]);

    // record list
    final multi = days.length > 1;
    final cols = <_Col>[
      if (multi) _Col('Date', 2.1, false, (v) => v.day),
      _Col('Plate', 2.2, false, (v) => v.plate),
      _Col('Type', 1.9, false, (v) => kVehicleTypes[v.vtype] ?? 'Car'),
      if (_p.scanTime) _Col('In', 1.2, false, (v) => hm(v.scanAt)),
      if (isHours) ...[
        _Col(
          'Out',
          1.2,
          false,
          (v) => v.paidAt != null && v.paidUntil > 0 ? hm(v.paidAt!) : '-',
        ),
        _Col(
          'Time',
          1.6,
          false,
          (v) => v.paidAt != null && v.paidUntil > 0
              ? minText(
                  ((v.paidAt! - v.scanAt) / 60000)
                      .ceil()
                      .clamp(1, 1 << 30)
                      .toInt(),
                )
              : '-',
        ),
      ] else if (_p.paidTime)
        _Col(
          'Paid at',
          1.3,
          false,
          (v) => v.paidAt != null ? hm(v.paidAt!) : '-',
        ),
      if (money)
        _Col('Amount', 1.5, true, (v) => v.amount > 0 ? _num(v.amount) : '-'),
      _Col('Status', 2.0, false, (v) => status[v.id]!),
    ];
    final recRows = [
      for (final v in visits) [for (final c in cols) c.cell(v)],
    ];

    // ---- document
    final doc = pw.Document(
      title: '${logo == null ? _p.name : 'ParkIT'} report - $label',
      author: logo == null ? _p.name : 'ParkIT',
    );
    doc.addPage(
      pw.MultiPage(
        pageTheme: pw.PageTheme(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.fromLTRB(36, 30, 36, 30),
        ),
        header: (_) => pw.Container(
          margin: const pw.EdgeInsets.only(bottom: 14),
          padding: const pw.EdgeInsets.only(bottom: 8),
          decoration: pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: _amber, width: 2)),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              if (logo != null) ...[
                pw.Image(logo, width: 34, height: 34),
                pw.SizedBox(width: 8),
              ],
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    logo != null ? 'ParkIT' : _p.name,
                    style: pw.TextStyle(
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                      color: _ink,
                    ),
                  ),
                  pw.Text(
                    'PARKING REPORT',
                    style: pw.TextStyle(
                      fontSize: 7,
                      color: _grey,
                      letterSpacing: 1,
                    ),
                  ),
                ],
              ),
              pw.Spacer(),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  if (logo != null)
                    pw.Text(
                      _p.name,
                      style: pw.TextStyle(
                        fontSize: 11,
                        fontWeight: pw.FontWeight.bold,
                        color: _ink,
                      ),
                    ),
                  pw.Text(
                    label,
                    style: pw.TextStyle(
                      fontSize: logo != null ? 9 : 11,
                      color: _grey,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        footer: (c) => pw.Padding(
          padding: const pw.EdgeInsets.only(top: 8),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'Generated ${_stamp()}',
                style: pw.TextStyle(fontSize: 8, color: _grey),
              ),
              pw.Text(
                'Page ${c.pageNumber} of ${c.pagesCount}',
                style: pw.TextStyle(fontSize: 8, color: _grey),
              ),
            ],
          ),
        ),
        build: (_) => [
          pw.Text(
            label,
            style: pw.TextStyle(
              fontSize: 22,
              fontWeight: pw.FontWeight.bold,
              color: _ink,
            ),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            '${visits.length} records on ${days.length} day${days.length == 1 ? '' : 's'}',
            style: pw.TextStyle(fontSize: 10, color: _grey),
          ),
          pw.SizedBox(height: 12),
          pw.Row(
            children: [
              for (var i = 0; i < boxes.length; i++) ...[
                if (i > 0) pw.SizedBox(width: 8),
                boxes[i],
              ],
            ],
          ),
          if (money && breakdown.length > 2) ...[
            heading('Earnings'),
            pw.SizedBox(
              width: 260,
              child: _grid(
                ['Source', 'PHP'],
                [3, 1.5],
                [false, true],
                breakdown,
                total: true,
              ),
            ),
          ],
          if (typeRows.length > 1) ...[
            heading('By vehicle type'),
            _grid(
              ['Vehicle type', 'Records', if (money) 'PHP'],
              [3, 1.5, if (money) 1.5],
              [false, true, if (money) true],
              typeRows,
            ),
          ],
          if (allDays.length > 1) ...[
            heading('Daily summary'),
            _grid(
              [
                'Date',
                'Records',
                'Paid',
                'Unpaid',
                'Exempt/Sub',
                if (money) 'PHP',
              ],
              [2.4, 1.2, 1, 1, 1.4, if (money) 1.6],
              [false, true, true, true, true, if (money) true],
              dayRows,
              total: true,
            ),
          ],
          heading('Records'),
          _grid(
            [for (final c in cols) c.head],
            [for (final c in cols) c.flex],
            [for (final c in cols) c.right],
            recRows,
            statusCol: cols.indexWhere((c) => c.head == 'Status'),
          ),
        ],
      ),
    );
    return doc;
  }

  // ------------------------------------------------------------------ rest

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
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: tr(
                'Custom amount ₱ (0 = free)',
                'Halaga ₱ (0 kung libre)',
              ),
              hintText: 'Empty = ₱${dueNow(_p, v).toStringAsFixed(0)}',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: Text(tr('Cancel', 'Kanselahin')),
            ),
            FilledButton(
              onPressed: () {
                final s = c.text.trim();
                if (s.isEmpty || double.tryParse(s) != null) {
                  Navigator.pop(d, s);
                }
              },
              child: Text(tr('Mark paid', 'Markahang bayad')),
            ),
          ],
        ),
      );
      if (t == null) return;
      if (t.isNotEmpty) price = double.parse(t);
    }
    if (!mounted || !_p.canPay) return;
    await collect(context, _p, v, price: price);
    await _load();
  }

  Future<void> _editAmount(Visit v) async {
    final c = TextEditingController(
      text: v.amount.toStringAsFixed(
        v.amount == v.amount.roundToDouble() ? 0 : 2,
      ),
    );
    final x = await showDialog<double>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Paid amount · ${v.plate}'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: tr('Amount paid ₱', 'Ibinayad ₱'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: Text(tr('Cancel', 'Kanselahin')),
          ),
          FilledButton(
            onPressed: () {
              final n = double.tryParse(c.text.trim());
              if (n != null && n >= 0) Navigator.pop(d, n);
            },
            child: Text(tr('Save', 'I-save')),
          ),
        ],
      ),
    );
    if (x == null) return;
    await AppDb.instance.setAmount(v.id, x);
    await _load();
  }

  Future<void> _extra(Visit v) async {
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
      if (it == null) return;
      await AppDb.instance.addExtra(v, it.price, name: it.name);
    } else {
      final c = TextEditingController();
      final x = await showDialog<double>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('Extra payment · ${v.plate}'),
          content: TextField(
            controller: c,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: tr('Amount ₱', 'Halaga ₱')),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: Text(tr('Cancel', 'Kanselahin')),
            ),
            FilledButton(
              onPressed: () {
                final n = double.tryParse(c.text.trim());
                if (n != null && n > 0) Navigator.pop(d, n);
              },
              child: Text(tr('Add', 'Idagdag')),
            ),
          ],
        ),
      );
      if (x == null) return;
      await AppDb.instance.addExtra(v, x);
    }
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
      helpText: 'From',
    );
    if (a == null || !mounted) return;
    final b = await showTimePicker(
      context: context,
      initialTime: _to ?? const TimeOfDay(hour: 23, minute: 59),
      helpText: 'To',
    );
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
                onPressed: () => Navigator.pop(c, e.key),
                child: e.value,
              ),
          ],
        ),
      );

  Future<void> _pickType() async {
    final r = await _choose('Vehicle type', {
      for (final e in kVehicleTypes.entries)
        e.key: Row(
          children: [
            Icon(kVehicleIcons[e.key]),
            const SizedBox(width: 12),
            Text(e.value),
          ],
        ),
    });
    if (r == null) return;
    _type = r;
    _load();
  }

  Future<void> _pickColor() async {
    final r = await _choose('Color', {
      '': Row(
        children: [
          colorDot(null),
          const SizedBox(width: 12),
          Text(tr('No color', 'Walang kulay')),
        ],
      ),
      for (final k in kVehicleColors.keys)
        k: Row(children: [colorDot(k), const SizedBox(width: 12), Text(k)]),
    });
    if (r == null) return;
    _color = r;
    _load();
  }

  Future<void> _addNote() async {
    final c = TextEditingController();
    final t = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(
          'Note · ${_noteDay == AppDb.instance.today() ? 'Today' : _noteDay}',
        ),
        content: TextField(
          controller: c,
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          maxLength: 500,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            hintText: tr('Kept for 1 month', 'Itinatago nang 1 buwan'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: Text(tr('Cancel', 'Kanselahin')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, c.text.trim()),
            child: Text(tr('Save', 'I-save')),
          ),
        ],
      ),
    );
    if (t == null || t.isEmpty) return;
    await AppDb.instance.addNote(_noteDay, t);
    await _load();
  }

  Future<void> _resolveNote(int id) async {
    await AppDb.instance.resolveNote(id);
    await _load();
  }

  Future<void> _addExpense() async {
    final n = TextEditingController();
    final a = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(
          'Expense · ${_noteDay == AppDb.instance.today() ? 'Today' : _noteDay}',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: n,
              autofocus: true,
              maxLength: 40,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: tr('Name', 'Pangalan')),
            ),
            TextField(
              controller: a,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: tr('Amount ₱', 'Halaga ₱'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: Text(tr('Cancel', 'Kanselahin')),
          ),
          FilledButton(
            onPressed: () {
              final v = double.tryParse(a.text.trim());
              if (n.text.trim().isEmpty || v == null || v <= 0) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      tr(
                        'Enter a name and an amount',
                        'Maglagay ng pangalan at halaga',
                      ),
                    ),
                  ),
                );
                return;
              }
              Navigator.pop(d, true);
            },
            child: Text(tr('Save', 'I-save')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await AppDb.instance.addDayExpense(
      _noteDay,
      n.text.trim(),
      double.parse(a.text.trim()),
    );
    await _load();
  }

  Future<void> _delExpense(int id) async {
    await AppDb.instance.deleteDayExpense(id);
    await _load();
  }

  Widget _expBox() {
    if (!_p.revenue || !_p.dayExp || _p.isJoin) {
      return const SizedBox.shrink();
    }
    final total = _exp.fold<double>(
      0,
      (s, r) => s + (r['amount'] as num).toDouble(),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '${tr("Expenses", "Gastos")} · ₱${total.toStringAsFixed(0)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: _addExpense,
                icon: const Icon(Icons.add),
                label: Text(tr('Add expense', 'Magdagdag ng gastos')),
              ),
            ],
          ),
          if (_exp.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 150),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final r in _exp)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(r['name'] as String),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('₱${(r['amount'] as num).toStringAsFixed(0)}'),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _delExpense(r['id'] as int),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _notesBox() => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '${tr("Notes", "Mga tala")} (${_notes.length})',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: _addNote,
              icon: const Icon(Icons.add),
              label: Text(tr('Add note', 'Magdagdag ng tala')),
            ),
          ],
        ),
        if (_notes.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final n in _notes)
                  NoteTile(
                    key: ValueKey(n['id']),
                    note: n,
                    onResolve: () => _resolveNote(n['id'] as int),
                  ),
              ],
            ),
          ),
      ],
    ),
  );

  Widget _chip(
    String label,
    bool active,
    VoidCallback onTap, {
    VoidCallback? onClear,
  }) {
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
        title: Text(tr('All data ($_total)', 'Lahat ng tala ($_total)')),
        actions: _p.isJoin || _p.simple
            ? []
            : [
                IconButton(
                  icon: const Icon(Icons.bar_chart),
                  tooltip: tr('Statistics', 'Estadistika'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => StatsPage(
                        profile: _p,
                        day: _unpaid ? AppDb.instance.today() : _day,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.directions_car),
                  tooltip: tr('Vehicles', 'Mga sasakyan'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const VehiclesPage()),
                  ).then((_) => setState(() {})),
                ),
                IconButton(
                  icon: const Icon(Icons.picture_as_pdf),
                  tooltip: tr('Export PDF', 'I-export ang PDF'),
                  onPressed: _exportPdf,
                ),
              ],
      ),
      body: LayoutBuilder(
        builder: (context, bounds) => Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: bounds.maxHeight * .68),
              child: SingleChildScrollView(
                primary: false,
                child: Column(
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
                          _generation++;
                          _fetching = true;
                          _debounce?.cancel();
                          _debounce = Timer(
                            const Duration(milliseconds: 160),
                            () {
                              if (_scroll.hasClients) _scroll.jumpTo(0);
                              _load();
                            },
                          );
                        },
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        children: [
                          _chip(
                            (_unpaid && !_p.isJoin)
                                ? tr('All days', 'Lahat ng araw')
                                : _day == AppDb.instance.today()
                                ? tr('Today', 'Ngayon')
                                : _day,
                            true,
                            _pickDay,
                          ),
                          _chip(
                            _type == null
                                ? tr('Type', 'Uri')
                                : (kVehicleTypes[_type] ?? _type!),
                            _type != null,
                            _pickType,
                            onClear: () {
                              _type = null;
                              _load();
                            },
                          ),
                          if (!_p.simple)
                            _chip(tr('Unpaid', 'Hindi bayad'), _unpaid, () {
                              _unpaid = !_unpaid;
                              _load();
                            }),
                          if (_p.scanTime)
                            _chip(
                              _from == null
                                  ? tr('Time', 'Oras')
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
                                  ? tr('Color', 'Kulay')
                                  : (_color!.isEmpty
                                        ? tr('No color', 'Walang kulay')
                                        : _color!),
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
                    if (_p.notesOn && !_p.isJoin) _notesBox(),
                    _expBox(),
                  ],
                ),
              ),
            ),
            Expanded(
              child: _rows.isEmpty
                  ? Center(child: Text(tr('No records', 'Walang tala')))
                  : ListView.builder(
                      controller: _scroll,
                      itemCount: _rows.length,
                      itemBuilder: (_, i) {
                        final v = _rows[i];
                        return ListTile(
                          title: Text(v.plate),
                          onTap:
                              (!_p.simple &&
                                  !_p.usesCheckout &&
                                  !_p.isJoin &&
                                  _p.hasPrice &&
                                  (v.paid ||
                                      (v.day != AppDb.instance.today() &&
                                          v.paidUntil > 0)))
                              ? () => _editAmount(v)
                              : null,
                          subtitle: Text(
                            _unpaid
                                ? '${v.day}  ${visitInfo(v, _p)}'
                                : visitInfo(v, _p),
                          ),
                          trailing: !_p.canPay
                              ? null
                              : (v.paid ||
                                    (v.day != AppDb.instance.today() &&
                                        v.paidUntil > 0))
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
                                        tooltip: tr(
                                          'Extra payment',
                                          'Dagdag na bayad',
                                        ),
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () => _extra(v),
                                      ),
                                    Chip(label: Text(tr('PAID', 'BAYAD'))),
                                  ],
                                )
                              : TextButton(
                                  onPressed: () => _pay(v),
                                  child: Text(
                                    tr('Mark paid', 'Markahang bayad'),
                                  ),
                                ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class NoteTile extends StatefulWidget {
  final Map<String, Object?> note;
  final VoidCallback onResolve;
  const NoteTile({super.key, required this.note, required this.onResolve});

  @override
  State<NoteTile> createState() => _NoteTileState();
}

class _NoteTileState extends State<NoteTile> {
  bool _open = false;

  String _t(int ms) => '${ymd(ms)} ${hm(ms)}';

  @override
  Widget build(BuildContext context) {
    final n = widget.note;
    final done = n['resolved_at'] != null;
    final made = n['created_at'] as int;
    return Card(
      margin: const EdgeInsets.only(top: 6),
      child: InkWell(
        onTap: () => setState(() => _open = !_open),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n['text'] as String,
                      maxLines: _open ? null : 3,
                      overflow: _open
                          ? TextOverflow.visible
                          : TextOverflow.ellipsis,
                      style: TextStyle(
                        decoration: done ? TextDecoration.lineThrough : null,
                        color: done ? Colors.black45 : null,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Created ${_t(made)}'
                      '${done ? ' · Resolved ${_t(n['resolved_at'] as int)}' : ''}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
              if (!done)
                IconButton(
                  icon: const Icon(Icons.check_circle_outline),
                  tooltip: tr('Resolve', 'Lutasin'),
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onResolve,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
