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

/// One entry of a --tap argument: which widget to tap, and when.
typedef _ScriptedTap = ({String key, double seconds});

abstract final class UiTaps {
  static const _argumentPrefix = '--tap=';

  /// Every scripted tap is a pointer of its own, numbered upward from here.
  /// Flutter numbers the real ones from 1, so these stay clear of them.
  static const int _firstPointerId = 90;

  /// How long each tap holds the pointer down.
  static const Duration _holdDuration = Duration(milliseconds: 70);

  /// Starts the clock for every --tap entry in [arguments].
  static void schedule(List<String> arguments) {
    var nextPointerId = _firstPointerId;
    for (final entry in _entriesIn(arguments)) {
      final tap = _parseEntry(entry);
      if (tap == null) {
        debugPrint('[tap] cannot read "$entry"');
        continue;
      }
      final pointerId = nextPointerId++;
      Timer(
        Duration(milliseconds: (tap.seconds * 1000).round()),
        () => _tap(tap.key, pointerId),
      );
    }
  }

  /// The KEY@SECONDS entries of every --tap argument, in the order given.
  static List<String> _entriesIn(List<String> arguments) => [
    for (final argument in arguments)
      if (argument.startsWith(_argumentPrefix))
        ...argument.substring(_argumentPrefix.length).split(':'),
  ];

  /// Reads one KEY@SECONDS entry, or returns null if it is not one.
  static _ScriptedTap? _parseEntry(String entry) {
    final atSignIndex = entry.lastIndexOf('@');
    if (atSignIndex < 0) return null;
    final seconds = double.tryParse(entry.substring(atSignIndex + 1));
    if (seconds == null) return null;
    return (key: entry.substring(0, atSignIndex), seconds: seconds);
  }

  /// Presses the middle of the widget with [key] and lets go a moment later.
  static void _tap(String key, int pointerId) {
    final box = _findRenderBox(key);
    if (box == null) {
      debugPrint('[tap] no widget with key $key on screen');
      return;
    }
    final position = box.localToGlobal(box.size.center(Offset.zero));
    debugPrint('[tap] $key at $position');
    FrameStats.mark('tap:$key');
    GestureBinding.instance.handlePointerEvent(
      PointerDownEvent(pointer: pointerId, position: position),
    );
    Timer(_holdDuration, () {
      FrameStats.mark('release:$key');
      GestureBinding.instance.handlePointerEvent(
        PointerUpEvent(pointer: pointerId, position: position),
      );
    });
  }

  /// The first laid-out widget on screen whose key is a ValueKey of [key].
  static RenderBox? _findRenderBox(String key) {
    RenderBox? found;
    void visit(Element element) {
      if (found != null) return;
      final widgetKey = element.widget.key;
      if (widgetKey is ValueKey<String> && widgetKey.value == key) {
        final renderObject = element.renderObject;
        if (renderObject is RenderBox &&
            renderObject.attached &&
            renderObject.hasSize) {
          found = renderObject;
          return;
        }
      }
      element.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(visit);
    return found;
  }
}
