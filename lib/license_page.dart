import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import 'license.dart';

/// Shows this phone's Device ID and license status, and imports a license code.
/// [onValid] runs after a successful import (used to continue into Host).
class LicensePage extends StatefulWidget {
  final void Function(BuildContext)? onValid;
  const LicensePage({super.key, this.onValid});

  @override
  State<LicensePage> createState() => _LicensePageState();
}

class _LicensePageState extends State<LicensePage> {
  final _code = TextEditingController();
  String _id = '';
  LicenseStatus? _st;
  String? _err;
  bool _saved = false;
  String? _war;

  static const _email = 'parkit.support@gmail.com';

  static const _benefits = [
    'Free bug fixes',
    'Free updates',
    'New features and upgrades at 50% off',
    'One free phone switch or license re-issue (after a reinstall, or a broken phone with proof)',
    'Help restoring your backup after a reinstall or phone change',
    'Setup help (profile, rates, subscriptions, Host/Join sync)',
    'Priority support',
    'Free plate-format updates when a plate style fails to scan',
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = await LicenseService.deviceId();
    final st = await LicenseService.status();
    final war = await LicenseService.warrantyUntil();
    if (mounted) {
      setState(() {
        _id = id;
        _st = st;
        _war = war;
      });
    }
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    if (d?.text != null && mounted) setState(() => _code.text = d!.text!);
  }

  Future<void> _import() async {
    final err = await LicenseService.import(_code.text);
    await _load();
    if (!mounted) return;
    setState(() {
      _err = err;
      _saved = err == null;
    });
    if (err == null && (_st?.ok ?? false)) {
      _code.clear();
      widget.onValid?.call(context);
    }
  }

  Future<void> _fake() async {
    String ymd(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final r = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Fake license (debug only)'),
        children: [
          for (final o in const {
            'PERM': 'Permanent',
            '1': '1 day',
            '7': '7 days',
            '30': '30 days',
            'date': 'Pick end date...',
          }.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, o.key),
              child: Text(o.value),
            ),
        ],
      ),
    );
    if (r == null || !mounted) return;
    String exp;
    if (r == 'PERM') {
      exp = 'PERM';
    } else if (r == 'date') {
      final d = await showDatePicker(
        context: context,
        initialDate: DateTime.now(),
        firstDate: DateTime.now(),
        lastDate: DateTime(2100),
      );
      if (d == null) return;
      exp = ymd(d);
    } else {
      exp = ymd(DateTime.now().add(Duration(days: int.parse(r) - 1)));
    }
    await LicenseService.setDebugLicense(exp);
    await _load();
    if (mounted && (_st?.ok ?? false)) widget.onValid?.call(context);
  }

  Future<void> _contact() async {
    final r = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Copy email'),
              onTap: () => Navigator.pop(c, 'copy'),
            ),
            ListTile(
              leading: const Icon(Icons.email_outlined),
              title: const Text('Send email'),
              onTap: () => Navigator.pop(c, 'mail'),
            ),
          ],
        ),
      ),
    );
    if (r == null || !mounted) return;
    if (r == 'copy') {
      await Clipboard.setData(const ClipboardData(text: _email));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Email copied')));
    } else {
      final uri = Uri.parse('mailto:$_email'
          '?subject=${Uri.encodeComponent('ParkIT license request')}'
          '&body=${Uri.encodeComponent('Device ID: $_id')}');
      final ok = await launchUrl(uri);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('No email app found')));
      }
    }
  }

  Widget _warranty() {
    final w = _war;
    final end = w == null ? null : DateTime.tryParse(w);
    final n = DateTime.now();
    final left = end == null
        ? 0
        : end.difference(DateTime(n.year, n.month, n.day)).inDays + 1;
    final valid = left > 0;
    return Card(
      child: ExpansionTile(
        leading: Icon(Icons.shield_outlined,
            color: valid ? Colors.green.shade700 : Colors.grey),
        title: Text(end == null
            ? 'No warranty'
            : valid
                ? 'Warranty until $w ($left day${left == 1 ? '' : 's'} left)'
                : 'Warranty expired $w'),
        subtitle: const Text('Tap to see what is included'),
        children: [
          for (final b in _benefits)
            ListTile(
              dense: true,
              leading: const Icon(Icons.check, size: 18),
              title: Text(b),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Text(
              end == null
                  ? 'The warranty starts once you buy a license.'
                  : 'These apply while the warranty is valid.',
              style: TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: Colors.grey.shade600),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = _st;
    return Scaffold(
      appBar: AppBar(title: const Text('License')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: Icon(
                st?.ok == true ? Icons.verified : Icons.lock_outline,
                color: st?.ok == true ? Colors.green.shade700 : Colors.red.shade700,
              ),
              title: Text(st?.text ?? '...'),
              subtitle: const Text('Host needs a license. Join works without one.'),
            ),
          ),
          _warranty(),
          Card(
            child: ListTile(
              leading: const Icon(Icons.email_outlined),
              title: const Text('Contact'),
              subtitle: const Text(_email),
              trailing: const Icon(Icons.chevron_right),
              onTap: _contact,
            ),
),
          const SizedBox(height: 16),
          const Text('Your Device ID (send this to get a license)'),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  _id,
                  style: const TextStyle(
                      fontSize: 26, fontWeight: FontWeight.bold, letterSpacing: 2),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.copy),
                tooltip: 'Copy',
                onPressed: () => Clipboard.setData(ClipboardData(text: _id)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _code,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'License code',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _paste,
                icon: const Icon(Icons.paste),
                label: const Text('Paste'),
              ),
              const SizedBox(width: 12),
              FilledButton(onPressed: _import, child: const Text('Import')),
              if (kDebugMode) ...[
                const SizedBox(width: 12),
                TextButton(
                  onPressed: () async {
                    await LicenseService.remove();
                    await _load();
                    if (mounted) {
                      setState(() {
                        _err = null;
                        _saved = false;
                      });
                    }
                  },
                  child: const Text('Remove (test)'),
                ),
              ],
            ],
          ),
          if (kDebugMode)
            Row(children: [
              TextButton.icon(
                icon: const Icon(Icons.event),
                label: const Text('Debug date'),
                onPressed: () async {
                  final d = await showDatePicker(
                    context: context,
                    initialDate: DateTime.now(),
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2100),
                  );
                  if (d == null) return;
                  await LicenseService.setDebugDate(
                      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}');
                  await _load();
                },
              ),
              TextButton(
                onPressed: () async {
                  await LicenseService.setDebugDate(null);
                  await _load();
                },
                child: const Text('Real date'),
              ),
            ]),
          if (kDebugMode)
            TextButton.icon(
              icon: const Icon(Icons.bug_report_outlined),
              label: const Text('Fake license (debug)'),
              onPressed: _fake,
            ),
          if (_err != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_err!, style: TextStyle(color: Colors.red.shade700)),
            ),
          if (_saved && _err == null)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('License saved.'),
            ),
        ],
      ),
    );
  }
}