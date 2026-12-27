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

class _Pop {
  _Pop(this.text, this.at);
  final String text;
  final Offset at;
}

class _GameShellState extends State<GameShell> {
  StreamSubscription<GameEvent>? _events;
  final List<_Pop> _pops = [];
  String _lastEvent = '';

  static const TextStyle _style = TextStyle(
    color: Color(0xFFFFFFFF),
    fontSize: 22,
    fontWeight: FontWeight.w700,
    decoration: TextDecoration.none,
    shadows: [Shadow(blurRadius: 4, color: Color(0xE6000000))],
  );

  @override
  void initState() {
    super.initState();
    _events = widget.game.events.listen(_onEvent);
    widget.game.hud.addListener(_onHud);
  }

  /// A fresh level starts with a clean event line.
  void _onHud() {
    if (widget.game.hud.value.phase == GamePhase.intro &&
        _lastEvent.isNotEmpty) {
      setState(() => _lastEvent = '');
    }
  }

  @override
  void dispose() {
    _events?.cancel();
    widget.game.hud.removeListener(_onHud);
    super.dispose();
  }

  void _onEvent(GameEvent event) {
    if (!mounted) return;
    final Offset? at;
    final String text;
    switch (event) {
      case ShotFired(:final shotNumber, :final power):
        at = null;
        text = 'rock $shotNumber fired at ${(power * 100).round()}%';
      case VillagerKnockedOut(
        :final kind,
        :final points,
        :final remaining,
        :final screenPosition,
      ):
        at = screenPosition;
        text = '+$points ${kind.name} ($remaining left)';
      case BlockDestroyed(
        :final material,
        :final points,
        :final screenPosition,
      ):
        at = screenPosition;
        text = '+$points ${material.name}';
    }
    setState(() => _lastEvent = text);
    if (at == null) return;
    final pop = _Pop(text, at);
    setState(() => _pops.add(pop));
    Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _pops.remove(pop));
    });
  }

  Widget _button(String label, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0x99000000),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(label, style: _style.copyWith(fontSize: 16)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    return Stack(
      fit: StackFit.expand,
      children: [
        game.buildView(),
        for (final pop in _pops)
          Positioned(
            left: pop.at.dx - 80,
            top: pop.at.dy - 40,
            width: 160,
            child: IgnorePointer(
              child: Text(
                pop.text,
                textAlign: TextAlign.center,
                style: _style.copyWith(color: const Color(0xFFFFE066)),
              ),
            ),
          ),
        Positioned(
          left: 20,
          top: 14,
          child: IgnorePointer(
            child: ValueListenableBuilder<HudState>(
              valueListenable: game.hud,
              builder: (context, hud, _) => Text(_describe(hud), style: _style),
            ),
          ),
        ),
        Positioned(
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
                    _button(
                      'L${level.index + 1}',
                      () => game.startLevel(level.index),
                    ),
                  _button('Restart', game.restartLevel),
                  _button(
                    hud.paused ? 'Resume' : 'Pause',
                    () => game.setPaused(!hud.paused),
                  ),
                  _button('Menu', game.showMenu),
                ],
              );
            },
          ),
        ),
        Positioned(
          left: 20,
          bottom: 14,
          child: IgnorePointer(
            child: Text(
              'press on a target, pull back, let go; WASD or wheel to nudge, '
              'R restart, Esc pause      $_lastEvent',
              style: _style.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
            ),
          ),
        ),
      ],
    );
  }

  static String _describe(HudState hud) {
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
      lines.add(
        '${result.cleared ? 'CLEARED' : 'FAILED'}   ${'*' * result.stars}'
        '${'-' * (3 - result.stars)}   ${result.score} points',
      );
      for (final line in result.breakdown) {
        lines.add('   ${line.label}: ${line.points}');
      }
    }
    return lines.join('\n');
  }
}
