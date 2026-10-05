import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'scanner.dart';

/// Small live-camera box showing only the scan area. Calls [onPlate] for each
/// confirmed plate (2 matching frames, then a cooldown).
class ScanView extends StatefulWidget {
  final void Function(String plate) onPlate;
  const ScanView({super.key, required this.onPlate});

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
  static const _bw = 0.85, _bh = 0.18;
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

  Future<void> _init() async {
    try {
      final cams = await availableCameras();
      final back = cams.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
          orElse: () => cams.first);
      final c = CameraController(back, ResolutionPreset.veryHigh,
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
      c.startImageStream(_onFrame);
    } catch (e) {
      if (mounted) setState(() => _msg = 'Camera error: $e');
    }
  }

  InputImage? _toInput(CameraImage f) {
    final rot = InputImageRotationValue.fromRawValue(
        _cam!.description.sensorOrientation);
    if (rot == null || f.planes.length != 1) return null;
    return InputImage.fromBytes(
      bytes: f.planes.first.bytes,
      metadata: InputImageMetadata(
        size: Size(f.width.toDouble(), f.height.toDouble()),
        rotation: rot,
        format: InputImageFormat.nv21,
        bytesPerRow: f.planes.first.bytesPerRow,
      ),
    );
  }

  Future<void> _onFrame(CameraImage f) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_busy || !mounted || now < _pauseUntil || now - _lastMs < 150) return;
    _busy = true;
    _lastMs = now;
    try {
      final img = _toInput(f);
      final plate = img == null ? null : await _scanner.read(img, roi: _roi);
      if (plate != null && mounted) {
        if (now - _lastHit > 2000) _reads.clear();
        _lastHit = now;
        _reads.add(plate);
        if (_reads.length > 2) _reads.removeAt(0);
        setState(() => _msg = plate);
        if (_reads.length == 2 && _key(_reads[0]) == _key(_reads[1])) {
          final k = _key(plate);
          final sameCar = k == _lastKey && now - _lastAccept < 5000;
          _reads.clear();
          _lastKey = k;
          _lastAccept = now;
          _pauseUntil = now + 1000;
          if (!sameCar) widget.onPlate(plate);
        }
      }
    } catch (_) {
      // ignore a bad frame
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