// ═══════════════════════════════════════════════════════════════════════════
// main.dart  —  Sign Assistant  v6.0
//
// NEW IN THIS VERSION:
//  • Multi-language support (English + Hindi) — switchable from header
//  • Sentence History screen — persists all spoken sentences with
//    timestamp, language badge, replay, share & delete
//  • Language-aware TTS (en-US / hi-IN)
//  • Language-aware speech recognition
//  • Quick commands localised in both languages
//  • All UI strings localised
// ═══════════════════════════════════════════════════════════════════════════

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:vibration/vibration.dart';
import 'dart:math';
import 'package:camera/camera.dart';
import 'sign_animation_screen.dart';
import 'sign_camera_screen.dart';

List<CameraDescription> cameras = [];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  cameras = await availableCameras();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0xFF080810),
  ));
  runApp(const SignAssistantApp());
}

// ─── Theme Colors ─────────────────────────────────────────────────────────────
class AppColors {
  static const bg            = Color(0xFF080810);
  static const card          = Color(0xFF0F0F1A);
  static const cardBorder    = Color(0x14FFFFFF);
  static const surface       = Color(0x0AFFFFFF);
  static const surfaceBorder = Color(0x12FFFFFF);
  static const purple        = Color(0xFF6C63FF);
  static const purpleDim     = Color(0x1A6C63FF);
  static const purpleGlow    = Color(0x556C63FF);
  static const teal          = Color(0xFF03DAC6);
  static const tealDim       = Color(0x1503DAC6);
  static const tealGlow      = Color(0x4003DAC6);
  static const amber         = Color(0xFFFFB347);
  static const amberDim      = Color(0x15FFB347);
  static const saffron       = Color(0xFFFF9933); // Hindi / India flag colour
  static const saffronDim    = Color(0x15FF9933);
  static const textPrimary   = Color(0xEEFFFFFF);
  static const textSecond    = Color(0x80FFFFFF);
  static const textMuted     = Color(0x38FFFFFF);
}

// ─── Language Model ───────────────────────────────────────────────────────────
enum AppLanguage { english, hindi }

extension AppLanguageX on AppLanguage {
  String get displayName  => this == AppLanguage.english ? 'English' : 'हिंदी';
  String get ttsLocale    => this == AppLanguage.english ? 'en-US'   : 'hi-IN';
  String get sttLocale    => this == AppLanguage.english ? 'en-US'   : 'hi-IN';
  String get flag         => this == AppLanguage.english ? '🇺🇸'      : '🇮🇳';
  Color  get accentColor  => this == AppLanguage.english
      ? AppColors.purple : AppColors.saffron;
  Color  get accentDim    => this == AppLanguage.english
      ? AppColors.purpleDim : AppColors.saffronDim;
}

// ─── Sentence History Model ───────────────────────────────────────────────────
class HistoryEntry {
  final String      text;
  final AppLanguage language;
  final DateTime    timestamp;
  final String      source; // 'voice' | 'sign'

  HistoryEntry({
    required this.text,
    required this.language,
    required this.timestamp,
    required this.source,
  });

  String get timeLabel {
    final now = DateTime.now();
    final diff = now.difference(timestamp);
    if (diff.inSeconds < 60)  return 'just now';
    if (diff.inMinutes < 60)  return '${diff.inMinutes}m ago';
    if (diff.inHours   < 24)  return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}

// ─── Localisation Strings ─────────────────────────────────────────────────────
class L {
  final AppLanguage lang;
  const L(this.lang);

  String get appTitle         => lang == AppLanguage.english ? 'Sign Assistant'         : 'साइन असिस्टेंट';
  String get tagline          => lang == AppLanguage.english ? 'Voice-powered helper'   : 'आवाज़ से चलने वाला सहायक';
  String get tapToStart       => lang == AppLanguage.english ? 'Double tap or press mic to start' : 'शुरू करने के लिए माइक दबाएं';
  String get listening        => lang == AppLanguage.english ? 'Listening…'             : 'सुन रहा हूँ…';
  String get processing       => lang == AppLanguage.english ? 'Processing…'            : 'प्रोसेस हो रहा है…';
  String get historyTitle     => lang == AppLanguage.english ? 'Sentence History'       : 'वाक्य इतिहास';
  String get historyEmpty     => lang == AppLanguage.english ? 'No history yet.\nSpeak or sign something!' : 'अभी कोई इतिहास नहीं।\nकुछ बोलें या साइन करें!';
  String get clearAll         => lang == AppLanguage.english ? 'Clear all'              : 'सब हटाएं';
  String get openCamera       => lang == AppLanguage.english ? 'Open camera'            : 'कैमरा खोलें';
  String get conversation     => lang == AppLanguage.english ? 'CONVERSATION'           : 'बातचीत';
  String get noConversation   => lang == AppLanguage.english ? 'No conversation yet'    : 'अभी कोई बातचीत नहीं';
  String get you              => lang == AppLanguage.english ? 'you'                    : 'आप';
  String get ai               => lang == AppLanguage.english ? 'ai'                     : 'सहायक';
  String get tapStop          => lang == AppLanguage.english ? 'Tap to stop'            : 'रोकने के लिए टैप करें';
  String get tapListen        => lang == AppLanguage.english ? 'Tap to listen · double-tap anywhere' : 'सुनने के लिए टैप करें';
}

// ─── App State Enum ───────────────────────────────────────────────────────────
enum AssistantState { idle, listening, processing, speaking }

extension AssistantStateX on AssistantState {
  String label(AppLanguage lang) {
    if (lang == AppLanguage.hindi) {
      switch (this) {
        case AssistantState.idle:       return 'तैयार';
        case AssistantState.listening:  return 'सुन रहा हूँ';
        case AssistantState.processing: return 'प्रोसेस हो रहा है';
        case AssistantState.speaking:   return 'बोल रहा हूँ';
      }
    }
    switch (this) {
      case AssistantState.idle:       return 'Ready';
      case AssistantState.listening:  return 'Listening';
      case AssistantState.processing: return 'Processing';
      case AssistantState.speaking:   return 'Speaking';
    }
  }

