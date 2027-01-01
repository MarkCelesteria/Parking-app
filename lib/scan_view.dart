import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'db.dart';
import 'plate.dart';
import 'scanner.dart';
import 'ocr.dart';

import 'package:image/image.dart' as im;

/// Small live-camera box showing only the scan area. Calls [onPlate] for each
/// confirmed plate, with the other readings seen for it (to pick from).
class ScanView extends StatefulWidget {
  final Future<void> Function(
    String plate,
    List<String> alts,
    Uint8List? photo,
    bool review,
  )
  onPlate;
  final bool Function()? isPaused;
  final bool torch;
  final Listenable? sleepOn; // notified -> camera goes idle (tap to turn on)
  const ScanView({
    super.key,
    required this.onPlate,
    this.isPaused,
    this.torch = false,
    this.sleepOn,
  });

  @override
  State<ScanView> createState() => _ScanViewState();
}

class _ScanViewState extends State<ScanView> {
  CameraController? _cam;
  final _scanner = PlateScanner();
  final _votes = PlateVotes();
  bool get _boost => AppDb.instance.profile.on('boost');
  bool _autoTorch = false;
  int _frame = 0;
  int _darkFrames = 0;
  double _zoom = 1, _maxZoom = 1;
  int get _repeatMs =>
      AppDb.instance.profile.number('cooldown', 3).clamp(1, 600) * 1000;
  Uint8List? _crop(InputImage img) {
    if (!AppDb.instance.profile.on('photo')) return null;
    final m = img.metadata!;
    final gray = im.Image.fromBytes(
      width: m.size.width.toInt(),
      height: m.size.height.toInt(),
      numChannels: 1,
      bytes: img.bytes!.buffer,
    );
    return im.encodeJpg(
      im.copyRotate(gray, angle: m.rotation.rawValue),
      quality: 80,
    );
  }

  Set<String> _known = {};
  bool _busy = false;
  bool _starting = false;
  bool _pendingSleep = false;
  Future<void>? _closing; // old camera still shutting down
  Timer? _idle;
  int _idleSince = 0;
  static const _idleMs = 30000; // camera off after this long with no new scan
  int _lastMs = 0, _lastHit = 0, _pauseUntil = 0, _lastAccept = 0;
  String? _lastKey;
  String _msg = 'Starting camera...';
  double _ar = switch (AppDb.instance.profile.camRes) {
    'high' => 16 / 9,
    _ => 4 / 3,
  };
  String get _arKey => 'scan_ar_${AppDb.instance.profile.camRes}';

