import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'db.dart';
import 'scanner.dart';
import 'ocr.dart';
import 'settings.dart';
import 'frame_quality.dart';

import 'package:image/image.dart' as im;

/// Small live-camera box showing only the scan area. Calls [onPlate] for each
/// confirmed plate, with the other readings seen for it (to pick from).
class ScanView extends StatefulWidget {
  final Future<String?> Function(
    String plate,
    List<String> alts,
    Future<Uint8List> Function()? photo,
    bool review,
  )
  onPlate;
  final bool Function()? isPaused;
  final bool torch;
  final Listenable? sleepOn; // notified -> camera goes idle (tap to turn on)
  final Listenable? reloadPlates;
  const ScanView({
    super.key,
    required this.onPlate,
    this.isPaused,
    this.torch = false,
    this.sleepOn,
    this.reloadPlates,
  });

  @override
  State<ScanView> createState() => _ScanViewState();
}

class _ScanViewState extends State<ScanView> with WidgetsBindingObserver {
  CameraController? _cam;
  final _scanner = PlateScanner();
  final _reads = LiveReads();
  final _repeat = RepeatGuard();
  final _clock = Stopwatch()..start();
  final _quality = FrameQuality();
  bool get _adaptive => AppDb.instance.profile.on('adaptive');
  int _nextThermal = 0;
  bool _skipped = false;
  String get _hint => switch (_quality.hint) {
    FrameHint.dark => tr('Too dark · add light', 'Madilim · dagdagan ang ilaw'),
    FrameHint.glare => tr(
      'Glare · tilt slightly',
      'May silaw · ikiling nang kaunti',
    ),
    FrameHint.steady => tr('Hold steady', 'Huwag igalaw'),
    FrameHint.focus => tr('Check focus', 'Linawin ang kuha'),
    FrameHint.closer => tr(
      'Center plate · move closer',
      'Ilapit at igitna ang plaka',
    ),
  };
  Future<void> _thermal(CameraController cam) async {
    try {
      final level = await DevicePrefs.native.invokeMethod<int>('thermal');
      if (mounted && _cam == cam) _quality.warm = (level ?? 0) >= 3;
    } catch (_) {
      /* Use timing alone when thermal status is unavailable. */
    }
  }

  bool _preparing = true;
  int? _lastDecisionMs;
  bool get _boost => AppDb.instance.profile.on('boost');
  bool _autoTorch = false;
  int _frame = 0;
  int _darkFrames = 0;
  double _zoom = 1, _maxZoom = 1;
  int get _repeatMs =>
      AppDb.instance.profile.number('cooldown', 3).clamp(1, 600) * 1000;
  static Future<Uint8List> _crop(InputImage img, bool compact) =>
      Isolate.run(() {
        final m = img.metadata!;
        final gray = im.Image.fromBytes(
          width: m.size.width.toInt(),
          height: m.size.height.toInt(),
          numChannels: 1,
          bytes: img.bytes!.buffer,
        );
        return im.encodeJpg(
          im.copyRotate(gray, angle: m.rotation.rawValue),
          quality: compact ? 58 : 80,
        );
      });

