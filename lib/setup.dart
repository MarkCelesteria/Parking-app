import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

import 'profile.dart';
import 'settings.dart';

enum Setup { basic, business, helpers, custom }

Map<String, dynamic> starterOptions(Setup preset) => {
  'simple': preset != Setup.business,
  'noDelete': true,
  'scanOnly': true,
  'noHistory': true,
  if (preset == Setup.basic) ...{
    'easy': true,
    'quickUndo': true,
    'guidance': true,
  },
  if (preset == Setup.business) ...{
    'checkout': true,
    'reports': true,
    'receipts': true,
  },
  if (preset == Setup.helpers) ...{
    'ask': true,
    'connection': true,
    'noEdit': true,
    'audit': true,
  },
};

Future<Setup?> chooseSetup(BuildContext context) => showModalBottomSheet<Setup>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (c) => SingleChildScrollView(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            tr(
              'What will you use this profile for?',
              'Para saan ang profile na ito?',
            ),
            style: Theme.of(c).textTheme.titleLarge,
          ),
        ),
        for (final (preset, icon, title, detail) in [
          (
            Setup.basic,
            Icons.directions_car,
            tr('Basic', 'Pangunahing talaan'),
            tr(
              'Log vehicles with simple controls, guidance and undo.',
              'Magtala ng sasakyan na may gabay at opsyon na bawiin ang tala.',
            ),
          ),
          (
            Setup.business,
            Icons.payments_outlined,
            tr('Parking business', 'Paradahan na may bayad'),
            tr(
              'Choose rates next. Includes checkout, receipts and reports.',
              'Pumili ng singil. May bayaran, resibo at mga ulat.',
            ),
          ),
          (
            Setup.helpers,
            Icons.people_outline,
            tr('Multiple attendants', 'Maraming tagapangasiwa'),
            tr(
              'Approve helper phones. Helpers can scan but cannot edit or delete.',
              'Aprubahan ang mga telepono. Maaari lang silang mag-scan.',
            ),
          ),
          (
            Setup.custom,
            Icons.tune,
            tr('Custom', 'Sariling pagpili'),
            tr('Open the usual profile form.', 'Buksan ang karaniwang form.'),
          ),
        ])
          ListTile(
            leading: Icon(icon),
            title: Text(title),
            subtitle: Text(detail),
            onTap: () => Navigator.pop(c, preset),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            tr(
              'Check the settings before you save.',
              'Suriin muna ang mga setting bago i-save.',
            ),
          ),
        ),
      ],
    ),
  ),
);

Future<List<Profile>> localProfiles() async {
  final profiles = <Profile>[];
  for (var slot = 1; slot <= 99; slot++) {
    final p = await ProfileStore.load(slot);
    if (p != null) profiles.add(p);
  }
  return profiles;
}

Future<void> pickFavorite(BuildContext c) async {
  final profiles = await localProfiles();
  if (!c.mounted) return;
  final choice = await showDialog<int>(
    context: c,
    builder: (ctx) => SimpleDialog(
      title: Text(tr('Favorite profile', 'Paboritong profile')),
      children: [
        SimpleDialogOption(
          onPressed: () => Navigator.pop(ctx, 0),
          child: Text(tr('No shortcut', 'Walang shortcut')),
        ),
        if (profiles.isEmpty)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(
              tr(
                'Create a profile in Host first.',
                'Gumawa muna ng profile sa Host.',
              ),
            ),
          ),
        for (final p in profiles)
          ListTile(
            selected: DevicePrefs.favorite == p.slot,
            onTap: () => Navigator.pop(ctx, p.slot),
            title: Text(p.name),
          ),
      ],
    ),
  );
  if (choice != null)
    await DevicePrefs.update('favoriteSlot', choice.toString());
}

String bytesLabel(int n) => n < 1024
    ? '$n B'
    : n < 1048576
    ? '${(n / 1024).toStringAsFixed(1)} KB'
    : '${(n / 1048576).toStringAsFixed(2)} MB';

/// Read the sizes without switching the active parking area or running its
/// retention policy. The photo payload is already included in database size.
Future<({int total, int photos})> profileSize(Profile p) async {
  final file = File(path.join(await getDatabasesPath(), p.dbName));
  if (!await file.exists()) return (total: 0, photos: 0);
  var total = await file.length();
  for (final extra in ['-wal', '-shm', '-journal']) {
    final side = File('${file.path}$extra');
    if (await side.exists()) total += await side.length();
  }
  final db = await openDatabase(
    file.path,
    readOnly: true,
    singleInstance: false,
  );
  try {
    final exists = await db.rawQuery(
      "SELECT 1 FROM sqlite_master WHERE type='table' AND name='photos'",
    );
    final photos = exists.isEmpty
        ? 0
        : Sqflite.firstIntValue(
                await db.rawQuery('SELECT SUM(length(jpeg)) FROM photos'),
              ) ??
              0;
    return (total: total, photos: photos);
  } finally {
    await db.close();
  }
}

class StoragePage extends StatefulWidget {
  const StoragePage({super.key});
  @override
  State<StoragePage> createState() => _StorageState();
}

class _StorageState extends State<StoragePage> {
  late final sizes = _load();
  Future<List<Widget>> _load() async {
    final rows = <Widget>[];
    final profiles = await localProfiles();
    final helper = await ProfileStore.load(0);
    for (final p in [...profiles, ?helper]) {
      try {
        final s = await profileSize(p);
        rows.add(
          ListTile(
            title: Text(p.isJoin ? 'Join · ${p.name}' : p.name),
            subtitle: Text(
              '${tr("Photos included", "Kasamang larawan")} · ${bytesLabel(s.photos)}',
            ),
            trailing: Text(bytesLabel(s.total)),
          ),
        );
      } catch (_) {
        rows.add(
          ListTile(
            title: Text(p.name),
            subtitle: Text(tr('Size unavailable', 'Hindi makuha ang laki')),
          ),
        );
      }
    }
    var cache = 0;
    if (Platform.isAndroid) {
      cache = await DevicePrefs.native.invokeMethod<int>('cacheBytes') ?? 0;
    } else if (Platform.isWindows) {
      final d = Directory(
        path.join(Platform.environment['LOCALAPPDATA']!, 'ParkIT', 'Updates'),
      );
      if (await d.exists())
        await for (final file in d.list(followLinks: false)) {
          if (file is File) cache += await file.length();
        }
    }
    rows.add(
      ListTile(
        title: Text(tr('App cache', 'Pansamantalang mga file')),
        trailing: Text(bytesLabel(cache)),
      ),
    );
    return rows;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Storage', 'Imbakan'))),
    body: FutureBuilder<List<Widget>>(
      future: sizes,
      builder: (context, s) {
        if (s.hasError)
          return Center(
            child: Text(
              tr(
                'Storage information unavailable',
                'Hindi makuha ang impormasyon',
              ),
            ),
          );
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              tr('Profile databases', 'Mga database ng profile'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            ...s.data!,
            const Divider(),
            Text(
              tr(
                'Photo sizes are part of each profile total. To save space, enable smaller photos in Scanner. Backups and exported files are stored separately.',
                'Kasama sa laki ng profile ang mga larawan. Puwedeng paliitin ang mga susunod na larawan sa Scanner. Hiwalay ang mga backup at na-export na file.',
              ),
            ),
          ],
        );
      },
    ),
  );
}
