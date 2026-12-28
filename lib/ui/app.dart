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

/// How long the finished scene stays in view before results cover it.
const Duration _defaultResultsDelay = Duration(milliseconds: 1000);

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
    this.resultsDelay = _defaultResultsDelay,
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
    this.resultsDelay = _defaultResultsDelay,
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

/// A level is under way, whether or not it is paused.
bool _isPlaying(GamePhase phase) =>
    phase == GamePhase.intro ||
    phase == GamePhase.aiming ||
    phase == GamePhase.flying ||
    phase == GamePhase.settling;

/// The level has been decided, one way or the other.
bool _isLevelOver(GamePhase phase) =>
    phase == GamePhase.won || phase == GamePhase.lost;

bool _hasLevelAt(List<LevelInfo> levels, int index) =>
    index >= 0 && index < levels.length;

class _GameShellState extends State<GameShell> with SafeSetState {
  static const Duration _hudFadeDuration = Duration(milliseconds: 250);
  static const Duration _pauseFadeDuration = Duration(milliseconds: 180);
  static const Duration _screenFadeDuration = Duration(milliseconds: 280);

  late Widget _gameView;
  late ProgressStore _progress;

  /// The store made here when the widget was given none. Only this one is
  /// ours to dispose.
  MemoryProgressStore? _ownedProgress;
  late ValueNotifier<bool> _muted;

  /// The mute switch made here when the audio is not a [MuteGate]. Only
  /// this one is ours to dispose.
  ValueNotifier<bool>? _ownedMuted;
  late UiSounds _sounds;

  late GamePhase _phase;
  bool _isPaused = false;

  /// In the menu phase: false is the title, true is level select.
  bool _isPickingLevel = false;

  Timer? _resultsTimer;
  bool _areResultsVisible = false;
  LevelResult? _result;
  bool _isNewBest = false;

  GameController get _game => widget.controller;

