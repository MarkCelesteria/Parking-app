import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as im;

import 'dart:convert';

import 'ui_scale.dart';
import 'app_updates.dart';

String tr(String english, String filipino) =>
    DevicePrefs.filipino ? filipino : english;

class DevicePrefs {
  static const native = MethodChannel('com.parkit/device');
  static final changes = ValueNotifier<int>(0);
  static bool filipino = false, locked = false, autoBackup = false;
  static String theme = 'system', operatorName = '';
  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    theme = p.getString('theme') ?? 'system';
    filipino = p.getBool('filipino') ?? false;
    locked = p.getBool('locked') ?? false;
    autoBackup = p.getBool('autoBackup') ?? false;
    operatorName = p.getString('operator') ?? '';
  }

  static Future<bool> authorize({bool always = false}) async {
    if (!locked && !always) return true;
    try {
      return await native.invokeMethod<bool>('authenticate') == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> update(String key, Object value) async {
    final p = await SharedPreferences.getInstance();
    if (value is bool) {
      await p.setBool(key, value);
    } else {
      await p.setString(key, value.toString());
    }
    await load();
    changes.value++;
  }
}

class GeneralSettings extends StatefulWidget {
  const GeneralSettings({super.key});
  @override
  State<GeneralSettings> createState() => _GeneralState();
}

class _GeneralState extends State<GeneralSettings> {
  Future<void> save(String k, Object v) async {
    await DevicePrefs.update(k, v);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('General settings', 'Mga setting'))),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const UpdateLink(),
        Text(
          tr('Appearance', 'Hitsura'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'system', label: Text('Auto')),
            ButtonSegment(value: 'light', label: Text('Light')),
            ButtonSegment(value: 'dark', label: Text('Dark')),
          ],
          selected: {DevicePrefs.theme},
          onSelectionChanged: (v) => save('theme', v.first),
        ),
        ListTile(
          title: Text(tr('Screen size', 'Laki ng display')),
          trailing: DropdownButton<double>(
            value: UiScale.value.value,
            items: [
              for (final x in [1.15, 1.0, 0.9, 0.8, 0.7, 0.6])
                DropdownMenuItem(
                  value: x,
                  child: Text(x == 1 ? 'Auto' : '${(x * 100).round()}%'),
                ),
            ],
            onChanged: (v) async {
              if (v != null) await UiScale.set(v);
              if (mounted) setState(() {});
            },
          ),
        ),
        SwitchListTile(
          title: const Text('Filipino'),
          subtitle: const Text('Main screens and scan controls'),
          value: DevicePrefs.filipino,
          onChanged: (v) => save('filipino', v),
        ),
        const Divider(),
        Text(
          tr('This phone', 'Teleponong ito'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 12),
        TextFormField(
          initialValue: DevicePrefs.operatorName,
          maxLength: 40,
          decoration: const InputDecoration(
            labelText: 'Attendant name',
            hintText: 'Name for activity entries',
          ),
          onChanged: (v) => save('operator', v.trim()),
        ),
        if (Platform.isAndroid) ...[
          SwitchListTile(
            title: const Text('Owner lock'),
            value: DevicePrefs.locked,
            subtitle: const Text(
              'Require the phone’s PIN or biometrics for management, records, settings and backups. Attendants can still scan and collect.',
            ),
            onChanged: (v) async {
              if (await DevicePrefs.authorize(always: true)) {
                await save('locked', v);
              } else if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Set up and confirm your phone screen lock first.',
                    ),
                  ),
                );
              }
            },
          ),
          SwitchListTile(
            title: const Text('Daily backup'),
            value: DevicePrefs.autoBackup,
            subtitle: const Text(
              'On first launch each day, save all profiles to a chosen Android folder. Files contain private records. Use a trusted location.',
            ),
            onChanged: (v) async {
              if (v) {
                try {
                  if (await DevicePrefs.native.invokeMethod<bool>('folder') !=
                      true)
                    return;
                } catch (_) {
                  return;
                }
              }
              await save('autoBackup', v);
            },
          ),
        ],
      ],
    ),
  );
}

class OptionsEditor extends StatefulWidget {
  final Map<String, dynamic> options;
  final bool simple;
  const OptionsEditor({super.key, required this.options, required this.simple});
  @override
  State<OptionsEditor> createState() => _OptionsState();
}

