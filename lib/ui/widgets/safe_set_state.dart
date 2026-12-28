import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// The game may publish HUD state from anywhere in its frame, including
/// while Flutter is building or painting. Rebuilding straight away there
/// is an error, so in that case wait for the frame to finish.
mixin SafeSetState<T extends StatefulWidget> on State<T> {
  /// Like setState, but safe to call at any point in a frame.
  void safeSetState(VoidCallback change) {
    if (!mounted) return;
    final binding = SchedulerBinding.instance;
    // The phase in which Flutter builds, lays out and paints.
    final isFrameBeingDrawn =
        binding.schedulerPhase == SchedulerPhase.persistentCallbacks;
    if (!isFrameBeingDrawn) {
      setState(change);
      return;
    }
    // Too late for this frame: take the new value now, and rebuild with it
    // in a frame of its own straight after.
    change();
    binding.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    binding.scheduleFrame();
  }
}
