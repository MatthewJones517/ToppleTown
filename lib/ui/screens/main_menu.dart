import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../keys.dart';
import '../theme.dart';
import '../widgets/chunky.dart';
import '../widgets/glyphs.dart';
import '../widgets/motion.dart';
import '../widgets/title_logo.dart';

/// Title screen. The logo sits in the top third and the Play button at the
/// bottom, so the middle of the window stays clear for the scene behind.
class MainMenu extends StatelessWidget {
  const MainMenu({
    super.key,
    required this.onPlay,
    required this.muted,
    required this.onToggleMute,
    this.fullscreen,
    this.onToggleFullscreen,
    required this.starsEarned,
    required this.starsPossible,
  });

  final VoidCallback onPlay;
  final ValueListenable<bool> muted;
  final VoidCallback onToggleMute;

  /// Whether the window is fullscreen; null where it cannot be switched,
  /// and then there is no button for it.
  final ValueListenable<bool>? fullscreen;
  final VoidCallback? onToggleFullscreen;
  final int starsEarned;
  final int starsPossible;

  @override
  Widget build(BuildContext context) {
    final design = UiScale.of(context).designSize;
    final logoHeight = (design.height * 0.40).clamp(200.0, 300.0);
    return GestureDetector(
      key: UiKeys.mainMenu,
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: Stack(
        fit: StackFit.expand,
        children: [
          // A soft frame: darker at the very top and bottom only.
          const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x59131B33),
                    Color(0x00131B33),
                    Color(0x00131B33),
                    Color(0x80131B33),
                  ],
                  stops: [0, 0.40, 0.70, 1],
                ),
              ),
            ),
          ),
          Positioned(
            top: 18,
            left: 0,
            right: 0,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TitleLogo(height: logoHeight),
                Transform.translate(
                  offset: const Offset(0, -16),
                  child: PopIn(
                    delay: const Duration(milliseconds: 1100),
                    child: Transform.rotate(
                      angle: -0.035,
                      child: ChunkyBox(
                        tone: Tone.tomato,
                        radius: 16,
                        lip: 5,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 6,
                        ),
                        child: Text(
                          'FLING ROCKS.  TOPPLE TOWERS.',
                          style: UiText.body(
                            20,
                            color: UiColors.white,
                            weight: 700,
                            spacing: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 44,
            child: Center(
              child: PopIn(
                delay: const Duration(milliseconds: 700),
                child: Idle(
                  pulse: 0.03,
                  period: const Duration(milliseconds: 1400),
                  child: ChunkyButton(
                    key: UiKeys.playButton,
                    onPressed: onPlay,
                    label: 'PLAY',
                    glyph: Glyph.play,
                    tone: Tone.grass,
                    height: 104,
                    minWidth: 320,
                    fontSize: 52,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 20,
            right: 20,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (fullscreen != null) ...[
                  ValueListenableBuilder<bool>(
                    valueListenable: fullscreen!,
                    builder: (context, isFullscreen, _) {
                      return ChunkyButton(
                        key: UiKeys.fullscreenButton,
                        onPressed: onToggleFullscreen,
                        glyph: isFullscreen
                            ? Glyph.fullscreenExit
                            : Glyph.fullscreen,
                        tone: Tone.sky,
                        height: 58,
                        semanticLabel: isFullscreen
                            ? 'Leave fullscreen'
                            : 'Go fullscreen',
                      );
                    },
                  ),
                  const SizedBox(width: 12),
                ],
                ValueListenableBuilder<bool>(
                  valueListenable: muted,
                  builder: (context, isMuted, _) {
                    return ChunkyButton(
                      key: UiKeys.muteButton,
                      onPressed: onToggleMute,
                      glyph: isMuted ? Glyph.soundOff : Glyph.soundOn,
                      tone: isMuted ? Tone.stone : Tone.sky,
                      height: 58,
                      semanticLabel: isMuted
                          ? 'Turn sound on'
                          : 'Turn sound off',
                    );
                  },
                ),
              ],
            ),
          ),
          if (starsEarned > 0)
            Positioned(
              left: 20,
              bottom: 24,
              child: StarTally(earned: starsEarned, possible: starsPossible),
            ),
        ],
      ),
    );
  }
}

/// "7 / 12" next to a star.
class StarTally extends StatelessWidget {
  const StarTally({super.key, required this.earned, required this.possible});

  final int earned;
  final int possible;

  @override
  Widget build(BuildContext context) {
    return ChunkyBox(
      radius: 26,
      lip: 5,
      padding: const EdgeInsets.fromLTRB(8, 4, 16, 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const GlyphIcon(Glyph.star, size: 38),
          const SizedBox(width: 4),
          Text('$earned', style: uiNumberStyle(28, color: UiColors.ink)),
          Text(
            ' / $possible',
            style: uiNumberStyle(20, color: UiColors.inkSoft),
          ),
        ],
      ),
    );
  }
}
