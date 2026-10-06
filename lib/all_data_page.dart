import 'package:flutter/material.dart';

import 'db.dart';
import 'plate.dart';
import 'profile.dart';
import 'visit_info.dart';

/// Host-only: every record, newest day first, with plate search.
class AllDataPage extends StatefulWidget {
    final Profile profile;
    const AllDataPage({super.key, required this.profile});

  @override
  State<AllDataPage> createState() => _AllDataPageState();
}

class _AllDataPageState extends State<AllDataPage> {
  List<Visit> _rows = [];
  String _q = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await AppDb.instance.allVisits(q: _q);
    if (mounted) setState(() => _rows = r);
  }

  Future<void> _pay(Visit v) async {
    await AppDb.instance.pay(v);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('All data (${_rows.length})')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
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
          Expanded(
            child: ListView.builder(
              itemCount: _rows.length,
              itemBuilder: (_, i) {
                final v = _rows[i];
                return ListTile(
                  title: Text(v.plate),
                  subtitle: Text('${v.day}  ${visitInfo(v, widget.profile)}'),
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
      ),
    );
  }
}