  // Visible/scanned box as a fraction of the camera image.
  static const _bw = 0.85;
  double get _bh => _boost ? 0.34 : 0.24;
  Rect get _roi =>
      Rect.fromLTRB((1 - _bw) / 2, (1 - _bh) / 2, (1 + _bw) / 2, (1 + _bh) / 2);

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    widget.sleepOn?.addListener(_onSleepReq);
    _loadKnown();
    _loadAr();
    _init();
  }

  Future<void> _loadAr() async {
    final v = (await SharedPreferences.getInstance()).getDouble(_arKey);
    if (v != null && mounted && _cam == null) setState(() => _ar = v);
  }

  Future<void> _loadKnown() async {
    try {
      final k = await AppDb.instance.knownPlates();
      if (mounted) _known = k;
    } catch (_) {}
  }

  /// Saved plate and no other saved plate looks like it: safe to accept now.
  bool _isSure(String plate) =>
      _known.contains(plate) && savedSuggestions(plate, _known).isEmpty;

  @override
  void didUpdateWidget(ScanView old) {
    super.didUpdateWidget(old);
    if (old.torch != widget.torch) {
      _autoTorch = false;
      _cam
          ?.setFlashMode(widget.torch ? FlashMode.torch : FlashMode.off)
          .catchError((_) {});
    }
  }

  Future<void> _init() async {
    _starting = true;
    try {
      await _closing;
      final cams = await availableCameras();
      final back = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cams.first,
      );
      final res = _boost
          ? ResolutionPreset.veryHigh
          : switch (AppDb.instance.profile.camRes) {
              'low' => ResolutionPreset.low,
              'high' => ResolutionPreset.high,
              _ => ResolutionPreset.medium,
            };
      final c = CameraController(
        back,
        res,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.nv21,
      );
      await c.initialize();
      try {
        _maxZoom = (await c.getMaxZoomLevel()).clamp(1.0, 5.0);
        _zoom = 1;
      } catch (_) {}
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
      SharedPreferences.getInstance().then(
        (sp) => sp.setDouble(_arKey, c.value.aspectRatio),
      );
      try {
        await c.setFlashMode(widget.torch ? FlashMode.torch : FlashMode.off);
      } catch (_) {}
      c.startImageStream(_onFrame);
      _startIdle();
      _applyTorch();
      if (_pendingSleep) {
        _pendingSleep = false;
        _sleep();
      }
    } catch (e) {
      if (mounted) setState(() => _msg = 'Camera error: $e');
    } finally {
      _starting = false;
    }
  }

  void _onSleepReq() {
    if (_starting) {
      _pendingSleep = true; // still starting: sleep as soon as it is up
    } else {
      _sleep();
    }
  }

  /// Some phones ignore the torch right after the camera starts. Repeat what a
  /// manual off/on does, a bit later, twice.
  Future<void> _applyTorch() async {
    for (final ms in [600, 900]) {
      await Future.delayed(Duration(milliseconds: ms));
      final c = _cam;
      if (c == null || !mounted || !widget.torch) return;
      try {
        await c.setFlashMode(FlashMode.off);
        await c.setFlashMode(FlashMode.torch);
      } catch (_) {}
    }
  }

  void _startIdle() {
    _idle?.cancel();
    if (AppDb.instance.profile.on('continuous')) return;
    _idleSince = DateTime.now().millisecondsSinceEpoch;
    _idle = Timer.periodic(const Duration(seconds: 1), (_) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (widget.isPaused?.call() ?? false) {
        _idleSince = now; // a dialog is open: not idle
        return;
      }
      if (now - _idleSince >= _idleMs) _sleep();
    });
  }

  Future<void> _sleep() async {
    _idle?.cancel();
    final c = _cam;
    if (c == null || !mounted) return;
    setState(() {
      _cam = null;
      _msg = 'Camera off · tap to turn on';
    });
    _closing = () async {
      try {
        await c.stopImageStream();
      } catch (_) {}
      await c.dispose();
    }();
    await _closing;
  }

  void _wake() {
    if (_starting || _cam != null) return;
    setState(() => _msg = 'Starting camera...');
    _init();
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
        sl = t;
        sr = b;
        st = 1 - r;
        sb = 1 - l;
        break;
      case 270:
        sl = 1 - b;
        sr = 1 - t;
        st = l;
        sb = r;
        break;
      case 180:
        sl = 1 - r;
        sr = 1 - l;
        st = 1 - b;
        sb = 1 - t;
        break;
      default:
        sl = l;
        sr = r;
        st = t;
        sb = b;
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
    var sum = 0, cnt = 0;
    for (var i = 0; i < cw * ch; i += 17) {
      sum += out[i];
      cnt++;
    }
    final mean = sum / cnt;
    if (AppDb.instance.profile.on('autoLight') && !widget.torch) {
      _darkFrames = mean < 50 ? _darkFrames + 1 : 0;
      if (!_autoTorch && _darkFrames >= 3) {
        _autoTorch = true;
        _cam?.setFlashMode(FlashMode.torch).catchError((_) {});
      } else if (_autoTorch && mean > 185) {
        _autoTorch = false;
        _cam?.setFlashMode(FlashMode.off).catchError((_) {});
      }
    }
    if (mean < (_boost ? 16 : 32)) return null;
    // Compare natural readings with contrast-enhanced ones on alternate frames.
    if ((_boost || mean < 85) && ++_frame % 2 == 0) enhanceLuma(out, cw * ch);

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
    final cam = _cam;
    if (cam == null ||
        _busy ||
        !mounted ||
        now < _pauseUntil ||
        now - _lastMs < 145 ||
        (widget.isPaused?.call() ?? false))
      return;
    _busy = true;
    _lastMs = now;
    try {
      final img = _toInput(f);
      final plate = img == null
          ? null
          : await _scanner.read(img, enhanced: _boost, known: _known);
      if (!mounted || cam != _cam || (widget.isPaused?.call() ?? false)) return;
      if (now - _lastHit > 1300) _votes.clear();
      if (plate == null || img == null) {
        if (now - _lastHit > 1000 && _msg != 'Point at a plate')
          setState(() => _msg = 'Point at a plate');
        return;
      }
      _lastHit = now;
      final win = _votes.add(
        plate,
        known: _isSure(plate),
        uncertain: (_scanner.confidence ?? 1) < .58,
      );
      final label = AppDb.instance.profile.on('confidence')
          ? '$plate · ${_votes.votes(plate)}/${_votes.frames.length}'
          : plate;
      if (_msg != label) setState(() => _msg = label);
      if (win == null) return;
      if (_lastKey != null &&
          closeReading(_lastKey!, win) &&
          now - _lastAccept < _repeatMs &&
          (_lastKey == win || now - _lastAccept < 1200)) {
        _lastAccept = now;
        return;
      }
      final alts = _votes.alternatives(win, _known);
      final review =
          _votes.split ||
          (_scanner.confidence ?? 1) < .58 ||
          (!_known.contains(win) && alts.isNotEmpty) ||
          (_known.contains(win) && alts.any(_known.contains));
      _votes.clear();
      _idleSince = now;
      _lastKey = win;
      _lastAccept = now;
      _pauseUntil = now + 300;
      await widget.onPlate(win, alts, _crop(img), review);
      _lastAccept = DateTime.now().millisecondsSinceEpoch;
      if (mounted) await _loadKnown();
    } catch (e) {
      if (mounted) setState(() => _msg = 'Scan error: $e');
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    widget.sleepOn?.removeListener(_onSleepReq);
    _idle?.cancel();
    _cam?.dispose();
    _scanner.close();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _cam;
    if (c == null) {
      // same size as the real preview: 85% of the width, 24% of the image height
      return LayoutBuilder(
        builder: (_, bc) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _wake,
          child: Container(
            width: bc.maxWidth * _bw,
            height: bc.maxWidth * _bh * _ar,
            padding: const EdgeInsets.all(8),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.black12,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              _msg,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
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
          if (AppDb.instance.profile.on('zoom') && _maxZoom > 1)
            Positioned(
              top: 0,
              right: 0,
              child: Material(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(16),
                child: TextButton(
                  onPressed: () async {
                    final next = _zoom >= _maxZoom
                        ? 1.0
                        : (_zoom + 0.5).clamp(1.0, _maxZoom);
                    try {
                      await c.setZoomLevel(next);
                      if (mounted) setState(() => _zoom = next);
                    } catch (_) {}
                  },
                  child: Text(
                    '${_zoom.toStringAsFixed(1)}×',
                    style: const TextStyle(color: Colors.white),
                  ),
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
              child: Text(
                _msg,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