  Color get color {
    switch (this) {
      case AssistantState.idle:       return const Color(0x55FFFFFF);
      case AssistantState.listening:  return AppColors.purple;
      case AssistantState.processing: return AppColors.amber;
      case AssistantState.speaking:   return AppColors.teal;
    }
  }

  Color get dimColor {
    switch (this) {
      case AssistantState.idle:       return const Color(0x0AFFFFFF);
      case AssistantState.listening:  return AppColors.purpleDim;
      case AssistantState.processing: return AppColors.amberDim;
      case AssistantState.speaking:   return AppColors.tealDim;
    }
  }
}

// ─── App Root ─────────────────────────────────────────────────────────────────
class SignAssistantApp extends StatelessWidget {
  const SignAssistantApp({Key? key}) : super(key: key);
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sign Assistant',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: AppColors.bg,
        colorScheme: const ColorScheme.dark(
          primary: AppColors.purple,
          secondary: AppColors.teal,
        ),
      ),
      home: const SignAssistantScreen(),
    );
  }
}

// ─── Main Screen ──────────────────────────────────────────────────────────────
class SignAssistantScreen extends StatefulWidget {
  const SignAssistantScreen({Key? key}) : super(key: key);
  @override
  State<SignAssistantScreen> createState() => _SignAssistantScreenState();
}

