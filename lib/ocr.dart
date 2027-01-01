import 'dart:typed_data';

import 'plate.dart';

/// Monotonic milliseconds, starting at capture of the first plausible frame.
/// A slow recognizer may trigger a review, never a single-frame auto-save.
class LiveReads {
  final votes = PlateVotes();
  int? _firstStart, _lastFinish, _lastStart, _idleFrom;
  bool _strong = true, _uncertain = false;
  static final _tricky = RegExp('[17MNHW]');

  // While searching, avoid running ML Kit at the full preview frame rate.
  // Once a candidate is in view, sample the next fresh frame sooner.
  bool takeFrame(int now) {
    final last = _lastStart;
    final idle = now - (_idleFrom ?? now);
    final interval = votes.frames.isNotEmpty
        ? 65
        : idle >= 1500
        ? 300
        : 100;
    if (last != null && now - last < interval) return false;
    _lastStart = now;
    return true;
  }

  void clear() {
    votes.clear();
    _firstStart = _lastFinish = _lastStart = _idleFrom = null;
    _strong = true;
    _uncertain = false;
  }

  void stationary(int now) {
    clear();
    _lastStart = now;
    _idleFrom = now - 1500;
  }

  ({String plate, bool review, int elapsedMs})? observe(
    String? plate, {
    required int started,
    required int finished,
    required bool known,
    required bool unmodified,
    double? confidence,
  }) {
    // Compare the gap between frames, excluding time spent in ML Kit.
    if ((_lastFinish != null && started - _lastFinish! > 900) ||
        (plate != null &&
            votes.frames.isNotEmpty &&
            !closeReading(votes.frames.first, plate))) {
      clear();
    }
    _lastStart = started;
    if (plate == null) {
      _idleFrom ??= started;
      return null;
    }
    _idleFrom = null;
    _firstStart ??= started;
    _lastFinish = finished;
    final elapsed = finished - _firstStart!;
    _strong &= unmodified && (confidence ?? 0) >= .90;
    _uncertain |= confidence != null && confidence < .58;
    var winner = votes.add(plate, known: known, uncertain: _uncertain);
    final n = votes.votes(plate);
    final split = votes.split;
    if (winner == null &&
        !split &&
        _strong &&
        n >= (_tricky.hasMatch(plate) ? 3 : 2)) {
      winner = plate;
    }
    var review = split || _uncertain;
    // Two agreeing frames are enough to ASK on a slow device. If frames
    // disagree, include all plausible readings and let the operator choose.
    if (winner == null &&
        (elapsed >= 1000 || (split && votes.frames.length >= 4))) {
      for (final candidate in votes.frames) {
        if (votes.votes(candidate) >= 2 &&
            (winner == null || votes.votes(candidate) > votes.votes(winner))) {
          winner = candidate;
        }
      }
      review = true;
    }
    if (winner == null) return null;
    return (plate: winner, review: review, elapsedMs: elapsed);
  }
}

/// Repeated frames of the same vehicle extend its cooldown. A different
/// look-alike must be able to progress to review instead of being locked out.
class RepeatGuard {
  String? _read, _saved;
  int _lastSeen = 0;
  bool sameVehicle(String plate) => plate == _read || plate == _saved;

  bool blocked(String plate, int now, int repeatMs) {
    final age = now - _lastSeen;
    if (_read == null || age >= repeatMs) return false;
    if (sameVehicle(plate)) {
      _lastSeen = now;
      return true;
    }
    return age < 500 && closeReading(_read!, plate);
  }

  void remember(String read, String? saved, int now) {
    _read = read;
    _saved = saved;
    _lastSeen = now;
  }
}

/// Percentile stretch on the luminance plane only. Preserve chroma for ML Kit.
void enhanceLuma(Uint8List yuv, int pixels) {
  final hist = List<int>.filled(256, 0);
  for (var i = 0; i < pixels; i += 7) {
    hist[yuv[i]]++;
  }
  final threshold = (pixels / 7 * .035).ceil();
  int percentile(int i, int step) {
    var sum = 0;
    while (i >= 0 && i < 256) {
      sum += hist[i];
      if (sum >= threshold) return i;
      i += step;
    }
    return step > 0 ? 0 : 255;
  }

  final low = percentile(0, 1), high = percentile(255, -1);
  if (high - low < 14 || high - low > 175) return;
  final lut = Uint8List.fromList(
    List.generate(
      256,
      (v) => (16 + ((v - low) * 219 / (high - low)).round()).clamp(16, 235),
    ),
  );
  for (var i = 0; i < pixels; i++) {
    yuv[i] = lut[yuv[i]];
  }
}

/// Count actual readings, never synthesize a plate from unrelated frames.
class PlateVotes {
  final List<String> frames = [];
  bool get split => frames.toSet().length > 1;
  void clear() => frames.clear();
  int votes(String plate) => frames.where((s) => s == plate).length;
  String? add(String plate, {bool known = false, bool uncertain = false}) {
    if (frames.isNotEmpty && !closeReading(frames.first, plate)) clear();
    frames.add(plate);
    if (frames.length > 7) frames.removeAt(0);
    final n = votes(plate);
    final tricky = RegExp('[17MNHW]').hasMatch(plate);
    final threshold = uncertain || tricky
        ? 4
        : known
        ? 2
        : 3;
    if (n >= threshold && n * 2 > frames.length) return plate;
    // A persistent split is reviewed by the operator. Prefer a real reading
    // supported by multiple frames over making up an unseen combination.
    if (frames.length >= 6 && split) {
      final choices = frames.toSet().toList()
        ..sort((a, b) => votes(b).compareTo(votes(a)));
      if (votes(choices.first) >= 2) return choices.first;
    }
    return null;
  }

  List<String> alternatives(String win, Set<String> known) => {
    ...savedSuggestions(win, known),
    ...frames.reversed.where((e) => e != win && closeReading(e, win)),
  }.take(6).toList();
}