class _OptionsState extends State<OptionsEditor> {
  Map<String, dynamic> get o => widget.options;
  Widget flag(String k, String title, [String? detail]) => SwitchListTile(
    title: Text(title),
    subtitle: detail == null ? null : Text(detail),
    value: o[k] == true,
    onChanged: (v) => setState(() => o[k] = v),
  );
  Widget field(String k, String label, {bool number = true, String? hint}) =>
      Padding(
        key: ValueKey(k),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: TextFormField(
          initialValue: o[k]?.toString() ?? '',
          keyboardType: number ? TextInputType.number : TextInputType.text,
          inputFormatters: number
              ? [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(7),
                ]
              : [LengthLimitingTextInputFormatter(120)],
          decoration: InputDecoration(
            labelText: label,
            helperText: hint,
            helperMaxLines: 3,
          ),
          onChanged: (v) => o[k] = v.trim(),
        ),
      );
  Widget group(IconData icon, String title, List<Widget> children) =>
      ExpansionTile(
        key: PageStorageKey(title),
        leading: Icon(icon),
        title: Text(title),
        children: children,
      );
  Widget picture(String key, String title) => ListTile(
    title: Text(title),
    leading: Icon(
      o[key] == null
          ? Icons.add_photo_alternate_outlined
          : Icons.check_circle_outline,
    ),
    trailing: o[key] == null
        ? null
        : IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => setState(() => o.remove(key)),
          ),
    onTap: () async {
      final pick = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
      );
      if (pick == null) return;
      final bytes = pick.files.single.bytes;
      final img = bytes == null ? null : im.decodeImage(bytes);
      if (img != null && mounted)
        setState(
          () => o[key] = base64Encode(
            im.encodePng(im.copyResize(img, width: 480)),
          ),
        );
    },
  );
  @override
  Widget build(BuildContext context) => Column(
    children: [
      group(Icons.document_scanner_outlined, 'Scanner', [
        flag(
          'boost',
          'Enhanced OCR',
          'Higher resolution, contrast correction and stacked motorcycle plates. Uses more battery.',
        ),
        flag(
          'confirm',
          'Check every scan',
          'Always review before saving. Unclear readings are checked automatically.',
        ),
        flag(
          'confidence',
          'Show reading agreement',
          'Show matching frames and the time from the first readable frame to an OCR decision.',
        ),
        flag(
          'continuous',
          'Continuous scanning',
          'Keep the camera awake and move quickly to the next plate.',
        ),
        field(
          'cooldown',
          'Repeat scan delay (seconds)',
          hint: 'Blank uses 3 seconds.',
        ),
        flag(
          'autoLight',
          'Automatic flashlight',
          'Turn the light on in dim conditions.',
        ),
        flag('zoom', 'Show camera zoom'),
        if (Platform.isAndroid) flag('voice', 'Speak scans and warnings'),
        flag(
          'photo',
          'Keep a photo of the plate',
          'Saves the cropped scan locally with each visit. Photos are included in backups.',
        ),
      ]),
      group(Icons.phonelink_setup, 'Join settings', [
        flag(
          'ask',
          'Approve every connection',
          'Ask again even for remembered phones.',
        ),
        field(
          'limit',
          'Maximum active helpers',
          hint: 'Leave blank for unlimited. End or forget a session to free a space.',
        ),
        flag(
          'noHistory',
          'Hide record list',
          'Keep the scan result visible without the recent list or history screen.',
        ),
        if (!widget.simple) ...[
          flag(
            'scanOnly',
            'Scanning only',
            'Prevent payment changes from joining phones.',
          ),
          flag(
            'noPrices',
            'Hide amounts',
            'Keep pricing and collection totals on the Host. Also disables payment changes.',
          ),
        ],
        flag('noDelete', 'Prevent helper deletions'),
        flag(
          'noEdit',
          'Lock vehicle details',
          'Prevent edits to saved vehicle types, colors and corrections.',
        ),
        flag(
          'manualSync',
          'Manual sync only',
          'Disable automatic sync on helpers.',
        ),
        const Padding(
          padding: EdgeInsets.all(16),
          child: Text(
            'Sync outstanding work before changing limits. Changes reach helpers on the next sync. Use the same app version on all phones.',
          ),
        ),
      ]),
      group(Icons.local_parking_outlined, 'Parking spaces', [
        flag(
          'parking',
          'Track spaces on this Host',
          'Includes a space map, search and reservations. Helper scans do not assign spaces.',
        ),
        if (o['parking'] == true) ...[
          field(
            'zones',
            'Sections and capacities',
            number: false,
            hint: 'Example A:20, B:12, Motor:8. Defaults to A:20.',
          ),
          field('overstay', 'Overstay warning (minutes)'),
          DropdownButtonFormField<String>(
            initialValue: o['gate'] ?? 'ask',
            decoration: const InputDecoration(
              labelText: 'When a plate is scanned',
            ),
            items: const [
              DropdownMenuItem(
                value: 'ask',
                child: Text('Choose space or exit'),
              ),
              DropdownMenuItem(
                value: 'in',
                child: Text('Entry · first free space'),
              ),
              DropdownMenuItem(
                value: 'out',
                child: Text('Exit · release space'),
              ),
            ],
            onChanged: (v) => o['gate'] = v,
          ),
        ],
      ]),
      if (!widget.simple)
        group(Icons.point_of_sale, 'Checkout and receipts', [
          flag(
            'checkout',
            'Payment options',
            'Cash, GCash, Maya, bank and other payments, discounts and change.',
          ),
          flag(
            'receipts',
            'Offer a receipt',
            'Share PDF or use a paired Bluetooth ESC/POS printer.',
          ),
          flag(
            'shift',
            'Cash drawer',
            'Open and close a shift for Host checkout transactions.',
          ),
          field(
            'grace',
            'Free first minutes (hourly)',
            hint: 'After this time the full stay is charged.',
          ),
          field('cap', 'Maximum per 24 hours (₱, hourly)'),
          field('brand', 'Business name', number: false),
          field('address', 'Address or contact', number: false),
          picture('logo', 'Business logo'),
          picture('qr', 'Payment QR image'),
        ]),
      group(Icons.insights, 'Reports and history', [
        flag(
          'reports',
          'Dashboard and exports',
          'Peak hours, repeat customers, comparisons, CSV and Excel.',
        ),
        if (!widget.simple) ...[
          field('goal', 'Daily collections goal (₱)'),
          flag('reminders', 'Subscriptions expiring in 7 days'),
        ],
        flag(
          'audit',
          'Activity log',
          'Keep a local history of scans and changes for this profile.',
        ),
      ]),
    ],
  );
}
