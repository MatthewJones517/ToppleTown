import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../game/contract/audio.dart';
import '../keys.dart';
import '../theme.dart';
import '../widgets/chunky.dart';
import '../widgets/glyphs.dart';
import '../widgets/motion.dart';
import '../widgets/outlined_text.dart';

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

  @override
  Widget build(BuildContext context) {
    // The big buttons are as wide as the row of small ones under them.
    final width = fullscreen == null ? 320.0 : 404.0;
    return Scrim(
      key: UiKeys.pause,
      opacity: 0.55,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: PopIn(
              from: 0.6,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.topCenter,
                children: [
                  ChunkyBox(
                    radius: 36,
                    lip: 10,
                    border: 5,
                    padding: const EdgeInsets.fromLTRB(36, 62, 36, 26),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          levelName,
                          style: UiText.body(
                            20,
                            color: UiColors.inkSoft,
                            weight: 600,
                          ),
                        ),
                        const SizedBox(height: 16),
                        ChunkyButton(
                          key: UiKeys.pauseResume,
                          onPressed: onResume,
                          label: 'RESUME',
                          glyph: Glyph.play,
                          tone: Tone.grass,
                          height: 84,
                          minWidth: width,
                        ),
                        const SizedBox(height: 14),
                        ChunkyButton(
                          key: UiKeys.pauseRestart,
                          onPressed: onRestart,
                          label: 'RESTART',
                          glyph: Glyph.restart,
                          tone: Tone.sun,
                          height: 68,
                          minWidth: width,
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ChunkyButton(
                              key: UiKeys.pauseMenu,
                              onPressed: onMenu,
                              label: 'MENU',
                              glyph: Glyph.home,
                              tone: Tone.tomato,
                              height: 68,
                              minWidth: 236,
                              sound: Sfx.uiBack,
                            ),
                            const SizedBox(width: 16),
                            ValueListenableBuilder<bool>(
                              valueListenable: muted,
                              builder: (context, isMuted, _) => ChunkyButton(
                                onPressed: onToggleMute,
                                glyph: isMuted ? Glyph.soundOff : Glyph.soundOn,
                                tone: isMuted ? Tone.stone : Tone.sky,
                                height: 68,
                                semanticLabel: isMuted
                                    ? 'Turn sound on'
                                    : 'Turn sound off',
                              ),
                            ),
                            if (fullscreen != null) ...[
                              const SizedBox(width: 16),
                              ValueListenableBuilder<bool>(
                                valueListenable: fullscreen!,
                                builder: (context, isFullscreen, _) =>
                                    ChunkyButton(
                                      key: UiKeys.pauseFullscreen,
                                      onPressed: onToggleFullscreen,
                                      glyph: isFullscreen
                                          ? Glyph.fullscreenExit
                                          : Glyph.fullscreen,
                                      tone: Tone.sky,
                                      height: 68,
                                      semanticLabel: isFullscreen
                                          ? 'Leave fullscreen'
                                          : 'Go fullscreen',
                                    ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    top: -34,
                    child: Transform.rotate(
                      angle: -0.03,
                      child: ChunkyBox(
                        tone: Tone.wood,
                        grain: true,
                        radius: 22,
                        lip: 8,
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
}
