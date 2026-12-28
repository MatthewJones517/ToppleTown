// Look harness: a separate entry point that shows the stage and a hand-placed
// arrangement of every visual, with fixed cameras, for judging the look from
// captured frames. Build with:
//
//   flutter build windows --debug -t lib/dev/look_main.dart
//
// then run the exe with --scenario=NAME and the capture arguments documented
// in lib/dev/dev_args.dart. Scenarios are listed in look_scene.dart.
import 'package:flutter/widgets.dart';
import 'package:flutter_scene/scene.dart';

import 'capture.dart';
import 'look_scene.dart';

void main(List<String> arguments) {
  final args = DevArgs.parse(arguments);
  runWithDevHarness(args, () => runApp(LookApp(args: args)));
}

class LookApp extends StatelessWidget {
  const LookApp({super.key, required this.args});

  final DevArgs args;

  @override
  Widget build(BuildContext context) {
    return CaptureHarness(
      args: args,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: ColoredBox(
          color: const Color(0xFF101418),
          child: LookView(args: args),
        ),
      ),
    );
  }
}

class LookView extends StatefulWidget {
  const LookView({super.key, required this.args});

  final DevArgs args;

  @override
  State<LookView> createState() => _LookViewState();
}

class _LookViewState extends State<LookView> {
  late final LookScene _look = LookScene(widget.args);
  final ValueNotifier<double> _progress = ValueNotifier(0);
  bool _isReady = false;
  bool _isFirstTick = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _look
        .load(onProgress: (value) => _progress.value = value)
        .then(
          (_) {
            if (mounted) setState(() => _isReady = true);
          },
          onError: (Object error, StackTrace stack) {
            debugPrint('[look] load failed: $error\n$stack');
            if (mounted) setState(() => _error = error);
          },
        );
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed, double dt) {
    if (_isFirstTick) {
      _isFirstTick = false;
      CaptureHarness.markSceneReady();
      _look.onFirstFrame();
    }
    _look.tick(dt);
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Text(
          'Load failed: $_error',
          style: const TextStyle(color: Color(0xFFFFFFFF)),
        ),
      );
    }
    if (!_isReady) {
      return Center(
        child: ValueListenableBuilder<double>(
          valueListenable: _progress,
          builder: (context, value, _) => Text(
            'Loading ${(value * 100).round()}%',
            style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 24),
          ),
        ),
      );
    }
    return SceneView(_look.scene, camera: _look.camera, onTick: _onTick);
  }
}
