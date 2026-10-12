import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// ParkIT logo: P (color -> amber pixel blend) inside amber scan corners.
class ParkitLogo extends StatelessWidget {
  final double size;
  final Color color;
  const ParkitLogo({super.key, this.size = 96, required this.color});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _LogoPainter(color));
}

class _LogoPainter extends CustomPainter {
  final Color color;
  _LogoPainter(this.color);

  static const _amber = Color(0xFFFFA000);
  static const _bayer = [
    [0, 8, 2, 10],
    [12, 4, 14, 6],
    [3, 11, 1, 9],
    [15, 7, 13, 5],
  ];

  @override
  void paint(Canvas canvas, Size s) {
    canvas.scale(s.width / 352);
    canvas.translate(-80, -80);

    // scan corners
    final line = Paint()
      ..color = _amber
      ..style = PaintingStyle.stroke
      ..strokeWidth = 24
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
        Path()
          ..moveTo(96, 170)
          ..lineTo(96, 96)
          ..lineTo(170, 96)
          ..moveTo(342, 96)
          ..lineTo(416, 96)
          ..lineTo(416, 170)
          ..moveTo(96, 342)
          ..lineTo(96, 416)
          ..lineTo(170, 416)
          ..moveTo(416, 342)
          ..lineTo(416, 416)
          ..lineTo(342, 416),
        line);

    // P shape
    const r28 = Radius.circular(28);
    final stem = Path()
      ..moveTo(216, 128)
      ..lineTo(188, 128)
      ..arcToPoint(const Offset(160, 156), radius: r28, clockwise: false)
      ..lineTo(160, 356)
      ..arcToPoint(const Offset(188, 384), radius: r28, clockwise: false)
      ..lineTo(216, 384)
      ..close();
    final bowl = Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(216, 128)
      ..lineTo(268, 128)
      ..arcToPoint(const Offset(268, 292),
          radius: const Radius.circular(82), clockwise: true)
      ..lineTo(216, 292)
      ..close()
      ..moveTo(216, 176)
      ..lineTo(216, 244)
      ..lineTo(268, 244)
      ..arcToPoint(const Offset(268, 176),
          radius: const Radius.circular(34), clockwise: false)
      ..close();

    final base = Paint()
      ..color = color
      ..isAntiAlias = true;
    canvas.drawPath(stem, base);
    canvas.drawPath(bowl, base);

    // amber pixels fade in over the bowl
    final px = Paint()
      ..color = _amber
      ..isAntiAlias = false;
    canvas.save();
    canvas.clipPath(bowl);
    for (var r = 0; r < 43; r++) {
      for (var c = 0; c < 32; c++) {
        final x = 160 + (c + 0.5) * 6;
        final t = ((x - 220) / 88).clamp(0.0, 1.0);
        if (t > (_bayer[r % 4][c % 4] + 0.5) / 16) {
          canvas.drawRect(
              Rect.fromLTWH(160.0 + c * 6, 128.0 + r * 6, 6, 6), px);
        }
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LogoPainter old) => old.color != color;
}

/// The logo as a transparent PNG (used in the PDF header).
Future<Uint8List> parkitLogoPng(
    {int px = 512, Color color = const Color(0xFF263238)}) async {
  final rec = ui.PictureRecorder();
  _LogoPainter(color).paint(ui.Canvas(rec), Size.square(px.toDouble()));
  final img = await rec.endRecording().toImage(px, px);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}