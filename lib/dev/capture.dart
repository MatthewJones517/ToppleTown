import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'dev_args.dart';
import 'frame_stats.dart';

export 'dev_args.dart';
export 'frame_stats.dart';

/// Runs [body] (which should call runApp) with the dev plumbing installed:
/// print/debugPrint and uncaught errors are mirrored to [DevArgs.logFile], and
/// --log-fps prints frame timings. Call it from main() with the parsed args.
void runWithDevHarness(DevArgs args, void Function() body) {
  DevArgs.current = args;
  final log = _LogFile.open(args.logFile);

  runZonedGuarded(
    () {
      WidgetsFlutterBinding.ensureInitialized();
      _mirrorFlutterErrorsTo(log);
      if (args.logFps) _FpsLogger().start();
      if (args.frameStats) FrameStats.start(_frameStatsOutputDir(args));
      body();
    },
    (error, stack) {
      log?.writeln('[uncaught] $error\n$stack');
      stderr.writeln('[uncaught] $error\n$stack');
    },
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) {
        // Scenario steps and game events tag the frame they happened on.
        if (FrameStats.enabled && !_isTimingReportLine(line)) {
          FrameStats.mark(line);
        }
        log?.writeln(line);
        parent.print(zone, line);
      },
    ),
  );
}

/// Writes the errors Flutter catches itself (in build, layout, paint) to
/// [log] as well, then hands them on to the handler that was there before.
void _mirrorFlutterErrorsTo(_LogFile? log) {
  final previousOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    log?.writeln('[flutter-error] ${details.exceptionAsString()}');
    log?.writeln(details.stack?.toString() ?? '');
    previousOnError?.call(details);
  };
}

/// Where frames.csv goes: with the captures, or else next to the log file.
/// Null when neither was asked for; the summary is then only printed.
String? _frameStatsOutputDir(DevArgs args) {
  final captureDir = args.captureDir;
  if (captureDir != null) return captureDir;
  final logFile = args.logFile;
  if (logFile == null) return null;
  return File(logFile).parent.path;
}

/// True for the lines the frame timing tools print themselves, which say
/// nothing about what happened on a frame.
bool _isTimingReportLine(String line) =>
    line.startsWith('[fps]') || line.startsWith('[frames]');

/// Wraps the whole app and writes PNGs of the complete frame (the 3D view and
/// every Flutter widget drawn over it) at the times given by --capture-at.
///
/// The clock for --capture-at starts when the scene calls
/// [CaptureHarness.markSceneReady]. Without --capture-dir this widget only
/// adds a RepaintBoundary.
class CaptureHarness extends StatefulWidget {
  const CaptureHarness({super.key, required this.args, required this.child});

  final DevArgs args;
  final Widget child;

  static _CaptureHarnessState? _active;

  /// Starts the --capture-at clock. Call once, when the first real frame of
  /// the scene is about to be shown. Safe to call when not capturing.
  static void markSceneReady() => _active?._markSceneReady();

  /// Captures the current frame to CAPTURE_DIR/NAME.png right now. Returns the
  /// written file, or null when no --capture-dir was given. For scripted
  /// scenarios that know better than a timer when something is worth a look.
  static Future<File?> captureNow(String name) async => _active?._capture(name);

  @override
  State<CaptureHarness> createState() => _CaptureHarnessState();
}

class _CaptureHarnessState extends State<CaptureHarness> {
  final GlobalKey _boundaryKey = GlobalKey();
  final List<Timer> _timers = [];
  bool _hasClockStarted = false;
  int _timedCapturesRemaining = 0;

  @override
  void initState() {
    super.initState();
    CaptureHarness._active = this;
  }

  @override
  void dispose() {
    for (final timer in _timers) {
      timer.cancel();
    }
    if (identical(CaptureHarness._active, this)) CaptureHarness._active = null;
    super.dispose();
  }

  void _markSceneReady() {
    if (_hasClockStarted || !widget.args.wantsTimedCaptures) return;
    _hasClockStarted = true;
    final times = widget.args.captureAt;
    _timedCapturesRemaining = times.length;
    debugPrint('[capture] scene ready, capturing at $times s');
    for (var i = 0; i < times.length; i++) {
      final seconds = times[i];
      final name = _timedCaptureName(i, seconds);
      final delay = Duration(microseconds: (seconds * 1e6).round());
      _timers.add(Timer(delay, () => _captureTimedFrame(name)));
    }
  }

