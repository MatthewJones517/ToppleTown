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
  final ValueChanged<int> onSelect;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Scrim(
      key: UiKeys.levelSelect,
      opacity: 0.42,
      child: ListenableBuilder(
        listenable: progress,
        builder: (context, _) {
          var earned = 0;
          for (final level in levels) {
            earned += progress.progressFor(level.id).bestStars;
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Column(
              children: [
                SizedBox(
                  height: 76,
                  child: Stack(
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
                        from: 0.6,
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
                          earned: earned,
                          possible: levels.length * 3,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      clipBehavior: Clip.none,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 40,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < levels.length; i++)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                              ),
                              child: PopIn(
                                delay: Duration(
                                  milliseconds: 90 * math.min(i, 8),
                                ),
                                from: 0.5,
                                slide: const Offset(0, 60),
                                child: LevelCard(
                                  key: UiKeys.levelCard(i),
                                  level: levels[i],
                                  progress: progress.progressFor(levels[i].id),
                                  unlocked: isLevelUnlocked(
                                    levels,
                                    progress,
                                    i,
                                  ),
                                  onPressed: () => onSelect(i),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class LevelCard extends StatelessWidget {
  const LevelCard({
    super.key,
    required this.level,
    required this.progress,
    required this.unlocked,
    required this.onPressed,
  });

  final LevelInfo level;
  final LevelProgress progress;
  final bool unlocked;
  final VoidCallback onPressed;

  static const double width = 214;
  static const double height = 330;
  static const double _lip = 9;

  @override
  Widget build(BuildContext context) {
    final number = level.index + 1;
    return Pressable(
      // A locked card still squishes, it just goes nowhere.
      onPressed: unlocked ? onPressed : () {},
      sound: unlocked ? Sfx.uiClick : Sfx.uiBack,
      semanticLabel: unlocked
          ? 'Level $number, ${level.name}'
          : 'Level $number, locked. Clear level ${number - 1} first.',
      builder: (context, press) {
        return SizedBox(
          width: width,
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: ChunkyPainter(
                    tone: unlocked ? Tone.cream : Tone.stone,
                    radius: 28,
                    lip: _lip,
                    press: press,
                  ),
                ),
              ),
              Positioned.fill(
                bottom: _lip,
                child: Transform.translate(
                  offset: Offset(0, _lip * press),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 44, 14, 12),
                    child: unlocked ? _open() : _locked(number),
                  ),
                ),
              ),
              Positioned(
                top: -26 + _lip * press,
                left: 0,
                right: 0,
                child: Center(
                  child: _NumberBadge(
                    number: number,
                    tone: unlocked ? Tone.sun : Tone.stone,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _name(Color color) {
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

  Widget _open() {
    return Column(
      children: [
        _name(UiColors.ink),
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
            for (var i = 0; i < 3; i++)
              Padding(
                padding: EdgeInsets.only(bottom: i == 1 ? 8 : 0),
                child: GlyphIcon(
                  i < progress.bestStars ? Glyph.star : Glyph.starEmpty,
                  size: i == 1 ? 58 : 50,
                ),
              ),
          ],
        ),
        const SizedBox(height: 2),
        if (progress.cleared)
          Row(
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
          )
        else
          SizedBox(
            height: 22,
            child: Center(
              child: Text(
                'Not cleared yet',
                style: UiText.body(14.5, color: UiColors.inkSoft, weight: 500),
              ),
            ),
          ),
        const Spacer(),
        DecoratedBox(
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
        ),
      ],
    );
  }

  Widget _locked(int number) {
    const faded = Color(0xFF5E6770);
    return Column(
      children: [
        _name(faded),
        const Spacer(),
        const GlyphIcon(Glyph.lock, size: 96),
        const Spacer(),
        Text(
          'Clear level ${number - 1}\nto unlock',
          textAlign: TextAlign.center,
          style: UiText.body(16, color: faded, weight: 600),
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}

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
        painter: ChunkyPainter(tone: tone, radius: 32, lip: 6, gloss: true),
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
