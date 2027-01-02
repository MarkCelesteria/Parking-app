import 'settings.dart' show tr;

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
    final p = await ProfileStore.load(0);
    if (p == null || !p.isJoin || p.name.trim().isEmpty || !mounted) return;
    await AppDb.instance.use(p);
    if (mounted) widget.onOpen(context, p);
  }

  Future<void> _join(HostInfo h) async {
    final u = _user.text.trim();
    if (u.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('Enter your username first', 'Ilagay muna ang iyong username'),
          ),
        ),
      );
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
            title: Text(
              tr(
                'Erase unsynced data?',
                'Burahin ang hindi pa naipapadalang tala?',
              ),
            ),
            content: Text(
              'This phone has scans not sent to ${_pairedName ?? 'the previous host'} yet. Joining ${h.name} will erase them.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: Text(tr('Cancel', 'Kanselahin')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(d, true),
                child: Text(tr('Erase and join', 'Burahin at sumali')),
              ),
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
      appBar: AppBar(title: Text(tr('Join', 'Sumali'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Icon(Icons.bluetooth_searching, size: 64),
          const SizedBox(height: 12),
          ValueListenableBuilder<String>(
            valueListenable: SyncService.instance.status,
            builder: (_, s, _) => Center(
              child: Text(
                _hosts.isEmpty
                    ? (s.isEmpty
                          ? tr(
                              'Searching for nearby hosts...',
                              'Naghahanap ng Host…',
                            )
                          : s)
                    : tr('Tap a host to join', 'Pumili ng Host para sumali'),
                textAlign: TextAlign.center,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: Text(
              tr(
                'The Host must have its sync icon turned on.',
                'Kailangang buksan ng Host ang sync.',
              ),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _user,
            textCapitalization: TextCapitalization.words,
            maxLength: 20,
            decoration: InputDecoration(
              labelText: tr('Your username', 'Iyong username'),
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
                subtitle: Text(
                  _busy == h.endpointId
                      ? tr('Syncing...', 'Nagsi-sync…')
                      : tr('Tap to join', 'Pindutin para sumali'),
                ),
                onTap: _busy != null ? null : () => _join(h),
              ),
            ),
          const SizedBox(height: 16),
          if (_pairedName != null)
            OutlinedButton(
              onPressed: _busy != null ? null : _open,
              child: Text(
                tr(
                  'Open saved data ($_pairedName)',
                  'Buksan ang tala ($_pairedName)',
                ),
              ),
            ),
        ],
      ),
    );
  }
}
