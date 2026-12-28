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

  /// The logo takes this share of the window's height, within limits.
  static const double _logoHeightFraction = 0.40;
  static const double _minLogoHeight = 200.0;
  static const double _maxLogoHeight = 300.0;

  // The logo's letters drop in first, over a second and a half. The Play
  // button and then the tagline pop in while the last letters land.
  static const Duration _playButtonDelay = Duration(milliseconds: 700);
  static const Duration _taglineDelay = Duration(milliseconds: 1100);

  static const double _cornerButtonHeight = 58;

  @override
  Widget build(BuildContext context) {
    final designSize = UiScale.of(context).designSize;
    final logoHeight = (designSize.height * _logoHeightFraction).clamp(
      _minLogoHeight,
      _maxLogoHeight,
    );
    return GestureDetector(
      key: UiKeys.mainMenu,
      // Takes every tap that misses a button, so none reaches the 3D view
      // behind the menu.
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: Stack(
        fit: StackFit.expand,
        children: [
          const _EdgeShade(),
          Positioned(
            top: 18,
            left: 0,
            right: 0,
            child: _buildLogoWithTagline(logoHeight),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 44,
            child: Center(child: _buildPlayButton()),
          ),
          Positioned(top: 20, right: 20, child: _buildCornerButtons()),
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

  Widget _buildLogoWithTagline(double logoHeight) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TitleLogo(height: logoHeight),
        // Tucked up under the logo.
        Transform.translate(
          offset: const Offset(0, -16),
          child: PopIn(
            delay: _taglineDelay,
            child: Transform.rotate(
              angle: -0.035,
              child: ChunkyBox(
                tone: Tone.tomato,
                radius: 16,
                lipHeight: 5,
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
    );
  }

  Widget _buildPlayButton() {
    return PopIn(
      delay: _playButtonDelay,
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
    );
  }

  Widget _buildCornerButtons() {
    final fullscreen = this.fullscreen;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (fullscreen != null) ...[
          _buildFullscreenButton(fullscreen),
          const SizedBox(width: 12),
        ],
        _buildMuteButton(),
      ],
    );
  }

  Widget _buildFullscreenButton(ValueListenable<bool> fullscreen) {
    return ValueListenableBuilder<bool>(
      valueListenable: fullscreen,
      builder: (context, isFullscreen, _) {
        return ChunkyButton(
          key: UiKeys.fullscreenButton,
          onPressed: onToggleFullscreen,
          glyph: isFullscreen ? Glyph.fullscreenExit : Glyph.fullscreen,
          tone: Tone.sky,
          height: _cornerButtonHeight,
          semanticLabel: isFullscreen ? 'Leave fullscreen' : 'Go fullscreen',
        );
      },
    );
  }

  Widget _buildMuteButton() {
    return ValueListenableBuilder<bool>(
      valueListenable: muted,
      builder: (context, isMuted, _) {
        return ChunkyButton(
          key: UiKeys.muteButton,
          onPressed: onToggleMute,
          glyph: isMuted ? Glyph.soundOff : Glyph.soundOn,
          tone: isMuted ? Tone.stone : Tone.sky,
          height: _cornerButtonHeight,
          semanticLabel: isMuted ? 'Turn sound on' : 'Turn sound off',
        );
      },
    );
  }
}

/// A soft frame over the scene: darker at the very top and bottom only.
class _EdgeShade extends StatelessWidget {
  const _EdgeShade();

  // The dusk blue of [Scrim.tint] at three strengths.
  static const Color _topShade = Color(0x59131B33);
  static const Color _noShade = Color(0x00131B33);
  static const Color _bottomShade = Color(0x80131B33);

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_topShade, _noShade, _noShade, _bottomShade],
            stops: [0, 0.40, 0.70, 1],
          ),
        ),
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
      lipHeight: 5,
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
