// ═══════════════════════════════════════════════════════════════════════════
// sign_camera_screen.dart  —  Sign Detection  v6.1  (UI FIXED)
//
// FIXES IN THIS VERSION (on top of v6.0):
//  • UI: Top bar overflow (yellow stripe) fixed — wrapped in Positioned
//  • UI: Spacer removed from top bar — was causing overflow
//  • UI: Help button removed from top bar — not needed
//  • UI: HandPill "No hand" text shortened to "○" to save space
//  • UI: Calibration & Demo banners use MediaQuery offset instead of hardcoded top:100
// ═══════════════════════════════════════════════════════════════════════════

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:tflite_flutter/tflite_flutter.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

// ─── Normalization mode ───────────────────────────────────────────────────────
enum NormMode { autoDetecting, div255, mobilenet }

// ─── App screen modes ─────────────────────────────────────────────────────────
enum CameraMode { live, demo }

class SignCameraScreen extends StatefulWidget {
  const SignCameraScreen({super.key});
  @override
  State<SignCameraScreen> createState() => SignCameraScreenState();
}

class SignCameraScreenState extends State<SignCameraScreen>
    with TickerProviderStateMixin {

  // ── Camera ──────────────────────────────────────────────────────────────────
  CameraController?        controller;
  List<CameraDescription>? cameras;
  int    _currentCameraIndex = 1; // front camera by default
  bool   isSwitching         = false;
  double _zoomLevel          = 1.0;

  // ── Model ────────────────────────────────────────────────────────────────────
  Interpreter? interpreter;
  bool isDetecting      = false;
  int  _frameCount      = 0;
  int  _modelOutputSize = 27;
  static const String _modelAsset = 'assets/model/sign_model.tflite';

  // Normalization auto-detection
  NormMode _normMode        = NormMode.autoDetecting;
  int      _autoDetectCount = 0;
  double   _div255Sum       = 0;
  double   _mnetSum         = 0;

  // Labels — must match your trained model order exactly
  static const List<String> _labels = [
    'A','B','C','D','E','F','G','H','I','J','K','L','M',
    'N','O','P','Q','R','S','T','U','V','W','X','Y','Z',
    'nothing',
  ];

  // ── Detection state ──────────────────────────────────────────────────────────
  String detectedSign    = "";
  double _lastConfidence = 0.0;
  String _top3           = "";

  // Temporal smoothing — majority vote buffer
  final List<String> _predBuffer = [];
  static const int   _bufSize    = 15;

  double _threshold      = 0.82;
  int    _framesNoStable = 0;
  static const int _noStableLimit = 30;

  // ── Word building ────────────────────────────────────────────────────────────
  String _currentWord      = "";
  String _holdingLetter    = "";
  int    _consecutiveCount = 0;
  static const int _holdThreshold = 16;
  String _lastAddedLetter  = "";
  bool   _letterCooldown   = false;
  Timer? _noHandTimer;
  static const Duration _noHandDelay = Duration(milliseconds: 2000);

  // ── Word history ─────────────────────────────────────────────────────────────
  final List<String> _wordHistory = [];
  static const int   _maxHistory  = 8;

  // ── TTS ──────────────────────────────────────────────────────────────────────
  FlutterTts flutterTts = FlutterTts();
  bool _isSpeaking = false;
  bool _autoSpeak  = true;

  // ── Session stats ─────────────────────────────────────────────────────────────
  int              _sessionLetters = 0;
  int              _sessionWords   = 0;
  Map<String, int> _signFrequency  = {};

  // ── Demo / Practice mode ──────────────────────────────────────────────────────
  CameraMode _mode         = CameraMode.live;
  bool       _showTutorial = false;
  int        _demoIndex    = 0;
  Timer?     _demoTimer;

  // Demo sequence — common ASL words shown as if detected
  static const List<String> _demoSequence = [
    'H','E','L','L','O',
    'nothing',
    'I',
    'nothing',
    'A','M',
    'nothing',
    'O','K',
    'nothing',
  ];

  // ── Animations ───────────────────────────────────────────────────────────────
  late AnimationController _letterPopCtrl;
  late Animation<double>   _letterPopAnim;
  late AnimationController _scanLineCtrl;
  late AnimationController _pulseCtrl;
  late Animation<double>   _pulseAnim;

  // ── Debug ─────────────────────────────────────────────────────────────────────
  String _debugText = "Initializing...";
  bool   _showDebug = false;

  // ─────────────────────────────────────────────────────────────────────────────
  @override
  void initState() {
    super.initState();
    _setupAnimations();
    _initTts();
    _initAll();
  }

  void _setupAnimations() {
    _letterPopCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 220));
    _letterPopAnim = Tween<double>(begin: 1.0, end: 1.25).animate(
        CurvedAnimation(parent: _letterPopCtrl, curve: Curves.elasticOut));

    _scanLineCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2000))
      ..repeat();

    _pulseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 0.6, end: 1.0).animate(
        CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _noHandTimer?.cancel();
    _demoTimer?.cancel();
    _letterPopCtrl.dispose();
    _scanLineCtrl.dispose();
    _pulseCtrl.dispose();
    controller?.stopImageStream();
    controller?.dispose();
    interpreter?.close();
    flutterTts.stop();
    super.dispose();
  }

  // ── TTS Setup ────────────────────────────────────────────────────────────────
  Future<void> _initTts() async {
    await flutterTts.setLanguage("en-US");
    await flutterTts.setSpeechRate(0.45);
    await flutterTts.setVolume(1.0);
    await flutterTts.setPitch(1.0);
    flutterTts.setStartHandler(()      => setState(() => _isSpeaking = true));
    flutterTts.setCompletionHandler(() => setState(() => _isSpeaking = false));
  }

  Future<void> _initAll() async {
    await _loadModel();
    await _requestPermission();
  }

  // ── Model Loading ─────────────────────────────────────────────────────────────
  Future<void> _loadModel() async {
    try {
      await rootBundle.load(_modelAsset);
    } catch (e) {
      if (mounted) setState(() => _debugText = "❌ Model file missing");
      return;
    }
    try {
      interpreter = await Interpreter.fromAsset(_modelAsset);
      final outShape = interpreter!.getOutputTensor(0).shape;
      _modelOutputSize = outShape.length > 1 ? outShape[1] : outShape[0];
      if (mounted) setState(() =>
          _debugText = "✅ Model loaded | classes:$_modelOutputSize");
    } catch (e) {
      if (mounted) setState(() => _debugText = "⚠️ Model error — Demo mode available");
    }
  }

  // ── Permission ────────────────────────────────────────────────────────────────
  Future<void> _requestPermission() async {
    final status = await Permission.camera.request();
    if (status.isGranted) {
      await _initCamera(cameraIndex: _currentCameraIndex);
    } else {
      if (mounted) setState(() => _debugText = "❌ Camera permission denied");
    }
  }

  // ── Camera Init ───────────────────────────────────────────────────────────────
  Future<void> _initCamera({int cameraIndex = 0}) async {
    cameras = await availableCameras();
    if (cameras == null || cameras!.isEmpty) return;

    final safeIdx = cameraIndex.clamp(0, cameras!.length - 1);
    controller = CameraController(
      cameras![safeIdx],
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.yuv420,
    );
    await controller!.initialize();
    _zoomLevel = 1.0;

    if (controller!.value.isStreamingImages) {
      await controller!.stopImageStream();
    }

    await controller!.startImageStream((CameraImage image) async {
      _frameCount++;
      if (_frameCount % 4 != 0)  return;
      if (interpreter == null)   return;
      if (isDetecting)           return;
      if (_mode == CameraMode.demo) return;
      isDetecting = true;

      try {
        final result     = _runClassifier(image);
        final rawLabel   = result['label']      as String;
        final confidence = result['confidence'] as double;
        final top3       = result['top3']       as String;
        final smoothed   = _applySmoothing(rawLabel);

        final handVisible = rawLabel != "nothing" &&
            rawLabel != "del"     &&
            rawLabel != "space"   &&
            rawLabel.isNotEmpty;

        if (mounted) {
          setState(() {
            detectedSign    = smoothed;
            _lastConfidence = confidence;
            _top3           = top3;
            _debugText      = "norm:${_normMode.name} | "
                "conf:${(confidence*100).toStringAsFixed(0)}% | $top3";
            if (handVisible) {
              _signFrequency[smoothed] = (_signFrequency[smoothed] ?? 0) + 1;
            }
          });
        }

        if (handVisible) {
          _noHandTimer?.cancel();
          _onLetterDetected(smoothed);
        } else {
          _onHandLost();
        }
      } catch (e) {
        if (mounted) setState(() => _debugText = "❌ $e");
      } finally {
        isDetecting = false;
      }
    });

    if (mounted) setState(() {});
  }

  // ─────────────────────────────────────────────────────────────────────────────
  // CLASSIFIER — YUV → RGB → Crop → Resize → Normalize → Inference
  // ─────────────────────────────────────────────────────────────────────────────
  Map<String, dynamic> _runClassifier(CameraImage image) {
    if (interpreter == null) {
      return {'label': 'nothing', 'confidence': 0.0, 'top3': 'no-model'};
    }
    const int SIZE = 224;

    final rgb = _yuvToRgb(image);

    // Rotate + mirror for front camera
    img.Image oriented;
    if (_currentCameraIndex == 0) {
      oriented = img.copyRotate(rgb, angle: 90);
    } else {
      oriented = img.flipHorizontal(img.copyRotate(rgb, angle: 90));
    }

    // Smart crop — 85% of shorter side, centered
    final W   = oriented.width;
    final H   = oriented.height;
    final cSz = ((W < H ? W : H) * 0.85).toInt();
    final cX  = (W - cSz) ~/ 2;
    final cY  = (H - cSz) ~/ 2;
    final cropped = img.copyCrop(oriented, x: cX, y: cY, width: cSz, height: cSz);

    final resized = img.copyResize(cropped, width: SIZE, height: SIZE,
        interpolation: img.Interpolation.linear);

    if (_normMode == NormMode.autoDetecting) {
      return _autoDetectNorm(resized, SIZE);
    }
    final input = _buildInput(resized, SIZE, _normMode);
    return _runInference(input, SIZE);
  }

  Map<String, dynamic> _autoDetectNorm(img.Image resized, int SIZE) {
    final inp255  = _buildInput(resized, SIZE, NormMode.div255);
    final inpMnet = _buildInput(resized, SIZE, NormMode.mobilenet);
    final r255    = _runInference(inp255,  SIZE);
    final rMnet   = _runInference(inpMnet, SIZE);
    final c255    = r255['confidence']  as double;
    final cMnet   = rMnet['confidence'] as double;
    final l255    = r255['label']       as String;
    final lMnet   = rMnet['label']      as String;

    if (l255 != 'nothing' || lMnet != 'nothing') {
      _div255Sum += c255;
      _mnetSum   += cMnet;
      _autoDetectCount++;
    }

    if (_autoDetectCount >= 30) {
      final winner = _div255Sum >= _mnetSum ? NormMode.div255 : NormMode.mobilenet;
      if (mounted) setState(() { _normMode = winner; });
    }
    return c255 >= cMnet ? r255 : rMnet;
  }

  Float32List _buildInput(img.Image resized, int SIZE, NormMode mode) {
    final input = Float32List(SIZE * SIZE * 3);
    int idx = 0;
    for (int y = 0; y < SIZE; y++) {
      for (int x = 0; x < SIZE; x++) {
        final p = resized.getPixel(x, y);
        if (mode == NormMode.div255) {
          input[idx++] = p.r / 255.0;
          input[idx++] = p.g / 255.0;
          input[idx++] = p.b / 255.0;
        } else {
          input[idx++] = p.r / 127.5 - 1.0;
          input[idx++] = p.g / 127.5 - 1.0;
          input[idx++] = p.b / 127.5 - 1.0;
        }
      }
    }
    return input;
  }

  Map<String, dynamic> _runInference(Float32List input, int SIZE) {
    final out = List<List<double>>.generate(
        1, (_) => List<double>.filled(_modelOutputSize, 0.0));
    interpreter!.run(input.reshape([1, SIZE, SIZE, 3]), out);
    final probs  = out[0];
    final sorted = List.generate(probs.length, (i) => MapEntry(i, probs[i]))
      ..sort((a, b) => b.value.compareTo(a.value));
    final top3Str = sorted.take(3).map((e) =>
        '${e.key < _labels.length ? _labels[e.key] : "cls${e.key}"}:'
        '${(e.value * 100).toStringAsFixed(0)}%').join(' ');
    final maxProb  = sorted[0].value;
    final maxIdx   = sorted[0].key;
    final secProb  = sorted.length > 1 ? sorted[1].value : 0.0;

    final gap = maxProb - secProb;
    if (maxProb > _threshold && gap >= 0.15 &&
        maxIdx >= 0 && maxIdx < _labels.length) {
      return {'label': _labels[maxIdx], 'confidence': maxProb, 'top3': top3Str};
    }
    return {'label': 'nothing', 'confidence': maxProb, 'top3': top3Str};
  }

  // ── YUV → RGB ─────────────────────────────────────────────────────────────────
  img.Image _yuvToRgb(CameraImage image) {
    final w    = image.width;
    final h    = image.height;
    final yP   = image.planes[0].bytes;
    final uP   = image.planes[1].bytes;
    final vP   = image.planes[2].bytes;
    final yS   = image.planes[0].bytesPerRow;
    final uvS  = image.planes[1].bytesPerRow;
    final uvPx = image.planes[1].bytesPerPixel ?? 2;
    final rgb  = img.Image(width: w, height: h);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final yIdx  = y * yS + x;
        final uvIdx = (y ~/ 2) * uvS + (x ~/ 2) * uvPx;
        final Y = yP[yIdx]; final U = uP[uvIdx]; final V = vP[uvIdx];
        final r = (Y + 1.370705 * (V - 128)).round().clamp(0, 255);
        final g = (Y - 0.337633 * (U - 128) - 0.698001 * (V - 128)).round().clamp(0, 255);
        final b = (Y + 1.732446 * (U - 128)).round().clamp(0, 255);
        rgb.setPixelRgba(x, y, r, g, b, 255);
      }
    }
    return rgb;
  }

  // ── Temporal Smoothing ────────────────────────────────────────────────────────
  String _applySmoothing(String raw) {
    _predBuffer.add(raw);
    if (_predBuffer.length > _bufSize) _predBuffer.removeAt(0);
    final freq = <String, int>{};
    for (final p in _predBuffer) freq[p] = (freq[p] ?? 0) + 1;
    final winner = freq.entries.reduce((a, b) => a.value >= b.value ? a : b);

    if (winner.key == "nothing") {
      _framesNoStable++;
      if (_framesNoStable > _noStableLimit) {
        _threshold = (_threshold - 0.02).clamp(0.65, 0.82);
      }
    } else {
      _framesNoStable = 0;
      _threshold = 0.82;
    }
    return winner.key;
  }

  // ─────────────────────────────────────────────────────────────────────────────
  // WORD BUILDING
  // ─────────────────────────────────────────────────────────────────────────────
  void _onLetterDetected(String letter) {
    if (letter == "nothing" || letter == "del" ||
        letter == "space"   || letter.isEmpty) {
      _resetConsec();
      return;
    }

    if (letter == _holdingLetter) {
      _consecutiveCount++;
    } else {
      _holdingLetter    = letter;
      _consecutiveCount = 1;
      _lastAddedLetter  = "";
    }
    if (mounted) setState(() {});

    if (_consecutiveCount >= _holdThreshold &&
        !_letterCooldown &&
        letter != _lastAddedLetter) {
      _addLetter(letter);
    }
  }

  void _addLetter(String letter) {
    _letterCooldown  = true;
    _lastAddedLetter = letter;
    Future.delayed(const Duration(milliseconds: 2000), () {
      if (mounted) { _letterCooldown = false; _lastAddedLetter = ""; }
    });

    setState(() { _currentWord += letter; _sessionLetters++; });
    _signFrequency[letter] = (_signFrequency[letter] ?? 0) + 1;
    _hapticAdd();
    _letterPopCtrl.forward(from: 0).then((_) => _letterPopCtrl.reverse());
  }

  void _resetConsec() { _consecutiveCount = 0; _holdingLetter = ""; }

  void _onHandLost() {
    _resetConsec();
    _noHandTimer?.cancel();
    if (_currentWord.trim().isNotEmpty && _autoSpeak) {
      _noHandTimer = Timer(_noHandDelay, _speakAndClearWord);
    }
  }

  Future<void> _speakAndClearWord() async {
    final word = _currentWord.trim();
    if (word.isEmpty) return;
    if (_wordHistory.isEmpty || _wordHistory.last != word) {
      setState(() {
        _wordHistory.add(word);
        if (_wordHistory.length > _maxHistory) _wordHistory.removeAt(0);
        _sessionWords++;
      });
    }
    setState(() { _currentWord = ""; _holdingLetter = ""; _consecutiveCount = 0; });
    _hapticSpeak();
    await flutterTts.speak(word);
  }

  void _deleteLastLetter() {
    if (_currentWord.isNotEmpty) {
      setState(() => _currentWord =
          _currentWord.substring(0, _currentWord.length - 1));
      _hapticDelete();
    }
  }

  void _clearWord() {
    flutterTts.stop();
    setState(() { _currentWord = ""; _holdingLetter = ""; _consecutiveCount = 0; });
  }

  // ─────────────────────────────────────────────────────────────────────────────
  // DEMO MODE
  // ─────────────────────────────────────────────────────────────────────────────
  void _startDemoMode() {
    setState(() {
      _mode          = CameraMode.demo;
      _currentWord   = "";
      _holdingLetter = "";
      detectedSign   = "";
      _showTutorial  = true;
    });

    _demoTimer?.cancel();
    _demoIndex = 0;

    _demoTimer = Timer.periodic(const Duration(milliseconds: 1000), (t) {
      if (!mounted) { t.cancel(); return; }
      if (_demoIndex >= _demoSequence.length) {
        _demoIndex = 0;
        return;
      }

      final sign = _demoSequence[_demoIndex];
      _demoIndex++;

      if (sign == 'nothing') {
        setState(() { detectedSign = ""; _lastConfidence = 0.0; });
        if (_currentWord.trim().isNotEmpty) {
          final word = _currentWord.trim();
          setState(() {
            _wordHistory.add(word);
            if (_wordHistory.length > _maxHistory) _wordHistory.removeAt(0);
            _currentWord = "";
          });
          flutterTts.speak(word);
        }
        return;
      }

      setState(() {
        detectedSign    = sign;
        _lastConfidence = 0.78 + Random().nextDouble() * 0.18;
        _consecutiveCount = _holdThreshold;
      });

      if (!_letterCooldown) {
        _letterCooldown = true;
        setState(() { _currentWord += sign; });
        _letterPopCtrl.forward(from: 0).then((_) => _letterPopCtrl.reverse());
        Future.delayed(const Duration(milliseconds: 800), () {
          if (mounted) _letterCooldown = false;
        });
      }
    });
  }

  void _stopDemoMode() {
    _demoTimer?.cancel();
    setState(() {
      _mode         = CameraMode.live;
      _showTutorial = false;
      detectedSign  = "";
      _currentWord  = "";
      _predBuffer.clear();
    });
  }

  // ── Camera Switch ─────────────────────────────────────────────────────────────
  Future<void> switchCamera({int? forceCameraIndex}) async {
    if (isSwitching || cameras == null) return;
    isSwitching = true;
    try { await controller?.stopImageStream(); await controller?.dispose(); }
    catch (_) {}
    controller = null;
    _predBuffer.clear();
    _currentCameraIndex = forceCameraIndex != null
        ? forceCameraIndex.clamp(0, cameras!.length - 1)
        : (_currentCameraIndex == 0 ? 1 : 0);
    if (mounted) setState(() {});
    await _initCamera(cameraIndex: _currentCameraIndex);
    isSwitching = false;
  }

  Future<void> _setZoom(double zoom) async {
    if (controller == null || !controller!.value.isInitialized) return;
    final min = await controller!.getMinZoomLevel();
    final max = await controller!.getMaxZoomLevel();
    _zoomLevel = zoom.clamp(min, max);
    await controller!.setZoomLevel(_zoomLevel);
    if (mounted) setState(() {});
  }

  // ── Voice Command ─────────────────────────────────────────────────────────────
  void handleVoiceCommand(String text) {
    final t = text.toLowerCase();
    if (t.contains("front") || t.contains("selfie"))     { switchCamera(forceCameraIndex: 1); }
    else if (t.contains("back") || t.contains("rear"))   { switchCamera(forceCameraIndex: 0); }
    else if (t.contains("switch") || t.contains("flip")) { switchCamera(); }
    else if (t.contains("clear"))                        { _clearWord(); }
    else if (t.contains("speak"))                        { _speakAndClearWord(); }
    else if (t.contains("demo"))                         { _startDemoMode(); }
  }

  // ── Haptics ───────────────────────────────────────────────────────────────────
  void _hapticLight()  => HapticFeedback.lightImpact();
  void _hapticAdd()    => HapticFeedback.mediumImpact();
  void _hapticDelete() => HapticFeedback.selectionClick();
  void _hapticSpeak()  {
    HapticFeedback.mediumImpact();
    Future.delayed(const Duration(milliseconds: 100), HapticFeedback.lightImpact);
  }

  // ── Stats Sheet ───────────────────────────────────────────────────────────────
  void _showSessionStats() {
    String topSign = "—";
    if (_signFrequency.isNotEmpty) {
      topSign = _signFrequency.entries
          .reduce((a, b) => a.value >= b.value ? a : b).key;
    }
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0F0F1A),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 40, height: 4,
              decoration: BoxDecoration(color: Colors.white24,
                  borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 16),
          const Text("Session Stats",
              style: TextStyle(color: Colors.white,
                  fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 24),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            _statCard("Letters", "$_sessionLetters", Colors.greenAccent),
            _statCard("Words",   "$_sessionWords",   Colors.cyanAccent),
            _statCard("Top Sign", topSign,           Colors.amberAccent),
          ]),
          const SizedBox(height: 16),
          if (_wordHistory.isNotEmpty) ...[
            const Text("Words spoken:",
                style: TextStyle(color: Colors.white54, fontSize: 13)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 6,
                children: _wordHistory.map((w) => Chip(
                  label: Text(w),
                  backgroundColor: Colors.white10,
                  labelStyle: const TextStyle(color: Colors.white70, fontSize: 12),
                )).toList()),
          ],
          const SizedBox(height: 16),
        ]),
      ),
    );
  }

  Widget _statCard(String label, String value, Color color) =>
      Column(children: [
        Text(value, style: TextStyle(color: color, fontSize: 28,
            fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(color: Colors.white54, fontSize: 12)),
      ]);

  // ── ASL Reference Sheet ───────────────────────────────────────────────────────
  void _showAslReference() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0F0F1A),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.6, maxChildSize: 0.92,
        minChildSize: 0.4, expand: false,
        builder: (_, sc) => Column(children: [
          const SizedBox(height: 12),
          Container(width: 40, height: 4,
              decoration: BoxDecoration(color: Colors.white24,
                  borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 12),
          const Text("ASL Reference",
              style: TextStyle(color: Colors.white,
                  fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          const Text("Tap a letter to hear it",
              style: TextStyle(color: Colors.white38, fontSize: 12)),
          const SizedBox(height: 12),
          Expanded(
            child: GridView.builder(
              controller: sc,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 5, mainAxisSpacing: 8, crossAxisSpacing: 8,
                childAspectRatio: 1,
              ),
              itemCount: 26,
              itemBuilder: (_, i) {
                final letter = String.fromCharCode(65 + i);
                return GestureDetector(
                  onTap: () { _hapticLight(); flutterTts.speak(letter); },
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.07),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Center(
                      child: Text(letter,
                          style: const TextStyle(color: Colors.white,
                              fontSize: 22, fontWeight: FontWeight.bold)),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
        ]),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────────
  // BUILD
  // ─────────────────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    if (controller == null || !controller!.value.isInitialized) {
      return _buildLoadingScreen();
    }

    final holdProgress = (_consecutiveCount / _holdThreshold).clamp(0.0, 1.0);
    final handVisible  = detectedSign.isNotEmpty &&
        detectedSign != "nothing" &&
        detectedSign != "del"     &&
        detectedSign != "space";

    // Dynamic top offset — status bar height + top bar height (~56px)
    final topBarBottom = MediaQuery.of(context).padding.top + 56.0;

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onScaleUpdate: (d) => _setZoom(_zoomLevel * d.scale),
        child: Stack(children: [

          // ── Camera preview (full screen) ──────────────────────────────────
          Positioned.fill(child: CameraPreview(controller!)),

          // ── Scanning animation overlay ────────────────────────────────────
          if (_mode == CameraMode.live)
            Positioned.fill(child: _buildScanOverlay(handVisible)),

          // ── Guide box (center) ─────────────────────────────────────────────
          Center(child: _buildGuideBox(handVisible)),

          // ── Detected letter ring ───────────────────────────────────────────
          if (handVisible)
            Positioned(
              top: 110, left: 0, right: 0,
              child: Center(child: _buildLetterRing()),
            ),

          // ── TOP BAR — FIXED: Positioned so it has a defined width ──────────
          Positioned(
            top: 0, left: 0, right: 0,
            child: SafeArea(child: _buildTopBar(handVisible)),
          ),

          // ── Calibrating banner (just below top bar) ────────────────────────
          if (_normMode == NormMode.autoDetecting && _mode == CameraMode.live)
            Positioned(
              top: topBarBottom,
              left: 16, right: 16,
              child: _buildCalibBanner(),
            ),

          // ── Demo mode banner (just below top bar) ──────────────────────────
          if (_mode == CameraMode.demo)
            Positioned(
              top: topBarBottom,
              left: 16, right: 16,
              child: _buildDemoBanner(),
            ),

          // ── Tutorial overlay (above bottom panel) ──────────────────────────
          if (_showTutorial)
            Positioned(
              bottom: 290, left: 20, right: 20,
              child: _buildTutorialCard(),
            ),

          // ── Bottom panel (word building) ────────────────────────────────────
          Align(
            alignment: Alignment.bottomCenter,
            child: _buildBottomPanel(holdProgress),
          ),

          // ── Debug strip (hidden by default) ──────────────────────────────
          if (_showDebug)
            Positioned(
              bottom: 0, left: 0, right: 0,
              child: Container(
                color: Colors.black87,
                padding: const EdgeInsets.all(6),
                child: Text(_debugText,
                    style: const TextStyle(color: Colors.white38, fontSize: 9),
                    textAlign: TextAlign.center),
              ),
            ),
        ]),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────────
  // WIDGET BUILDERS
  // ─────────────────────────────────────────────────────────────────────────────

  Widget _buildLoadingScreen() => Scaffold(
    backgroundColor: Colors.black,
    body: Center(
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        const SizedBox(
          width: 60, height: 60,
          child: CircularProgressIndicator(
              color: Colors.greenAccent, strokeWidth: 2),
        ),
        const SizedBox(height: 20),
        const Text("Loading camera & model...",
            style: TextStyle(color: Colors.white54, fontSize: 15)),
        const SizedBox(height: 32),
        ElevatedButton.icon(
          icon: const Icon(Icons.play_circle_outline_rounded),
          label: const Text("Try Demo Mode"),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.greenAccent.withOpacity(0.2),
            foregroundColor: Colors.greenAccent,
            side: const BorderSide(color: Colors.greenAccent, width: 1),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onPressed: _startDemoMode,
        ),
      ]),
    ),
  );

  Widget _buildScanOverlay(bool handVisible) {
    return AnimatedBuilder(
      animation: _scanLineCtrl,
      builder: (_, __) {
        if (!handVisible) return const SizedBox.shrink();
        return Positioned(
          top: MediaQuery.of(context).size.height * _scanLineCtrl.value * 0.6 + 100,
          left: 0, right: 0,
          child: Container(
            height: 1.5,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                Colors.transparent,
                Colors.greenAccent.withOpacity(0.6),
                Colors.transparent,
              ]),
            ),
          ),
        );
      },
    );
  }

  Widget _buildGuideBox(bool handVisible) {
    return AnimatedBuilder(
      animation: _pulseAnim,
      builder: (_, __) {
        return Container(
          width: 260, height: 260,
          decoration: BoxDecoration(
            border: Border.all(
              color: handVisible
                  ? Colors.greenAccent
                  : Colors.greenAccent.withOpacity(_pulseAnim.value * 0.6),
              width: handVisible ? 2.5 : 1.5,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          child: handVisible ? null : Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: const [
              Icon(Icons.back_hand_outlined,
                  color: Colors.greenAccent, size: 48),
              SizedBox(height: 8),
              Text("Place hand here",
                  style: TextStyle(color: Colors.greenAccent, fontSize: 13)),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLetterRing() {
    final conf = _lastConfidence;
    final Color ringColor = conf > 0.88
        ? Colors.greenAccent
        : conf > 0.82
        ? Colors.amberAccent
        : Colors.redAccent;

    return ScaleTransition(
      scale: _letterPopAnim,
      child: Stack(alignment: Alignment.center, children: [
        SizedBox(
          width: 130, height: 130,
          child: CircularProgressIndicator(
            value: conf,
            strokeWidth: 5,
            backgroundColor: Colors.white12,
            valueColor: AlwaysStoppedAnimation<Color>(ringColor),
          ),
        ),
        Container(
          width: 112, height: 112,
          decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.78),
            shape: BoxShape.circle,
            border: Border.all(
                color: ringColor.withOpacity(0.35), width: 1),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(detectedSign,
                  style: TextStyle(
                      color: ringColor,
                      fontSize: 52,
                      fontWeight: FontWeight.bold)),
              Text("${(conf * 100).toStringAsFixed(0)}%",
                  style: const TextStyle(
                      color: Colors.white54, fontSize: 12)),
            ],
          ),
        ),
      ]),
    );
  }

  Widget _buildDemoBanner() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    decoration: BoxDecoration(
      color: Colors.purple.withOpacity(0.25),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: Colors.purpleAccent.withOpacity(0.5)),
    ),
    child: Row(children: [
      const Icon(Icons.slideshow_rounded, color: Colors.purpleAccent, size: 16),
      const SizedBox(width: 8),
      const Expanded(
        child: Text("Demo Mode — simulating ASL detection",
            style: TextStyle(color: Colors.purpleAccent, fontSize: 11)),
      ),
      GestureDetector(
        onTap: _stopDemoMode,
        child: const Icon(Icons.close_rounded, color: Colors.purpleAccent, size: 16),
      ),
    ]),
  );

  Widget _buildCalibBanner() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(
      color: Colors.amber.withOpacity(0.18),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: Colors.amberAccent.withOpacity(0.5)),
    ),
    child: Row(children: const [
      Icon(Icons.tune_rounded, color: Colors.amberAccent, size: 14),
      SizedBox(width: 6),
      Expanded(
        child: Text("Calibrating — show hand in the green box",
            style: TextStyle(color: Colors.amberAccent, fontSize: 11)),
      ),
    ]),
  );

  Widget _buildTutorialCard() => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.black.withOpacity(0.88),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Colors.purpleAccent.withOpacity(0.4)),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Icon(Icons.tips_and_updates_rounded,
            color: Colors.purpleAccent, size: 16),
        const SizedBox(width: 6),
        const Text("How to use Sign Detection",
            style: TextStyle(color: Colors.white,
                fontSize: 13, fontWeight: FontWeight.bold)),
        const Spacer(),
        GestureDetector(
          onTap: () => setState(() => _showTutorial = false),
          child: const Icon(Icons.close_rounded, color: Colors.white38, size: 16),
        ),
      ]),
      const SizedBox(height: 10),
      _tipRow("👋", "Place your hand in the green box"),
      _tipRow("⏱️", "Hold a letter still to register it"),
      _tipRow("🔤", "Letters build words automatically"),
      _tipRow("🔊", "Remove hand → word is spoken aloud"),
    ]),
  );

  Widget _tipRow(String emoji, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(children: [
      Text(emoji, style: const TextStyle(fontSize: 14)),
      const SizedBox(width: 8),
      Expanded(child: Text(text,
          style: const TextStyle(color: Colors.white60, fontSize: 12))),
    ]),
  );

  // ─────────────────────────────────────────────────────────────────────────────
  // TOP BAR — FIXED v6.1:
  //  • Removed Spacer (was pushing icons off screen → overflow)
  //  • Removed Help button (not needed)
  //  • HandPill "No hand" → "○" to save space
  //  • Wrapped in Positioned(top:0,left:0,right:0) in build() for proper width
  // Layout: [Back] [Title+Mode] [flex gap] [HandPill] [ASL] [Demo] [Flip]
  // ─────────────────────────────────────────────────────────────────────────────
  Widget _buildTopBar(bool handVisible) {
    return Container(
      color: Colors.black.withOpacity(0.45),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(children: [

        // Back button
        IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
          padding: const EdgeInsets.all(8),
          constraints: const BoxConstraints(),
        ),

        const SizedBox(width: 4),

        // Title + mode label
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text("Sign Detection",
              style: TextStyle(color: Colors.white,
                  fontSize: 16, fontWeight: FontWeight.w600)),
          Text(
            _mode == CameraMode.demo ? "Demo Mode" : "Live Mode",
            style: TextStyle(
                color: _mode == CameraMode.demo
                    ? Colors.purpleAccent : Colors.white38,
                fontSize: 10),
          ),
        ]),

        // Flexible gap — replaces Spacer, won't overflow
        const Expanded(child: SizedBox()),

        // Hand status pill (shortened "No hand" → "○")
        _HandPill(handVisible: handVisible),
        const SizedBox(width: 4),

        // ASL Reference chart
        IconButton(
          icon: const Icon(Icons.sign_language_rounded,
              color: Colors.white70, size: 20),
          onPressed: _showAslReference,
          tooltip: "ASL Reference",
          padding: const EdgeInsets.all(6),
          constraints: const BoxConstraints(),
        ),

        // Demo mode toggle
        IconButton(
          icon: Icon(
            _mode == CameraMode.demo
                ? Icons.stop_circle_outlined
                : Icons.slideshow_rounded,
            color: _mode == CameraMode.demo
                ? Colors.purpleAccent : Colors.white54,
            size: 20,
          ),
          onPressed: _mode == CameraMode.demo ? _stopDemoMode : _startDemoMode,
          tooltip: _mode == CameraMode.demo ? "Stop Demo" : "Start Demo",
          padding: const EdgeInsets.all(6),
          constraints: const BoxConstraints(),
        ),

        // Camera flip
        IconButton(
          icon: Icon(
            Icons.flip_camera_ios_rounded,
            color: isSwitching ? Colors.white30 : Colors.white,
            size: 22,
          ),
          onPressed: isSwitching ? null : () => switchCamera(),
          tooltip: "Flip Camera",
          padding: const EdgeInsets.all(6),
          constraints: const BoxConstraints(),
        ),

        const SizedBox(width: 4),
      ]),
    );
  }

  // ─────────────────────────────────────────────────────────────────────────────
  // BOTTOM PANEL — word building only
  // ─────────────────────────────────────────────────────────────────────────────
  Widget _buildBottomPanel(double holdProgress) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.84),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [

        // Word history chips
        if (_wordHistory.isNotEmpty) ...[
          SizedBox(
            height: 32,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _wordHistory.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (_, i) {
                final word = _wordHistory[_wordHistory.length - 1 - i];
                return GestureDetector(
                  onTap: () { _hapticLight(); flutterTts.speak(word); },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.greenAccent.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                          color: Colors.greenAccent.withOpacity(0.3)),
                    ),
                    child: Text(word,
                        style: const TextStyle(
                            color: Colors.greenAccent, fontSize: 12)),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
        ],

        // Current word display
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.07),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(children: [
            Expanded(
              child: Text(
                _currentWord.isEmpty ? "Start signing..." : _currentWord,
                style: TextStyle(
                  color: _currentWord.isEmpty ? Colors.white24 : Colors.white,
                  fontSize: 30,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 4,
                ),
              ),
            ),
            if (_isSpeaking)
              AnimatedBuilder(
                animation: _pulseAnim,
                builder: (_, __) => Opacity(
                  opacity: _pulseAnim.value,
                  child: const Icon(Icons.volume_up_rounded,
                      color: Colors.greenAccent, size: 22),
                ),
              ),
          ]),
        ),

        const SizedBox(height: 10),

        // Holding letter + count
        Row(children: [
          const Text("Holding: ",
              style: TextStyle(color: Colors.white54, fontSize: 13)),
          Text(_holdingLetter.isEmpty ? "—" : _holdingLetter,
              style: const TextStyle(
                  color: Colors.greenAccent, fontSize: 26,
                  fontWeight: FontWeight.bold)),
          const Spacer(),
          Text("$_consecutiveCount / $_holdThreshold",
              style: const TextStyle(color: Colors.white38, fontSize: 11)),
        ]),

        const SizedBox(height: 6),

        // Hold progress bar
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: holdProgress, minHeight: 6,
            backgroundColor: Colors.white12,
            valueColor: AlwaysStoppedAnimation<Color>(
                holdProgress >= 1.0
                    ? Colors.greenAccent : Colors.amber),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          holdProgress >= 1.0 ? "✅ Letter added!" : "Hold still to register",
          style: TextStyle(
              color: holdProgress >= 1.0
                  ? Colors.greenAccent : Colors.white38,
              fontSize: 11),
        ),

        const SizedBox(height: 10),

        // Action buttons row
        Row(children: [
          // Speak
          Expanded(
            child: ElevatedButton.icon(
              onPressed: _currentWord.isEmpty ? null : _speakAndClearWord,
              icon: const Icon(Icons.volume_up_rounded, size: 18),
              label: const Text("Speak"),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.greenAccent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
          const SizedBox(width: 8),
          // Space
          _IconBtn(
            icon: Icons.space_bar_rounded,
            onTap: () {
              if (_currentWord.isNotEmpty && !_currentWord.endsWith(" ")) {
                setState(() => _currentWord += " ");
                _hapticLight();
              }
            },
          ),
          const SizedBox(width: 8),
          // Backspace
          _IconBtn(
            icon: Icons.backspace_outlined,
            onTap: _currentWord.isEmpty ? null : _deleteLastLetter,
          ),
          const SizedBox(width: 8),
          // Clear
          _IconBtn(
            icon: Icons.clear_rounded,
            color: Colors.redAccent,
            onTap: _currentWord.isEmpty ? null : _clearWord,
          ),
          const SizedBox(width: 8),
          // Auto-speak toggle
          _IconBtn(
            icon: _autoSpeak
                ? Icons.auto_awesome_rounded
                : Icons.auto_awesome_outlined,
            color: _autoSpeak ? Colors.cyanAccent : Colors.white38,
            onTap: () => setState(() => _autoSpeak = !_autoSpeak),
            tooltip: _autoSpeak ? "Auto-speak ON" : "Auto-speak OFF",
          ),
          const SizedBox(width: 8),
          // Stats
          _IconBtn(
            icon: Icons.bar_chart_rounded,
            color: Colors.amberAccent,
            onTap: _showSessionStats,
            tooltip: "Stats",
          ),
        ]),
      ]),
    );
  }
}

