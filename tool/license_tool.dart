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

  if (a.length == 3 && a[0] == 'make') {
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
    final payload = utf8.encode('$id|$exp');
    final key = ed.newKeyFromSeed(_unhex(f.readAsStringSync().trim()));
    final sig = ed.sign(key, Uint8List.fromList(payload));
    print('Device: $id');
    print(exp == 'PERM' ? 'Permanent' : 'Valid through: $exp');
    print('');
    print('${_b64(payload)}.${_b64(sig)}');
    return;
  }

  print('Usage:');
  print('  dart run tool/license_tool.dart keygen');
  print('  dart run tool/license_tool.dart make <DEVICE-ID> <days|perm>');
}