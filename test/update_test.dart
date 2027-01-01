import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:parking_app/app_updates.dart';
import 'package:parking_app/update_feed.dart';

Map<String, dynamic> feed({
  String name = 'ParkIT-2.10.0.apk',
  String tag = 'v2.10.0',
}) => {
  'tag_name': tag,
  'draft': false,
  'prerelease': false,
  'body': 'New version',
  'assets': [
    {
      'name': name,
      'size': 3,
      'state': 'uploaded',
      'browser_download_url':
          'https://github.com/$repository/releases/download/$tag/$name',
      'digest': 'sha256:${sha256.convert([1, 2, 3])}',
    },
  ],
};

void main() {
  test('choose a verified matching Android APK or fall back to universal', () {
    const universal = 'ParkIT-2.10.0.apk';
    final data = feed();
    String? selected(String abi) => UpdateFile.parse(
      data,
      windows: false,
      androidAbi: abi,
    )?.url.pathSegments.last;
    for (final abi in ['arm64-v8a', 'armeabi-v7a', 'x86_64']) {
      expect(selected(abi), universal);
      final file = 'ParkIT-2.10.0-$abi.apk';
      (data['assets'] as List).addAll(feed(name: file)['assets'] as List);
      expect(selected(abi), file);
    }
    expect(selected('unknown'), universal);
    expect(
      UpdateFile.parse(data, windows: false)?.url.pathSegments.last,
      universal,
    );
    final mobile = (data['assets'] as List)[1];
    mobile['digest'] = 'bad';
    expect(() => selected('arm64-v8a'), throwsFormatException);
    expect(selected('x86_64'), 'ParkIT-2.10.0-x86_64.apk');
  });

  test('App version matches pubspec and compares numerically', () {
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('version: $installedVersion+'),
    );
    expect(newerVersion('2.10.0', '2.9.9'), isTrue);
    expect(newerVersion('2.9.9', '2.10.0'), isFalse);
    expect(newerVersion('2.1.0', '2.1.0'), isFalse);
    expect(newerVersion('2.10.1-beta', '2.1.0'), isFalse);
  });
  test('Stable updates require the exact repo, file, platform and SHA-256', () {
    expect(UpdateFile.parse(feed(), windows: false)?.version, '2.10.0');
    expect(
      UpdateFile.parse(feed(name: 'ParkIT-Windows.zip'), windows: true)?.size,
      3,
    );
    expect(
      UpdateFile.parse(feed()..['prerelease'] = true, windows: false),
      isNull,
    );
    expect(UpdateFile.parse(feed()..['draft'] = true, windows: false), isNull);
    expect(UpdateFile.parse(feed(tag: 'v2.0.0'), windows: false), isNull);
    expect(
      () => UpdateFile.parse(feed(), windows: true),
      throwsFormatException,
    );
    for (final pair in [
      ('browser_download_url', 'https://example.com/fake.apk'),
      ('size', 0),
      ('digest', 'bad'),
      ('state', 'pending'),
    ]) {
      final data = feed();
      data['assets'][0][pair.$1] = pair.$2;
      expect(
        () => UpdateFile.parse(data, windows: false),
        throwsFormatException,
      );
    }
    expect(
      allowedRedirect(
        Uri.parse('https://release-assets.githubusercontent.com/abc'),
      ),
      isTrue,
    );
    expect(allowedRedirect(Uri.parse('http://github.com/app')), isFalse);
    expect(
      allowedRedirect(Uri.parse('https://github.com.example.org/app')),
      isFalse,
    );
  });
  test('Corrupt cache and incomplete files cannot be installed', () async {
    final dir = await Directory.systemTemp.createTemp('parkit-check');
    addTearDown(() => dir.delete(recursive: true));
    final target = File('${dir.path}/test.apk');
    final update = UpdateFile.parse(feed(), windows: false)!;
    expect(await update.matches(target), isFalse);
    await target.writeAsBytes([1, 2]);
    expect(await update.matches(target), isFalse);
    await target.writeAsBytes([1, 2, 4]);
    expect(await update.matches(target), isFalse);
    await target.writeAsBytes([1, 2, 3]);
    expect(await update.matches(target), isTrue);
    expect(
      await UpdateDownload().save(
        update,
        target,
        (_) => fail('No download needed'),
      ),
      target,
    );
  });
  test(
    'Portable ZIP unpacks into a new folder and rejects escaping entries',
    () {
      final dir = Directory.systemTemp.createTempSync('parkit-check');
      addTearDown(() => dir.deleteSync(recursive: true));
      final files = Archive();
      for (final name in ['ParkIT.exe', 'flutter_windows.dll', 'data/app.so']) {
        files.addFile(ArchiveFile('ParkIT-Windows/$name', 1, [1]));
      }
      final zip = File('${dir.path}/local.zip')
        ..writeAsBytesSync(ZipEncoder().encode(files));
      final location = unpackWindows(zip.path, dir.path, '2.1.0');
      expect(File('$location/ParkIT.exe').existsSync(), isTrue);
      files.addFile(ArchiveFile('ParkIT-Windows/../outside', 1, [1]));
      zip.writeAsBytesSync(ZipEncoder().encode(files));
      expect(
        () => unpackWindows(zip.path, dir.path, '2.1.0'),
        throwsFormatException,
      );
      expect(File('${dir.path}/outside').existsSync(), isFalse);
    },
  );
}
