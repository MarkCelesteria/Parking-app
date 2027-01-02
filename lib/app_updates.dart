import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

import 'settings.dart' show DevicePrefs, tr;
import 'update_feed.dart';

class Updates {
  static bool get supported => Platform.isAndroid || Platform.isWindows;
  static final available = ValueNotifier<String?>(null);
  static Future<UpdateFile?>? _checking;
  static Future<UpdateFile?> check() =>
      _checking ??= _fetch().whenComplete(() => _checking = null);

  static Future<UpdateFile?> _fetch() async {
    final abi = switch (Abi.current()) {
      Abi.androidArm64 => 'arm64-v8a',
      Abi.androidArm => 'armeabi-v7a',
      Abi.androidX64 => 'x86_64',
      _ => null,
    };
    final result = await latestUpdate(
      windows: Platform.isWindows,
      androidAbi: abi,
    );
    final p = await SharedPreferences.getInstance();
    await p.setString('update.version', result?.version ?? '');
    await p.setInt('update.checked', DateTime.now().millisecondsSinceEpoch);
    available.value = result?.version;
    return result;
  }

  static Future<void> onOpen() async {
    if (!supported) return;
    if (Platform.isAndroid) {
      try {
        await DevicePrefs.native.invokeMethod<bool>('cleanInstalledUpdate');
      } catch (_) {
        // A cache cleanup error should never prevent an update check.
      }
    }
    try {
      final p = await SharedPreferences.getInstance();
      if (!(p.getBool('update.auto') ?? true)) return;
      final cached = p.getString('update.version') ?? '';
      available.value = newerVersion(cached, installedVersion) ? cached : null;
      final now = DateTime.now().millisecondsSinceEpoch;
      final since = now - (p.getInt('update.checked') ?? 0);
      final attempt = now - (p.getInt('update.attempt') ?? 0);
      if (since >= 0 && since < Duration.millisecondsPerDay) return;
      if (attempt >= 0 && attempt < Duration.millisecondsPerHour) return;
      await p.setInt('update.attempt', now);
      await check();
    } catch (_) {
      // Network outages must never interrupt parking operations.
    }
  }
}

// Extract into a fresh directory only. The running portable copy and profile
// database remain intact. All entries must be ordinary files below one root.
String unpackWindows(String archive, String parent, String version) {
  final zip = ZipDecoder().decodeBytes(File(archive).readAsBytesSync());
  final folder = Directory(parent).createTempSync('ParkIT-$version-');
  try {
    var bytes = 0;
    for (final entry in zip) {
      final parts = entry.name.replaceAll('\\', '/').split('/');
      if (parts.first != 'ParkIT-Windows' || entry.isSymbolicLink)
        throw const FormatException();
      if (entry.isDirectory) continue;
      if (parts.length < 2 ||
          parts.any(
            (s) =>
                !RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$').hasMatch(s) ||
                s.endsWith('.'),
          )) {
        throw const FormatException('Invalid path');
      }
      bytes += entry.size;
      if (entry.size < 0 || bytes > 512 * 1024 * 1024)
        throw const FormatException();
      final file = File(path.joinAll([folder.path, ...parts.skip(1)]));
      file.createSync(recursive: true, exclusive: true);
      file.writeAsBytesSync(entry.readBytes()!);
    }
    for (final file in ['ParkIT.exe', 'flutter_windows.dll', 'data/app.so']) {
      if (!File(path.join(folder.path, file)).existsSync())
        throw const FormatException('Incomplete archive');
    }
    return folder.path;
  } catch (_) {
    folder.deleteSync(recursive: true);
    rethrow;
  }
}

class UpdateLink extends StatelessWidget {
  final bool home;
  const UpdateLink({super.key, this.home = false});

