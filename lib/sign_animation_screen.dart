import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';

class SignAnimationScreen extends StatefulWidget {
  final String text;
  const SignAnimationScreen({super.key, required this.text});

  @override
  State<SignAnimationScreen> createState() => _SignAnimationScreenState();
}

class _SignAnimationScreenState extends State<SignAnimationScreen>
    with TickerProviderStateMixin {

  // ── Colors matching your main.dart AppColors ──────────────────────────
  static const _bg         = Color(0xFF080810);
  static const _card       = Color(0xFF0F0F1A);
  static const _cardBorder = Color(0x14FFFFFF);
  static const _purple     = Color(0xFF6C63FF);
  static const _purpleDim  = Color(0x1A6C63FF);
  static const _textPrim   = Color(0xEEFFFFFF);
  static const _textMuted  = Color(0x38FFFFFF);
  static const _textSecond = Color(0x80FFFFFF);

  List<String> sequence = [];       // each item = letter OR word (e.g. "hello")
  int          index    = 0;
  bool         _done    = false;

  // ── Which characters in the ORIGINAL sentence does each sequence[i] map to?
  // We track a "cursor" into the display sentence for highlighting.
  List<int> _seqStartChar = [];    // starting char index in _displaySentence
  List<int> _seqEndChar   = [];    // ending char index (exclusive)
  String     _displaySentence = '';// uppercased original, spaces preserved

  final FlutterTts tts = FlutterTts();
  late AnimationController _fadeCtrl;
  late Animation<double>   _fadeAnim;

  // ── Known word GIFs ───────────────────────────────────────────────────
  static const _knownWords = {
    "hello","help","bye","please","water","sorry","thanks","welcome",
    "goodmorning","goodnight","congrats","seriously","angry","loveuh",
    "sad","bad","missuh","yay","no","yes","hungry"
  };

  @override
  void initState() {
    super.initState();

    _fadeCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 300));
    _fadeAnim = CurvedAnimation(parent: _fadeCtrl, curve: Curves.easeIn);

    _buildSequence();

    Future.delayed(const Duration(milliseconds: 500), () {
      tts.speak(widget.text);
    });
    Future.delayed(const Duration(milliseconds: 200), _playAnimation);
  }

  // ─────────────────────────────────────────────────────────────────────
  // BUILD SEQUENCE + CHAR-INDEX MAP
  // ─────────────────────────────────────────────────────────────────────
  void _buildSequence() {
    // Normalise compound words
    String normalised = widget.text
        .toLowerCase()
        .replaceAll("good morning", "goodmorning")
        .replaceAll("good night",   "goodnight")
        .replaceAll("thank you",    "thanks")
        .replaceAll("love you",     "loveuh")
        .replaceAll("miss you",     "missuh");

    // Display sentence = original uppercased (for the highlighted sentence UI)
    _displaySentence = widget.text.toUpperCase();

    // Split into words and map each sequence item back to char positions
    // in _displaySentence so we know what to highlight.
    final words = normalised.split(" ");
    int charCursor = 0; // walks through _displaySentence

    for (final word in words) {
      if (word.isEmpty) { charCursor++; continue; }

      if (_knownWords.contains(word)) {
        // Whole-word GIF — highlight the entire word span
        final end = charCursor + word.length;
        sequence.add(word);
        _seqStartChar.add(charCursor);
        _seqEndChar.add(end);
        charCursor = end + 1; // +1 for space
      } else {
        // Spell letter by letter
        for (int i = 0; i < word.length; i++) {
          sequence.add(word[i]);
          _seqStartChar.add(charCursor + i);
          _seqEndChar.add(charCursor + i + 1);
        }
        charCursor += word.length + 1;
      }
    }
  }

  // ─────────────────────────────────────────────────────────────────────
  // ANIMATION LOOP
  // ─────────────────────────────────────────────────────────────────────
  Future<void> _playAnimation() async {
    for (int i = 0; i < sequence.length; i++) {
      if (!mounted) return;

      // Fade out → swap → fade in
      await _fadeCtrl.reverse();
      if (!mounted) return;
      setState(() => index = i);
      await _fadeCtrl.forward();

      // Delay per item: words get longer pause than single letters
      final isWord = sequence[i].length > 1;
      await Future.delayed(isWord
          ? const Duration(milliseconds: 900)
          : const Duration(milliseconds: 650));
    }

    await Future.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;
    setState(() => _done = true);
    await Future.delayed(const Duration(seconds: 2));
    if (mounted) Navigator.pop(context, true);
  }

  // ─────────────────────────────────────────────────────────────────────
  // HIGHLIGHTED SENTENCE WIDGET
  // ─────────────────────────────────────────────────────────────────────
  Widget _buildSentenceDisplay() {
    final activeStart = index < _seqStartChar.length ? _seqStartChar[index] : -1;
    final activeEnd   = index < _seqEndChar.length   ? _seqEndChar[index]   : -1;

    // Build RichText spans character by character
    final spans = <TextSpan>[];
    for (int i = 0; i < _displaySentence.length; i++) {
      final ch = _displaySentence[i];
      final isActive = activeStart >= 0 && i >= activeStart && i < activeEnd;
      final isPast   = activeStart > 0  && i < activeStart;

      spans.add(TextSpan(
        text: ch,
        style: TextStyle(
          color: isActive ? _purple
               : isPast  ? _textSecond
               :           _textMuted,
          fontSize: isActive ? 22 : 18,
          fontWeight: isActive ? FontWeight.w700 : FontWeight.w400,
          backgroundColor: isActive ? _purpleDim : Colors.transparent,
          letterSpacing: 1.5,
        ),
      ));
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _cardBorder, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "YOUR SENTENCE",
            style: TextStyle(
              color: _textMuted,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 10),
          RichText(
            text: TextSpan(children: spans),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────
  // PROGRESS BAR
  // ─────────────────────────────────────────────────────────────────────
  Widget _buildProgressBar() {
    final total    = sequence.length;
    final progress = total == 0 ? 0.0 : (index + 1) / total;

    return Row(children: [
      Expanded(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 5,
            backgroundColor: Colors.white10,
            valueColor: const AlwaysStoppedAnimation<Color>(_purple),
          ),
        ),
      ),
      const SizedBox(width: 10),
      Text(
        "${index + 1} / $total",
        style: const TextStyle(color: _textMuted, fontSize: 11),
      ),
    ]);
  }

  // ─────────────────────────────────────────────────────────────────────
  // SIGN CARD (the GIF / image)
  // ─────────────────────────────────────────────────────────────────────
  Widget _buildSignCard() {
    final word     = sequence[index];
    final isWord   = word.length > 1;
    final label    = word.toUpperCase();
    final gifPath  = "assets/signs/$word.gif";
    final jpgPath  = "assets/signs/$word.jpg";

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: _cardBorder, width: 0.5),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [

          // Label — letter or word
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            decoration: BoxDecoration(
              color: _purpleDim,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _purple.withOpacity(0.35), width: 0.5),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: _purple,
                fontSize: isWord ? 22 : 32,
                fontWeight: FontWeight.w700,
                letterSpacing: isWord ? 2 : 5,
              ),
            ),
          ),

          const SizedBox(height: 20),

          // GIF / JPG with fade
          FadeTransition(
            opacity: _fadeAnim,
            child: Image.asset(
              gifPath,
              height: 220,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => Image.asset(
                jpgPath,
                height: 220,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => Container(
                  height: 220,
                  width: 220,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontSize: 80,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                    ),
                  ),
                ),
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Dot progress (one dot per word)
          _buildWordDots(),
        ],
      ),
    );
  }

  // Word-level dots at bottom of sign card
  Widget _buildWordDots() {
    final words = widget.text.split(" ");
    // Figure out which word we're currently on
    int charsSoFar = 0;
    int currentWord = 0;
    for (int w = 0; w < words.length; w++) {
      final wordLen = words[w].length;
      if (_seqStartChar.isNotEmpty &&
          _seqStartChar[index] >= charsSoFar &&
          _seqStartChar[index] < charsSoFar + wordLen) {
        currentWord = w;
        break;
      }
      charsSoFar += wordLen + 1;
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(words.length, (i) {
        final active = i == currentWord;
        final done   = i < currentWord;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          width: active ? 20 : 8,
          height: 8,
          decoration: BoxDecoration(
            color: active ? _purple
                 : done   ? _purple.withOpacity(0.45)
                 :           Colors.white12,
            borderRadius: BorderRadius.circular(4),
          ),
        );
      }),
    );
  }

  // ─────────────────────────────────────────────────────────────────────
  // BUILD
  // ─────────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    if (sequence.isEmpty) {
      return const Scaffold(
        backgroundColor: _bg,
        body: Center(
            child: Text("No words detected",
                style: TextStyle(color: Colors.white54))),
      );
    }

    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _card,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          "Sign Language",
          style: TextStyle(color: _textPrim, fontSize: 17, fontWeight: FontWeight.w500),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0.5),
          child: Container(height: 0.5, color: _cardBorder),
        ),
      ),
      body: _done
          ? _buildDoneScreen()
          : SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: Column(children: [

                  // ── 1. Sentence with highlight ──────────────────────
                  _buildSentenceDisplay(),

                  const SizedBox(height: 14),

                  // ── 2. Progress bar ─────────────────────────────────
                  _buildProgressBar(),

                  const SizedBox(height: 14),

                  // ── 3. Sign card (GIF + label + dots) ───────────────
                  _buildSignCard(),

                  const SizedBox(height: 20),
                ]),
              ),
            ),
    );
  }

  // ─────────────────────────────────────────────────────────────────────
  // DONE SCREEN
  // ─────────────────────────────────────────────────────────────────────
  Widget _buildDoneScreen() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.check_circle_rounded,
              color: _purple, size: 64),
          const SizedBox(height: 16),
          Text(
            widget.text,
            style: const TextStyle(
                color: _textPrim,
                fontSize: 22,
                fontWeight: FontWeight.w500),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          const Text("Animation complete",
              style: TextStyle(color: _textMuted, fontSize: 14)),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _fadeCtrl.dispose();
    tts.stop();
    super.dispose();
  }
}