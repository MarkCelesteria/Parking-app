import 'dart:typed_data';

import 'plate.dart';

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
