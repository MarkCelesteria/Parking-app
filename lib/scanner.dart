import 'dart:ui' show Rect;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'plate.dart';

class PlateScanner {
  final _rec = TextRecognizer(script: TextRecognitionScript.latin);

  /// image -> plate text (null if none). [roi] = box as fractions (0..1)
  /// of the upright image; text outside it is ignored.
  Future<String?> read(InputImage img, {Rect? roi}) async {
    Rect? area;
    final m = img.metadata;
    if (roi != null && m != null) {
      final turned = m.rotation == InputImageRotation.rotation90deg ||
          m.rotation == InputImageRotation.rotation270deg;
      final w = turned ? m.size.height : m.size.width;
      final h = turned ? m.size.width : m.size.height;
      area = Rect.fromLTRB(
              roi.left * w, roi.top * h, roi.right * w, roi.bottom * h)
          .inflate(w * 0.02);
    }

    final res = await _rec.processImage(img);
    final lines = [
      for (final b in res.blocks)
        for (final l in b.lines)
          if (area == null || area.contains(l.boundingBox.center)) l
    ];
    for (final l in lines) {
      print('OCR: ${l.text}');
    }

    // Logos (monument, round sticker) are odd-sized single characters: drop them.
    final els = [for (final l in lines) ...l.elements];
    final hs = [for (final e in els) e.boundingBox.height]..sort();
    final cs = [for (final e in els) e.boundingBox.center.dy]..sort();
    final mh = hs.isEmpty ? 0.0 : hs[hs.length ~/ 2];
    final mc = cs.isEmpty ? 0.0 : cs[cs.length ~/ 2];
    bool logo(TextElement e) {
      final t = normalizePlate(e.text);
      if (t.length > 1 || !'O0Q1ILD'.contains(t.isEmpty ? '-' : t)) return t.isEmpty;
      final h = e.boundingBox.height;
      return h > mh * 1.3 ||
          h < mh * 0.7 ||
          (e.boundingBox.center.dy - mc).abs() > mh * 0.3;
    }

    String clean(TextLine l) =>
        normalizePlate(l.elements.where((e) => !logo(e)).map((e) => e.text).join());

    for (final l in lines) {
      final p = matchPlateLogo(clean(l));
      if (p != null) return p;
    }

    // plate split in two pieces (letters | digits) on the same row
    for (final a in lines) {
      for (final b in lines) {
        if (identical(a, b)) continue;
        final ra = a.boundingBox, rb = b.boundingBox;
        if (ra.left < rb.left &&
            (ra.center.dy - rb.center.dy).abs() < ra.height / 2) {
          final p = matchPlateLogo(clean(a) + clean(b));
          if (p != null) return p;
        }
      }
    }
    return null;
  }

  void close() => _rec.close();
}