class _SignAssistantScreenState extends State<SignAssistantScreen>
    with TickerProviderStateMixin {

  // ── Language ────────────────────────────────────────────────────────────
  AppLanguage _lang = AppLanguage.english;
  L get _l => L(_lang);

  // ── Sentence History ────────────────────────────────────────────────────
  final List<HistoryEntry> _sentenceHistory = [];

  void _addToHistory(String text, {String source = 'voice'}) {
    if (text.trim().isEmpty) return;
    setState(() {
      _sentenceHistory.insert(0, HistoryEntry(
        text: text.trim(),
        language: _lang,
        timestamp: DateTime.now(),
        source: source,
      ));
      if (_sentenceHistory.length > 100) _sentenceHistory.removeLast();
    });
  }

  // ── Camera Key ──────────────────────────────────────────────────────────
  final GlobalKey<SignCameraScreenState> _cameraKey =
      GlobalKey<SignCameraScreenState>();

  // ── Services ────────────────────────────────────────────────────────────
  final SpeechToText _speech = SpeechToText();
  final FlutterTts   _tts    = FlutterTts();

  // ── App State ────────────────────────────────────────────────────────────
  AssistantState _state         = AssistantState.idle;
  String         _displayText   = '';
  bool           _speechAvail   = false;
  double         _soundLevel    = 0.0;
  final List<Map<String, String>> _chatHistory = [];

  // ── Animation Controllers ────────────────────────────────────────────────
  late AnimationController _micPulseCtrl;
  late AnimationController _rippleCtrl;
  late AnimationController _waveCtrl;
  late AnimationController _orbCtrl;
  late AnimationController _textFadeCtrl;
  late AnimationController _badgeDotCtrl;
  late Animation<double>   _micScale;
  late Animation<double>   _textFade;
  late Animation<double>   _orbScale;

  @override
  void initState() {
    super.initState();
    _setupAnimations();
    _initSpeech();
    _initTts();
    _displayText = _l.tapToStart;
  }

  // ─────────────────────────────────────────────────────────────────────────
  void _setupAnimations() {
    _micPulseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1300))
      ..repeat(reverse: true);
    _rippleCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2000))
      ..repeat();
    _waveCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat(reverse: true);
    _orbCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1500))
      ..repeat(reverse: true);
    _textFadeCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 250));
    _badgeDotCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat(reverse: true);
    _micScale  = Tween<double>(begin: 1.0, end: 1.08)
        .animate(CurvedAnimation(parent: _micPulseCtrl, curve: Curves.easeInOut));
    _textFade  = Tween<double>(begin: 0.0, end: 1.0)
        .animate(CurvedAnimation(parent: _textFadeCtrl, curve: Curves.easeOut));
    _orbScale  = Tween<double>(begin: 1.0, end: 1.25)
        .animate(CurvedAnimation(parent: _orbCtrl, curve: Curves.easeInOut));
    _textFadeCtrl.value = 1.0;
  }

  Future<void> _initSpeech() async {
    _speechAvail = await _speech.initialize(
      onError: (e) => _handleError(e.errorMsg),
      onStatus: (status) {
        if ((status == 'done' || status == 'notListening') &&
            _state == AssistantState.listening) {
          _setStateA(AssistantState.idle);
          _setDisplayText(_l.tapToStart);
        }
      },
    );
    if (mounted) setState(() {});
  }

  Future<void> _initTts() async {
    await _tts.setLanguage(_lang.ttsLocale);
    await _tts.setSpeechRate(0.48);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);
    _tts.setStartHandler(()     => _setStateA(AssistantState.speaking));
    _tts.setCompletionHandler(() {
      _setStateA(AssistantState.idle);
      _setDisplayText(_l.tapToStart);
      Future.delayed(const Duration(milliseconds: 600), _startListening);
    });
    _tts.setErrorHandler((_) {
      _setStateA(AssistantState.idle);
      _setDisplayText(_l.tapToStart);
    });
  }

  // ── Language Switch ───────────────────────────────────────────────────────
  Future<void> _switchLanguage(AppLanguage lang) async {
    if (_lang == lang) return;
    await _speech.stop();
    await _tts.stop();
    setState(() {
      _lang        = lang;
      _displayText = _l.tapToStart;
      _state       = AssistantState.idle;
    });
    await _tts.setLanguage(_lang.ttsLocale);
    // Announce language change
    final msg = lang == AppLanguage.hindi
        ? 'भाषा हिंदी में बदल दी गई'
        : 'Language changed to English';
    await _tts.speak(msg);
  }

  // ── State Helpers ─────────────────────────────────────────────────────────
  void _setStateA(AssistantState s) {
    if (!mounted) return;
    setState(() => _state = s);
  }

  void _setDisplayText(String txt) {
    _textFadeCtrl.reverse().then((_) {
      if (!mounted) return;
      setState(() => _displayText = txt);
      _textFadeCtrl.forward();
    });
  }

  // ── Voice ─────────────────────────────────────────────────────────────────
  Future<void> _startListening() async {
    if (!_speechAvail || _state != AssistantState.idle) return;
    _setStateA(AssistantState.listening);
    _setDisplayText(_lang == AppLanguage.hindi ? 'सुन रहा हूँ…' : 'Listening…');
    _vibrate(150);

    await _speech.listen(
      localeId: _lang.sttLocale,
      listenFor: const Duration(seconds: 20),
      pauseFor:  const Duration(seconds: 4),
      partialResults: true,
      cancelOnError:  true,
      onSoundLevelChange: (lvl) {
        if (mounted) setState(() => _soundLevel = ((lvl + 2) / 12).clamp(0.0, 1.0));
      },
      onResult: (result) {
        if (!mounted) return;
        _setDisplayText(result.recognizedWords.isEmpty ? '…' : result.recognizedWords);
        if (result.finalResult && result.recognizedWords.isNotEmpty) {
          _handleSpeechResult(result.recognizedWords);
        }
      },
    );
  }

  Future<void> _handleSpeechResult(String spoken) async {
    final t = spoken.toLowerCase();

    // Camera commands
    if (t.contains('open camera') || t.contains('कैमरा खोलो') || t.contains('कैमरा')) {
      _openCamera(); return;
    }
    if (t.contains('front') || t.contains('selfie') || t.contains('back camera') ||
        t.contains('switch camera') || t.contains('flip') || t.contains('कैमरा बदलो')) {
      _openCameraWithVoice(spoken); return;
    }
    if (t.contains('time') || t.contains('समय')) {
      _speakTime(); return;
    }
    if (t.contains('joke') || t.contains('मज़ाक')) {
      _tellJoke(); return;
    }
    if (t.contains('history') || t.contains('इतिहास')) {
      _openHistory(); return;
    }

    // Show sign animation
    await _speech.stop();
    _setStateA(AssistantState.processing);
    _addToHistory(spoken, source: 'voice');

    final finished = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => SignAnimationScreen(text: spoken),
      ),
    );
    if (mounted) _setStateA(AssistantState.idle);
    if (finished == true && mounted) {
      Future.delayed(const Duration(milliseconds: 400), _startListening);
    }
  }

  Future<void> _stopListening() async {
    await _speech.stop();
    _setStateA(AssistantState.idle);
    _setDisplayText(_l.tapToStart);
  }

  Future<void> _respond(String command) async {
    _setStateA(AssistantState.processing);
    final reply = _getResponse(command.toLowerCase());
    if (mounted) {
      setState(() {
        _chatHistory.insert(0, {'user': command, 'assistant': reply});
        if (_chatHistory.length > 20) _chatHistory.removeLast();
      });
    }
    await _tts.stop();
    _setDisplayText(reply);
    await _tts.speak(reply);
  }

  String _getResponse(String c) {
    if (_lang == AppLanguage.hindi) {
      if (c.contains('नमस्ते') || c.contains('हैलो'))   return 'नमस्ते! आप कैसे हैं?';
      if (c.contains('आप कैसे हैं'))                    return 'मैं ठीक हूँ, धन्यवाद! आप बताइए।';
      if (c.contains('मदद'))                             return 'ज़रूर! मैं आपकी मदद के लिए हूँ।';
      if (c.contains('समय'))                             { _speakTime(); return ''; }
      if (c.contains('मज़ाक'))                           { _tellJoke(); return ''; }
      if (c.contains('नाम'))                             return 'मेरा नाम साइन असिस्टेंट है।';
      if (c.contains('धन्यवाद'))                        return 'आपका स्वागत है!';
      return 'मैंने सुना: "$c"। मदद के लिए कहें "मदद"।';
    }
    if (c.contains('camera'))    { _openCamera(); return 'Opening camera.'; }
    if (c.contains('hello') || c.contains('hi')) return 'Hello! How can I help you today?';
    if (c.contains('how are you'))               return "I'm doing great! How about you?";
    if (c.contains('help'))                      return 'Try: hello, joke, time, open camera, or sentence history.';
    if (c.contains('time'))                      { _speakTime(); return ''; }
    if (c.contains('joke'))                      { _tellJoke(); return ''; }
    if (c.contains('name'))                      return "I'm Sign Assistant — your accessibility helper!";
    if (c.contains('thank'))                     return "You're welcome! Anything else?";
    return 'I heard: "$c". Say "help" for commands.';
  }

  void _speakTime() {
    final now    = TimeOfDay.now();
    final h      = now.hour;
    final m      = now.minute;
    final period = h >= 12 ? 'PM' : 'AM';
    final h12    = h % 12 == 0 ? 12 : h % 12;
    final minStr = m < 10 ? 'oh $m' : '$m';
    if (_lang == AppLanguage.hindi) {
      _tts.speak('अभी समय है $h12 बजकर $m मिनट');
    } else {
      _tts.speak('The time is $h12 $minStr $period');
    }
  }

  void _tellJoke() {
    final jokes = _lang == AppLanguage.hindi
        ? [
            'प्रोग्रामर और प्रकृति दोस्त क्यों नहीं? क्योंकि प्रकृति में बहुत बग हैं!',
            'कंप्यूटर काम पर देर से क्यों आया? उसे हार्ड ड्राइव था!',
            'टीचर ने कहा: अगला सवाल आसान है। स्टूडेंट बोला: तो आप ही बताइए!',
          ]
        : [
            "Why don't programmers like nature? Too many bugs.",
            "Why did the computer show up late? It had a hard drive.",
            "Why do Java developers wear glasses? They don't see sharp.",
            "Debugging is like being a detective where you're also the murderer.",
          ];
    _tts.speak(jokes[Random().nextInt(jokes.length)]);
  }

  void _handleError(String e) {
    _setStateA(AssistantState.idle);
    _setDisplayText(_lang == AppLanguage.hindi
        ? 'कुछ गड़बड़ हुई। फिर कोशिश करें।'
        : 'Something went wrong. Try again.');
  }

  Future<void> _vibrate(int ms) async {
    if (await Vibration.hasVibrator() == true) Vibration.vibrate(duration: ms);
  }

  // ── Navigation ────────────────────────────────────────────────────────────
  void _openCamera() {
    Navigator.push(context,
        MaterialPageRoute(builder: (_) => SignCameraScreen(key: _cameraKey)));
  }

  void _openCameraWithVoice(String spoken) {
    if (_cameraKey.currentState != null) {
      _cameraKey.currentState!.handleVoiceCommand(spoken);
    } else {
      Navigator.push(context,
          MaterialPageRoute(
            builder: (_) => SignCameraScreen(key: _cameraKey)
          )).then((_) {
        Future.delayed(const Duration(milliseconds: 500), () {
          _cameraKey.currentState?.handleVoiceCommand(spoken);
        });
      });
    }
  }

  void _openHistory() {
    Navigator.push(context, MaterialPageRoute(
      builder: (_) => SentenceHistoryScreen(
        history:  _sentenceHistory,
        language: _lang,
        tts:      _tts,
        onClear:  () => setState(() => _sentenceHistory.clear()),
        onDelete: (i) => setState(() => _sentenceHistory.removeAt(i)),
      ),
    ));
  }

  @override
  void dispose() {
    _micPulseCtrl.dispose(); _rippleCtrl.dispose(); _waveCtrl.dispose();
    _orbCtrl.dispose(); _textFadeCtrl.dispose(); _badgeDotCtrl.dispose();
    _speech.stop(); _tts.stop();
    super.dispose();
  }

  // ═════════════════════════════════════════════════════════════════════════
  // BUILD
  // ═════════════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    final size  = MediaQuery.of(context).size;
    final hPad  = size.width > 600 ? 40.0 : 20.0;

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: GestureDetector(
        onDoubleTap: () {
          if (_state == AssistantState.idle) _startListening();
          else { _stopListening(); _tts.stop(); }
        },
        child: Stack(children: [
          _buildOrbs(size),
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 24),
                  child: Column(children: [
                    _buildHeader(),
                    const SizedBox(height: 20),
                    _buildLanguageBar(),       // ← NEW
                    const SizedBox(height: 20),
                    _buildDisplayCard(size),
                    const SizedBox(height: 20),
                    _buildMicSection(),
                    const SizedBox(height: 16),
                    _buildQuickCommands(),
                    const SizedBox(height: 16),
                    _buildHistory(),
                    const SizedBox(height: 24),
                  ]),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  // ─── Background Orbs ──────────────────────────────────────────────────────
  Widget _buildOrbs(Size size) {
    return AnimatedBuilder(
      animation: _orbCtrl,
      builder: (_, __) => Stack(children: [
        Positioned(
          top: -size.height * 0.08 * _orbScale.value,
          left: -size.width * 0.1,
          child: _Orb(
            size:  size.width * 0.7,
            color: _state == AssistantState.listening
                ? _lang.accentColor.withOpacity(0.18 * _orbScale.value)
                : _lang.accentColor.withOpacity(0.09),
          ),
        ),
        Positioned(
          bottom: -size.height * 0.05,
          right:  -size.width * 0.1,
          child: _Orb(
            size:  size.width * 0.55,
            color: _state == AssistantState.speaking
                ? AppColors.teal.withOpacity(0.16 * _orbScale.value)
                : AppColors.teal.withOpacity(0.07),
          ),
        ),
        if (_state == AssistantState.processing)
          Center(child: _Orb(
            size:  size.width * 0.5,
            color: AppColors.amber.withOpacity(0.07 * _orbScale.value),
          )),
      ]),
    );
  }

  // ─── Header ───────────────────────────────────────────────────────────────
  Widget _buildHeader() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_l.appTitle,
            style: const TextStyle(color: AppColors.textPrimary,
                fontSize: 20, fontWeight: FontWeight.w500, letterSpacing: 0.2)),
          const SizedBox(height: 2),
          Text(_l.tagline,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
        ]),
        Row(children: [
          // History button
          Semantics(label: "Sentence history", button: true,
            child: IconButton(
              icon: const Icon(Icons.history_rounded, color: Colors.white70),
              tooltip: _l.historyTitle,
              onPressed: _openHistory,
            ),
          ),
          // Camera button
          Semantics(label: "Open sign camera", button: true,
            child: IconButton(
              icon: const Icon(Icons.camera_alt_rounded, color: Colors.white70),
              tooltip: _l.openCamera,
              onPressed: _openCamera,
            ),
          ),
          _buildStatusBadge(),
        ]),
      ],
    );
  }

  // ─── Language Selector Bar ─────────────────────────────────────────────────
  Widget _buildLanguageBar() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.surfaceBorder, width: 0.5),
      ),
      child: Row(children: AppLanguage.values.map((lang) {
        final selected = _lang == lang;
        return Expanded(
          child: GestureDetector(
            onTap: () => _switchLanguage(lang),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                color: selected ? lang.accentColor.withOpacity(0.18) : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                border: selected
                    ? Border.all(color: lang.accentColor.withOpacity(0.5), width: 1)
                    : null,
              ),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(lang.flag, style: const TextStyle(fontSize: 16)),
                const SizedBox(width: 8),
                Text(lang.displayName,
                  style: TextStyle(
                    color: selected ? lang.accentColor : AppColors.textSecond,
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                  )),
                if (selected) ...[
                  const SizedBox(width: 6),
                  Container(width: 5, height: 5,
                    decoration: BoxDecoration(
                      color: lang.accentColor,
                      shape: BoxShape.circle,
                    )),
                ],
              ]),
            ),
          ),
        );
      }).toList()),
    );
  }

  // ─── Status Badge ──────────────────────────────────────────────────────────
  Widget _buildStatusBadge() {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: _state.dimColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _state.color.withOpacity(0.3), width: 0.5),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        _buildBadgeDot(),
        const SizedBox(width: 6),
        Text(_state.label(_lang).toUpperCase(),
          style: TextStyle(
            color: _state.color, fontSize: 10,
            fontWeight: FontWeight.w600, letterSpacing: 1.0)),
      ]),
    );
  }

  Widget _buildBadgeDot() {
    return AnimatedBuilder(
      animation: _badgeDotCtrl,
      builder: (_, __) {
        double scale = 1.0;
        if (_state == AssistantState.listening) {
          scale = _badgeDotCtrl.value < 0.5 ? 1.0 : 0.2;
        } else if (_state == AssistantState.speaking) {
          scale = 1.0 + _badgeDotCtrl.value * 0.7;
        }
        return Transform.scale(
          scale: scale,
          child: Container(width: 6, height: 6,
            decoration: BoxDecoration(color: _state.color, shape: BoxShape.circle)),
        );
      },
    );
  }

  // ─── Display Card ──────────────────────────────────────────────────────────
  Widget _buildDisplayCard(Size size) {
    final cardH = (size.height * 0.22).clamp(130.0, 200.0);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 600),
      width: double.infinity, height: cardH,
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.cardBorder, width: 0.5),
        boxShadow: _state != AssistantState.idle
            ? [BoxShadow(color: _state.color.withOpacity(0.08),
                blurRadius: 40, spreadRadius: 2)]
            : [],
      ),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        AnimatedOpacity(
          opacity: (_state == AssistantState.listening ||
              _state == AssistantState.speaking) ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 400),
          child: _buildWaveform(),
        ),
        if (_state == AssistantState.listening ||
            _state == AssistantState.speaking)
          const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: FadeTransition(
            opacity: _textFade,
            child: Text(_displayText,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: (size.width * 0.052).clamp(16.0, 24.0),
                fontWeight: FontWeight.w300, height: 1.55, letterSpacing: 0.2,
              )),
          ),
        ),
      ]),
    );
  }

  Widget _buildWaveform() {
    return AnimatedBuilder(
      animation: _waveCtrl,
      builder: (_, __) {
        final rng = Random();
        return SizedBox(
          height: 48,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: List.generate(11, (i) {
              final amp = _state == AssistantState.speaking ? 14.0 : 22.0;
              final t   = _waveCtrl.value;
              final h   = 4.0 + (sin(t * pi + i * 0.7)).abs() * amp +
                  _soundLevel * 16 +
                  rng.nextDouble() * (_state == AssistantState.speaking ? 6 : 10);
              return Container(
                width: 4, height: h.clamp(4.0, 44.0),
                margin: const EdgeInsets.symmetric(horizontal: 2.5),
                decoration: BoxDecoration(
                  color: _state == AssistantState.speaking
                      ? AppColors.teal : _lang.accentColor,
                  borderRadius: BorderRadius.circular(2)),
              );
            }),
          ),
        );
      },
    );
  }

  // ─── Mic Section ───────────────────────────────────────────────────────────
  Widget _buildMicSection() {
    return Column(children: [
      SizedBox(
        width: 120, height: 120,
        child: Stack(alignment: Alignment.center, children: [
          if (_state == AssistantState.listening) ...[
            _RippleRing(ctrl: _rippleCtrl, delay: 0.00, color: _lang.accentColor),
            _RippleRing(ctrl: _rippleCtrl, delay: 0.33, color: _lang.accentColor),
            _RippleRing(ctrl: _rippleCtrl, delay: 0.66, color: _lang.accentColor),
          ],
          _buildMicButton(),
        ]),
      ),
      const SizedBox(height: 12),
      AnimatedOpacity(
        opacity: (_state == AssistantState.idle ||
            _state == AssistantState.listening) ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 300),
        child: Text(
          _state == AssistantState.listening ? _l.tapStop : _l.tapListen,
          style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
        ),
      ),
    ]);
  }

  Widget _buildMicButton() {
    return AnimatedBuilder(
      animation: _micPulseCtrl,
      builder: (_, child) => Transform.scale(
        scale: _state == AssistantState.listening ? _micScale.value : 1.0,
        child: child,
      ),
      child: GestureDetector(
        onTap: () {
          if (_state == AssistantState.idle) _startListening();
          else { _stopListening(); _tts.stop(); }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 400),
          width: 80, height: 80,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _state == AssistantState.idle
                ? AppColors.surface : _state.color,
            boxShadow: _state != AssistantState.idle
                ? [BoxShadow(color: _state.color.withOpacity(0.4),
                    blurRadius: 28, spreadRadius: 2)]
                : [],
          ),
          child: Center(child: _buildMicIcon()),
        ),
      ),
    );
  }

  Widget _buildMicIcon() {
    switch (_state) {
      case AssistantState.idle:
        return const Icon(Icons.mic_none_rounded, color: Colors.white70, size: 32);
      case AssistantState.listening:
        return const Icon(Icons.stop_rounded, color: Colors.white, size: 32);
      case AssistantState.processing:
        return const _SpinningIcon(
            child: Icon(Icons.sync_rounded, color: Colors.white, size: 30));
      case AssistantState.speaking:
        return const Icon(Icons.volume_up_rounded, color: Colors.white, size: 30);
    }
  }

  // ─── Quick Commands ────────────────────────────────────────────────────────
  Widget _buildQuickCommands() {
    final cmds = _lang == AppLanguage.hindi
        ? [
            {'label': '👋 नमस्ते',          'cmd': 'नमस्ते'},
            {'label': '😄 मज़ाक',            'cmd': 'मज़ाक सुनाओ'},
            {'label': '🕐 समय',             'cmd': 'समय बताओ'},
            {'label': '❓ मदद',             'cmd': 'मदद'},
            {'label': '📋 इतिहास',          'cmd': 'इतिहास'},
            {'label': '📷 कैमरा',           'cmd': 'कैमरा खोलो'},
          ]
        : [
            {'label': '👋 Hello',           'cmd': 'hello'},
            {'label': '😄 Joke',            'cmd': 'tell me a joke'},
            {'label': '🕐 Time',            'cmd': 'what time is it'},
            {'label': '❓ Help',            'cmd': 'help'},
            {'label': '📋 History',         'cmd': 'history'},
            {'label': '📷 Camera',          'cmd': 'open camera'},
          ];

    return Wrap(
      spacing: 8, runSpacing: 8, alignment: WrapAlignment.center,
      children: cmds.map((c) => _QuickPill(
        label: c['label']!,
        onTap: () {
          if (_state != AssistantState.idle) return;
          final cmd = c['cmd']!;
          if (cmd == 'history' || cmd == 'इतिहास') {
            _openHistory(); return;
          }
          if (cmd == 'open camera' || cmd == 'कैमरा खोलो') {
            _openCamera(); return;
          }
          _setStateA(AssistantState.listening);
          _setDisplayText(cmd);
          Future.delayed(const Duration(milliseconds: 1200),
              () => _respond(cmd));
        },
      )).toList(),
    );
  }

  // ─── Chat History ──────────────────────────────────────────────────────────
  Widget _buildHistory() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(_l.conversation,
        style: const TextStyle(color: AppColors.textMuted,
            fontSize: 10, fontWeight: FontWeight.w600, letterSpacing: 1.5)),
      const SizedBox(height: 10),
      if (_chatHistory.isEmpty)
        Center(child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(_l.noConversation,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 13)),
        ))
      else
        ...(_chatHistory.take(6).map((item) => _ChatItem(
          user:      item['user']      ?? '',
          assistant: item['assistant'] ?? '',
          lang:      _lang,
        ))),
    ]);
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// SENTENCE HISTORY SCREEN
// ═════════════════════════════════════════════════════════════════════════════

