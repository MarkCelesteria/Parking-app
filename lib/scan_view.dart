import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'scanner.dart';

/// Small live-camera box showing only the scan area. Calls [onPlate] for each
/// confirmed plate (2 matching frames, then a cooldown).
class ScanView extends StatefulWidget {
  final void Function(String plate) onPlate;
  final bool Function()? isPaused;
  final bool torch;
  const ScanView({super.key, required this.onPlate, this.isPaused, this.torch = false});

  @override
  State<ScanView> createState() => _ScanViewState();
}

class _ScanViewState extends State<ScanView> {
  CameraController? _cam;
  final _scanner = PlateScanner();
  final _reads = <String>[];
  bool _busy = false;
  int _lastMs = 0, _lastHit = 0, _pauseUntil = 0, _lastAccept = 0;
  String? _lastKey;
  String _msg = 'Starting camera...';

  // Visible/scanned box as a fraction of the camera image.
  static const _bw = 0.85, _bh = 0.24;
  static const _roi = Rect.fromLTRB(
      (1 - _bw) / 2, (1 - _bh) / 2, (1 + _bw) / 2, (1 + _bh) / 2);

  static const _grp = {'W': 'M', 'H': 'M', 'E': 'F', '7': '1'};
  String _key(String s) => s.split('').map((c) => _grp[c] ?? c).join();

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _init();
  }

  @override
  void didUpdateWidget(ScanView old) {
    super.didUpdateWidget(old);
    if (old.torch != widget.torch) {
      _cam
          ?.setFlashMode(widget.torch ? FlashMode.torch : FlashMode.off)
          .catchError((_) {});
    }
  }

  Future<void> _init() async {
    try {
      final cams = await availableCameras();
      final back = cams.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
          orElse: () => cams.first);
      final c = CameraController(back, ResolutionPreset.high,
          enableAudio: false, imageFormatGroup: ImageFormatGroup.nv21);
      await c.initialize();
      try {
        await c.setFocusMode(FocusMode.auto);
      } catch (_) {}
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() {
        _cam = c;
        _msg = 'Point at a plate';
      });
      try {
        await c.setFlashMode(widget.torch ? FlashMode.torch : FlashMode.off);
      } catch (_) {}
      c.startImageStream(_onFrame);
    } catch (e) {
      if (mounted) setState(() => _msg = 'Camera error: $e');
    }
  }

  /// Crops the NV21 frame to the visible box, so OCR never sees anything else.
  InputImage? _toInput(CameraImage f) {
    final deg = _cam!.description.sensorOrientation;
    final rot = InputImageRotationValue.fromRawValue(deg);
    if (rot == null || f.planes.length != 1) return null;
    final w = f.width, h = f.height;
    final stride = f.planes.first.bytesPerRow;
    final src = f.planes.first.bytes;
    if (src.length < stride * h * 3 ~/ 2) return null;

    // box (upright fractions) -> sensor-space fractions
    final l = _roi.left, t = _roi.top, r = _roi.right, b = _roi.bottom;
    double sl, sr, st, sb;
    switch (deg) {
      case 90:
        sl = t; sr = b; st = 1 - r; sb = 1 - l;
        break;
      case 270:
        sl = 1 - b; sr = 1 - t; st = l; sb = r;
        break;
      case 180:
        sl = 1 - r; sr = 1 - l; st = 1 - b; sb = 1 - t;
        break;
      default:
        sl = l; sr = r; st = t; sb = b;
    }
    final x0 = (sl * w).floor() & ~1;
    final y0 = (st * h).floor() & ~1;
    final cw = ((sr * w).floor() & ~1) - x0;
    final ch = ((sb * h).floor() & ~1) - y0;
    if (cw < 16 || ch < 16) return null;

    final out = Uint8List(cw * ch * 3 ~/ 2);
    var o = 0;
    for (var y = 0; y < ch; y++) {
      final s = (y0 + y) * stride + x0;
      out.setRange(o, o + cw, src, s);
      o += cw;
    }
    final uv = stride * h;
    for (var y = 0; y < ch ~/ 2; y++) {
      final s = uv + (y0 ~/ 2 + y) * stride + x0;
      out.setRange(o, o + cw, src, s);
      o += cw;
    }
    return InputImage.fromBytes(
      bytes: out,
      metadata: InputImageMetadata(
        size: Size(cw.toDouble(), ch.toDouble()),
        rotation: rot,
        format: InputImageFormat.nv21,
        bytesPerRow: cw,
      ),
    );
  }

  Future<void> _onFrame(CameraImage f) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_busy || !mounted || now < _pauseUntil || now - _lastMs < 200) return;
    if (widget.isPaused?.call() ?? false) return;
    _busy = true;
    _lastMs = now;
    try {
      final img = _toInput(f);
      final plate = img == null ? null : await _scanner.read(img);
      if (plate == null && _lastKey != null && now - _lastHit > 3000) {
        _lastKey = null; // plate left the view: allow scanning it again
      }
      if (plate != null && mounted) {
        if (now - _lastHit > 2000) _reads.clear();
        _lastHit = now;
        _reads.add(plate);
        if (_reads.length > 2) _reads.removeAt(0);
        setState(() => _msg = plate);
        if (_reads.length == 2 && _key(_reads[0]) == _key(_reads[1])) {
          final k = _key(plate);
          final sameCar = k == _lastKey;
          _reads.clear();
          _lastKey = k;
          _lastAccept = now;
          _pauseUntil = now + 300;
          if (!sameCar) widget.onPlate(plate);
        }
      }
    } catch (e) {
      if (mounted) setState(() => _msg = 'Scan error: $e');
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _cam?.dispose();
    _scanner.close();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _cam;
    if (c == null) {
      return Container(
        height: 90,
        alignment: Alignment.center,
        color: Colors.black12,
        child: Text(_msg),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Stack(
        children: [
          ClipRect(
            child: Align(
              alignment: Alignment.center,
              widthFactor: _bw,
              heightFactor: _bh,
              child: AspectRatio(
                aspectRatio: 1 / c.value.aspectRatio,
                child: CameraPreview(c),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              color: Colors.black54,
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(_msg,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }
}