// Run on YOUR PC only (never ships in the app).
//   dart run tool/license_tool.dart keygen
//   dart run tool/license_tool.dart make K7M2-9QXA 14      (14-day trial)
//   dart run tool/license_tool.dart make K7M2-9QXA perm    (permanent)
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;

// Keep this OUTSIDE the project folder and back it up.
const keyFile = r'C:\dev\license_private.key';
const logFile = r'C:\dev\license_log.csv';

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

Uint8List _unhex(String s) => Uint8List.fromList([
      for (var i = 0; i + 1 < s.length; i += 2)
        int.parse(s.substring(i, i + 2), radix: 16),
    ]);

String _b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');

String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

void main(List<String> a) {
  if (a.isNotEmpty && a[0] == 'keygen') {
    final f = File(keyFile);
    if (f.existsSync()) {
      print('Key file already exists: $keyFile');
      print('Making a new key would invalidate every license already given.');
      return;
    }
    final kp = ed.generateKey();
    f.writeAsStringSync(_hex(ed.seed(kp.privateKey)));
    print('Private key saved to $keyFile (keep it secret and back it up).');
    print('Public key - paste it into lib/license.dart as _publicKeyHex:');
    print(_hex(kp.publicKey.bytes));
    return;
  }

  if (a.isNotEmpty && a[0] == 'pubkey') {
    final f = File(keyFile);
    if (!f.existsSync()) {
      print('No key yet. Run: dart run tool/license_tool.dart keygen');
      return;
    }
    final key = ed.newKeyFromSeed(_unhex(f.readAsStringSync().trim()));
    print(_hex(ed.public(key).bytes));
    return;
  }

  if (a.isNotEmpty && a[0] == 'list') {
    final f = File(logFile);
    if (!f.existsSync()) {
      print('No licenses logged yet.');
      return;
    }
    final last = <String, List<String>>{};
    for (final line in f.readAsLinesSync()) {
      final c = line.split(',');
      if (c.length >= 5) last[c[1]] = c; // newest line per device wins
    }
    final today = _ymd(DateTime.now());
    final q = a.length > 1 ? a[1].toUpperCase() : '';
    var n = 0;
    for (final c in last.values) {
      if (q.isNotEmpty && c[1] != q) continue;
      n++;
      final w = c[4];
      final s = w.isEmpty
          ? 'no warranty'
          : (w.compareTo(today) >= 0
              ? 'IN WARRANTY until $w'
              : 'warranty expired $w');
      print('${c[1]}  ${c[2]}  license ${c[3]}  $s');
    }
    if (n == 0) print('Not found in the log.');
    return;
  }

  if (a.length == 2 && a[0] == 'check') {
    final f = File(keyFile);
    if (!f.existsSync()) {
      print('No key yet. Run: dart run tool/license_tool.dart keygen');
      return;
    }
    try {
      final parts = a[1].replaceAll(RegExp(r'\s'), '').split('.');
      final payload = base64Url.decode(base64Url.normalize(parts[0]));
      final sig = base64Url.decode(base64Url.normalize(parts[1]));
      final pub =
          ed.public(ed.newKeyFromSeed(_unhex(f.readAsStringSync().trim())));
      final ok = ed.verify(
          pub, Uint8List.fromList(payload), Uint8List.fromList(sig));
      if (!ok) {
        print('NOT genuine');
        return;
      }
      final p = utf8.decode(payload).split('|');
      print('Genuine. Device: ${p[0]}');
      print(p[1] == 'PERM' ? 'Permanent' : 'Valid through: ${p[1]}');
      print(p.length > 2
          ? 'Warranty through: ${p[2]} (${p[2].compareTo(_ymd(DateTime.now())) >= 0 ? 'ACTIVE' : 'EXPIRED'})'
          : 'No warranty');
    } catch (_) {
      print('Not a valid code');
    }
    return;
  }

  if ((a.length == 3 || a.length == 4) && a[0] == 'make') {
    final f = File(keyFile);
    if (!f.existsSync()) {
      print('No key yet. Run: dart run tool/license_tool.dart keygen');
      return;
    }
    final id = a[1].toUpperCase();
    final String exp;
    if (a[2].toLowerCase() == 'perm') {
      exp = 'PERM';
    } else {
      final days = int.tryParse(a[2]);
      if (days == null || days < 1) {
        print('Days must be a number (1 or more), or "perm".');
        return;
      }
      exp = _ymd(DateTime.now().add(Duration(days: days - 1)));
    }
    String? war;
    if (a.length == 4) {
      final wd = int.tryParse(a[3]);
      if (wd == null || wd < 1) {
        print('Warranty days must be a number (1 or more).');
        return;
      }
      war = _ymd(DateTime.now().add(Duration(days: wd - 1)));
    }
    final payload = utf8.encode(war == null ? '$id|$exp' : '$id|$exp|$war');
    final key = ed.newKeyFromSeed(_unhex(f.readAsStringSync().trim()));
    final sig = ed.sign(key, Uint8List.fromList(payload));
    print('Device: $id');
    print(exp == 'PERM' ? 'Permanent' : 'Valid through: $exp');
    print(war == null ? 'No warranty' : 'Warranty through: $war');
    print('');
    print('${_b64(payload)}.${_b64(sig)}');
    final who = (Platform.environment['LIC_NAME'] ?? '').replaceAll(',', ' ');
    File(logFile).writeAsStringSync(
      '${_ymd(DateTime.now())},$id,$who,$exp,${war ?? ''}\n',
      mode: FileMode.append,
    );
    return;
  }

  print('Usage:');
  print('  dart run tool/license_tool.dart keygen');
  print('  dart run tool/license_tool.dart make <DEVICE-ID> <days|perm> [warranty-days]');
}