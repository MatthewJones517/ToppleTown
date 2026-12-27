/// Fullscreen, for the platforms whose window we can switch.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The window the game runs in.
abstract interface class WindowMode {
  /// False where there is no window to switch (or nobody has written the
  /// switch yet); the interface then shows no fullscreen button.
  bool get supported;

  /// What the window is, or is on its way to being.
  ValueListenable<bool> get fullscreen;

  void setFullscreen(bool value);

  /// The real thing on Windows, nothing elsewhere.
  static WindowMode forPlatform() =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
      ? ChannelWindowMode()
      : const NoWindowMode();
}

class NoWindowMode implements WindowMode {
  const NoWindowMode();

  static final ValueNotifier<bool> _never = ValueNotifier(false);

  @override
  bool get supported => false;

  @override
  ValueListenable<bool> get fullscreen => _never;

  @override
  void setFullscreen(bool value) {}
}

/// Asks the runner (windows/runner/flutter_window.cpp) over the
/// "topple_town/window" channel.
class ChannelWindowMode implements WindowMode {
  ChannelWindowMode({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('topple_town/window');

  final MethodChannel _channel;
  final ValueNotifier<bool> _fullscreen = ValueNotifier(false);

  @override
  bool get supported => true;

  @override
  ValueListenable<bool> get fullscreen => _fullscreen;

  @override
  void setFullscreen(bool value) {
    if (_fullscreen.value == value) return;
    // The button changes at once; the window follows within a frame or two.
    _fullscreen.value = value;
    _channel
        .invokeMethod<bool>('setFullscreen', value)
        .then((actual) {
          // Unless something newer was asked for meanwhile, believe the
          // window.
          if (actual != null && _fullscreen.value == value) {
            _fullscreen.value = actual;
          }
        })
        .catchError((Object error) {
          debugPrint('Fullscreen could not be changed: $error');
          if (_fullscreen.value == value) _fullscreen.value = !value;
        });
  }
}
