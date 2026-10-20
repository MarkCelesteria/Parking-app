import 'package:flutter/material.dart';

import 'profile.dart';

/// Create the extra payments a Host can add to a vehicle (reservation,
/// helmet...): a name and an amount. Edits the given list in place;
/// the profile form saves it.
class ExtraPage extends StatefulWidget {
  final List<ExtraItem> items;
  const ExtraPage({super.key, required this.items});

  @override
  State<ExtraPage> createState() => _ExtraPageState();
}

class _ExtraPageState extends State<ExtraPage> {
  List<ExtraItem> get _l => widget.items;

  String _peso(double x) => '₱${x == x.truncateToDouble() ? x.toInt() : x}';

  Future<void> _edit(int? i) async {
    final cur = i == null ? null : _l[i];
    final name = TextEditingController(text: cur?.name ?? '');
    final price = TextEditingController(
        text: cur == null ? '' : _peso(cur.price).substring(1));
    final r = await showDialog<ExtraItem>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(cur == null ? 'New extra payment' : 'Edit extra payment'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            TextField(
              controller: price,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount ₱'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final p = double.tryParse(price.text.trim());
              if (name.text.trim().isEmpty || p == null || p <= 0) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Enter a name and an amount')));
                return;
              }
              Navigator.pop(d, ExtraItem(name.text.trim(), p));
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (r == null) return;
    setState(() {
      if (i == null) {
        _l.add(r);
      } else {
        _l[i] = r;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Extra payments'),
        actions: [
          IconButton(
              icon: const Icon(Icons.add),
              tooltip: 'Add',
              onPressed: () => _edit(null)),
        ],
      ),
      body: _l.isEmpty
          ? const Center(child: Text('No extra payments yet. Tap + to add one.'))
          : ListView(
              children: [
                for (var i = 0; i < _l.length; i++)
                  ListTile(
                    leading: const Icon(Icons.local_offer_outlined),
                    title: Text(_l[i].name),
                    subtitle: Text(_peso(_l[i].price)),
                    onTap: () => _edit(i),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => setState(() => _l.removeAt(i)),
                    ),
                  ),
              ],
            ),
    );
  }
}