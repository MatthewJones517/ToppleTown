import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../game/contract/audio.dart';
import '../../game/contract/hud.dart';
import '../keys.dart';
import '../progress.dart';
import '../theme.dart';
import '../widgets/chunky.dart';
import '../widgets/glyphs.dart';
import '../widgets/motion.dart';
import '../widgets/outlined_text.dart';
import 'main_menu.dart' show StarTally;

/// True when level [index] may be played: the first always, the rest once
/// the level before has been cleared.
bool isLevelUnlocked(
  List<LevelInfo> levels,
  ProgressStore progress,
  int index,
) {
  if (index <= 0) return true;
  if (index >= levels.length) return false;
  return progress.progressFor(levels[index - 1].id).cleared;
}

/// One card per level in a row that scrolls sideways, under a header with
/// the Back button and the star tally.
class LevelSelect extends StatelessWidget {
  const LevelSelect({
    super.key,
    required this.levels,
    required this.progress,
    required this.onSelect,
    required this.onBack,
  });

  final List<LevelInfo> levels;
  final ProgressStore progress;

  /// Called with the index of the level whose card was pressed.
  final ValueChanged<int> onSelect;
  final VoidCallback onBack;

  /// The cards pop in one after another, this far apart.
  static const int _cardStaggerMilliseconds = 90;

  /// The delay stops growing after this many steps, so a long list does not
  /// keep the player waiting.
  static const int _maxStaggerSteps = 8;

  int get _starsEarned {
    var earned = 0;
    for (final level in levels) {
      earned += progress.progressFor(level.id).bestStars;
    }
    return earned;
  }

  @override
  Widget build(BuildContext context) {
    return Scrim(
      key: UiKeys.levelSelect,
      opacity: 0.42,
      child: ListenableBuilder(
        listenable: progress,
        builder: (context, _) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              children: [
                SizedBox(height: 76, child: _buildHeader()),
                Expanded(child: Center(child: _buildCardRow())),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildHeader() {
    return Stack(
      alignment: Alignment.center,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: ChunkyButton(
            key: UiKeys.levelsBack,
            onPressed: onBack,
            glyph: Glyph.arrowLeft,
            tone: Tone.sun,
            height: 60,
            sound: Sfx.uiBack,
            semanticLabel: 'Back to title',
          ),
        ),
        PopIn(
          fromScale: 0.6,
          child: OutlinedText(
            'PICK A LEVEL',
            style: UiText.display(54, spacing: 1),
            color: UiColors.cream,
            strokeWidth: 12,
            drop: 5,
            maxLines: 1,
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: StarTally(
            earned: _starsEarned,
            possible: levels.length * kMaxStarsPerLevel,
          ),
        ),
      ],
    );
  }

  Widget _buildCardRow() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 40),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < levels.length; index++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9),
              child: _buildCard(index),
            ),
        ],
      ),
    );
  }

  Widget _buildCard(int index) {
    final level = levels[index];
    final staggerSteps = math.min(index, _maxStaggerSteps);
    return PopIn(
      delay: Duration(milliseconds: _cardStaggerMilliseconds * staggerSteps),
      fromScale: 0.5,
      slide: const Offset(0, 60),
      child: LevelCard(
        key: UiKeys.levelCard(index),
        level: level,
        progress: progress.progressFor(level.id),
        isUnlocked: isLevelUnlocked(levels, progress, index),
        onPressed: () => onSelect(index),
      ),
    );
  }
}

/// A tall card for one level: its number on a badge, its name, and either
/// the player's best result or a padlock.
class LevelCard extends StatelessWidget {
  const LevelCard({
    super.key,
    required this.level,
    required this.progress,
    required this.isUnlocked,
    required this.onPressed,
  });

  final LevelInfo level;
  final LevelProgress progress;
  final bool isUnlocked;
  final VoidCallback onPressed;

  static const double width = 214;
  static const double height = 330;

  /// Height of the darker edge along the bottom, which the face sinks onto
  /// when the card is pressed.
  static const double _lipHeight = 9;

  /// Lettering on a locked card, which is stone grey.
  static const Color _lockedInk = Color(0xFF5E6770);

