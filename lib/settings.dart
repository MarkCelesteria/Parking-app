import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as im;

import 'dart:convert';

import 'ui_scale.dart';
import 'setup.dart';
import 'app_updates.dart';

String tr(String english, String filipino) =>
    DevicePrefs.filipino ? filipino : english;

class DevicePrefs {
  static const native = MethodChannel('com.parkit/device');
  static final changes = ValueNotifier<int>(0);
  static bool filipino = false, locked = false, autoBackup = false;
  static bool outdoor = false, guided = false;
  static int favorite = 0;
  static String theme = 'system', operatorName = '';
  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    outdoor = p.getBool('outdoor') ?? false;
    guided = p.getBool('guided') ?? false;
    favorite = int.tryParse(p.getString('favoriteSlot') ?? '') ?? 0;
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
  String? query;
  bool show(String keywords) =>
      (query ?? '').isEmpty || keywords.toLowerCase().contains(query!);
  Future<void> save(String k, Object v) async {
    await DevicePrefs.update(k, v);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: query == null
          ? Text(tr('General settings', 'Mga setting'))
          : TextField(
              autofocus: true,
              decoration: InputDecoration(
                hintText: tr('Search settings', 'Maghanap ng setting'),
              ),
              onChanged: (s) => setState(() => query = s.trim().toLowerCase()),
            ),
      actions: [
        IconButton(
          tooltip: tr('Search settings', 'Maghanap ng setting'),
          onPressed: () => setState(() => query = query == null ? '' : null),
          icon: Icon(query == null ? Icons.search : Icons.close),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (show('check for updates github automatic mga update'))
          const UpdateLink(),
        if (show(
          'appearance theme light dark auto hitsura madilim maliwanag',
        )) ...[
          Text(
            tr('Appearance', 'Hitsura'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            showSelectedIcon: !DevicePrefs.filipino,
            segments: [
              ButtonSegment(
                value: 'system',
                label: Text(tr('Auto', 'Awtomatiko')),
              ),
              ButtonSegment(
                value: 'light',
                label: Text(tr('Light', 'Maliwanag')),
              ),
              ButtonSegment(value: 'dark', label: Text(tr('Dark', 'Madilim'))),
            ],
            selected: {DevicePrefs.theme},
            onSelectionChanged: (v) => save('theme', v.first),
          ),
        ],
        if (show('screen size laki ng display zoom'))
          ListTile(
            title: Text(tr('Screen size', 'Laki ng display')),
            trailing: DropdownButton<double>(
              value: UiScale.value.value,
              items: [
                for (final x in UiScale.choices)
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
        if (show('filipino english language wika'))
          SwitchListTile(
            title: const Text('Filipino'),
            subtitle: Text(
              tr('Use Filipino in ParkIT', 'Gamitin ang Filipino sa ParkIT'),
            ),
            value: DevicePrefs.filipino,
            onChanged: (v) => save('filipino', v),
          ),
        if ((query ?? '').isEmpty) ...[
          const Divider(),
          Text(
            tr('This phone', 'Teleponong ito'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
        ],
        if (show('attendant name pangalan tagapangasiwa'))
          TextFormField(
            key: const ValueKey('attendant'),
            initialValue: DevicePrefs.operatorName,
            maxLength: 40,
            decoration: InputDecoration(
              labelText: tr('Attendant name', 'Pangalan ng tagapangasiwa'),
              hintText: tr(
                'Name for activity entries',
                'Pangalan sa tala ng aktibidad',
              ),
            ),
            onChanged: (v) => save('operator', v.trim()),
          ),
        if (Platform.isAndroid) ...[
          if (show('owner lock pin biometrics security seguridad kandado'))
            SwitchListTile(
              title: Text(tr('Owner lock', 'Kandado ng may-ari')),
              value: DevicePrefs.locked,
              subtitle: Text(
                tr(
                  'Require the phone’s PIN or biometrics for management, records, settings and backups. Attendants can still scan and collect.',
                  'Kailangan ang PIN o biometrics para sa pamamahala, talaan, setting at backup. Puwede pa ring mag-scan at maningil.',
                ),
              ),
              onChanged: (v) async {
                if (await DevicePrefs.authorize(always: true)) {
                  await save('locked', v);
                } else if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        tr(
                          'Set up and confirm your phone screen lock first.',
                          'I-set up at kumpirmahin muna ang screen lock ng telepono.',
                        ),
                      ),
                    ),
                  );
                }
              },
            ),
          if (show('daily backup araw-araw folder kopya'))
            SwitchListTile(
              title: Text(tr('Daily backup', 'Arawang backup')),
              value: DevicePrefs.autoBackup,
              subtitle: Text(
                tr(
                  'On first launch each day, save all profiles to a chosen Android folder. Files contain private records. Use a trusted location.',
                  'Sa unang pagbukas bawat araw, ise-save ang mga profile sa napiling folder. Pumili ng ligtas na lokasyon para sa pribadong datos.',
                ),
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
        if (show('outdoor mode sunlight contrast large malaki sa labas'))
          SwitchListTile(
            title: Text(tr('Outdoor mode', 'Mode sa labas')),
            subtitle: Text(
              tr(
                'Higher contrast and larger touch targets.',
                'Mas malinaw na teksto at mas malalaking pindutan.',
              ),
            ),
            value: DevicePrefs.outdoor,
            onChanged: (v) => save('outdoor', v),
          ),
        if (show(
          'guided setup new profile presets basic business helper gabay bagong profile',
        ))
          SwitchListTile(
            title: Text(
              tr(
                'Guided setup for new profiles',
                'Gabay sa paggawa ng profile',
              ),
            ),
            subtitle: Text(
              tr(
                'Choose Basic, Parking business, Multiple attendants or Custom.',
                'Pumili ng simpleng talaan, may bayad, maraming tagapangasiwa o sariling pagpili.',
              ),
            ),
            value: DevicePrefs.guided,
            onChanged: (v) => save('guided', v),
          ),
        if (show('favorite profile shortcut paborito'))
          ListTile(
            leading: const Icon(Icons.star_outline),
            title: Text(tr('Favorite profile', 'Paboritong profile')),
            subtitle: Text(
              tr(
                'Add a shortcut to the opening screen.',
                'Maglagay ng shortcut sa unang screen.',
              ),
            ),
            onTap: () => pickFavorite(context),
          ),
        if (show('storage space photos cache imbakan larawan database'))
          ListTile(
            leading: const Icon(Icons.storage),
            title: Text(tr('Storage', 'Imbakan')),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const StoragePage()),
            ),
          ),
        if (query != null && query!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              tr(
                'For scanner, payments and Join settings, open Host → pencil → Optional features and search there.',
                'Para sa scanner, bayad at Join, buksan ang Host → lapis → Iba pang opsyon at maghanap doon.',
              ),
            ),
          ),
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
  String query = '';
  final labels = <Widget, String>{};
  Widget tag(Widget w, String label) {
    if (query.isNotEmpty) labels[w] = label.toLowerCase();
    return w;
  }

  Map<String, dynamic> get o => widget.options;
  Widget flag(String k, String title, [String? detail]) => tag(
    SwitchListTile(
      key: ValueKey(k),
      title: Text(title),
      subtitle: detail == null ? null : Text(detail),
      value: o[k] == true,
      onChanged: (v) => setState(() => o[k] = v),
    ),
    '$title ${detail ?? ""} $k',
  );
  Widget field(String k, String label, {bool number = true, String? hint}) =>
      tag(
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
        ),
        '$label ${hint ?? ""} $k',
      );
  Widget group(IconData icon, String title, List<Widget> children) {
    final filtered = query.isEmpty || title.toLowerCase().contains(query)
        ? children
        : children.where((w) => labels[w]?.contains(query) == true).toList();
    if (filtered.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      key: PageStorageKey('$title:${query.isNotEmpty}'),
      initiallyExpanded: query.isNotEmpty,
      leading: Icon(icon),
      title: Text(title),
      children: filtered,
    );
  }

  Widget picture(String key, String title) => tag(
    ListTile(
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
    ),
    title,
  );
  @override
  Widget build(BuildContext context) {
    labels.clear();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: TextField(
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: tr('Search optional features', 'Maghanap ng opsyon'),
            ),
            onChanged: (s) => setState(() => query = s.trim().toLowerCase()),
          ),
        ),
        group(Icons.document_scanner_outlined, 'Scanner', [
          flag(
            'boost',
            tr('Enhanced OCR', 'Pinahusay na OCR'),
            tr(
              'Higher resolution, contrast correction and stacked motorcycle plates. Uses more battery.',
              'Mas malinaw na kuha, inayos na contrast at dalawang linyang plaka ng motor. Mas malakas sa baterya.',
            ),
          ),
          flag(
            'confirm',
            tr('Check every scan', 'Suriin bawat scan'),
            tr(
              'Always review before saving. Unclear readings are checked automatically.',
              'Suriin bago itala. Awtomatikong ipinapasuri ang malabong basa.',
            ),
          ),
          flag(
            'confidence',
            tr('Show reading agreement', 'Ipakita ang pagkakatugma ng basa'),
            tr(
              'Show matching frames and the time from the first readable frame to an OCR decision.',
              'Bilang ng magkatugmang kuha at tagal mula sa unang malinaw na basa hanggang sa resulta.',
            ),
          ),
          flag(
            'continuous',
            tr('Continuous scanning', 'Tuloy-tuloy na pag-scan'),
            tr(
              'Keep the camera awake and move quickly to the next plate.',
              'Panatilihing bukas ang kamera para sa susunod na sasakyan.',
            ),
          ),
          field(
            'cooldown',
            tr(
              'Repeat scan delay (seconds)',
              'Pagitan ng ulit na scan (segundo)',
            ),
            hint: tr('Blank uses 3 seconds.', '3 segundo kapag blangko.'),
          ),
          flag(
            'autoLight',
            tr('Automatic flashlight', 'Awtomatikong ilaw'),
            tr(
              'Turn the light on in dim conditions.',
              'Buksan ang ilaw kapag madilim.',
            ),
          ),
          flag('zoom', tr('Show camera zoom', 'Ipakita ang zoom ng kamera')),
          if (Platform.isAndroid)
            flag(
              'voice',
              tr(
                'Speak scans and warnings',
                'Basahin nang malakas ang mga scan at babala',
              ),
            ),
          flag(
            'photo',
            tr('Keep a photo of the plate', 'Magtabi ng larawan ng plaka'),
            tr(
              'Saves the cropped scan locally with each visit. Photos are included in backups.',
              'Itago ang kuha ng plaka sa tala ng pagbisita. Kasama ito sa mga backup.',
            ),
          ),
          if (widget.simple)
            flag(
              'easy',
              tr('Easy mode', 'Simpleng mode'),
              tr(
                'Keep the scan screen focused on the latest vehicle. View all data stays available.',
                'Itampok ang huling sasakyan. Maaari pa ring tingnan ang lahat ng tala.',
              ),
            ),
          flag(
            'quickUndo',
            tr('Quick undo', 'Mabilis na pagbawi'),
            tr(
              'Undo the latest new, unchanged visit before payment or sync. Host only.',
              'Bawiin ang huling bagong tala bago may baguhin, bayaran o i-sync. Para sa Host lang.',
            ),
          ),
          flag(
            'duplicate',
            tr('Duplicate warning', 'Babala sa dobleng tala'),
            tr(
              'Show the original scan time for a plate already recorded.',
              'Ipakita ang orihinal na oras ng naitalang plaka.',
            ),
          ),
          if (Platform.isAndroid) ...[
            flag(
              'practice',
              tr('Practice scanning', 'Magsanay mag-scan'),
              tr(
                'Practice inside this profile without saving visits.',
                'Magsanay sa profile na ito nang walang permanenteng tala.',
              ),
            ),
            flag(
              'guidance',
              tr('Camera guidance', 'Gabay sa kamera'),
              tr(
                'Get tips about glare, motion, distance and lighting.',
                'Mga payo para sa silaw, galaw, layo at liwanag.',
              ),
            ),
            flag(
              'adaptive',
              tr('Adaptive scanning', 'Awtomatikong pag-angkop ng scan'),
              tr(
                'Adjust OCR resolution and speed for movement, processing time and device heat.',
                'Iangkop ang resolusyon at bilis sa galaw, tagal ng pagproseso at init ng telepono.',
              ),
            ),
            flag(
              'compare',
              tr('Compare with camera image', 'Ihambing sa kuha ng kamera'),
              tr(
                'Show a temporary plate crop during review.',
                'Ipakita sandali ang larawan ng plaka habang sinusuri.',
              ),
            ),
            flag(
              'learn',
              tr('Remember corrections', 'Tandaan ang pagwawasto'),
              tr(
                'Suggest previous corrections in this profile. Always ask before using them.',
                'Iminumungkahi ang dating pagwawasto sa profile na ito. Magtatanong muna bago gamitin.',
              ),
            ),
            flag(
              'compact',
              tr('Smaller saved photos', 'Paliitin ang mga larawan'),
              tr(
                'Compress new images when Keep a photo is on.',
                'Paliitin ang file ng mga bagong larawan kung piniling magtabi ng kuha.',
              ),
            ),
          ],
        ]),
        group(
          Icons.phonelink_setup,
          tr('Join settings', 'Mga setting ng pagsali'),
          [
            flag(
              'connection',
              tr('Show connection status', 'Ipakita ang koneksyon'),
              tr(
                'Show active connections and pending helper records.',
                'Ipakita ang kasalukuyang koneksyon at mga talang ipapadala pa.',
              ),
            ),
            flag(
              'delta',
              tr(
                'Incremental daily sync',
                'Mga pagbabago lang sa arawang sync',
              ),
              tr(
                'Continue from the last confirmed sync across days. Leave off for a full daily exchange.',
                'Magpatuloy mula sa huling matagumpay na sync kahit lumipas ang araw. Patayin para sa buong palitan.',
              ),
            ),
            flag(
              'ask',
              tr('Approve every connection', 'Aprubahan ang bawat koneksyon'),
              tr(
                'Ask again even for remembered phones.',
                'Magtanong ulit kahit para sa mga kilalang telepono.',
              ),
            ),
            field(
              'limit',
              tr('Maximum active helpers', 'Pinakamaraming kasamang telepono'),
              hint: tr(
                'Leave blank for unlimited. End or forget a session to free a space.',
                'Walang limitasyon kapag blangko. Tapusin o alisin ang koneksyon para magbakante.',
              ),
            ),
            flag(
              'noHistory',
              tr('Hide record list', 'Itago ang listahan ng tala'),
              tr(
                'Keep the scan result visible without the recent list or history screen.',
                'Ipakita lang ang resulta ng scan at itago ang mga nakaraang tala.',
              ),
            ),
            if (!widget.simple) ...[
              flag(
                'scanOnly',
                tr('Scanning only', 'Pag-scan lang'),
                tr(
                  'Prevent payment changes from joining phones.',
                  'Huwag payagang baguhin ng kasama ang bayad.',
                ),
              ),
              flag(
                'noPrices',
                tr('Hide amounts', 'Itago ang mga halaga'),
                tr(
                  'Keep pricing and collection totals on the Host. Also disables payment changes.',
                  'Sa Host lang makikita ang presyo at kabuuang koleksyon. Hindi mababago ng kasama ang bayad.',
                ),
              ),
            ],
            flag(
              'noDelete',
              tr('Prevent helper deletions', 'Bawalan ang kasama na magbura'),
            ),
            flag(
              'noEdit',
              tr('Lock vehicle details', 'I-lock ang detalye ng sasakyan'),
              tr(
                'Prevent edits to saved vehicle types, colors and corrections.',
                'Huwag payagang baguhin ang uri, kulay o plaka.',
              ),
            ),
            flag(
              'manualSync',
              tr('Manual sync only', 'Manu-manong sync lang'),
              tr(
                'Disable automatic sync on helpers.',
                'Patayin ang awtomatikong sync sa kasama.',
              ),
            ),
            Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                tr(
                  'Sync outstanding work before changing limits. Changes reach helpers on the next sync. Use the same app version on all phones.',
                  'Mag-sync muna bago baguhin ang limitasyon. Matatanggap ang pagbabago sa susunod na sync. Gamitin ang parehong bersiyon sa lahat ng telepono.',
                ),
              ),
            ),
          ],
        ),
        group(
          Icons.local_parking_outlined,
          tr('Parking spaces', 'Mga puwesto'),
          [
            flag(
              'parking',
              tr(
                'Track spaces on this Host',
                'Subaybayan ang mga puwesto sa Host',
              ),
              tr(
                'Includes a space map, search and reservations. Helper scans do not assign spaces.',
                'May mapa, paghahanap at reserbasyon. Walang pagtatalaga ng puwesto sa scan ng kasama.',
              ),
            ),
            if (o['parking'] == true) ...[
              field(
                'zones',
                tr('Sections and capacities', 'Mga seksiyon at kapasidad'),
                number: false,
                hint: tr(
                  'Example A:20, B:12, Motor:8. Defaults to A:20.',
                  'Hal. A:20, B:12, Motor:8. A:20 kung blangko.',
                ),
              ),
              field(
                'overstay',
                tr(
                  'Overstay warning (minutes)',
                  'Babala sa labis na tagal (minuto)',
                ),
              ),
              tag(
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: o['gate'] ?? 'ask',
                  decoration: InputDecoration(
                    labelText: tr(
                      'When a plate is scanned',
                      'Kapag na-scan ang plaka',
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'ask',
                      child: Text(
                        tr(
                          'Choose space or exit',
                          'Pumili ng puwesto o labasan',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'in',
                      child: Text(
                        tr('Entry · first free space', 'Pasok · unang bakante'),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'out',
                      child: Text(
                        tr(
                          'Exit · release space',
                          'Labas · bakantehin ang puwesto',
                        ),
                      ),
                    ),
                  ],
                  onChanged: (v) => o['gate'] = v,
                ),
                'gate entry exit space choose when a plate is scanned pasok labas puwesto plaka',
              ),
            ],
          ],
        ),
        if (!widget.simple)
          group(
            Icons.point_of_sale,
            tr('Checkout and receipts', 'Bayaran at mga resibo'),
            [
              flag(
                'checkout',
                tr('Payment options', 'Paraan ng bayad'),
                tr(
                  'Cash, GCash, Maya, bank and other payments, discounts and change.',
                  'Cash, GCash, Maya, bangko, iba pa, diskuwento at sukli.',
                ),
              ),
              flag(
                'receipts',
                tr('Offer a receipt', 'Mag-alok ng resibo'),
                tr(
                  'Share PDF or use a paired Bluetooth ESC/POS printer.',
                  'Ibahagi ang PDF o gumamit ng nakakonektang Bluetooth ESC/POS printer.',
                ),
              ),
              flag(
                'shift',
                tr('Cash drawer', 'Kaha'),
                tr(
                  'Open and close a shift for Host checkout transactions.',
                  'Magbukas at magsara ng shift para sa mga bayad sa Host.',
                ),
              ),
              field(
                'grace',
                tr('Free first minutes (hourly)', 'Libreng unang mga minuto'),
                hint: tr(
                  'After this time the full stay is charged.',
                  'Pagkalipas nito, buong tagal ang sisingilin.',
                ),
              ),
              field(
                'cap',
                tr(
                  'Maximum per 24 hours (₱, hourly)',
                  'Pinakamataas sa 24 oras (₱, orasang singil)',
                ),
              ),
              field(
                'brand',
                tr('Business name', 'Pangalan ng negosyo'),
                number: false,
              ),
              field(
                'address',
                tr('Address or contact', 'Address o kontak'),
                number: false,
              ),
              picture('logo', tr('Business logo', 'Logo ng negosyo')),
              picture(
                'qr',
                tr('Payment QR image', 'Larawan ng QR para sa bayad'),
              ),
            ],
          ),
        group(
          Icons.insights,
          tr('Reports and history', 'Mga ulat at kasaysayan'),
          [
            flag(
              'reports',
              tr('Dashboard and exports', 'Buod at pag-export'),
              tr(
                'Peak hours, repeat customers, comparisons, CSV and Excel.',
                'Pinakamataong oras, mga bumalik, paghahambing, CSV at Excel.',
              ),
            ),
            if (!widget.simple) ...[
              field(
                'goal',
                tr(
                  'Daily collections goal (₱)',
                  'Target na koleksyon bawat araw (₱)',
                ),
              ),
              flag(
                'reminders',
                tr(
                  'Subscriptions expiring in 7 days',
                  'Mga suskripsiyong matatapos sa 7 araw',
                ),
              ),
            ],
            flag(
              'audit',
              tr('Activity log', 'Tala ng aktibidad'),
              tr(
                'Keep a local history of scans and changes for this profile.',
                'Itago sa profile ang mga scan at pagbabago.',
              ),
            ),
          ],
        ),
      ],
    );
  }
}
