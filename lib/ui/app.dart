/// The interface of the game: everything drawn above the 3D view.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../game/contract/audio.dart';
import '../game/contract/hud.dart';
import 'progress.dart';
import 'screens/game_hud.dart';
import 'screens/level_select.dart';
import 'screens/loading_screen.dart';
import 'screens/main_menu.dart';
import 'screens/pause_overlay.dart';
import 'screens/results_screen.dart';
import 'sounds.dart';
import 'theme.dart';
import 'widgets/safe_set_state.dart';
import 'window_mode.dart';

export 'progress.dart';
export 'sounds.dart' show MuteGate;
export 'theme.dart' show kGameTitle;
export 'window_mode.dart';

/// Root widget. Shows the game's 3D view full-screen and layers menus, the
/// HUD and results over it according to the game's phase.
class SlingshotApp extends StatelessWidget {
  const SlingshotApp({
    super.key,
    required this.controller,
    this.audio = const SilentAudio(),
    this.progress,
    this.onMutedChanged,
    this.windowMode = const NoWindowMode(),
    this.resultsDelay = const Duration(milliseconds: 1000),
  });

  final GameController controller;

  /// Used for interface sounds. Pass a [MuteGate] (shared with the game)
  /// and the mute button silences everything; with any other audio the
  /// button silences interface sounds only and reports through
  /// [onMutedChanged].
  final GameAudio audio;

  /// Where bests are kept. Defaults to memory only.
  final ProgressStore? progress;

  /// Called when the player flips the mute button, and once at start-up if
  /// a saved preference says muted.
  final ValueChanged<bool>? onMutedChanged;

  /// Switches fullscreen. The default cannot, and the interface then has
  /// no fullscreen button; pass [WindowMode.forPlatform] in the real app.
  final WindowMode windowMode;

  /// How long the finished scene stays in view before results cover it.
  final Duration resultsDelay;

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      title: kGameTitle,
      color: UiColors.sky,
      debugShowCheckedModeBanner: false,
      textStyle: UiText.body(18, color: UiColors.ink),
      builder: (context, _) => GameShell(
        controller: controller,
        audio: audio,
        progress: progress,
        onMutedChanged: onMutedChanged,
        windowMode: windowMode,
        resultsDelay: resultsDelay,
      ),
    );
  }
}

/// [SlingshotApp] without the app wrapper, for embedding in an existing
/// widget tree that already provides Directionality and MediaQuery.
class GameShell extends StatefulWidget {
  const GameShell({
    super.key,
    required this.controller,
    this.audio = const SilentAudio(),
    this.progress,
    this.onMutedChanged,
    this.windowMode = const NoWindowMode(),
    this.resultsDelay = const Duration(milliseconds: 1000),
  });

  final GameController controller;
  final GameAudio audio;
  final ProgressStore? progress;
  final ValueChanged<bool>? onMutedChanged;
  final WindowMode windowMode;
  final Duration resultsDelay;

  @override
  State<GameShell> createState() => _GameShellState();
}

bool _isPlay(GamePhase p) =>
    p == GamePhase.intro ||
    p == GamePhase.aiming ||
    p == GamePhase.flying ||
    p == GamePhase.settling;

bool _isOver(GamePhase p) => p == GamePhase.won || p == GamePhase.lost;

class _GameShellState extends State<GameShell> with SafeSetState {
  late Widget _view;
  late ProgressStore _progress;
  ProgressStore? _ownProgress;
  late ValueNotifier<bool> _muted;
  ValueNotifier<bool>? _ownMuted;
  late UiSounds _sounds;

  late GamePhase _phase;
  bool _paused = false;

  /// In the menu phase: false is the title, true is level select.
  bool _pickingLevel = false;

  Timer? _resultsTimer;
  bool _resultsVisible = false;
  LevelResult? _result;
  bool _newBest = false;

  GameController get _game => widget.controller;