  @override
  void initState() {
    super.initState();
    _gameView = _game.buildView();
    _attachProgress();
    _attachAudio();
    final hudState = _game.hud.value;
    _phase = hudState.phase;
    _isPaused = hudState.paused;
    _game.hud.addListener(_onHudChanged);
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    if (_isLevelOver(_phase)) _onLevelOver(hudState);
    if (_progress.fullscreen) {
      // After the first frame, so the window exists and is on its monitor.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applySavedFullscreen();
      });
    }
  }

  @override
  void didUpdateWidget(GameShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.hud.removeListener(_onHudChanged);
      _gameView = _game.buildView();
      _game.hud.addListener(_onHudChanged);
      _onHudChanged();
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
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _game.hud.removeListener(_onHudChanged);
    _resultsTimer?.cancel();
    _detachProgress();
    _detachAudio();
    super.dispose();
  }

  // -------------------------------------------------------------------
  // Progress and sound.

  void _attachProgress() {
    _progress = widget.progress ?? (_ownedProgress = MemoryProgressStore());
    _progress.addListener(_onProgressChanged);
  }

  void _detachProgress() {
    _progress.removeListener(_onProgressChanged);
    _ownedProgress?.dispose();
    _ownedProgress = null;
  }

  void _attachAudio() {
    final audio = widget.audio;
    _muted = audio is MuteGate
        ? audio.muted
        : (_ownedMuted = ValueNotifier(false));
    _sounds = UiSounds(audio, _muted);
    if (_isSavedMuteNotYetApplied) {
      // After the frame, so the callback is free to rebuild its owner.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isSavedMuteNotYetApplied) _setMuted(true);
      });
    }
  }

  void _detachAudio() {
    _ownedMuted?.dispose();
    _ownedMuted = null;
  }

  bool get _isSavedMuteNotYetApplied => _progress.muted && !_muted.value;

  /// A saved "muted" may arrive after start-up, when a persistent store
  /// finishes loading.
  void _onProgressChanged() {
    if (_progress.muted != _muted.value) _setMuted(_progress.muted);
    _applySavedFullscreen();
  }

  /// Every change of the window goes through [_setFullscreen], which saves
  /// it, so the two only differ when a saved choice has just been loaded.
  void _applySavedFullscreen() {
    final window = widget.windowMode;
    if (window.isSupported && _progress.fullscreen != window.fullscreen.value) {
      window.setFullscreen(_progress.fullscreen);
    }
  }

  void _setFullscreen(bool isFullscreen) {
    final window = widget.windowMode;
    if (!window.isSupported) return;
    window.setFullscreen(isFullscreen);
    _progress.fullscreen = isFullscreen;
  }

  void _toggleFullscreen() =>
      _setFullscreen(!widget.windowMode.fullscreen.value);

  void _setMuted(bool isMuted) {
    _muted.value = isMuted;
    if (_progress.muted != isMuted) _progress.muted = isMuted;
    widget.onMutedChanged?.call(isMuted);
  }

  /// Null where the window cannot be switched: no button is shown.
  ValueListenable<bool>? get _fullscreenForButtons =>
      widget.windowMode.isSupported ? widget.windowMode.fullscreen : null;

  void _toggleMute() {
    _setMuted(!_muted.value);
    // Heard only when switching sound back on.
    _sounds.click();
  }

  // -------------------------------------------------------------------
  // Following the game.

  void _onHudChanged() {
    final hudState = _game.hud.value;
    final hasPhaseChanged = hudState.phase != _phase;
    final hasPauseChanged = hudState.paused != _isPaused;
    final hasNewResult =
        _isLevelOver(hudState.phase) &&
        hudState.result != null &&
        !identical(hudState.result, _result);
    if (!hasPhaseChanged && !hasPauseChanged && !hasNewResult) return;
    safeSetState(() {
      final previousPhase = _phase;
      _phase = hudState.phase;
      _isPaused = hudState.paused;
      if (hasPhaseChanged || hasNewResult) {
        if (_isLevelOver(hudState.phase)) {
          _onLevelOver(hudState);
        } else {
          _forgetResult();
        }
      }
      if (hasPhaseChanged && hudState.phase == GamePhase.menu) {
        // Back from a level: land on level select. Fresh from loading:
        // the title.
        _isPickingLevel =
            _isPlaying(previousPhase) || _isLevelOver(previousPhase);
      }
    });
  }

  void _onLevelOver(HudState hudState) {
    final result = hudState.result;
    if (result != null && !identical(result, _result)) {
      _result = result;
      _isNewBest = _recordResult(result);
    }
    _scheduleResultsScreen();
  }

  /// Leaves the finished scene in view for [GameShell.resultsDelay], then
  /// lets the results cover it.
  void _scheduleResultsScreen() {
    final isShownOrScheduled = _areResultsVisible || _resultsTimer != null;
    if (isShownOrScheduled) return;
    _resultsTimer = Timer(widget.resultsDelay, () {
      _resultsTimer = null;
      if (!mounted || !_isLevelOver(_phase)) return;
      setState(() => _areResultsVisible = true);
    });
  }

  void _forgetResult() {
    _resultsTimer?.cancel();
    _resultsTimer = null;
    _areResultsVisible = false;
    _result = null;
  }

  /// Saves the attempt and says whether it beat an earlier best.
  bool _recordResult(LevelResult result) {
    final levels = _game.levels;
    if (!_hasLevelAt(levels, result.levelIndex)) return false;
    return _progress.record(
      levels[result.levelIndex].id,
      score: result.score,
      stars: result.stars,
      cleared: result.cleared,
    );
  }

  /// Returns true when the key was used, so nothing else acts on it.
  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final key = event.logicalKey;
    if (widget.windowMode.isSupported && _isFullscreenShortcut(key)) {
      _toggleFullscreen();
      return true;
    }
    if (key == LogicalKeyboardKey.escape) return _handleEscape();
    return false;
  }

  /// F11 or Alt+Enter, as in most games on a desktop.
  bool _isFullscreenShortcut(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.f11 ||
        (key == LogicalKeyboardKey.enter &&
            HardwareKeyboard.instance.isAltPressed);
  }

  /// Escape pauses or resumes a level, and steps back from level select to
  /// the title. Returns true when it did either.
  bool _handleEscape() {
    final canPause = _isPlaying(_phase) && _phase != GamePhase.intro;
    if (canPause) {
      _game.setPaused(!_isPaused);
      return true;
    }
    if (_phase == GamePhase.menu && _isPickingLevel) {
      setState(() => _isPickingLevel = false);
      return true;
    }
    return false;
  }

  // -------------------------------------------------------------------
  // Commands.

  void _startLevel(int levelIndex) {
    final levels = _game.levels;
    if (!_hasLevelAt(levels, levelIndex)) return;
    if (!isLevelUnlocked(levels, _progress, levelIndex)) return;
    _game.startLevel(levelIndex);
  }

  void _resumeLevel() => _game.setPaused(false);

  void _restartLevel() {
    if (_isPaused) _game.setPaused(false);
    _game.restartLevel();
  }

  void _returnToMenu() {
    if (_isPaused) _game.setPaused(false);
    _game.showMenu();
  }

  // -------------------------------------------------------------------
  // Building.

  /// Stars across all levels: the player's best so far, and the most there
  /// are to win.
  ({int earned, int possible}) _countStars() {
    var earned = 0;
    for (final level in _game.levels) {
      earned += _progress.progressFor(level.id).bestStars;
    }
    return (earned: earned, possible: _game.levels.length * kMaxStarsPerLevel);
  }

  /// The screen that covers the window in the current phase, or nothing
  /// while a level is being played.
  Widget _buildScreenForPhase() {
    switch (_phase) {
      case GamePhase.loading:
        return LoadingScreen(hud: _game.hud);
      case GamePhase.menu:
        return _isPickingLevel ? _buildLevelSelect() : _buildMainMenu();
      case GamePhase.won || GamePhase.lost:
        return _buildResults();
      case GamePhase.intro ||
          GamePhase.aiming ||
          GamePhase.flying ||
          GamePhase.settling:
        return const SizedBox.shrink();
    }
  }

  Widget _buildLevelSelect() {
    return LevelSelect(
      levels: _game.levels,
      progress: _progress,
      onSelect: _startLevel,
      onBack: () => setState(() => _isPickingLevel = false),
    );
  }

  Widget _buildMainMenu() {
    return ListenableBuilder(
      key: const ValueKey('menu'),
      listenable: _progress,
      builder: (context, _) {
        final stars = _countStars();
        return MainMenu(
          onPlay: () => setState(() => _isPickingLevel = true),
          muted: _muted,
          onToggleMute: _toggleMute,
          fullscreen: _fullscreenForButtons,
          onToggleFullscreen: _toggleFullscreen,
          starsEarned: stars.earned,
          starsPossible: stars.possible,
        );
      },
    );
  }

  Widget _buildResults() {
    final result = _result;
    if (!_areResultsVisible || result == null) return const SizedBox.shrink();
    final levels = _game.levels;
    final hasNextLevel =
        result.cleared && result.levelIndex + 1 < levels.length;
    final stars = _countStars();
    final hudState = _game.hud.value;
    return ResultsScreen(
      // A fresh result (retry, then win again) restarts the show.
      key: ObjectKey(result),
      result: result,
      levelName: _hasLevelAt(levels, result.levelIndex)
          ? levels[result.levelIndex].name
          : hudState.levelName,
      isNewBest: _isNewBest,
      isLastLevel: levels.isNotEmpty && result.levelIndex == levels.length - 1,
      starsEarned: stars.earned,
      starsPossible: stars.possible,
      onNext: hasNextLevel ? () => _startLevel(result.levelIndex + 1) : null,
      onRetry: _restartLevel,
      onMenu: _returnToMenu,
    );
  }

  /// The HUD stays in the tree behind the results, faded out and inert.
  Widget _buildHud() {
    final isHudVisible = !_areResultsVisible;
    return IgnorePointer(
      ignoring: !isHudVisible,
      child: AnimatedOpacity(
        opacity: isHudVisible ? 1 : 0,
        duration: _hudFadeDuration,
        child: GameHud(
          controller: _game,
          areButtonsEnabled: _isPlaying(_phase) && !_isPaused,
        ),
      ),
    );
  }

  Widget _buildPauseOverlay() {
    final isPauseShown = _isPaused && _isPlaying(_phase);
    if (!isPauseShown) return const SizedBox.shrink();
    return PauseOverlay(
      levelName: _game.hud.value.levelName,
      onResume: _resumeLevel,
      onRestart: _restartLevel,
      onMenu: _returnToMenu,
      muted: _muted,
      onToggleMute: _toggleMute,
      fullscreen: _fullscreenForButtons,
      onToggleFullscreen: _toggleFullscreen,
    );
  }

  /// Stacks a screen with the ones fading out beneath it. A screen on its
  /// way out takes no pointer events: it must not swallow the first drag
  /// after Resume, nor accept a second tap on a button just pressed.
  static Widget _stackWithOutgoingScreensInert(
    Widget? currentChild,
    List<Widget> previousChildren,
  ) {
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final outgoing in previousChildren)
          IgnorePointer(key: ValueKey(outgoing.key), child: outgoing),
        if (currentChild != null)
          IgnorePointer(
            key: ValueKey(currentChild.key),
            ignoring: false,
            child: currentChild,
          ),
      ],
    );
  }

  /// Everything above the 3D view, bottom to top: the HUD, the floating
  /// score popups, the pause panel, then the screen for the phase.
  Widget _buildInterfaceLayers() {
    final isInLevel = _isPlaying(_phase) || _isLevelOver(_phase);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (isInLevel) _buildHud(),
        if (isInLevel)
          ScorePopups(key: const ValueKey('popups'), events: _game.events),
        AnimatedSwitcher(
          duration: _pauseFadeDuration,
          layoutBuilder: _stackWithOutgoingScreensInert,
          child: _buildPauseOverlay(),
        ),
        AnimatedSwitcher(
          duration: _screenFadeDuration,
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          layoutBuilder: _stackWithOutgoingScreensInert,
          child: _buildScreenForPhase(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: RepaintBoundary(child: _gameView)),
        Positioned.fill(
          child: ScaledUi(
            child: UiSoundScope(
              sounds: _sounds,
              child: DefaultTextStyle(
                style: UiText.body(18, color: UiColors.ink),
                child: _buildInterfaceLayers(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
