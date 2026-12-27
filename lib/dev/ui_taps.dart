/// Scripted taps on interface widgets, for measuring what a button costs.
///
///   --tap=ui.menu.mute@3:ui.menu.mute@5.5
///
/// Each entry is the string of a widget's ValueKey (see lib/ui/keys.dart)
/// and the time in seconds, counted from the moment the game has loaded, at
/// which the middle of that widget is pressed and let go with real pointer
/// events. With --frame-stats the frame of each press is marked "tap:KEY".
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import 'frame_stats.dart';

abstract final class UiTaps {
  static const _prefix = '--tap=';

  /// Starts the clock for every --tap entry in [arguments].
  static void schedule(List<String> arguments) {
    var pointer = 90;
    for (final argument in arguments) {
      if (!argument.startsWith(_prefix)) continue;
      for (final entry in argument.substring(_prefix.length).split(':')) {
        final at = entry.lastIndexOf('@');
        final seconds = at < 0 ? null : double.tryParse(entry.substring(at + 1));
        if (seconds == null) {
          debugPrint('[tap] cannot read "$entry"');
          continue;
        }
        final key = entry.substring(0, at);
        final id = pointer++;
        Timer(
          Duration(milliseconds: (seconds * 1000).round()),
          () => _tap(key, id),
        );
      }
    }
  }

  static void _tap(String key, int pointer) {
    final box = _find(key);
    if (box == null) {
      debugPrint('[tap] no widget with key $key on screen');
      return;
    }
    final position = box.localToGlobal(box.size.center(Offset.zero));
    debugPrint('[tap] $key at $position');
    FrameStats.mark('tap:$key');
    GestureBinding.instance.handlePointerEvent(
      PointerDownEvent(pointer: pointer, position: position),
    );
    Timer(const Duration(milliseconds: 70), () {
      FrameStats.mark('release:$key');
      GestureBinding.instance.handlePointerEvent(
        PointerUpEvent(pointer: pointer, position: position),
      );
    });
  }

  static RenderBox? _find(String key) {
    RenderBox? found;
    void visit(Element element) {
      if (found != null) return;
      final widgetKey = element.widget.key;
      if (widgetKey is ValueKey<String> && widgetKey.value == key) {
        final object = element.renderObject;
        if (object is RenderBox && object.attached && object.hasSize) {
          found = object;
          return;
        }
      }
      element.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(visit);
    return found;
  }
}
