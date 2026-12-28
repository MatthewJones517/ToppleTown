/// Runtime developer arguments, parsed from the command line passed to main().
///
/// The Windows runner forwards everything after the exe name, so the same
/// built exe can be re-run with different arguments without a rebuild:
///
///   topple_town.exe --scenario=perf150 --capture-dir=C:/tmp/cap --capture-at=1,3
///
/// Recognised arguments (all optional, unknown ones are kept in [extra]):
///   --scenario=NAME          free-form; code reads DevArgs.current.scenario
///   --capture-dir=ABS_DIR    where capture PNGs (and by default the log) go
///   --capture-at=1.0,2.5     seconds after CaptureHarness.markSceneReady();
///                            ':' also separates (--capture-at=1.0:2.5)
///   --exit-after-capture     quit once the last scheduled capture is written
///   --log-file=ABS_PATH      mirror print/debugPrint and errors to this file
///                            (defaults to CAPTURE_DIR/app.log when capturing)
///   --log-fps                print one frame-timing line per second
///   --time-scale=X           simulation speed multiplier (1 = real time)
///   --frame-stats            record every frame's timings and, when the run
///                            ends, write CAPTURE_DIR/frames.csv and a
///                            "[frames]" summary (lib/dev/frame_stats.dart)
///   --no-png                 scripted scenarios skip their PNG captures,
///                            which stall the frame they are taken on; use it
///                            with --frame-stats
class DevArgs {
  const DevArgs({
    this.scenario = '',
    this.captureDir,
    this.captureAt = const [],
    this.exitAfterCapture = false,
    this.logFile,
    this.logFps = false,
    this.timeScale = 1.0,
    this.frameStats = false,
    this.noPng = false,
    this.extra = const [],
  });

  /// The arguments of the running app. Set once, by runWithDevHarness
  /// (lib/dev/capture.dart), before the app starts.
  static DevArgs current = const DevArgs();

  final String scenario;
  final String? captureDir;

  /// In seconds, earliest first.
  final List<double> captureAt;
  final bool exitAfterCapture;
  final String? logFile;
  final bool logFps;
  final double timeScale;
  final bool frameStats;
  final bool noPng;

  /// Arguments this parser did not recognise, in order.
  final List<String> extra;

  /// True when frames are to be written at the --capture-at times, which
  /// also takes a --capture-dir to write them to.
  bool get wantsTimedCaptures => captureDir != null && captureAt.isNotEmpty;

  static DevArgs parse(List<String> args) {
    var scenario = '';
    String? captureDir;
    var captureAt = <double>[];
    var exitAfterCapture = false;
    String? logFile;
    var logFps = false;
    var timeScale = 1.0;
    var frameStats = false;
    var noPng = false;
    final extra = <String>[];
    var isReadingCaptureTimes = false;

    for (final arg in args) {
      // `flutter run -a --capture-at=1,2.5` splits its value at the commas,
      // so the later times arrive as bare numbers. Take them back.
      final bareNumber = double.tryParse(arg);
      if (isReadingCaptureTimes && bareNumber != null) {
        captureAt.add(bareNumber);
        continue;
      }
      isReadingCaptureTimes = false;

      final (name, value) = _splitAtEquals(arg);
      switch (name) {
        case '--scenario':
          scenario = value;
        case '--capture-dir':
          captureDir = value;
        case '--capture-at':
          captureAt = _parseCaptureTimes(value);
          isReadingCaptureTimes = true;
        case '--exit-after-capture':
          exitAfterCapture = true;
        case '--log-file':
          logFile = value;
        case '--log-fps':
          logFps = true;
        case '--time-scale':
          timeScale = double.tryParse(value) ?? 1.0;
        case '--frame-stats':
          frameStats = true;
        case '--no-png':
          noPng = true;
        default:
          extra.add(arg);
      }
    }

    captureAt.sort();
    if (logFile == null && captureDir != null) {
      logFile = '$captureDir/app.log';
    }
    return DevArgs(
      scenario: scenario,
      captureDir: captureDir,
      captureAt: captureAt,
      exitAfterCapture: exitAfterCapture,
      logFile: logFile,
      logFps: logFps,
      timeScale: timeScale,
      frameStats: frameStats,
      noPng: noPng,
      extra: extra,
    );
  }

  /// Splits `--name=value` into its two halves. An argument with no `=` is
  /// all name, with an empty value.
  static (String name, String value) _splitAtEquals(String arg) {
    final equalsIndex = arg.indexOf('=');
    if (equalsIndex < 0) return (arg, '');
    return (arg.substring(0, equalsIndex), arg.substring(equalsIndex + 1));
  }

  /// Reads `1.0,2.5` or `1.0:2.5` as a list of seconds, leaving out any part
  /// that is not a number.
  static List<double> _parseCaptureTimes(String value) {
    final seconds = <double>[];
    for (final part in value.split(RegExp('[,:]'))) {
      final parsed = double.tryParse(part.trim());
      if (parsed != null) seconds.add(parsed);
    }
    return seconds;
  }
}
