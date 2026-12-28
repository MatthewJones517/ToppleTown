import 'dart:async';

import 'package:flutter/widgets.dart';

import '../game/contract/hud.dart';

/// A bare-bones overlay for developing the game without the real interface:
/// the phase, rocks, villagers and score as text, the result when there is
/// one, score pops where the game says they happened, and a few plain
/// buttons. It talks to the game only through [GameController], exactly as
/// the real HUD does.
class GameShell extends StatefulWidget {
  const GameShell({super.key, required this.game});

  final GameController game;

  @override
  State<GameShell> createState() => _GameShellState();
}

/// A line of points shown for a moment where they were scored.
class _ScorePop {
  _ScorePop(this.text, this.screenPosition);
  final String text;
  final Offset screenPosition;
}

class _GameShellState extends State<GameShell> {
  static const Duration _popLifetime = Duration(milliseconds: 1400);
  static const double _popWidth = 160;

  /// How far above the scored spot the top of a pop's text sits.
  static const double _popLift = 40;

  static const int _maxStars = 3;

  static const TextStyle _textStyle = TextStyle(
    color: Color(0xFFFFFFFF),
    fontSize: 22,
    fontWeight: FontWeight.w700,
    decoration: TextDecoration.none,
    shadows: [Shadow(blurRadius: 4, color: Color(0xE6000000))],
  );

  StreamSubscription<GameEvent>? _events;
  final List<_ScorePop> _pops = [];
  String _lastEvent = '';

  @override
  void initState() {
    super.initState();
    _events = widget.game.events.listen(_onEvent);
    widget.game.hud.addListener(_onHudChanged);
  }

  /// A fresh level starts with a clean event line.
  void _onHudChanged() {
    if (widget.game.hud.value.phase == GamePhase.intro &&
        _lastEvent.isNotEmpty) {
      setState(() => _lastEvent = '');
    }
  }

  @override
  void dispose() {
    _events?.cancel();
    widget.game.hud.removeListener(_onHudChanged);
    super.dispose();
  }

  void _onEvent(GameEvent event) {
    if (!mounted) return;
    // Null for an event that scored nothing at a place on screen.
    final Offset? popPosition;
    final String text;
    switch (event) {
      case ShotFired(:final shotNumber, :final power):
        popPosition = null;
        text = 'rock $shotNumber fired at ${(power * 100).round()}%';
      case VillagerKnockedOut(
        :final kind,
        :final points,
        :final remaining,
        :final screenPosition,
      ):
        popPosition = screenPosition;
        text = '+$points ${kind.name} ($remaining left)';
      case BlockDestroyed(
        :final material,
        :final points,
        :final screenPosition,
      ):
        popPosition = screenPosition;
        text = '+$points ${material.name}';
    }
    setState(() => _lastEvent = text);
    if (popPosition == null) return;
    final pop = _ScorePop(text, popPosition);
    setState(() => _pops.add(pop));
    Timer(_popLifetime, () {
      if (mounted) setState(() => _pops.remove(pop));
    });
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.game.buildView(),
        for (final pop in _pops) _buildPop(pop),
        _buildStatus(),
        _buildButtons(),
        _buildHelpLine(),
      ],
    );
  }

  /// The pop's text, centred over the spot where the points were scored.
  Widget _buildPop(_ScorePop pop) {
    return Positioned(
      left: pop.screenPosition.dx - _popWidth / 2,
      top: pop.screenPosition.dy - _popLift,
      width: _popWidth,
      child: IgnorePointer(
        child: Text(
          pop.text,
          textAlign: TextAlign.center,
          style: _textStyle.copyWith(color: const Color(0xFFFFE066)),
        ),
      ),
    );
  }

  Widget _buildStatus() {
    return Positioned(
      left: 20,
      top: 14,
      child: IgnorePointer(
        child: ValueListenableBuilder<HudState>(
          valueListenable: widget.game.hud,
          builder: (context, hud, _) =>
              Text(_describeHud(hud), style: _textStyle),
        ),
      ),
    );
  }

  Widget _buildButtons() {
    final game = widget.game;
    return Positioned(
      right: 12,
      top: 14,
      child: ValueListenableBuilder<HudState>(
        valueListenable: game.hud,
        builder: (context, hud, _) {
          if (hud.phase == GamePhase.loading) {
            return const SizedBox.shrink();
          }
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final level in game.levels)
                _buildButton(
                  'L${level.index + 1}',
                  () => game.startLevel(level.index),
                ),
              _buildButton('Restart', game.restartLevel),
              _buildButton(
                hud.paused ? 'Resume' : 'Pause',
                () => game.setPaused(!hud.paused),
              ),
              _buildButton('Menu', game.showMenu),
            ],
          );
        },
      ),
    );
  }

  Widget _buildButton(String label, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0x99000000),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(label, style: _textStyle.copyWith(fontSize: 16)),
    ),
  );

  /// How to play, followed by the latest game event.
  Widget _buildHelpLine() {
    return Positioned(
      left: 20,
      bottom: 14,
      child: IgnorePointer(
        child: Text(
          'press on a target, pull back, let go; WASD or wheel to nudge, '
          'R restart, Esc pause      $_lastEvent',
          style: _textStyle.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
        ),
      ),
    );
  }

  static String _describeHud(HudState hud) {
    if (hud.phase == GamePhase.loading) {
      return 'LOADING ${(hud.loadingProgress * 100).round()}%';
    }
    final lines = <String>[
      '${hud.phase.name.toUpperCase()}${hud.paused ? ' (PAUSED)' : ''}   '
          '${hud.levelIndex + 1}. ${hud.levelName}',
      'rocks ${hud.shotsRemaining}/${hud.shotsAllowed}   '
          'villagers ${hud.villagersRemaining}/${hud.villagersTotal}   '
          'score ${hud.score}'
          '${hud.pull > 0 ? '   pull ${(hud.pull * 100).round()}%' : ''}',
    ];
    final result = hud.result;
    if (result != null) {
      final starsWon = '*' * result.stars;
      final starsMissed = '-' * (_maxStars - result.stars);
      lines.add(
        '${result.cleared ? 'CLEARED' : 'FAILED'}   $starsWon$starsMissed   '
        '${result.score} points',
      );
      for (final line in result.breakdown) {
        lines.add('   ${line.label}: ${line.points}');
      }
    }
    return lines.join('\n');
  }
}