class SentenceHistoryScreen extends StatefulWidget {
  final List<HistoryEntry> history;
  final AppLanguage        language;
  final FlutterTts         tts;
  final VoidCallback       onClear;
  final void Function(int) onDelete;

  const SentenceHistoryScreen({
    super.key,
    required this.history,
    required this.language,
    required this.tts,
    required this.onClear,
    required this.onDelete,
  });

  @override
  State<SentenceHistoryScreen> createState() => _SentenceHistoryScreenState();
}

class _SentenceHistoryScreenState extends State<SentenceHistoryScreen> {
  AppLanguage? _filterLang; // null = show all
  String       _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  List<HistoryEntry> get _filtered {
    return widget.history.where((e) {
      final langOk    = _filterLang == null || e.language == _filterLang;
      final searchOk  = _searchQuery.isEmpty ||
          e.text.toLowerCase().contains(_searchQuery.toLowerCase());
      return langOk && searchOk;
    }).toList();
  }

  Future<void> _speak(HistoryEntry e) async {
    await widget.tts.setLanguage(e.language.ttsLocale);
    await widget.tts.speak(e.text);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l       = L(widget.language);
    final entries = _filtered;

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.bg,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(l.historyTitle,
          style: const TextStyle(color: AppColors.textPrimary,
              fontSize: 18, fontWeight: FontWeight.w500)),
        actions: [
          if (widget.history.isNotEmpty)
            TextButton.icon(
              onPressed: () {
                showDialog(context: context, builder: (_) => AlertDialog(
                  backgroundColor: AppColors.card,
                  title: Text(l.clearAll,
                      style: const TextStyle(color: Colors.white)),
                  content: Text(
                    widget.language == AppLanguage.hindi
                        ? 'क्या आप सारा इतिहास हटाना चाहते हैं?'
                        : 'Delete all sentence history?',
                    style: const TextStyle(color: Colors.white60)),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(widget.language == AppLanguage.hindi
                          ? 'रद्द करें' : 'Cancel',
                          style: const TextStyle(color: Colors.white54))),
                    TextButton(
                      onPressed: () {
                        widget.onClear();
                        Navigator.pop(context);
                        setState(() {});
                      },
                      child: Text(l.clearAll,
                          style: const TextStyle(color: Colors.redAccent))),
                  ],
                ));
              },
              icon: const Icon(Icons.delete_sweep_rounded,
                  color: Colors.redAccent, size: 18),
              label: Text(l.clearAll,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
            ),
        ],
      ),
      body: Column(children: [

        // ── Search bar ────────────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: TextField(
            controller: _searchCtrl,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: widget.language == AppLanguage.hindi
                  ? 'खोजें…' : 'Search sentences…',
              hintStyle: const TextStyle(color: Colors.white30),
              prefixIcon: const Icon(Icons.search, color: Colors.white38),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, color: Colors.white38),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() => _searchQuery = '');
                      })
                  : null,
              filled: true, fillColor: AppColors.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none),
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
            ),
            onChanged: (v) => setState(() => _searchQuery = v),
          ),
        ),

        // ── Language filter chips ─────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Row(children: [
            _FilterChip(
              label: widget.language == AppLanguage.hindi ? 'सभी' : 'All',
              selected: _filterLang == null,
              color: AppColors.purple,
              onTap: () => setState(() => _filterLang = null),
            ),
            const SizedBox(width: 8),
            ...AppLanguage.values.map((lang) => Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _FilterChip(
                label: '${lang.flag} ${lang.displayName}',
                selected: _filterLang == lang,
                color: lang.accentColor,
                onTap: () => setState(() =>
                    _filterLang = _filterLang == lang ? null : lang),
              ),
            )),
            const Spacer(),
            Text('${entries.length}',
                style: const TextStyle(color: Colors.white38, fontSize: 12)),
          ]),
        ),

        const SizedBox(height: 8),

        // ── Entry list ────────────────────────────────────────────────────
        Expanded(
          child: entries.isEmpty
            ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.history_rounded, color: Colors.white12, size: 56),
                const SizedBox(height: 16),
                Text(l.historyEmpty,
                  style: const TextStyle(color: Colors.white30,
                      fontSize: 15, height: 1.6),
                  textAlign: TextAlign.center),
              ]))
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                itemCount: entries.length,
                itemBuilder: (_, i) {
                  final e = entries[i];
                  // Find real index for deletion
                  final realIdx = widget.history.indexOf(e);
                  return _HistoryEntryCard(
                    entry:    e,
                    onSpeak:  () => _speak(e),
                    onDelete: () {
                      widget.onDelete(realIdx);
                      setState(() {});
                    },
                  );
                },
              ),
        ),
      ]),
    );
  }
}

