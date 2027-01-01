import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'plate.dart';

class PlateScanner {
  final _rec = TextRecognizer(script: TextRecognitionScript.latin);

  /// image -> plate text (null if none). [roi] = box as fractions (0..1)
  /// of the upright image; text outside it is ignored.
  double? confidence;
  Future<String?> read(
    InputImage img, {
    Rect? roi,
    bool enhanced = false,
    Set<String> known = const {},
  }) async {
    confidence = null;
    Rect? area;
    final m = img.metadata;
    if (roi != null && m != null) {
      final turned =
          m.rotation == InputImageRotation.rotation90deg ||
          m.rotation == InputImageRotation.rotation270deg;
      final w = turned ? m.size.height : m.size.width;
      final h = turned ? m.size.width : m.size.height;
      area = Rect.fromLTRB(
        roi.left * w,
        roi.top * h,
        roi.right * w,
        roi.bottom * h,
      ).inflate(w * 0.02);
    }

    final res = await _rec.processImage(img);
    final all = [
      for (final b in res.blocks)
        for (final l in b.lines)
          if (area == null || area.contains(l.boundingBox.center)) l,
    ];

    // ML Kit reports text direction in the camera's own frame: upright text is
    // at -rotation. Text ~180 deg away from that is upside-down and reads as
    // other characters, so drop it.
    final rot = (m?.rotation.rawValue ?? 0) * math.pi / 180;
    bool upright(TextLine l) {
      final c = l.cornerPoints;
      if (c.length < 2) return true;
      final a = math.atan2(
        (c[1].y - c[0].y).toDouble(),
        (c[1].x - c[0].x).toDouble(),
      );
      var d = (a + rot) % (2 * math.pi); // 0 = upright
      if (d > math.pi) d -= 2 * math.pi;
      return d.abs() < 1.0 || a.abs() < 0.60;
    }

    final lines = [
      for (final l in all)
        if (upright(l)) l,
    ];

    // Logos (monument, round sticker) are odd-sized single characters: drop them.
    final els = [for (final l in lines) ...l.elements];
    final hs = [for (final e in els) e.boundingBox.height]..sort();
    final cs = [for (final e in els) e.boundingBox.center.dy]..sort();
    final mh = hs.isEmpty ? 0.0 : hs[hs.length ~/ 2];
    final mc = cs.isEmpty ? 0.0 : cs[cs.length ~/ 2];
    // Small print / stickers (e.g. the year between CXL and 100): an element
    // under half the height of the element next to it. A slow shrink across an
    // angled plate never triggers this, only a sudden drop does.
    final ordered = [...els]
      ..sort((a, b) => a.boundingBox.left.compareTo(b.boundingBox.left));
    final tiny = <TextElement>{};
    for (var i = 0; i < ordered.length; i++) {
      final me = ordered[i].boundingBox;
      var nb = 0.0;
      for (final j in [i - 1, i + 1]) {
        if (j < 0 || j >= ordered.length) continue;
        final o = ordered[j].boundingBox;
        if ((o.center.dy - me.center.dy).abs() > o.height)
          continue; // other row
        if (o.height > nb) nb = o.height;
      }
      if (me.height < nb * 0.5) tiny.add(ordered[i]);
    }

    bool logo(TextElement e) {
      final t = normalizePlate(e.text);
      if (t.length > 1 || !'O0Q1ILDA'.contains(t.isEmpty ? '-' : t))
        return t.isEmpty;
      final h = e.boundingBox.height;
      return h > mh * 1.3 ||
          h < mh * 0.7 ||
          (e.boundingBox.center.dy - mc).abs() > mh * 0.3;
    }

    bool small(TextElement e) => tiny.contains(e);

    String clean(TextLine l) => normalizePlate(
      l.elements.where((e) => !logo(e) && !small(e)).map((e) => e.text).join(),
    );

    double best = -1;
    String? result;
    void rank(String raw, TextLine a, [TextLine? b]) {
      final p = matchPlateLogo(raw);
      if (p == null) return;
      final c = [
        a.confidence,
        b?.confidence,
      ].whereType<double>().where((x) => x > 0);
      final quality = c.isEmpty ? 0.75 : c.reduce(math.min);
      final fixes = p.length == raw.length
          ? [
              for (var i = 0; i < p.length; i++)
                if (p[i] != raw[i]) i,
            ].length
          : 1;
      if (fixes > 2) return;
      final width = a.boundingBox.width + (b?.boundingBox.width ?? 0);
      final score =
          quality * 3 +
          math.min(1.0, width / 180) +
          math.min(7, p.length) * .12 -
          fixes * .55 +
          (known.contains(p) ? 0.45 : 0);
      if (score > best) {
        result = p;
        best = score;
        confidence = quality;
      }
    }

    for (final a in lines.take(12)) {
      final first = clean(a);
      rank(first, a);
      for (final b in lines.take(12)) {
        if (identical(a, b)) continue;
        final ra = a.boundingBox, rb = b.boundingBox;
        final h = math.max(ra.height, rb.height);
        final inline =
            ra.left < rb.left &&
            (ra.center.dy - rb.center.dy).abs() < h * .6 &&
            rb.left - ra.right < h * 3;
        final stacked =
            enhanced &&
            rb.center.dy - ra.center.dy > h * .65 &&
            rb.center.dy - ra.center.dy < h * 2.6 &&
            (ra.center.dx - rb.center.dx).abs() < h * 1.7;
        if (inline || stacked) {
          final second = clean(b);
          if (first.isNotEmpty && second.isNotEmpty) rank(first + second, a, b);
        }
      }
    }
    return result;
  }

  void close() => _rec.close();
}
