import 'package:material_ui/material_ui.dart';

import 'dev/capture.dart';
import 'dev/sandbox_scene.dart';

/// Entry point. Command line arguments are the dev arguments documented in
/// lib/dev/dev_args.dart (--scenario, --capture-dir, --capture-at, ...).
void main(List<String> arguments) {
  final args = DevArgs.parse(arguments);
  runWithDevHarness(args, () => runApp(SlingshotApp(args: args)));
}

class SlingshotApp extends StatelessWidget {
  const SlingshotApp({super.key, required this.args});

  final DevArgs args;

  @override
  Widget build(BuildContext context) {
    return CaptureHarness(
      args: args,
      child: MaterialApp(
        title: 'Slingshot',
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(),
        home: Scaffold(body: SandboxView(args: args)),
      ),
    );
  }
}