  @override
  Widget build(BuildContext context) {
    if (!Updates.supported) return const SizedBox.shrink();
    return ValueListenableBuilder<String?>(
      valueListenable: Updates.available,
      builder: (context, version, _) {
        if (home && version == null) return const SizedBox.shrink();
        return ListTile(
          leading: Icon(
            Icons.system_update_alt,
            color: Theme.of(context).colorScheme.primary,
          ),
          title: Text(
            version == null
                ? tr('Check for updates', 'Tingnan ang mga update')
                : tr('ParkIT $version available', 'May ParkIT $version na'),
          ),
          subtitle: Text(
            home
                ? tr('Review update', 'Tingnan ang update')
                : 'ParkIT $installedVersion · GitHub',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            if (home && !await DevicePrefs.authorize()) return;
            if (context.mounted)
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const UpdatePage()),
              );
          },
        );
      },
    );
  }
}

class UpdatePage extends StatefulWidget {
  const UpdatePage({super.key});
  @override
  State<UpdatePage> createState() => _UpdateState();
}

class _UpdateState extends State<UpdatePage> with WidgetsBindingObserver {
  UpdateFile? release;
  UpdateDownload? transfer;
  bool checking = true,
      busy = false,
      ready = false,
      permission = false,
      auto = true;
  String? error, windowsFolder;
  double progress = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    transfer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && permission) _refreshPermission();
  }

  Future<void> _refreshPermission() async {
    try {
      final ok = await DevicePrefs.native.invokeMethod<bool>(
        'canInstallUpdate',
      );
      if (mounted && ok == true) setState(() => permission = false);
    } catch (_) {
      /* User can retry from the permission button. */
    }
  }

  Future<void> _check() async {
    setState(() {
      checking = true;
      error = null;
    });
    try {
      final p = await SharedPreferences.getInstance();
      auto = p.getBool('update.auto') ?? true;
      release = await Updates.check();
    } on FormatException {
      error = tr(
        'This release is incomplete. Try again later.',
        'Hindi pa kumpleto ang update. Subukan muli mamaya.',
      );
    } catch (_) {
      error = tr(
        'Cannot reach GitHub. Check your internet or try later. You can keep using ParkIT offline.',
        'Hindi makakonekta sa GitHub. Puwede pa ring gamitin ang ParkIT offline.',
      );
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  Future<Directory> _folder() async {
    final name = Platform.isAndroid
        ? await DevicePrefs.native.invokeMethod<String>('updateDirectory')
        : path.join(Platform.environment['LOCALAPPDATA']!, 'ParkIT', 'Updates');
    return Directory(name!).create(recursive: true);
  }

  Future<void> _act() async {
    final update = release!;
    setState(() {
      error = null;
      busy = true;
    });
    try {
      if (windowsFolder != null) {
        await Process.start('explorer.exe', [
          windowsFolder!,
        ], mode: ProcessStartMode.detached);
        return;
      }
      final folder = await _folder();
      if (!mounted) return;
      final target = File(
        path.join(
          folder.path,
          Platform.isAndroid ? 'ParkIT.apk' : 'ParkIT-Windows.zip',
        ),
      );
      if (!ready) {
        final job = UpdateDownload();
        setState(() {
          transfer = job;
          progress = 0;
        });
        final downloaded = await job.save(update, target, (v) {
          if (mounted) setState(() => progress = v);
        });
        if (!mounted) return;
        setState(() => transfer = null);
        if (Platform.isWindows) {
          final downloads = Directory(
            path.join(Platform.environment['USERPROFILE']!, 'Downloads'),
          );
          await downloads.create(recursive: true);
          final args = (downloaded.path, downloads.path, update.version);
          windowsFolder = await Isolate.run(
            () => unpackWindows(args.$1, args.$2, args.$3),
          );
          await downloaded.delete();
        }
        ready = true;
        if (Platform.isAndroid)
          permission =
              await DevicePrefs.native.invokeMethod<bool>('canInstallUpdate') !=
              true;
        return;
      }
      if (await DevicePrefs.native.invokeMethod<bool>('canInstallUpdate') !=
          true) {
        permission = true;
        await DevicePrefs.native.invokeMethod<void>('allowUpdate');
        return;
      }
      if (!await update.matches(target)) {
        ready = false;
        throw const FormatException();
      }
      if (mounted)
        await DevicePrefs.native.invokeMethod<void>(
          'installUpdate',
          update.version,
        );
    } on FormatException {
      error = tr(
        'The file could not be verified. Please download again.',
        'Hindi mapatunayan ang file. I-download ulit.',
      );
    } on PlatformException catch (e) {
      if (e.code == 'invalid_update') ready = false;
      error = tr(
        'Android could not install this update. Keep your current app and try again later.',
        'Hindi mai-install ang update. Subukan muli mamaya.',
      );
    } catch (_) {
      error = tr(
        'Update interrupted. Check your connection and free space, then try again.',
        'Naputol ang update. Tingnan ang internet at espasyo ng device.',
      );
    } finally {
      if (mounted)
        setState(() {
          busy = false;
          transfer = null;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = release;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr('App updates', 'Mga update'))),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'ParkIT $installedVersion',
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              tr(
                'Automatic update checks',
                'Awtomatikong tingnan ang mga update',
              ),
            ),
            subtitle: Text(
              tr(
                'Check GitHub when you open ParkIT, up to once a day. Download only when you choose.',
                'Tingnan ang GitHub sa pagbukas nang isang beses kada araw. Ikaw ang pipili kung magda-download.',
              ),
            ),
            value: auto,
            onChanged: checking
                ? null
                : (v) async {
                    await DevicePrefs.update('update.auto', v);
                    if (!v) Updates.available.value = null;
                    if (mounted) setState(() => auto = v);
                  },
          ),
          const Divider(height: 32),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                error!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          if (checking) ...[
            const LinearProgressIndicator(),
            Text(tr('Checking GitHub…', 'Tinitingnan ang GitHub…')),
          ] else if (item == null) ...[
            if (error == null)
              Text(
                tr(
                  'You have the latest version.',
                  'Nasa pinakabagong bersyon ka na.',
                ),
              ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _check,
              child: Text(tr('Check again', 'Tingnan muli')),
            ),
          ] else ...[
            Text('ParkIT ${item.version}', style: theme.textTheme.titleLarge),
            if (item.notes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(item.notes),
              ),
            Text(
              tr(
                'Back up your profiles before updating.',
                'Mag-backup muna ng mga profile.',
              ),
            ),
            const SizedBox(height: 12),
            if (transfer != null) ...[
              LinearProgressIndicator(value: progress),
              Text(
                progress >= 1
                    ? tr('Verifying…', 'Sinusuri…')
                    : '${(100 * progress).round()}%',
              ),
              TextButton(
                onPressed: transfer!.cancel,
                child: Text(tr('Cancel', 'Kanselahin')),
              ),
            ] else if (busy)
              const LinearProgressIndicator()
            else ...[
              if (permission)
                Text(
                  tr(
                    'Android needs your permission. Choose Allow from this source for ParkIT, come back, then tap Install update.',
                    'Piliin ang Allow from this source para sa ParkIT. Bumalik at pindutin ang I-install.',
                  ),
                ),
              if (ready && !permission && Platform.isAndroid)
                Text(
                  tr(
                    'Verified. Confirm the update in Android. Keep ParkIT installed to keep your records.',
                    'Napatunayan na. Kumpirmahin ang update sa Android.',
                  ),
                ),
              if (windowsFolder != null)
                SelectableText(
                  'Open the new ParkIT.exe after closing this copy. Use the new folder from now on.\n$windowsFolder',
                ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _act,
                icon: Icon(
                  ready ? Icons.system_update_alt : Icons.download_rounded,
                ),
                label: Text(
                  windowsFolder != null
                      ? tr('Show new version', 'Ipakita ang bagong bersiyon')
                      : permission
                      ? tr('Open Android settings', 'Buksan ang mga setting')
                      : ready
                      ? tr('Install update', 'I-install')
                      : '${tr("Download", "I-download")} · ${(item.size / 1e6).toStringAsFixed(1)} MB',
                ),
              ),
            ],
          ],
          const SizedBox(height: 20),
          Text(
            tr(
              'Only release information is requested. Your plates and profiles stay on this device.',
              'Impormasyon lang ng update ang hinihingi. Walang ipinapadalang plaka o profile.',
            ),
          ),
        ],
      ),
    );
  }
}
