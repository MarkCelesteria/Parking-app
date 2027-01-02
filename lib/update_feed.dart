import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

const installedVersion = '2.2.0';
const repository = 'MarkCelesteria/Parking-app';
const latestEndpoint =
    'https://api.github.com/repos/$repository/releases/latest';
const _timeout = Duration(seconds: 18);
final _version = RegExp(
  r'^(0|[1-9][0-9]{0,7})\.(0|[1-9][0-9]{0,7})\.(0|[1-9][0-9]{0,7})$',
);

bool newerVersion(String candidate, String installed) {
  if (!_version.hasMatch(candidate) || !_version.hasMatch(installed))
    return false;
  final a = candidate.split('.').map(int.parse).toList();
  final b = installed.split('.').map(int.parse).toList();
  for (int i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

class UpdateFile {
  final String version, digest, notes;
  final Uri url;
  final int size;
  const UpdateFile(this.version, this.url, this.digest, this.size, this.notes);

  static UpdateFile? parse(
    Map<String, dynamic> release, {
    required bool windows,
    String? androidAbi,
    String current = installedVersion,
  }) {
    if (release['draft'] != false || release['prerelease'] != false)
      return null;
    final tag = release['tag_name'] as String;
    if (!tag.startsWith('v')) throw const FormatException('Unknown version');
    final version = tag.substring(1);
    if (!newerVersion(version, current)) return null;
    final assets = release['assets'] as List;
    var name = windows ? 'ParkIT-Windows.zip' : 'ParkIT-$version.apk';
    if (!windows &&
        const {'arm64-v8a', 'armeabi-v7a', 'x86_64'}.contains(androidAbi)) {
      final smaller = 'ParkIT-$version-$androidAbi.apk';
      if (assets.any((a) => a['name'] == smaller)) name = smaller;
    }
    final url = Uri.https(
      'github.com',
      '/$repository/releases/download/$tag/$name',
    );
    final matching = assets.where((a) => a['name'] == name);
    if (matching.length != 1) throw const FormatException('Missing update');
    final file = matching.single;
    final size = file['size'];
    final digest = file['digest'];
    if (file['state'] != 'uploaded' ||
        file['browser_download_url'] != url.toString() ||
        size is! int ||
        size <= 0 ||
        size > 300 * 1024 * 1024 ||
        digest is! String ||
        !RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException('Unverified release');
    }
    final body = (release['body'] as String? ?? '')
        .replaceAll(RegExp(r'[#*_`]'), '')
        .trim();
    return UpdateFile(
      version,
      url,
      digest.substring(7),
      size,
      body.length > 850 ? '${body.substring(0, 850)}…' : body,
    );
  }

  Future<bool> matches(File file) async =>
      await file.exists() &&
      await file.length() == size &&
      (await sha256.bind(file.openRead()).first).toString() == digest;
}

HttpClient _client() => HttpClient()
  ..connectionTimeout = _timeout
  ..userAgent = 'ParkIT-updates';

Future<UpdateFile?> latestUpdate({
  required bool windows,
  String? androidAbi,
  String current = installedVersion,
}) async {
  final client = _client();
  try {
    final req = await client
        .getUrl(Uri.parse(latestEndpoint))
        .timeout(_timeout);
    req.followRedirects = false;
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    final response = await req.close().timeout(_timeout);
    if (response.statusCode != 200)
      throw HttpException('GitHub ${response.statusCode}');
    final bytes = <int>[];
    await for (final data in response.timeout(_timeout)) {
      if (bytes.length + data.length > 512 * 1024)
        throw const FormatException('Release too large');
      bytes.addAll(data);
    }
    return UpdateFile.parse(
      jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
      windows: windows,
      androidAbi: androidAbi,
      current: current,
    );
  } finally {
    client.close(force: true);
  }
}

bool allowedRedirect(Uri url) =>
    url.scheme == 'https' &&
    url.userInfo.isEmpty &&
    url.port == 443 &&
    const {
      'github.com',
      'release-assets.githubusercontent.com',
      'objects.githubusercontent.com',
      'github-releases.githubusercontent.com',
    }.contains(url.host);

class UpdateDownload {
  final HttpClient _http = _client();
  bool _cancelled = false;
  void cancel() {
    _cancelled = true;
    _http.close(force: true);
  }

  void _check() {
    if (_cancelled) throw const HttpException('Cancelled');
  }

  Future<HttpClientResponse> _get(Uri url) async {
    for (int i = 0; i < 5; i++) {
      _check();
      if (!allowedRedirect(url))
        throw const FormatException('Unexpected download source');
      final req = await _http.getUrl(url).timeout(_timeout);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await req.close().timeout(const Duration(seconds: 40));
      if (response.statusCode == 200) return response;
      final next = response.headers.value(HttpHeaders.locationHeader);
      if (!response.isRedirect || next == null)
        throw HttpException('Download ${response.statusCode}');
      await response.drain<void>().timeout(_timeout);
      url = url.resolve(next);
    }
    throw const HttpException('Too many redirects');
  }

  Future<File> save(
    UpdateFile update,
    File target,
    void Function(double) progress,
  ) async {
    final temp = File('${target.path}.part');
    try {
      if (await update.matches(target)) return target;
      final response = await _get(update.url);
      if (response.contentLength != -1 &&
          response.contentLength != update.size) {
        throw const FormatException('Wrong file size');
      }
      final out = await temp.open(mode: FileMode.write);
      try {
        var total = 0;
        var lastPercent = -1;
        await for (final chunk in response.timeout(
          const Duration(seconds: 40),
        )) {
          _check();
          total += chunk.length;
          if (total > update.size) throw const FormatException('Too much data');
          await out.writeFrom(chunk);
          final percent = total * 100 ~/ update.size;
          if (percent != lastPercent) {
            progress(total / update.size);
            lastPercent = percent;
          }
        }
      } finally {
        await out.close();
      }
      _check();
      if (!await update.matches(temp))
        throw const FormatException('Invalid download');
      _check();
      return await temp.rename(target.path);
    } finally {
      _http.close(force: true);
      if (await temp.exists()) await temp.delete();
    }
  }
}
