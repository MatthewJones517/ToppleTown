import 'package:flutter/widgets.dart';

/// Stable handles for tests and tooling.
abstract final class UiKeys {
  static const Key loading = ValueKey('ui.loading');
  static const Key mainMenu = ValueKey('ui.mainMenu');
  static const Key levelSelect = ValueKey('ui.levelSelect');
  static const Key hud = ValueKey('ui.hud');
  static const Key pause = ValueKey('ui.pause');
  static const Key results = ValueKey('ui.results');

  static const Key loadingQuit = ValueKey('ui.loading.quit');

  static const Key playButton = ValueKey('ui.menu.play');
  static const Key muteButton = ValueKey('ui.menu.mute');
  static const Key fullscreenButton = ValueKey('ui.menu.fullscreen');
  static const Key levelsBack = ValueKey('ui.levels.back');
  static Key levelCard(int index) => ValueKey('ui.levels.card.$index');

  static const Key hudPause = ValueKey('ui.hud.pause');
  static const Key hudRestart = ValueKey('ui.hud.restart');
  static const Key hudScore = ValueKey('ui.hud.score');
  static const Key hudRocks = ValueKey('ui.hud.rocks');
  static const Key hudGoal = ValueKey('ui.hud.goal');
  static const Key hudPlaque = ValueKey('ui.hud.plaque');
  static const Key powerMeter = ValueKey('ui.hud.power');
  static const Key hint = ValueKey('ui.hud.hint');
  static const Key lastRockBanner = ValueKey('ui.hud.lastRock');
  static const Key introCard = ValueKey('ui.hud.intro');
  static const Key scorePopup = ValueKey('ui.hud.popup');

  static const Key pauseResume = ValueKey('ui.pause.resume');
  static const Key pauseRestart = ValueKey('ui.pause.restart');
  static const Key pauseMenu = ValueKey('ui.pause.menu');
  static const Key pauseFullscreen = ValueKey('ui.pause.fullscreen');

  static const Key resultsNext = ValueKey('ui.results.next');
  static const Key resultsRetry = ValueKey('ui.results.retry');
  static const Key resultsMenu = ValueKey('ui.results.menu');
  static const Key resultsTotal = ValueKey('ui.results.total');
  static const Key resultsNewBest = ValueKey('ui.results.newBest');
  static const Key resultsFinale = ValueKey('ui.results.finale');
  static Key resultsStar(int index) => ValueKey('ui.results.star.$index');
}
