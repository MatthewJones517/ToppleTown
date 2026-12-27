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
      final previousOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        log?.writeln('[flutter-error] ${details.exceptionAsString()}');
        log?.writeln(details.stack?.toString() ?? '');
        previousOnError?.call(details);
      };
      if (args.logFps) _FpsLogger().start();
      if (args.frameStats) {
        FrameStats.start(
          args.captureDir ??
              (args.logFile == null ? null : File(args.logFile!).parent.path),
        );
      }
      body();
    },
    (error, stack) {
      log?.writeln('[uncaught] $error\n$stack');
      stderr.writeln('[uncaught] $error\n$stack');
    },
    zoneSpecification: ZoneSpecification(
      print: (self, parent, zone, line) {
        // Scenario steps and game events tag the frame they happened on.
        if (FrameStats.enabled &&
            !line.startsWith('[fps]') &&
            !line.startsWith('[frames]')) {
          FrameStats.mark(line);
        }
        log?.writeln(line);
        parent.print(zone, line);
      },
    ),
  );
}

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
  static Future<File?> captureNow(String name) async =>
      _active?._capture(name);

  @override
  State<CaptureHarness> createState() => _CaptureHarnessState();
}

class _CaptureHarnessState extends State<CaptureHarness> {
  final GlobalKey _boundaryKey = GlobalKey();
  final List<Timer> _timers = [];
  bool _started = false;
  int _remaining = 0;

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
    if (_started || !widget.args.wantsCapture) return;
    _started = true;
    final times = widget.args.captureAt;
    _remaining = times.length;
    debugPrint('[capture] scene ready, capturing at $times s');
    for (var i = 0; i < times.length; i++) {
      final seconds = times[i];
      final name =
          'frame_${i.toString().padLeft(2, '0')}_${seconds.toStringAsFixed(2)}s';
      _timers.add(
        Timer(Duration(microseconds: (seconds * 1e6).round()), () async {
          await _capture(name);
          _remaining--;
          if (_remaining == 0 && widget.args.exitAfterCapture) {
            debugPrint('[capture] done, exiting');
            await FrameStats.finish();
            await stdout.flush();
            exit(0);
          }
        }),
      );
    }
  }

  Future<File?> _capture(String name) async {
    final dir = widget.args.captureDir;
    if (dir == null) return null;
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
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final width = image.width;
      final height = image.height;
      image.dispose();
      if (bytes == null) {
        debugPrint('[capture] FAILED $name: PNG encode returned null');
        return null;
      }
      final file = File('$dir/$name.png');
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(bytes.buffer.asUint8List(), flush: true);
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
  _LogFile._(this._sink);

  final RandomAccessFile _sink;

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
      _sink.writeStringSync('$line\n');
      _sink.flushSync();
    } catch (_) {
      // Logging must never take the app down.
    }
  }
}

/// Prints one line per second with the frame rate and the average build
/// (UI thread) and raster times, from Flutter's own FrameTiming reports.
class _FpsLogger {
  final List<FrameTiming> _window = [];
  final Stopwatch _clock = Stopwatch();

  void start() {
    _clock.start();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    _window.addAll(timings);
    final elapsed = _clock.elapsedMicroseconds;
    if (elapsed < 1000000 || _window.isEmpty) return;
    var build = 0;
    var raster = 0;
    var worst = 0;
    for (final timing in _window) {
      build += timing.buildDuration.inMicroseconds;
      raster += timing.rasterDuration.inMicroseconds;
      final total = timing.totalSpan.inMicroseconds;
      if (total > worst) worst = total;
    }
    final count = _window.length;
    final fps = count * 1e6 / elapsed;
    debugPrint(
      '[fps] ${fps.toStringAsFixed(1)} fps over $count frames, '
      'build ${(build / count / 1000).toStringAsFixed(2)} ms, '
      'raster ${(raster / count / 1000).toStringAsFixed(2)} ms, '
      'worst frame ${(worst / 1000).toStringAsFixed(1)} ms'
      '${kDebugMode ? ' (debug build)' : ''}',
    );
    _window.clear();
    _clock
      ..reset()
      ..start();
  }
}
