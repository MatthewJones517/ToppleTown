import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../theme.dart';

/// The game's name as a stack of fat letters. The top word is mid-topple:
/// its last letters lean further and further and the final one is on its
/// way off the edge.
class TitleLogo extends StatefulWidget {
  const TitleLogo({
    super.key,
    this.height = 260,
    this.animate = true,
    this.dropIn = true,
  });

  /// Height the logo is fitted into, in design units.
  final double height;

  /// Keeps the letters gently rocking.
  final bool animate;

  /// Letters fall into place one after another when first shown.
  final bool dropIn;

  @override
  State<TitleLogo> createState() => _TitleLogoState();
}

class _TitleLogoState extends State<TitleLogo> with TickerProviderStateMixin {
  static const double _topWordFontSize = 112;
  static const double _bottomWordFontSize = 126;

  /// Each letter rocks this far out of step with the one before it, so the
  /// word ripples instead of swaying as one piece.
  static const double _rockingStaggerRadians = 1.7;

  /// Where along the toppling word the fall begins, as a position from 0
  /// (first letter) to 1 (last letter). Letters before it stay standing.
  static const double _fallStart = 0.45;

  /// The stretch of the word that is falling: from [_fallStart] to the end.
  static const double _fallSpan = 0.55;

  // The three below are shares of the drop-in animation, which runs from 0
  // to 1. Every letter sets off a little after the one before, none later
  // than [_latestDropStart], and each takes [_dropDuration] to come down, so
  // the last one lands as the animation ends.
  static const double _dropStagger = 0.07;
  static const double _latestDropStart = 0.6;
  static const double _dropDuration = 0.4;