  @override
  void initState() {
    super.initState();
    _view = _game.buildView();
    _attachProgress();
    _attachAudio();
    final s = _game.hud.value;
    _phase = s.phase;
    _paused = s.paused;
    _game.hud.addListener(_onHud);
    HardwareKeyboard.instance.addHandler(_onKey);
    if (_isOver(_phase)) _enterOver(s);
    if (_progress.fullscreen) {
      // After the first frame, so the window exists and is on its monitor.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _followSavedWindow();
      });
    }
  }

  @override
  void didUpdateWidget(GameShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.hud.removeListener(_onHud);
      _view = _game.buildView();
      _game.hud.addListener(_onHud);
      _onHud();
    }
    if (oldWidget.progress != widget.progress) {
      _detachProgress();
      _attachProgress();
    }
    if (oldWidget.audio != widget.audio) {
      _detachAudio();
      _attachAudio();
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _game.hud.removeListener(_onHud);
    _resultsTimer?.cancel();
    _detachProgress();
    _detachAudio();
    super.dispose();
  }

  // -------------------------------------------------------------------
  // Progress and sound.

  void _attachProgress() {
    _progress = widget.progress ?? (_ownProgress = MemoryProgressStore());
    _progress.addListener(_onProgress);
  }

  void _detachProgress() {
    _progress.removeListener(_onProgress);
    (_ownProgress as MemoryProgressStore?)?.dispose();
    _ownProgress = null;
  }

  void _attachAudio() {
    final audio = widget.audio;
    _muted = audio is MuteGate
        ? audio.muted
        : (_ownMuted = ValueNotifier(false));
    _sounds = UiSounds(audio, _muted);
    if (_progress.muted && !_muted.value) {
      // After the frame, so the callback is free to rebuild its owner.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _progress.muted && !_muted.value) _applyMuted(true);
      });
    }
  }

  void _detachAudio() {
    _ownMuted?.dispose();
    _ownMuted = null;
  }

  /// A saved "muted" may arrive after start-up, when a persistent store
  /// finishes loading.
  void _onProgress() {
    if (_progress.muted != _muted.value) _applyMuted(_progress.muted);
    _followSavedWindow();
  }

  /// Every change of the window goes through [_setFullscreen], which saves
  /// it, so the two only differ when a saved choice has just been loaded.
  void _followSavedWindow() {
    final window = widget.windowMode;
    if (window.supported && _progress.fullscreen != window.fullscreen.value) {
      window.setFullscreen(_progress.fullscreen);
    }
  }

  void _setFullscreen(bool value) {
    final window = widget.windowMode;
    if (!window.supported) return;
    window.setFullscreen(value);
    _progress.fullscreen = value;
  }

  void _toggleFullscreen() =>
      _setFullscreen(!widget.windowMode.fullscreen.value);

  void _applyMuted(bool value) {
    _muted.value = value;
    if (_progress.muted != value) _progress.muted = value;
    widget.onMutedChanged?.call(value);
  }

  /// Null where the window cannot be switched: no button is shown.
  ValueListenable<bool>? get _fullscreenForButtons =>
      widget.windowMode.supported ? widget.windowMode.fullscreen : null;

  void _toggleMute() {
    final next = !_muted.value;
    _applyMuted(next);
    // Heard only when switching sound back on.
    _sounds.click();
  }

  // -------------------------------------------------------------------
  // Following the game.

  void _onHud() {
    final s = _game.hud.value;
    final phaseChanged = s.phase != _phase;
    final pauseChanged = s.paused != _paused;
    final newResult =
        _isOver(s.phase) && s.result != null && !identical(s.result, _result);
    if (!phaseChanged && !pauseChanged && !newResult) return;
    safeSetState(() {
      final old = _phase;
      _phase = s.phase;
      _paused = s.paused;
      if (phaseChanged || newResult) {
        if (_isOver(s.phase)) {
          _enterOver(s);
        } else {
          _resultsTimer?.cancel();
          _resultsTimer = null;
          _resultsVisible = false;
          _result = null;
        }
      }
      if (phaseChanged && s.phase == GamePhase.menu) {
        // Back from a level: land on level select. Fresh from loading:
        // the title.
        _pickingLevel = _isPlay(old) || _isOver(old);
      }
    });
  }

  void _enterOver(HudState s) {
    final result = s.result;
    if (result != null && !identical(result, _result)) {
      _result = result;
      _newBest = _record(result);
    }
    if (_resultsVisible || _resultsTimer != null) return;
    _resultsTimer = Timer(widget.resultsDelay, () {
      _resultsTimer = null;
      if (!mounted || !_isOver(_phase)) return;
      setState(() => _resultsVisible = true);
    });
  }

  /// Saves the attempt and says whether it beat an earlier best.
  bool _record(LevelResult result) {
    final levels = _game.levels;
    if (result.levelIndex < 0 || result.levelIndex >= levels.length) {
      return false;
    }
    return _progress.record(
      levels[result.levelIndex].id,
      score: result.score,
      stars: result.stars,
      cleared: result.cleared,
    );
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final key = event.logicalKey;
    // F11 or Alt+Enter, as in most games on a desktop.
    if (widget.windowMode.supported &&
        (key == LogicalKeyboardKey.f11 ||
            (key == LogicalKeyboardKey.enter &&
                HardwareKeyboard.instance.isAltPressed))) {
      _toggleFullscreen();
      return true;
    }
    if (key != LogicalKeyboardKey.escape) return false;
    if (_isPlay(_phase) && _phase != GamePhase.intro) {
      _game.setPaused(!_paused);
      return true;
    }
    if (_phase == GamePhase.menu && _pickingLevel) {
      setState(() => _pickingLevel = false);
      return true;
    }
    return false;
  }

  // -------------------------------------------------------------------
  // Commands.

  void _start(int index) {
    final levels = _game.levels;
    if (index < 0 || index >= levels.length) return;
    if (!isLevelUnlocked(levels, _progress, index)) return;
    _game.startLevel(index);
  }

  void _resume() => _game.setPaused(false);

  void _restart() {
    if (_paused) _game.setPaused(false);
    _game.restartLevel();
  }

  void _menu() {
    if (_paused) _game.setPaused(false);
    _game.showMenu();
  }

  // -------------------------------------------------------------------
  // Building.

  (int, int) _starTotals() {
    var earned = 0;
    for (final level in _game.levels) {
      earned += _progress.progressFor(level.id).bestStars;
    }
    return (earned, _game.levels.length * 3);
  }

  Widget _modal() {
    switch (_phase) {
      case GamePhase.loading:
        return LoadingScreen(hud: _game.hud);
      case GamePhase.menu:
        if (_pickingLevel) {
          return LevelSelect(
            levels: _game.levels,
            progress: _progress,
            onSelect: _start,
            onBack: () => setState(() => _pickingLevel = false),
          );
        }
        return ListenableBuilder(
          key: const ValueKey('menu'),
          listenable: _progress,
          builder: (context, _) {
            final (earned, possible) = _starTotals();
            return MainMenu(
              onPlay: () => setState(() => _pickingLevel = true),
              muted: _muted,
              onToggleMute: _toggleMute,
              fullscreen: _fullscreenForButtons,
              onToggleFullscreen: _toggleFullscreen,
              starsEarned: earned,
              starsPossible: possible,
            );
          },
        );
      case GamePhase.won || GamePhase.lost:
        final result = _result;
        if (!_resultsVisible || result == null) return const SizedBox.shrink();
        final levels = _game.levels;
        final hasNext = result.cleared && result.levelIndex + 1 < levels.length;
        final (earned, possible) = _starTotals();
        final s = _game.hud.value;
        return ResultsScreen(
          // A fresh result (retry, then win again) restarts the show.
          key: ObjectKey(result),
          result: result,
          levelName: result.levelIndex >= 0 && result.levelIndex < levels.length
              ? levels[result.levelIndex].name
              : s.levelName,
          newBest: _newBest,
          isLastLevel:
              levels.isNotEmpty && result.levelIndex == levels.length - 1,
          starsEarned: earned,
          starsPossible: possible,
          onNext: hasNext ? () => _start(result.levelIndex + 1) : null,
          onRetry: _restart,
          onMenu: _menu,
        );
      case GamePhase.intro ||
          GamePhase.aiming ||
          GamePhase.flying ||
          GamePhase.settling:
        return const SizedBox.shrink();
    }
  }

  /// Stacks a screen with the ones fading out beneath it. A screen on its
  /// way out takes no pointer events: it must not swallow the first drag
  /// after Resume, nor accept a second tap on a button just pressed.
  static Widget _layoutSwitcher(Widget? current, List<Widget> previous) {
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final old in previous)
          IgnorePointer(key: ValueKey(old.key), child: old),
        if (current != null)
          IgnorePointer(
            key: ValueKey(current.key),
            ignoring: false,
            child: current,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final inLevel = _isPlay(_phase) || _isOver(_phase);
    final showPause = _paused && _isPlay(_phase);
    final hudVisible = inLevel && !_resultsVisible;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: RepaintBoundary(child: _view)),
        Positioned.fill(
          child: ScaledUi(
            child: UiSoundScope(
              sounds: _sounds,
              child: DefaultTextStyle(
                style: UiText.body(18, color: UiColors.ink),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (inLevel)
                      IgnorePointer(
                        ignoring: !hudVisible,
                        child: AnimatedOpacity(
                          opacity: hudVisible ? 1 : 0,
                          duration: const Duration(milliseconds: 250),
                          child: GameHud(
                            controller: _game,
                            buttonsEnabled: _isPlay(_phase) && !_paused,
                          ),
                        ),
                      ),
                    if (inLevel)
                      ScorePopups(
                        key: const ValueKey('popups'),
                        events: _game.events,
                      ),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      layoutBuilder: _layoutSwitcher,
                      child: showPause
                          ? PauseOverlay(
                              levelName: _game.hud.value.levelName,
                              onResume: _resume,
                              onRestart: _restart,
                              onMenu: _menu,
                              muted: _muted,
                              onToggleMute: _toggleMute,
                              fullscreen: _fullscreenForButtons,
                              onToggleFullscreen: _toggleFullscreen,
                            )
                          : const SizedBox.shrink(),
                    ),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 280),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      layoutBuilder: _layoutSwitcher,
                      child: _modal(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