  /// The file name (without .png) of a --capture-at frame: its place in the
  /// list, then its time, as in frame_00_1.50s.
  static String _timedCaptureName(int index, double seconds) {
    final paddedIndex = index.toString().padLeft(2, '0');
    return 'frame_${paddedIndex}_${seconds.toStringAsFixed(2)}s';
  }

  /// Writes one --capture-at frame and, with --exit-after-capture, quits
  /// the app when it was the last of them.
  Future<void> _captureTimedFrame(String name) async {
    await _capture(name);
    _timedCapturesRemaining--;
    if (_timedCapturesRemaining == 0 && widget.args.exitAfterCapture) {
      debugPrint('[capture] done, exiting');
      await FrameStats.finish();
      await stdout.flush();
      exit(0);
    }
  }

  Future<File?> _capture(String name) async {
    final captureDir = widget.args.captureDir;
    if (captureDir == null) return null;
    final pixelRatio = View.of(context).devicePixelRatio;
    try {
      // Let the frame in progress finish so the boundary's layer is current.
      await SchedulerBinding.instance.endOfFrame;
      final boundary =
          _boundaryKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) {
        debugPrint('[capture] FAILED $name: no repaint boundary');
        return null;
      }
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      final pngBytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final width = image.width;
      final height = image.height;
      image.dispose();
      if (pngBytes == null) {
        debugPrint('[capture] FAILED $name: PNG encode returned null');
        return null;
      }
      final file = File('$captureDir/$name.png');
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(pngBytes.buffer.asUint8List(), flush: true);
      debugPrint('[capture] wrote ${file.path} (${width}x$height)');
      return file;
    } catch (error, stack) {
      debugPrint('[capture] FAILED $name: $error\n$stack');
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(key: _boundaryKey, child: widget.child);
  }
}

/// Appends lines to a file synchronously, so the log survives exit() and
/// crashes. Null when no path was requested or the file cannot be opened.
class _LogFile {
  _LogFile._(this._file);

  final RandomAccessFile _file;

  static _LogFile? open(String? path) {
    if (path == null || path.isEmpty) return null;
    try {
      final file = File(path);
      file.parent.createSync(recursive: true);
      return _LogFile._(file.openSync(mode: FileMode.write));
    } catch (error) {
      stderr.writeln('[dev] cannot open log file $path: $error');
      return null;
    }
  }

  void writeln(String line) {
    try {
      _file.writeStringSync('$line\n');
      _file.flushSync();
    } catch (_) {
      // Logging must never take the app down.
    }
  }
}

/// Prints one line per second with the frame rate and the average build
/// (UI thread) and raster times, from Flutter's own FrameTiming reports.
class _FpsLogger {
  static const int _reportIntervalMicros = 1000000;

  final List<FrameTiming> _timingsSinceReport = [];
  final Stopwatch _sinceReport = Stopwatch();

  void start() {
    _sinceReport.start();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    _timingsSinceReport.addAll(timings);
    final elapsedMicros = _sinceReport.elapsedMicroseconds;
    if (elapsedMicros < _reportIntervalMicros || _timingsSinceReport.isEmpty) {
      return;
    }
    var buildMicros = 0;
    var rasterMicros = 0;
    var worstFrameMicros = 0;
    for (final timing in _timingsSinceReport) {
      buildMicros += timing.buildDuration.inMicroseconds;
      rasterMicros += timing.rasterDuration.inMicroseconds;
      final frameMicros = timing.totalSpan.inMicroseconds;
      if (frameMicros > worstFrameMicros) worstFrameMicros = frameMicros;
    }
    final frameCount = _timingsSinceReport.length;
    final fps = frameCount * 1e6 / elapsedMicros;
    debugPrint(
      '[fps] ${fps.toStringAsFixed(1)} fps over $frameCount frames, '
      'build ${_averageMs(buildMicros, frameCount)} ms, '
      'raster ${_averageMs(rasterMicros, frameCount)} ms, '
      'worst frame ${(worstFrameMicros / 1000).toStringAsFixed(1)} ms'
      '${kDebugMode ? ' (debug build)' : ''}',
    );
    _timingsSinceReport.clear();
    _sinceReport
      ..reset()
      ..start();
  }

  static String _averageMs(int totalMicros, int frameCount) =>
      (totalMicros / frameCount / 1000).toStringAsFixed(2);
}