// ─── Reusable widgets ─────────────────────────────────────────────────────────

class _HandPill extends StatelessWidget {
  final bool handVisible;
  const _HandPill({required this.handVisible});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: (handVisible ? Colors.green : Colors.red).withOpacity(0.18),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(
          color: handVisible ? Colors.greenAccent : Colors.redAccent,
          width: 1),
    ),
    child: Text(
      // FIXED: "No hand" shortened to "○" to prevent row overflow on small screens
      handVisible ? "● Hand" : "○",
      style: TextStyle(
          color: handVisible ? Colors.greenAccent : Colors.redAccent,
          fontSize: 11, fontWeight: FontWeight.w600),
    ),
  );
}

class _IconBtn extends StatelessWidget {
  final IconData      icon;
  final Color?        color;
  final VoidCallback? onTap;
  final String?       tooltip;
  const _IconBtn({required this.icon, this.color, this.onTap, this.tooltip});

  @override
  Widget build(BuildContext context) {
    final btn = GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
        decoration: BoxDecoration(
          color: onTap == null
              ? Colors.white.withOpacity(0.04)
              : Colors.white.withOpacity(0.10),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon,
            color: onTap == null ? Colors.white24 : (color ?? Colors.white70),
            size: 18),
      ),
    );
    return tooltip != null
        ? Tooltip(message: tooltip!, child: btn) : btn;
  }
}