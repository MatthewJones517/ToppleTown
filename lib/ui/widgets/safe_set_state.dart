import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// The game may publish HUD state from anywhere in its frame, including
/// while Flutter is building or painting. Rebuilding straight away there
/// is an error, so in that case wait for the frame to finish.
mixin SafeSetState<T extends StatefulWidget> on State<T> {
  void safeSetState(VoidCallback change) {
    if (!mounted) return;
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      change();
      binding.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      binding.scheduleFrame();
    } else {
      setState(change);
    }
  }
}