  @override
  Widget build(BuildContext context) {
    final levelNumber = level.index + 1;
    return Pressable(
      // A locked card still squishes, it just goes nowhere.
      onPressed: isUnlocked ? onPressed : () {},
      sound: isUnlocked ? Sfx.uiClick : Sfx.uiBack,
      semanticLabel: isUnlocked
          ? 'Level $levelNumber, ${level.name}'
          : 'Level $levelNumber, locked. Clear level ${levelNumber - 1} first.',
      builder: (context, press) {
        // Everything on the face moves down with it as it is pressed in.
        final pressOffset = _lipHeight * press;
        return SizedBox(
          width: width,
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: ChunkyPainter(
                    tone: isUnlocked ? Tone.cream : Tone.stone,
                    radius: 28,
                    lipHeight: _lipHeight,
                    press: press,
                  ),
                ),
              ),
              Positioned.fill(
                bottom: _lipHeight,
                child: Transform.translate(
                  offset: Offset(0, pressOffset),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 44, 14, 12),
                    child: isUnlocked
                        ? _buildUnlockedFace()
                        : _buildLockedFace(levelNumber),
                  ),
                ),
              ),
              // The badge straddles the top edge of the card.
              Positioned(
                top: -26 + pressOffset,
                left: 0,
                right: 0,
                child: Center(
                  child: _NumberBadge(
                    number: levelNumber,
                    tone: isUnlocked ? Tone.sun : Tone.stone,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildName(Color color) {
    return SizedBox(
      height: 52,
      child: Center(
        child: Text(
          level.name,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: UiText.display(22, color: color, height: 1.08),
        ),
      ),
    );
  }

  Widget _buildUnlockedFace() {
    return Column(
      children: [
        _buildName(UiColors.ink),
        const SizedBox(height: 4),
        SizedBox(
          height: 36,
          child: Text(
            level.tagline,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: UiText.body(15.5, color: UiColors.inkSoft, weight: 600),
          ),
        ),
        const Spacer(),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var star = 0; star < kMaxStarsPerLevel; star++)
              _buildStar(star),
          ],
        ),
        const SizedBox(height: 2),
        _buildBestScore(),
        const Spacer(),
        _buildAllowances(),
      ],
    );
  }

  /// The middle star is bigger and sits higher, so the three form an arch.
  Widget _buildStar(int starIndex) {
    final isMiddle = starIndex == 1;
    final isEarned = starIndex < progress.bestStars;
    return Padding(
      padding: EdgeInsets.only(bottom: isMiddle ? 8 : 0),
      child: GlyphIcon(
        isEarned ? Glyph.star : Glyph.starEmpty,
        size: isMiddle ? 58 : 50,
      ),
    );
  }

  Widget _buildBestScore() {
    if (!progress.cleared) {
      return SizedBox(
        height: 22,
        child: Center(
          child: Text(
            'Not cleared yet',
            style: UiText.body(14.5, color: UiColors.inkSoft, weight: 500),
          ),
        ),
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          'BEST ',
          style: UiText.body(
            13,
            color: UiColors.inkSoft,
            weight: 700,
            spacing: 1,
          ),
        ),
        Text(
          formatPoints(progress.bestScore),
          style: uiNumberStyle(25, color: UiColors.ink),
        ),
      ],
    );
  }

  /// What the level gives the player to work with: rocks to throw and
  /// little people to knock out.
  Widget _buildAllowances() {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: UiColors.creamShade.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _Allowance(glyph: Glyph.rock, count: level.maxShots),
            _Allowance(glyph: Glyph.face, count: level.villagerCount),
          ],
        ),
      ),
    );
  }

  Widget _buildLockedFace(int levelNumber) {
    return Column(
      children: [
        _buildName(_lockedInk),
        const Spacer(),
        const GlyphIcon(Glyph.lock, size: 96),
        const Spacer(),
        Text(
          'Clear level ${levelNumber - 1}\nto unlock',
          textAlign: TextAlign.center,
          style: UiText.body(16, color: _lockedInk, weight: 600),
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}

/// A glyph with a count beside it, as in "x5".
class _Allowance extends StatelessWidget {
  const _Allowance({required this.glyph, required this.count});

  final Glyph glyph;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        GlyphIcon(glyph, size: 30),
        const SizedBox(width: 3),
        Text('x$count', style: uiNumberStyle(21, color: UiColors.ink)),
      ],
    );
  }
}

/// The round badge with the level number on it.
class _NumberBadge extends StatelessWidget {
  const _NumberBadge({required this.number, required this.tone});

  final int number;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 64,
      height: 64,
      child: CustomPaint(
        painter: ChunkyPainter(
          tone: tone,
          radius: 32,
          lipHeight: 6,
          gloss: true,
        ),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Center(
            child: OutlinedText(
              '$number',
              style: UiText.display(30),
              color: UiColors.white,
              strokeWidth: 6,
              drop: 2,
              maxLines: 1,
            ),
          ),
        ),
      ),
    );
  }
}
