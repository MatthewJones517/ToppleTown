import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../game/contract/audio.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets/chunky.dart';
import '../widgets/glyphs.dart';
import '../widgets/motion.dart';
import '../widgets/outlined_text.dart';

/// The panel shown over a dimmed level while the game is paused.
class PauseOverlay extends StatelessWidget {
  const PauseOverlay({
    super.key,
    required this.levelName,
    required this.onResume,
    required this.onRestart,
    required this.onMenu,
    required this.muted,
    required this.onToggleMute,
    this.fullscreen,
    this.onToggleFullscreen,
  });

  final String levelName;
  final VoidCallback onResume;
  final VoidCallback onRestart;
  final VoidCallback onMenu;
  final ValueListenable<bool> muted;
  final VoidCallback onToggleMute;

  /// Whether the window is fullscreen; null where it cannot be switched,
  /// and then there is no button for it.
  final ValueListenable<bool>? fullscreen;
  final VoidCallback? onToggleFullscreen;

  static const double _resumeButtonHeight = 84;
  static const double _smallButtonHeight = 68;
  static const double _menuButtonWidth = 236;
  static const double _bottomRowGap = 16;

  /// The big buttons are as wide as the row of small ones under them: the
  /// Menu button, then one or two buttons that show only a glyph. A
  /// glyph-only button is as wide as it is tall.
  double get _bottomRowWidth {
    final glyphButtonCount = fullscreen == null ? 1 : 2;
    return _menuButtonWidth +
        glyphButtonCount * (_bottomRowGap + _smallButtonHeight);
  }

  @override
  Widget build(BuildContext context) {
    return Scrim(
      key: UiKeys.pause,
      opacity: 0.55,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: PopIn(
              fromScale: 0.6,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.topCenter,
                children: [
                  _buildPanel(),
                  // Straddles the panel's top edge.
                  Positioned(top: -34, child: _buildPausedSign()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPanel() {
    return ChunkyBox(
      radius: 36,
      lipHeight: 10,
      outlineWidth: 5,
      padding: const EdgeInsets.fromLTRB(36, 62, 36, 26),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            levelName,
            style: UiText.body(20, color: UiColors.inkSoft, weight: 600),
          ),
          const SizedBox(height: 16),
          ChunkyButton(
            key: UiKeys.pauseResume,
            onPressed: onResume,
            label: 'RESUME',
            glyph: Glyph.play,
            tone: Tone.grass,
            height: _resumeButtonHeight,
            minWidth: _bottomRowWidth,
          ),
          const SizedBox(height: 14),
          ChunkyButton(
            key: UiKeys.pauseRestart,
            onPressed: onRestart,
            label: 'RESTART',
            glyph: Glyph.restart,
            tone: Tone.sun,
            height: _smallButtonHeight,
            minWidth: _bottomRowWidth,
          ),
          const SizedBox(height: 14),
          _buildBottomRow(),
        ],
      ),
    );
  }

  Widget _buildBottomRow() {
    final fullscreen = this.fullscreen;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ChunkyButton(
          key: UiKeys.pauseMenu,
          onPressed: onMenu,
          label: 'MENU',
          glyph: Glyph.home,
          tone: Tone.tomato,
          height: _smallButtonHeight,
          minWidth: _menuButtonWidth,
          sound: Sfx.uiBack,
        ),
        const SizedBox(width: _bottomRowGap),
        _buildMuteButton(),
        if (fullscreen != null) ...[
          const SizedBox(width: _bottomRowGap),
          _buildFullscreenButton(fullscreen),
        ],
      ],
    );
  }

  Widget _buildMuteButton() {
    return ValueListenableBuilder<bool>(
      valueListenable: muted,
      builder: (context, isMuted, _) => ChunkyButton(
        onPressed: onToggleMute,
        glyph: isMuted ? Glyph.soundOff : Glyph.soundOn,
        tone: isMuted ? Tone.stone : Tone.sky,
        height: _smallButtonHeight,
        semanticLabel: isMuted ? 'Turn sound on' : 'Turn sound off',
      ),
    );
  }

  Widget _buildFullscreenButton(ValueListenable<bool> fullscreen) {
    return ValueListenableBuilder<bool>(
      valueListenable: fullscreen,
      builder: (context, isFullscreen, _) => ChunkyButton(
        key: UiKeys.pauseFullscreen,
        onPressed: onToggleFullscreen,
        glyph: isFullscreen ? Glyph.fullscreenExit : Glyph.fullscreen,
        tone: Tone.sky,
        height: _smallButtonHeight,
        semanticLabel: isFullscreen ? 'Leave fullscreen' : 'Go fullscreen',
      ),
    );
  }

  /// The wooden "PAUSED" sign, hung slightly askew.
  Widget _buildPausedSign() {
    return Transform.rotate(
      angle: -0.03,
      child: ChunkyBox(
        tone: Tone.wood,
        grain: true,
        radius: 22,
        lipHeight: 8,
        padding: const EdgeInsets.fromLTRB(34, 8, 34, 8),
        child: OutlinedText(
          'PAUSED',
          style: UiText.display(46, spacing: 2),
          color: UiColors.cream,
          strokeWidth: 9,
          drop: 4,
          maxLines: 1,
        ),
      ),
    );
  }
}
