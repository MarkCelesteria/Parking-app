import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:ed25519_edwards/ed25519_edwards.dart' as ed;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:shared_preferences/shared_preferences.dart';

/// Public key (hex) printed by: dart run tool/license_tool.dart keygen
/// It can only CHECK licenses, never make them.
const _publicKeyHex = 'ee6f95ac4943aaf8a10a0572838b4a39f8c8eaa016aeb246f96d7951af04983b';

const _perm = 'PERM';

class LicenseStatus {
  final bool ok;
  final String text;
  const LicenseStatus(this.ok, this.text);
}

/// A license code is  base64url("DEVICEID|EXPIRY") + "." + base64url(signature)
/// where EXPIRY is yyyy-MM-dd (valid through that day) or PERM.
class LicenseService {
  static String _why = '';
  static String? _war;
  static Uint8List _unhex(String s) => Uint8List.fromList([
        for (var i = 0; i + 1 < s.length; i += 2)
          int.parse(s.substring(i, i + 2), radix: 16),
      ]);

  static String? _fake; // debug builds only

  static Future<void> _loadFake() async {
    _fake = kDebugMode
        ? (await SharedPreferences.getInstance()).getString('debug_date')
        : null;
  }

  /// Debug builds only: pretend today is [d] (yyyy-MM-dd). null = real date.
  static Future<void> setDebugDate(String? d) async {
    if (!kDebugMode) return;
    final sp = await SharedPreferences.getInstance();
    if (d == null) {
      await sp.remove('debug_date');
    } else {
      await sp.setString('debug_date', d);
    }
    _fake = d;
    // keep the "date was set back" guard happy
    await sp.setString('license_seen', _today());
  }

  static String _today() => _fake ?? _real();

  static String _real() {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
  }

  /// Random ID made once per install, shown to the customer (e.g. K7M2-9QXA).
  static Future<String> deviceId() async {
    final sp = await SharedPreferences.getInstance();
    var id = sp.getString('device_id');
    if (id == null) {
      const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
      final r = Random.secure();
      final raw =
          List.generate(8, (_) => chars[r.nextInt(chars.length)]).join();
      id = '${raw.substring(0, 4)}-${raw.substring(4)}';
      await sp.setString('device_id', id);
    }
    return id;
  }

  /// Expiry ('PERM' or yyyy-MM-dd) if the code is genuine and made for this
  /// phone, otherwise null.
  static Future<String?> _check(String code) async {
    try {
      final parts = code.split('.');
      if (parts.length != 2) {
        _why = 'Not accepted';
        return null;
      }
      final payload = base64Url.decode(base64Url.normalize(parts[0]));
      final sig = base64Url.decode(base64Url.normalize(parts[1]));
      final ok = ed.verify(
        ed.PublicKey(_unhex(_publicKeyHex)),
        Uint8List.fromList(payload),
        Uint8List.fromList(sig),
      );
      if (!ok) {
        _why = 'Not accepted';
        return null;
      }
      final f = utf8.decode(payload).split('|');
      if (f.length < 2 || f.length > 3 || f[0] != await deviceId()) {
        _why = 'Not for this device';
        return null;
      }
      _war = f.length == 3 ? f[2] : null; // optional warranty end (yyyy-MM-dd)
      return f[1];
    } catch (e) {
      _why = 'Not accepted';
      return null;
    }
  }

  static Future<LicenseStatus> status() async {
    await _loadFake();
    final sp = await SharedPreferences.getInstance();
    final today = _today();

    // Clock guard: remember the latest date seen; refuse if the date was set back.
    final last = sp.getString('license_seen') ?? today;
    if (DateTime.parse(last).difference(DateTime.parse(today)).inDays >= 2) {
      return const LicenseStatus(false, 'The phone date was set back. Fix the date.');
    }
    if (today.compareTo(last) > 0 || !sp.containsKey('license_seen')) {
      await sp.setString('license_seen', today);
    }

    final dbg = kDebugMode ? sp.getString('debug_license') : null;
    final code = sp.getString('license');
    if (dbg == null && code == null) {
      return const LicenseStatus(false, 'Not licensed');
    }
    final exp = dbg ?? await _check(code!);
    if (exp == null) {
      return LicenseStatus(false, _why);
    }
    if (exp == _perm) return const LicenseStatus(true, 'Licensed · permanent');
    if (exp.compareTo(today) < 0) {
      return const LicenseStatus(false, 'Already expired');
    }
    final left = DateTime.parse(exp).difference(DateTime.parse(today)).inDays + 1;
    return LicenseStatus(true, 'Trial · until $exp ($left day${left == 1 ? '' : 's'} left)');
  }

  static Future<bool> valid() async => (await status()).ok;

  /// Warranty end date (yyyy-MM-dd) of the saved license, or null if none.
  static Future<String?> warrantyUntil() async {
    final code = (await SharedPreferences.getInstance()).getString('license');
    if (code == null || await _check(code) == null) return null;
    return _war;
  }

  /// Test only: removes the saved license.
  static Future<void> remove() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove('license');
    await sp.remove('debug_license');
  }

  /// Debug builds only: fake license. [exp] = 'PERM' or yyyy-MM-dd.
  static Future<void> setDebugLicense(String exp) async {
    if (!kDebugMode) return;
    await (await SharedPreferences.getInstance())
        .setString('debug_license', exp);
  }

  /// Saves a pasted license. Returns an error message, or null if it worked.
  static Future<String?> import(String code) async {
    await _loadFake();
    final c = code.replaceAll(RegExp(r'\s'), '');
    final exp = await _check(c);
    if (exp == null) return _why;
    if (exp != _perm && exp.compareTo(_today()) < 0) {
      return 'Already expired';
    }
    await (await SharedPreferences.getInstance()).setString('license', c);
    return null;
  }
}