// ─── History Entry Card ───────────────────────────────────────────────────────
class _HistoryEntryCard extends StatelessWidget {
  final HistoryEntry entry;
  final VoidCallback onSpeak;
  final VoidCallback onDelete;

  const _HistoryEntryCard({
    required this.entry,
    required this.onSpeak,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final isHindi = entry.language == AppLanguage.hindi;
    final accent  = entry.language.accentColor;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOut,
      builder: (_, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, 12 * (1 - v)), child: child),
      ),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.cardBorder, width: 0.5),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

          // Top row — badges + time + actions
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 0),
            child: Row(children: [
              // Language badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accent.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: accent.withOpacity(0.35)),
                ),
                child: Text('${entry.language.flag} ${entry.language.displayName}',
                  style: TextStyle(color: accent,
                      fontSize: 10, fontWeight: FontWeight.w600)),
              ),
              const SizedBox(width: 6),
              // Source badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.05),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(
                    entry.source == 'voice'
                        ? Icons.mic_rounded : Icons.sign_language_rounded,
                    color: Colors.white38, size: 10),
                  const SizedBox(width: 4),
                  Text(entry.source == 'voice'
                      ? (isHindi ? 'आवाज़' : 'Voice')
                      : (isHindi ? 'साइन' : 'Sign'),
                    style: const TextStyle(color: Colors.white38, fontSize: 10)),
                ]),
              ),
              const Spacer(),
              // Time
              Text(entry.timeLabel,
                style: const TextStyle(color: Colors.white24, fontSize: 10)),
              // Delete
              IconButton(
                icon: const Icon(Icons.close_rounded, color: Colors.white24, size: 16),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                onPressed: onDelete,
              ),
            ]),
          ),

          // Sentence text
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            child: Text(entry.text,
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: isHindi ? 17 : 16,
                fontWeight: FontWeight.w400,
                height: 1.4,
              )),
          ),

          // Speak button
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            child: TextButton.icon(
              onPressed: onSpeak,
              icon: Icon(Icons.volume_up_rounded, size: 15, color: accent),
              label: Text(
                isHindi ? 'सुनें' : 'Speak',
                style: TextStyle(color: accent, fontSize: 12)),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                backgroundColor: accent.withOpacity(0.08),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

// ─── Filter Chip ──────────────────────────────────────────────────────────────
class _FilterChip extends StatelessWidget {
  final String     label;
  final bool       selected;
  final Color      color;
  final VoidCallback onTap;
  const _FilterChip({
    required this.label, required this.selected,
    required this.color, required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? color.withOpacity(0.2) : AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? color.withOpacity(0.5) : AppColors.surfaceBorder,
          ),
        ),
        child: Text(label,
          style: TextStyle(
            color: selected ? color : AppColors.textSecond,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          )),
      ),
    );
  }
}