  /// Goes round and round from 0 to 1 while the letters rock.
  late final AnimationController _rockingController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );

  /// 0 with every letter still up out of sight, 1 with all of them landed.
  late final AnimationController _dropInController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
    value: widget.dropIn ? 0 : 1,
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) _rockingController.repeat();
    if (widget.dropIn) _dropInController.forward();
  }

  @override
  void dispose() {
    _rockingController.dispose();
    _dropInController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = kGameTitle.toUpperCase().split(' ');
    final topWord = words.first;
    final bottomWords = words.skip(1).join(' ');
    final hasBottomWords = bottomWords.isNotEmpty;
    return SizedBox(
      height: widget.height,
      child: FittedBox(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(30, 20, 44, 26),
          child: AnimatedBuilder(
            animation: Listenable.merge([
              _rockingController,
              _dropInController,
            ]),
            builder: (context, _) => Semantics(
              label: kGameTitle,
              excludeSemantics: true,
              // Built bottom-up so the top word paints last and its falling
              // letter lands in front of the word below.
              child: Column(
                mainAxisSize: MainAxisSize.min,
                verticalDirection: VerticalDirection.up,
                children: [
                  if (hasBottomWords)
                    _buildWord(
                      bottomWords,
                      // The letters drop in reading order, so these follow
                      // the last letter of the top word.
                      firstDropOrder: topWord.length,
                      isToppling: false,
                    ),
                  Transform.translate(
                    offset: Offset(0, hasBottomWords ? 4 : 0),
                    child: _buildWord(
                      topWord,
                      firstDropOrder: 0,
                      // A word with nothing under it has nothing to fall off.
                      isToppling: hasBottomWords,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// One word. Outlines and fills are separate passes so a letter's
  /// outline never paints over its neighbour's face.
  Widget _buildWord(
    String word, {
    required int firstDropOrder,
    required bool isToppling,
  }) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        _buildLetterRow(
          word,
          firstDropOrder: firstDropOrder,
          isOutlinePass: true,
          isToppling: isToppling,
        ),
        _buildLetterRow(
          word,
          firstDropOrder: firstDropOrder,
          isOutlinePass: false,
          isToppling: isToppling,
        ),
      ],
    );
  }

  /// Every letter of [word] side by side: only their outlines, or only
  /// their fills.
  Widget _buildLetterRow(
    String word, {
    required int firstDropOrder,
    required bool isOutlinePass,
    required bool isToppling,
  }) {
    final fontSize = isToppling ? _topWordFontSize : _bottomWordFontSize;
    final letterCount = word.length;
    final rockingRadians = _rockingController.value * 2 * math.pi;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < letterCount; i++)
          _buildLetter(
            word[i],
            fontSize: fontSize,
            isOutlinePass: isOutlinePass,
            dropOrder: firstDropOrder + i,
            leanRadians: _leanRadians(
              i,
              letterCount,
              isToppling,
              rockingRadians,
            ),
            sink: isToppling ? _sink(i, letterCount) : 0,
            // The toppling word is the golden one.
            isGolden: isToppling,
          ),
      ],
    );
  }

  /// Where letter [index] is along its word: 0 for the first letter, 1 for
  /// the last.
  double _positionInWord(int index, int letterCount) =>
      letterCount <= 1 ? 0.0 : index / (letterCount - 1);

  /// How far gone a falling letter is: 0 where the fall begins, 1 for the
  /// last letter of the word.
  double _fallProgress(double positionInWord) =>
      (positionInWord - _fallStart) / _fallSpan;

  /// Rotation of letter [index], clockwise.
  double _leanRadians(
    int index,
    int letterCount,
    bool isToppling,
    double rockingRadians,
  ) {
    const radiansPerDegree = math.pi / 180;
    final wobble = math.sin(rockingRadians + index * _rockingStaggerRadians);
    // Standing letters tilt a couple of degrees, left and right by turns,
    // like blocks stacked by hand.
    if (!isToppling) {
      return ((index.isEven ? -2.0 : 2.0) + wobble * 0.9) * radiansPerDegree;
    }
    final positionInWord = _positionInWord(index, letterCount);
    if (positionInWord < _fallStart) {
      return ((index.isEven ? -3.0 : 2.5) + wobble * 0.9) * radiansPerDegree;
    }
    // Falling letters lean over steeply towards the end of the word, and
    // wobble more the further gone they are.
    final fall = _fallProgress(positionInWord);
    return (3 + 25 * fall * fall * fall + wobble * (1 + 3 * fall)) *
        radiansPerDegree;
  }

  /// How far letter [index] of the toppling word has dropped below the
  /// baseline.
  double _sink(int index, int letterCount) {
    final positionInWord = _positionInWord(index, letterCount);
    if (positionInWord < _fallStart) return 0;
    final fall = _fallProgress(positionInWord);
    return 22 * fall * fall * fall * fall;
  }

  /// How far the letter that is number [dropOrder] to set off has come
  /// down: 0 while it waits out of sight, 1 once it has landed.
  double _dropProgress(int dropOrder) {
    final start = (dropOrder * _dropStagger).clamp(0.0, _latestDropStart);
    return ((_dropInController.value - start) / _dropDuration).clamp(0.0, 1.0);
  }

  /// One letter of one pass, put where the drop-in, the lean and the sink
  /// say it is.
  Widget _buildLetter(
    String letter, {
    required double fontSize,
    required bool isOutlinePass,
    required int dropOrder,
    required double leanRadians,
    required double sink,
    required bool isGolden,
  }) {
    final dropProgress = _dropProgress(dropOrder);
    final landing = Curves.bounceOut.transform(dropProgress);
    final heightAboveRest = 360 * (1 - landing);
    final style = UiText.display(fontSize);
    final letterPass = isOutlinePass
        ? _buildLetterOutline(letter, style)
        : _buildLetterFill(letter, style, isGolden: isGolden);
    return Opacity(
      opacity: dropProgress <= 0 ? 0 : 1,
      child: Transform.translate(
        offset: Offset(0, sink - heightAboveRest),
        child: Transform.rotate(
          angle: leanRadians,
          alignment: Alignment.bottomLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: letterPass,
          ),
        ),
      ),
    );
  }

  /// The ink outline of a letter, and under it a second outline a little
  /// lower, which gives the letter a thick bottom edge.
  Widget _buildLetterOutline(String letter, TextStyle style) {
    Paint outlinePaint() => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 20
      ..strokeJoin = StrokeJoin.round
      ..color = UiColors.ink;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Transform.translate(
          offset: const Offset(0, 10),
          child: Text(
            letter,
            style: style.copyWith(foreground: outlinePaint()),
          ),
        ),
        Text(letter, style: style.copyWith(foreground: outlinePaint())),
      ],
    );
  }

  /// The face of a letter, lighter at the top than at the bottom: yellow to
  /// orange if [isGolden], otherwise white to cream.
  Widget _buildLetterFill(
    String letter,
    TextStyle style, {
    required bool isGolden,
  }) {
    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: isGolden
          ? const [Color(0xFFFFF27E), UiColors.sun, Color(0xFFFF9F1C)]
          : const [UiColors.white, UiColors.cream, Color(0xFFFFD08A)],
      stops: const [0.15, 0.55, 0.95],
    );
    // White letters are the stencil; the gradient shows wherever they are.
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: gradient.createShader,
      child: Text(letter, style: style.copyWith(color: UiColors.white)),
    );
  }
}
