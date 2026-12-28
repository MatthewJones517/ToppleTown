import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../game/contract/hud.dart';
import 'safe_set_state.dart';

/// Rebuilds only when the part of [HudState] picked by [select] changes.
///
/// The game publishes a new state every frame while the player is pulling
/// the sling, so nothing in the HUD listens to the whole state; each piece
/// selects the one or two fields it shows. Use a record to select several.
class HudSelector<T> extends StatefulWidget {
  const HudSelector({
    super.key,
    required this.hud,
    required this.select,
    required this.builder,
  });

  final ValueListenable<HudState> hud;
  final T Function(HudState state) select;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<HudSelector<T>> createState() => _HudSelectorState<T>();
}

class _HudSelectorState<T> extends State<HudSelector<T>> with SafeSetState {
  late T _selected = widget.select(widget.hud.value);

  @override
  void initState() {
    super.initState();
    widget.hud.addListener(_rebuildIfSelectionChanged);
  }

  @override
  void didUpdateWidget(HudSelector<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hud != widget.hud) {
      oldWidget.hud.removeListener(_rebuildIfSelectionChanged);
      widget.hud.addListener(_rebuildIfSelectionChanged);
    }
    _selected = widget.select(widget.hud.value);
  }

  @override
  void dispose() {
    widget.hud.removeListener(_rebuildIfSelectionChanged);
    super.dispose();
  }

  void _rebuildIfSelectionChanged() {
    final nowSelected = widget.select(widget.hud.value);
    if (nowSelected == _selected) return;
    safeSetState(() => _selected = nowSelected);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _selected);
}
