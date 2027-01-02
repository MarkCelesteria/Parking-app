import 'dart:typed_data';

enum FrameHint { dark, glare, steady, focus, closer }

/// Sample at most 48 x 48 points. Do not retain camera frames between reads.
class FrameQuality {
  final _samples = Uint8List(48 * 48);
  int _n = 0;
  double mean = 0, motion = 0, detail = 0, highlights = 0;
  double cost = 0;
  int? _last;
  int _pass = 0;
  bool warm = false;
  void reset() {
    _n = 0;
    _last = null;
    _pass = 0;
    cost = 0;
    warm = false;
  }

  void measure(Uint8List bytes, int start, int stride, int w, int h) {
    var sum = 0, bright = 0, change = 0, edges = 0, points = 0;
    final dx = (w + 47) ~/ 48, dy = (h + 47) ~/ 48;
    for (var y = 0; y < h; y += dy) {
      final row = start + y * stride;
      for (var x = 0; x < w; x += dx) {
        final v = bytes[row + x];
        sum += v;
        if (v >= 235) bright++;
        change += (_samples[points] - v).abs();
        if (x + 1 < w) edges += (bytes[row + x + 1] - v).abs();
        if (y + 1 < h) edges += (bytes[row + stride + x] - v).abs();
        _samples[points++] = v;
      }
    }
    mean = sum / points;
    motion = _n == points ? change / points : 0;
    highlights = bright / points;
    detail = edges / (points * 2);
    _n = points;
  }

  FrameHint get hint => mean < 48
      ? FrameHint.dark
      : highlights > .24
      ? FrameHint.glare
      : motion > 21
      ? FrameHint.steady
      : detail < 2
      ? FrameHint.focus
      : FrameHint.closer;
  void timed(int elapsed) {
    cost = cost == 0 ? elapsed.toDouble() : cost * .7 + elapsed * .3;
  }

  bool shouldRead(int now, {required bool candidate}) {
    // A stationary camera still gets periodic full-resolution checks.
    final age = now - (_last ?? -10000);
    if (!candidate && motion < 2.2 && age < (warm ? 660 : 420)) return false;
    if (warm && age < (candidate ? 150 : 260)) return false;
    _last = now;
    _pass++;
    return true;
  }

  bool reduce(int w, int h, {required bool candidate}) =>
      !candidate &&
      w >= 400 &&
      h >= 400 &&
      _pass.isOdd &&
      (warm || cost > 145 || w * h > 550000);
}

/// Subsample an aligned NV21 image, retaining paired V/U samples.
Uint8List halfNv21(Uint8List bytes, int width, int height) {
  final w = (width ~/ 2) & ~1, h = (height ~/ 2) & ~1;
  final out = Uint8List(w * h * 3 ~/ 2);
  var i = 0;
  for (var y = 0; y < h; y++) {
    final row = 2 * y * width;
    for (var x = 0; x < w; x++) {
      out[i++] = bytes[row + x * 2];
    }
  }
  final uv = width * height;
  for (var y = 0; y < h ~/ 2; y++) {
    final row = uv + 2 * y * width;
    for (var x = 0; x < w; x += 2) {
      out[i++] = bytes[row + 2 * x];
      out[i++] = bytes[row + 2 * x + 1];
    }
  }
  return out;
}
