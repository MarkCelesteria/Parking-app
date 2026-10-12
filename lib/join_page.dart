import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'db.dart';
import 'profile.dart';
import 'sync.dart';

/// Lists nearby Hosts that are syncing; tap one to copy its data to this phone.
class JoinPage extends StatefulWidget {
  final void Function(BuildContext, Profile) onOpen;
  const JoinPage({super.key, required this.onOpen});

  @override
  State<JoinPage> createState() => _JoinPageState();
}

class _JoinPageState extends State<JoinPage> {
  List<HostInfo> _hosts = [];
  String? _busy; // endpoint id being synced
  String? _pairedName;
  final _user = TextEditingController();

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((sp) {
      _user.text = sp.getString('join_user') ?? '';
      if (mounted) setState(() => _pairedName = sp.getString('paired_name'));
    });
    _search();
  }

  @override
  void dispose() {
    SyncService.instance.stopDiscover();
    super.dispose();
  }

  void _search() => SyncService.instance.discover((l) {
        if (mounted) setState(() => _hosts = l);
      });

  Future<void> _open() async {
    final p = await ProfileStore.load(0) ?? Profile.join();
    await AppDb.instance.use(p);
    if (mounted) widget.onOpen(context, p);
  }

  Future<void> _join(HostInfo h) async {
    final u = _user.text.trim();
    if (u.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Enter your username first')));
      return;
    }
    final sp = await SharedPreferences.getInstance();
    sp.setString('join_user', u);
    final paired = sp.getString('paired_host');
    if (paired != null && paired != h.key) {
      await AppDb.instance.use(await ProfileStore.load(0) ?? Profile.join());
      if (await AppDb.instance.hasUnsynced()) {
        if (!mounted) return;
        final go = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            title: const Text('Erase unsynced data?'),
            content: Text(
                'This phone has scans not sent to ${_pairedName ?? 'the previous host'} yet. Joining ${h.name} will erase them.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(d, false),
                  child: const Text('Cancel')),
              FilledButton(
                  onPressed: () => Navigator.pop(d, true),
                  child: const Text('Erase and join')),
            ],
          ),
        );
        if (go != true) return;
      }
    }
    if (!mounted) return;
    setState(() => _busy = h.endpointId);
    await SyncService.instance.stopDiscover();
    final ok = await SyncService.instance.joinSync(h);
    if (!mounted) return;
    setState(() => _busy = null);
    if (ok) {
      await _open();
    } else {
      _search();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Join')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Icon(Icons.bluetooth_searching, size: 64),
          const SizedBox(height: 12),
          ValueListenableBuilder<String>(
            valueListenable: SyncService.instance.status,
            builder: (_, s, __) => Center(
              child: Text(
                _hosts.isEmpty
                    ? (s.isEmpty ? 'Searching for nearby hosts...' : s)
                    : 'Tap a host to join',
                textAlign: TextAlign.center,
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Center(
            child: Text(
              'The Host must have its sync icon turned on.',
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _user,
            textCapitalization: TextCapitalization.words,
            maxLength: 20,
            decoration: const InputDecoration(
              labelText: 'Your username',
              prefixIcon: Icon(Icons.person),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          for (final h in _hosts)
            Card(
              child: ListTile(
                leading: const Icon(Icons.bluetooth),
                title: Text(h.name),
                subtitle: Text(_busy == h.endpointId ? 'Syncing...' : 'Tap to join'),
                onTap: _busy != null ? null : () => _join(h),
              ),
            ),
          const SizedBox(height: 16),
          if (_pairedName != null) OutlinedButton(
            onPressed: _busy != null ? null : _open,
            child: Text(_pairedName != null
                ? 'Open saved data ($_pairedName)'
                : 'Skip for now (scan only)'),
          ),
        ],
      ),
    );
  }
}