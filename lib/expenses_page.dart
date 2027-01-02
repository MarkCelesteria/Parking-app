import 'settings.dart' show tr;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'expense.dart';

String _fmt(double v) =>
    v == v.truncateToDouble() ? v.toInt().toString() : v.toString();

String _two(int n) => n.toString().padLeft(2, '0');

String _ymd(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

String expenseLabel(Expense e) {
  final v = _fmt(e.value);
  if (e.percent) return '$v% of revenue · from ${e.start}';
  final per = e.n == 1 ? e.unit : '${e.n} ${e.unit}s';
  return '₱$v every $per · from ${e.start}';
}

class ExpenseDialog extends StatefulWidget {
  final Expense? initial;
  const ExpenseDialog({super.key, this.initial});

  @override
  State<ExpenseDialog> createState() => _ExpenseDialogState();
}

class _ExpenseDialogState extends State<ExpenseDialog> {
  late final _name = TextEditingController(
    text: widget.initial?.name ?? 'Rent',
  );
  late final _value = TextEditingController(
    text: widget.initial == null ? '' : _fmt(widget.initial!.value),
  );
  late final _n = TextEditingController(text: '${widget.initial?.n ?? 1}');
  late bool _pct = widget.initial?.percent ?? false;
  late String _unit = widget.initial?.unit ?? 'month';
  late String _start = widget.initial?.start ?? _ymd(DateTime.now());

  Future<void> _pickStart() async {
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_start),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (d != null) setState(() => _start = _ymd(d));
  }

  void _save() {
    final v = double.tryParse(_value.text.trim()) ?? 0;
    final n = int.tryParse(_n.text.trim()) ?? 0;
    final name = _name.text.trim();
    if (name.isEmpty || v <= 0 || (_pct && v >= 100) || (!_pct && n < 1)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Enter a name and valid numbers',
              'Maglagay ng pangalan at wastong mga bilang',
            ),
          ),
        ),
      );
      return;
    }
    Navigator.pop(
      context,
      Expense(
        name: name,
        value: v,
        start: _start,
        percent: _pct,
        n: _pct ? 1 : n,
        unit: _unit,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.initial == null ? 'Add expense' : 'Edit expense'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              decoration: InputDecoration(labelText: tr('Name', 'Pangalan')),
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: false,
                  label: Text(tr('Fixed ₱', 'Takdang halaga ₱')),
                ),
                ButtonSegment(
                  value: true,
                  label: Text(tr('% of revenue', '% ng kita')),
                ),
              ],
              selected: {_pct},
              onSelectionChanged: (s) => setState(() => _pct = s.first),
            ),
            TextField(
              controller: _value,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: _pct ? 'Percent' : 'Amount ₱',
              ),
            ),
            if (!_pct)
              Row(
                children: [
                  Text(tr('Every', 'Bawat')),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 56,
                    child: TextField(
                      controller: _n,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    ),
                  ),
                  const SizedBox(width: 8),
                  DropdownButton<String>(
                    value: _unit,
                    items: [
                      DropdownMenuItem(
                        value: 'day',
                        child: Text(tr('day(s)', 'araw')),
                      ),
                      DropdownMenuItem(
                        value: 'month',
                        child: Text(tr('month(s)', 'buwan')),
                      ),
                      DropdownMenuItem(
                        value: 'year',
                        child: Text(tr('year(s)', 'taon')),
                      ),
                    ],
                    onChanged: (v) => setState(() => _unit = v ?? 'month'),
                  ),
                ],
              ),
            TextButton.icon(
              onPressed: _pickStart,
              icon: const Icon(Icons.event),
              label: Text('Starts $_start'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel', 'Kanselahin')),
        ),
        FilledButton(onPressed: _save, child: Text(tr('Save', 'I-save'))),
      ],
    );
  }
}
