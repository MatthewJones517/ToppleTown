/// Fullscreen, for the platforms whose window we can switch.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The window the game runs in.
abstract interface class WindowMode {
  /// False where there is no window to switch (or nobody has written the
  /// switch yet); the interface then shows no fullscreen button.
  bool get isSupported;

  /// What the window is, or is on its way to being.
  ValueListenable<bool> get fullscreen;

  void setFullscreen(bool requested);

  /// The real thing on Windows, nothing elsewhere.
  static WindowMode forPlatform() =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
      ? ChannelWindowMode()
      : const NoWindowMode();
}

class NoWindowMode implements WindowMode {
  const NoWindowMode();

  static final ValueNotifier<bool> _alwaysWindowed = ValueNotifier(false);

  @override
  bool get isSupported => false;

  @override
  ValueListenable<bool> get fullscreen => _alwaysWindowed;

  @override
  void setFullscreen(bool requested) {}
}

/// Asks the runner (windows/runner/flutter_window.cpp) over the
/// "topple_town/window" channel.
class ChannelWindowMode implements WindowMode {
  ChannelWindowMode({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('topple_town/window');

  final MethodChannel _channel;
  final ValueNotifier<bool> _fullscreen = ValueNotifier(false);

  @override
  bool get isSupported => true;

  @override
  ValueListenable<bool> get fullscreen => _fullscreen;

  @override
  void setFullscreen(bool requested) {
    if (_fullscreen.value == requested) return;
    // The button changes at once; the window follows within a frame or two.
    _fullscreen.value = requested;
    _channel
        .invokeMethod<bool>('setFullscreen', requested)
        .then((actual) {
          // Unless something newer was asked for meanwhile, believe the
          // window.
          if (actual != null && _fullscreen.value == requested) {
            _fullscreen.value = actual;
          }
        })
        .catchError((Object error) {
          debugPrint('Fullscreen could not be changed: $error');
          // Same condition: only undo the request that failed.
          if (_fullscreen.value == requested) _fullscreen.value = !requested;
        });
  }
}