  Set<String> _known = {};
  bool _busy = false;
  bool _starting = false;
  bool _background = false, _resumeCamera = false;
  bool _pendingSleep = false;
  Future<void>? _closing; // old camera still shutting down
  Timer? _idle;
  int _lastHit = 0;
  int _knownRevision = 0;
  String _msg = tr('Starting camera...', 'Binubuksan ang kamera…');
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
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    widget.sleepOn?.addListener(_onSleepReq);
    widget.reloadPlates?.addListener(_loadKnown);
    unawaited(
      _scanner.prepare().then((_) {
        _preparing = false;
        if (mounted && _cam != null)
          setState(() => _msg = tr('Point at a plate', 'Itutok sa plaka'));
      }),
    );
    _loadKnown();
    _loadAr();
    _init();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _background = false;
      if (_resumeCamera) {
        _resumeCamera = false;
        _wake();
      }
    } else if (!_background &&
        (state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached)) {
      _background = true;
      _resumeCamera = !_pendingSleep && (_cam != null || _starting);
      unawaited(_sleep());
    }
  }

  Future<void> _loadAr() async {
    final v = (await SharedPreferences.getInstance()).getDouble(_arKey);
    if (v != null && mounted && _cam == null) setState(() => _ar = v);
  }

  Future<void> _loadKnown() async {
    final revision = ++_knownRevision;
    try {
      final k = await AppDb.instance.knownPlates();
      if (mounted && revision == _knownRevision) _known = k;
    } catch (_) {}
  }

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
    CameraController? opening;
    try {
      await _closing;
      if (!mounted || _background) return;
      final cams = await availableCameras();
      if (!mounted || _background) return;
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
      opening = c;
      await c.initialize();
      try {
        _maxZoom = (await c.getMaxZoomLevel()).clamp(1.0, 5.0);
        _zoom = 1;
      } catch (_) {}
      try {
        await c.setFocusMode(FocusMode.auto);
      } catch (_) {}
      if (!mounted || _background) return;
      opening = null;
      setState(() {
        _cam = c;
        _msg = _preparing
            ? tr('Getting scanner ready…', 'Inihahanda ang scanner…')
            : tr('Point at a plate', 'Itutok sa plaka');
      });
      SharedPreferences.getInstance().then(
        (sp) => sp.setDouble(_arKey, c.value.aspectRatio),
      );
      try {
        await c.setFlashMode(widget.torch ? FlashMode.torch : FlashMode.off);
      } catch (_) {}
      if (!mounted || c != _cam) return;
      await c.startImageStream(_onFrame);
      if (!mounted || c != _cam) return;
      _startIdle();
      _applyTorch();
      if (_pendingSleep) {
        _pendingSleep = false;
        _sleep();
      }
    } catch (e) {
      if (mounted && !_background) {
        if (_cam != null) await _sleep();
        if (mounted) setState(() => _msg = 'Camera error: $e');
      }
    } finally {
      await opening?.dispose();
      _starting = false;
      if (mounted && !_background && _resumeCamera) {
        _resumeCamera = false;
        _wake();
      }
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
    _idle = Timer(const Duration(seconds: 30), () {
      if (!mounted || _cam == null) return;
      if (widget.isPaused?.call() ?? false) {
        _startIdle();
      } else {
        _sleep();
      }
    });
  }

  Future<void> _sleep() async {
    _idle?.cancel();
    _reads.clear();
    _autoTorch = false;
    _darkFrames = 0;
    _quality.reset();
    _nextThermal = 0;
    final c = _cam;
    if (c == null || !mounted) return;
    setState(() {
      _cam = null;
      _msg = tr(
        'Camera off · tap to turn on',
        'Patay ang kamera · pindutin para buksan',
      );
    });
    _closing = () async {
      try {
        await c.stopImageStream();
      } catch (_) {}
      await c.dispose();
    }();
    if (_starting && _background) _resumeCamera = true;
    await _closing;
  }

  void _wake() {
    if (_background || _cam != null) return;
    if (_starting) {
      _resumeCamera = true;
      return;
    }
    setState(() => _msg = tr('Starting camera...', 'Binubuksan ang kamera…'));
    _loadKnown();
    _init();
  }

  /// Crops the NV21 frame to the visible box, so OCR never sees anything else.
  InputImage? _toInput(CameraImage f) {
    final deg = _cam!.description.sensorOrientation;
    final rot = InputImageRotationValue.fromRawValue(deg);
    if (rot == null || f.planes.length != 1) return null;
    final w = f.width, h = f.height;
    final src = f.planes.first.bytes;
    final stride = src.length == w * h * 3 ~/ 2
        ? w
        : f.planes.first.bytesPerRow;
    if (stride < w || src.length < stride * h * 3 ~/ 2) return null;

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

    // Check exposure on a small grid before allocating and copying the crop.
    _quality.measure(src, y0 * stride + x0, stride, cw, ch);
    final mean = _quality.mean;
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
    if (_adaptive &&
        !_quality.shouldRead(
          _clock.elapsedMilliseconds,
          candidate: _reads.votes.frames.isNotEmpty,
        )) {
      _skipped = true;
      return null;
    }
    final out = Uint8List(cw * ch * 3 ~/ 2);
    var o = 0;
    for (var y = 0; y < ch; y++) {
      final s = (y0 + y) * stride + x0;
      out.setRange(o, o + cw, src, s);
      o += cw;
    }
    // Compare natural readings with contrast-enhanced ones on alternate frames.
    if ((_boost || _adaptive || mean < 85) && ++_frame % 2 == 0)
      enhanceLuma(out, cw * ch);

    final uv = stride * h;
    for (var y = 0; y < ch ~/ 2; y++) {
      final s = uv + (y0 ~/ 2 + y) * stride + x0;
      out.setRange(o, o + cw, src, s);
      o += cw;
    }
    final reduce =
        _adaptive &&
        _quality.reduce(cw, ch, candidate: _reads.votes.frames.isNotEmpty);
    final rw = reduce ? ((cw ~/ 2) & ~1) : cw,
        rh = reduce ? ((ch ~/ 2) & ~1) : ch;
    return InputImage.fromBytes(
      bytes: reduce ? halfNv21(out, cw, ch) : out,
      metadata: InputImageMetadata(
        size: Size(rw.toDouble(), rh.toDouble()),
        rotation: rot,
        format: InputImageFormat.nv21,
        bytesPerRow: rw,
      ),
    );
  }

  Future<void> _onFrame(CameraImage f) async {
    final now = _clock.elapsedMilliseconds;
    final cam = _cam;
    // Never queue stale frames behind ML Kit, a dialog or a database write.
    if (cam == null || _busy || _preparing || !mounted) return;
    if (widget.isPaused?.call() ?? false) {
      _reads.clear();
      return;
    }
    if (!_reads.takeFrame(now)) return;
    _busy = true;
    try {
      if (_adaptive && now >= _nextThermal) {
        _nextThermal = now + 15000;
        unawaited(_thermal(cam));
      }
      _skipped = false;
      final img = _toInput(f);
      if (_skipped) return;
      final plate = img == null
          ? null
          : await _scanner.read(img, enhanced: _boost, known: _known);
      if (!mounted || cam != _cam || (widget.isPaused?.call() ?? false)) {
        _reads.clear();
        return;
      }
      final finished = _clock.elapsedMilliseconds;
      if (_adaptive && img != null) _quality.timed(finished - now);
      if (plate != null &&
          _repeat.sameVehicle(plate) &&
          _repeat.blocked(plate, finished, _repeatMs)) {
        _reads.stationary(now);
        return;
      }
      final decision = _reads.observe(
        plate,
        started: now,
        finished: finished,
        known: _known.contains(plate),
        confidence: _scanner.confidence,
        unmodified: _scanner.unmodified,
      );
      if (plate == null || img == null) {
        final next = AppDb.instance.profile.on('guidance')
            ? _hint
            : tr('Point at a plate', 'Itutok sa plaka');
        if (finished - _lastHit > 1000 && _msg != next) {
          setState(() => _msg = next);
        }
        return;
      }
      _lastHit = finished;
      final votes = _reads.votes;
      final shown = decision?.plate ?? plate;
      final profile = AppDb.instance.profile;
      final label = profile.on('confidence')
          ? '$shown · ${votes.votes(shown)}/${votes.frames.length}'
          : shown;
      if (_msg != label) setState(() => _msg = label);
      if (decision == null) return;
      final win = decision.plate;
      if (_repeat.blocked(win, finished, _repeatMs)) {
        _reads.clear();
        return;
      }
      final alts = votes.alternatives(win, _known);
      _reads.clear();
      _startIdle();
      if (profile.on('confidence')) {
        setState(() => _lastDecisionMs = decision.elapsedMs);
      }
      Future<Uint8List>? crop;
      final saved = await widget.onPlate(
        win,
        alts,
        (profile.on('photo') || profile.on('compare')) && !profile.isJoin
            ? () => crop ??= _crop(
                img,
                profile.on('compact') && profile.on('photo'),
              )
            : null,
        decision.review || alts.isNotEmpty,
      );
      if (!mounted || cam != _cam) return;
      _repeat.remember(win, saved, _clock.elapsedMilliseconds);
      if (saved != null) _known.add(saved);
    } catch (e) {
      _reads.clear();
      if (mounted) setState(() => _msg = 'Scan error: $e');
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.sleepOn?.removeListener(_onSleepReq);
    widget.reloadPlates?.removeListener(_loadKnown);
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
                _lastDecisionMs == null
                    ? _msg
                    : '$_msg · last ${_lastDecisionMs}ms',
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
