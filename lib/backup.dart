import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'db.dart';
import 'profile.dart';
import 'settings.dart';

class BackupFile {
  final DateTime at;
  final List<Map<String, dynamic>> slots;
  const BackupFile(this.at, this.slots);

  List<String> get names => [
    for (final s in slots) (s['profile'] as Map)['name'] as String,
  ];
}

class BackupService {
  static String _two(int n) => n.toString().padLeft(2, '0');

  static Future<String?> daily() async {
    if (!DevicePrefs.autoBackup) return null;
    final lastDate = await last();
    final now = DateTime.now();
    if (lastDate != null &&
        lastDate.year == now.year &&
        lastDate.month == now.month &&
        lastDate.day == now.day)
      return null;
    final status = await backup(automatic: true);
    return status.startsWith('Backup failed') ? status : null;
  }

  static Future<String> backup({bool automatic = false}) async {
    try {
      final slots = <Map<String, dynamic>>[];
      for (var s = 1; s < 100; s++) {
        final pr = await ProfileStore.load(s);
        if (pr == null) continue;
        final db = await AppDb.instance.dbBytes(s);
        slots.add({
          'slot': s,
          'profile': pr.toJson(),
          if (db != null) 'db': base64Encode(db),
        });
      }
      if (slots.isEmpty) return 'No profiles to back up';
      final now = DateTime.now();
      final data = Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'app': 'parkit',
            'v': 1,
            'at': now.millisecondsSinceEpoch,
            'slots': slots,
          }),
        ),
      );
      if (automatic) {
        final ok = await DevicePrefs.native.invokeMethod<bool>('backup', {
          'bytes': data,
          'name': 'ParkIT-${now.millisecondsSinceEpoch}.json',
        });
        if (ok != true)
          return 'Backup failed. Choose the folder again in General settings.';
      } else {
        final path = await FilePicker.platform.saveFile(
          dialogTitle: 'Save backup',
          fileName:
              'parkit_backup_${now.year}-${_two(now.month)}-${_two(now.day)}.json',
          bytes: data,
          type: FileType.any,
        );
        if (path == null) return 'Backup cancelled';
        if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
          await File(path).writeAsBytes(data, flush: true);
        }
      }
      final sp = await SharedPreferences.getInstance();
      await sp.setInt('last_backup', now.millisecondsSinceEpoch);
      await sp.remove('backup_snooze');
      return 'Backup saved';
    } catch (e) {
      return 'Backup failed: $e';
    }
  }

  /// When the last backup was saved (null = never).
  static Future<DateTime?> last() async {
    final ms = (await SharedPreferences.getInstance()).getInt('last_backup');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static Future<(BackupFile?, String?)> read() async {
    try {
      final r = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: true,
      );
      final bytes = r?.files.single.bytes;
      if (bytes == null) return (null, null);
      final j = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      if (j['app'] != 'parkit') return (null, 'Not a ParkIT backup file');
      final list = [
        for (final e in (j['slots'] as List)) e as Map<String, dynamic>,
      ];
      if (list.isEmpty) return (null, 'The backup is empty');
      for (final s in list) {
        Profile.fromJson(s['profile'] as Map<String, dynamic>);
      }
      return (
        BackupFile(DateTime.fromMillisecondsSinceEpoch(j['at'] as int), list),
        null,
      );
    } catch (_) {
      return (null, 'Could not read this file');
    }
  }

  static Future<void> apply(BackupFile f) async {
    for (final s in f.slots) {
      final slot = s['slot'] as int;
      await ProfileStore.save(
        Profile.fromJson(s['profile'] as Map<String, dynamic>),
      );
      final db = s['db'] as String?;
      if (db != null) {
        await AppDb.instance.restoreDb(slot, base64Decode(db));
      } else {
        await AppDb.instance.wipe(slot);
      }
    }
    final sp = await SharedPreferences.getInstance();
    await sp.setInt('last_backup', DateTime.now().millisecondsSinceEpoch);
    await sp.remove('backup_snooze');
  }
}