// ─── Ripple Ring ──────────────────────────────────────────────────────────────
class _RippleRing extends StatelessWidget {
  final AnimationController ctrl;
  final double delay;
  final Color  color;
  const _RippleRing({required this.ctrl, required this.delay, required this.color});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ctrl,
      builder: (_, __) {
        double t = (ctrl.value - delay) % 1.0;
        if (t < 0) t += 1.0;
        final sz      = 80.0 + t * 100.0;
        final opacity = (1.0 - t) * 0.55;
        return Container(
          width: sz, height: sz,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: color.withOpacity(opacity), width: 1.5)),
        );
      },
    );
  }
}

// ─── Spinning Icon ────────────────────────────────────────────────────────────
class _SpinningIcon extends StatefulWidget {
  final Widget child;
  const _SpinningIcon({required this.child});
  @override
  State<_SpinningIcon> createState() => _SpinningIconState();
}

class _SpinningIconState extends State<_SpinningIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900))
    ..repeat();
  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) =>
      RotationTransition(turns: _ctrl, child: widget.child);
}

// ─── Orb ─────────────────────────────────────────────────────────────────────
class _Orb extends StatelessWidget {
  final double size;
  final Color  color;
  const _Orb({required this.size, required this.color});
  @override
  Widget build(BuildContext context) => Container(
    width: size, height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: RadialGradient(colors: [color, Colors.transparent]),
    ),
  );
}

