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

/// Small live-camera box showing only the scan area. Calls [onPlate] for each
/// confirmed plate, with the other readings seen for it (to pick from).
/// A saved plate with no look-alike among the saved plates is accepted on the
/// first read; anything else needs 3 matching reads, or 6 frames (best guess).
class ScanView extends StatefulWidget {
  final void Function(String plate, List<String> alts) onPlate;
  final bool Function()? isPaused;
  final bool torch;
  final Listenable? sleepOn; // notified -> camera goes idle (tap to turn on)
  const ScanView(
      {super.key,
      required this.onPlate,
      this.isPaused,
      this.torch = false,
      this.sleepOn});

  @override
  State<ScanView> createState() => _ScanViewState();
}

class _ScanViewState extends State<ScanView> {
  CameraController? _cam;
  final _scanner = PlateScanner();
  final _reads = <String>[];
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
  static const _bw = 0.85, _bh = 0.24;
  static const _roi = Rect.fromLTRB(
      (1 - _bw) / 2, (1 - _bh) / 2, (1 + _bw) / 2, (1 + _bh) / 2);

  static const _grp = {
    'W': 'M', 'H': 'M', 'E': 'F', '7': '1', 'Q': 'O', 'D': 'O', '0': 'O',
    'Y': 'V', '5': 'S'
  };
  String _key(String s) => s.split('').map((c) => _grp[c] ?? c).join();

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
      _known.contains(plate) &&
      !lookalikes(plate).any((a) => a != plate && _known.contains(a));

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
    _starting = true;
    try {
      await _closing;
      final cams = await availableCameras();
      final back = cams.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
          orElse: () => cams.first);
      final res = switch (AppDb.instance.profile.camRes) {
        'low' => ResolutionPreset.low,
        'high' => ResolutionPreset.high,
        _ => ResolutionPreset.medium,
      };
      final c = CameraController(back, res,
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
      SharedPreferences.getInstance()
          .then((sp) => sp.setDouble(_arKey, c.value.aspectRatio));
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
    var sum = 0, cnt = 0;
    for (var i = 0; i < cw * ch; i += 17) {
      sum += out[i];
      cnt++;
    }
    if (sum / cnt < 40) return null; // too dark, skip frame (tune 40)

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

  void _accept(String win, List<String> alts, int now) {
    final k = _key(win);
    final sameCar = k == _lastKey;
    _reads.clear();
    _lastKey = k;
    _lastAccept = now;
    _pauseUntil = now + 300;
    if (!sameCar) {
      widget.onPlate(win, alts);
      _known.add(win);
    }
  }

  Future<void> _onFrame(CameraImage f) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_cam == null || _busy || !mounted || now < _pauseUntil || now - _lastMs < 200) return;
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
        if (now - _lastHit > 3000) _reads.clear();
        _lastHit = now;
        _reads.add(plate);
        if (_reads.length > 6) _reads.removeAt(0);
        setState(() => _msg = plate);

        if (_isSure(plate)) {
          _accept(plate, [], now);
        } else {
          final groups = <String, List<String>>{};
          for (final r in _reads) {
            (groups[_key(r)] ??= []).add(r);
          }
          var best = groups.values.first;
          for (final g in groups.values) {
            if (g.length >= best.length) best = g;
          }
          // 3 matching reads = sure; 6 frames without a match = best guess + list
          if (best.length >= 3 || _reads.length >= 6) {
            final sb = StringBuffer();
            for (var i = 0; i < best.last.length; i++) {
              final cnt = <String, int>{};
              for (final r in best) {
                cnt[r[i]] = (cnt[r[i]] ?? 0) + 1;
              }
              sb.write(
                  cnt.entries.reduce((a, b) => b.value > a.value ? b : a).key);
            }
            final win = sb.toString();
            final cnt2 = <String, int>{};
            for (final r in _reads) {
              cnt2[r] = (cnt2[r] ?? 0) + 1;
            }
            final alts = (cnt2.keys.toList()
                  ..sort((a, b) => cnt2[b]!.compareTo(cnt2[a]!)))
                .where((r) => r != win)
                .toList();
            _accept(win, alts, now);
          }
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
          child: Text(_msg,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis),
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