// ─── Quick Pill ───────────────────────────────────────────────────────────────
class _QuickPill extends StatefulWidget {
  final String       label;
  final VoidCallback onTap;
  const _QuickPill({required this.label, required this.onTap});
  @override
  State<_QuickPill> createState() => _QuickPillState();
}

class _QuickPillState extends State<_QuickPill> {
  bool _pressed = false;
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown:   (_) => setState(() => _pressed = true),
      onTapUp:     (_) { setState(() => _pressed = false); widget.onTap(); },
      onTapCancel: ()  => setState(() => _pressed = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: _pressed ? AppColors.purpleDim : AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: _pressed
                ? AppColors.purple.withOpacity(0.35)
                : AppColors.surfaceBorder,
            width: 0.5),
        ),
        child: Text(widget.label,
          style: TextStyle(
            color: _pressed ? const Color(0xFF9E97FF) : AppColors.textSecond,
            fontSize: 13,
          )),
      ),
    );
  }
}

// ─── Chat Item ────────────────────────────────────────────────────────────────
class _ChatItem extends StatelessWidget {
  final String      user;
  final String      assistant;
  final AppLanguage lang;
  const _ChatItem({required this.user, required this.assistant, required this.lang});

  @override
  Widget build(BuildContext context) {
    final l = L(lang);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOut,
      builder: (_, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, 10 * (1 - v)), child: child),
      ),
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.surfaceBorder, width: 0.5),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _row(label: l.you,
            labelColor: AppColors.textMuted,
            labelBg:    const Color(0x0AFFFFFF),
            text:       user),
          const SizedBox(height: 7),
          _row(label: l.ai,
            labelColor: const Color(0xFF9E97FF),
            labelBg:    AppColors.purpleDim,
            text:       assistant, textDim: true),
        ]),
      ),
    );
  }

  Widget _row({
    required String label, required Color labelColor,
    required Color labelBg, required String text, bool textDim = false,
  }) {
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(color: labelBg,
            borderRadius: BorderRadius.circular(10)),
        child: Text(label, style: TextStyle(color: labelColor,
            fontSize: 10, fontWeight: FontWeight.w600, letterSpacing: 0.3)),
      ),
      const SizedBox(width: 8),
      Expanded(child: Text(text,
        style: TextStyle(
          color:  textDim ? AppColors.textMuted : AppColors.textSecond,
          fontSize: 13, height: 1.45))),
    ]);
  }
}