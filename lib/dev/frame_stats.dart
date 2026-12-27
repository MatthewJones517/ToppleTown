/// Per-frame timing recorder for hunting stutter, switched on by the
/// --frame-stats dev argument (see lib/dev/dev_args.dart).
///
/// Averages hide stutter, so this keeps every frame: how long the UI thread
/// worked on it (build, which here includes the game tick and the encoding
/// of the 3D draws), how long the raster thread took, and the gap to the
/// frame before. A long gap with short build and raster times means
/// something blocked outside the frame. Each frame is tagged with the game
/// phase, the delta time the game was given, the log lines printed while it
/// was made (scenario steps, "[game] won", ...) and anything code reports
/// through [FrameStats.mark] and [FrameStats.cost] (the audio wrapper in
/// lib/main.dart reports every sound call and what it cost).
///
/// When the run ends [FrameStats.finish] writes CAPTURE_DIR/frames.csv (one
/// row per frame) and prints a "[frames]" summary: percentiles, counts of
/// late frames per phase, and the worst frames with their tags.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FramePhase, FrameTiming, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

class _Note {
  String phase = '';
  double gameDt = -1;
  bool held = false;
  Map<String, int>? costs;
  Map<String, int>? counts;
  List<String>? marks;
}

class _Row {
  _Row(this.timing, this.note, this.intervalUs, this.presentGapUs, this.tUs);

  final FrameTiming timing;
  final _Note? note;

  /// Vsync to vsync, from the frame before. Zero for the first frame.
  final int intervalUs;

  /// Raster finish to raster finish, from the frame before.
  final int presentGapUs;

  /// Since the first recorded frame.
  final int tUs;

  int get buildUs => timing.buildDuration.inMicroseconds;
  int get rasterUs => timing.rasterDuration.inMicroseconds;
  int get waitUs => timing.vsyncOverhead.inMicroseconds;
  int get totalUs => timing.totalSpan.inMicroseconds;
  String get phase => note?.phase ?? '?';
}

class FrameStats {
  FrameStats._(this._dir);

  static FrameStats? _active;

  /// True when --frame-stats was given. Callers may skip building labels
  /// when it is off; [mark] and [cost] are cheap no-ops either way.
  static bool get enabled => _active != null;

  /// Asked once per frame for what the game is doing ("aiming", "won").
  static String Function()? describe;

  /// Asked once per frame for Scene.pacedFrameCount: how many times the 3D
  /// view has shown its previous picture again instead of drawing a new one
  /// (the engine does that when the GPU work of earlier frames is still
  /// running). A frame on which it rose is a "held" frame. It looks like a
  /// dropped frame on screen although its timings are short, so frame times
  /// alone do not show it.
  static int Function()? heldCount;

  /// Starts recording. Call after the binding exists.
  static void start(String? outputDir) {
    if (_active != null) return;
    final stats = FrameStats._(outputDir);
    _active = stats;
    SchedulerBinding.instance
      ..addPersistentFrameCallback(stats._endOfFrame)
      ..addTimingsCallback(stats._onTimings);
  }

  /// Tags the frame being made (or, between frames, the next one).
  static void mark(String label) => _active?._pendingMarks.add(label);

  /// Adds [micros] of measured work to [bucket] for the frame being made.
  static void cost(String bucket, int micros) {
    final stats = _active;
    if (stats == null) return;
    stats._pendingCosts[bucket] = (stats._pendingCosts[bucket] ?? 0) + micros;
  }

  /// Records a plain number for the frame being made (draw calls, say).
  static void count(String name, int value) {
    final stats = _active;
    if (stats == null) return;
    stats._pendingCounts[name] = (stats._pendingCounts[name] ?? 0) + value;
  }

  /// Called at the end of every frame, before the frame's record is closed,
  /// to report what can only be read then (the 3D renderer's statistics).
  static void Function()? endOfFrame;

  /// Runs [body] and books its time under [bucket].
  static T time<T>(String bucket, T Function() body) {
    if (_active == null) return body();
    final watch = Stopwatch()..start();
    try {
      return body();
    } finally {
      cost(bucket, watch.elapsedMicroseconds);
    }
  }

  /// The delta time the game used for the frame being made.
  static void gameDt(double seconds) => _active?._pendingDt = seconds;

  /// Stops recording, waits for the engine's last batch of timings (release
  /// builds report them once a second) and writes the report.
  static Future<void> finish() async {
    final stats = _active;
    if (stats == null || stats._lastFrame != null) return;
    stats._lastFrame = PlatformDispatcher.instance.frameData.frameNumber;
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    stats._report();
  }

  final String? _dir;
  final Map<int, _Note> _notes = {};
  final List<FrameTiming> _timings = [];
  List<String> _pendingMarks = [];
  Map<String, int> _pendingCosts = {};
  Map<String, int> _pendingCounts = {};
  double _pendingDt = -1;
  int _heldSeen = 0;
  int? _lastFrame;

  // Nothing else holds this object, so a young-generation garbage collection
  // clears the reference: that is how a frame learns one ran while it was
  // being made (release builds have no other way to see the collector).
  WeakReference<Object> _canary = WeakReference(Object());

  // Runs after the frame's build, layout and paint (this callback is added
  // after the binding's own), so everything reported up to here belongs to
  // this frame; what comes later (timers, stream events) goes to the next.
  void _endOfFrame(Duration _) {
    endOfFrame?.call();
    final note = _Note()
      ..phase = describe?.call() ?? ''
      ..gameDt = _pendingDt;
    _pendingDt = -1;
    if (_canary.target == null) {
      _pendingCounts['gc'] = 1;
      _canary = WeakReference(Object());
    }
    final held = heldCount?.call() ?? 0;
    note.held = held > _heldSeen;
    _heldSeen = held;
    if (_pendingMarks.isNotEmpty) {
      note.marks = _pendingMarks;
      _pendingMarks = [];
    }
    if (_pendingCosts.isNotEmpty) {
      note.costs = _pendingCosts;
      _pendingCosts = {};
    }
    if (_pendingCounts.isNotEmpty) {
      note.counts = _pendingCounts;
      _pendingCounts = {};
    }
    _notes[PlatformDispatcher.instance.frameData.frameNumber] = note;
  }

  void _onTimings(List<FrameTiming> timings) => _timings.addAll(timings);

  static String _ms(num micros) => (micros / 1000).toStringAsFixed(2);

  static int _percentile(List<int> sorted, double p) => sorted.isEmpty
      ? 0
      : sorted[((sorted.length - 1) * p).round().clamp(0, sorted.length - 1)];

  static String _spread(
    String name,
    Iterable<int> values, {
    bool plain = false,
  }) {
    final sorted = values.toList()..sort();
    String show(int value) => plain ? '$value' : _ms(value);
    return '$name p50 ${show(_percentile(sorted, 0.5))}  '
        'p90 ${show(_percentile(sorted, 0.9))}  '
        'p99 ${show(_percentile(sorted, 0.99))}  '
        'p99.9 ${show(_percentile(sorted, 0.999))}  '
        'max ${show(sorted.isEmpty ? 0 : sorted.last)}${plain ? '' : ' ms'}';
  }

  void _report() {
    final last = _lastFrame;
    final timings = [
      for (final t in _timings)
        if (last == null || t.frameNumber <= last) t,
    ]..sort((a, b) => a.frameNumber.compareTo(b.frameNumber));
    if (timings.length < 2) {
      debugPrint('[frames] no frames were recorded');
      return;
    }
    final display = PlatformDispatcher.instance.views.isEmpty
        ? null
        : PlatformDispatcher.instance.views.first.display;
    final refresh = display == null || display.refreshRate <= 0
        ? 60.0
        : display.refreshRate;
    final budgetUs = (1e6 / refresh).round();

    final rows = <_Row>[];
    final origin = timings.first.timestampInMicroseconds(FramePhase.vsyncStart);
    for (var i = 0; i < timings.length; i++) {
      final t = timings[i];
      final vsync = t.timestampInMicroseconds(FramePhase.vsyncStart);
      final shown = t.timestampInMicroseconds(FramePhase.rasterFinish);
      rows.add(
        _Row(
          t,
          _notes[t.frameNumber],
          i == 0
              ? 0
              : vsync -
                    timings[i - 1].timestampInMicroseconds(
                      FramePhase.vsyncStart,
                    ),
          i == 0
              ? 0
              : shown -
                    timings[i - 1].timestampInMicroseconds(
                      FramePhase.rasterFinish,
                    ),
          vsync - origin,
        ),
      );
    }

    _writeCsv(rows);

    // A frame is late when the one before it took a refresh slot too many,
    // and over budget when its own work did not fit in one refresh.
    bool late(_Row r) => r.intervalUs > budgetUs * 1.5;
    bool over(_Row r) => r.buildUs + r.rasterUs > budgetUs;
    bool held(_Row r) => r.note?.held ?? false;
    final played = [
      for (final r in rows)
        if (r.phase != 'loading' && r.phase != '?' && r.phase != '') r,
    ];
    final lines = <String>[
      'display ${refresh.toStringAsFixed(1)} Hz, budget ${_ms(budgetUs)} ms; '
          '${rows.length} frames over ${(rows.last.tUs / 1e6).toStringAsFixed(1)} s, '
          '${played.length} after loading',
      'after loading: ${played.where(late).length} late frames '
          '(gap over 1.5 refreshes), ${played.where(over).length} over budget '
          '(build + raster), ${played.where(held).length} held '
          '(3D picture shown again, not redrawn)',
      _spread('gap   ', played.map((r) => r.intervalUs)),
      _spread('build ', played.map((r) => r.buildUs)),
      _spread('raster', played.map((r) => r.rasterUs)),
    ];
    final buckets = <String>{
      for (final r in played) ...?r.note?.costs?.keys,
    }.toList()..sort();
    for (final bucket in buckets) {
      lines.add(
        _spread(
          bucket.padRight(6),
          played.map((r) => r.note?.costs?[bucket] ?? 0),
        ),
      );
    }
    final counted = <String>{
      for (final r in played) ...?r.note?.counts?.keys,
    }.toList()..sort();
    for (final name in counted) {
      lines.add(
        _spread(
          name.padRight(6),
          played.map((r) => r.note?.counts?[name] ?? 0),
          plain: true,
        ),
      );
    }
    // How far the time the game stepped by was from the time between the
    // frames shown: motion integrated over an uneven step looks uneven even
    // when no frame is late.
    final skew = [
      for (final r in played)
        if (r.note != null && r.note!.gameDt >= 0 && r.intervalUs > 0)
          ((r.note!.gameDt * 1e6).round() - r.intervalUs).abs(),
    ];
    if (skew.isNotEmpty) lines.add(_spread('|game dt - gap|', skew));

    final phases = <String, List<_Row>>{};
    for (final r in rows) {
      phases.putIfAbsent(r.phase, () => []).add(r);
    }
    lines.add(
      'phase          frames  late  over  held  worst gap  build  raster',
    );
    for (final entry in phases.entries) {
      final list = entry.value;
      lines.add(
        '${entry.key.padRight(14)} ${list.length.toString().padLeft(6)} '
        '${list.where(late).length.toString().padLeft(5)} '
        '${list.where(over).length.toString().padLeft(5)} '
        '${list.where(held).length.toString().padLeft(5)} '
        '${_ms(list.map((r) => r.intervalUs).reduce(math.max)).padLeft(10)} '
        '${_ms(list.map((r) => r.buildUs).reduce(math.max)).padLeft(6)} '
        '${_ms(list.map((r) => r.rasterUs).reduce(math.max)).padLeft(7)}',
      );
    }

    int badness(_Row r) => math.max(r.intervalUs, r.buildUs + r.rasterUs);
    final worst = [...played]..sort((a, b) => badness(b).compareTo(badness(a)));
    lines.add('worst frames after loading (t s, gap, build, raster ms):');
    for (final r in worst.take(25)) {
      if (!late(r) && !over(r)) break;
      lines.add(
        '  t=${(r.tUs / 1e6).toStringAsFixed(3)} #${r.timing.frameNumber} '
        '${r.phase.padRight(9)} gap ${_ms(r.intervalUs)} '
        'build ${_ms(r.buildUs)} raster ${_ms(r.rasterUs)}'
        '${_tags(r, rows)}',
      );
    }
    for (final line in lines) {
      debugPrint('[frames] $line');
    }
  }

  /// The marks of [row] and of the frame before it (a slow frame shows up
  /// as the gap to the next one).
  String _tags(_Row row, List<_Row> rows) {
    final index = rows.indexOf(row);
    final marks = <String>[
      if (index > 0) ...?rows[index - 1].note?.marks,
      ...?row.note?.marks,
    ];
    if (marks.isEmpty) return '';
    final text = marks.join(' | ');
    return '  <${text.length > 150 ? '${text.substring(0, 150)}...' : text}>';
  }

  void _writeCsv(List<_Row> rows) {
    final dir = _dir;
    if (dir == null) return;
    final out = StringBuffer(
      'frame,t_ms,phase,gap_ms,present_gap_ms,wait_ms,build_ms,raster_ms,'
      'total_ms,game_dt_ms,held,costs,counts,marks\n',
    );
    for (final r in rows) {
      final note = r.note;
      final costs = note?.costs;
      final counts = note?.counts;
      out
        ..write(r.timing.frameNumber)
        ..write(',')
        ..write(_ms(r.tUs))
        ..write(',')
        ..write(r.phase)
        ..write(',')
        ..write(_ms(r.intervalUs))
        ..write(',')
        ..write(_ms(r.presentGapUs))
        ..write(',')
        ..write(_ms(r.waitUs))
        ..write(',')
        ..write(_ms(r.buildUs))
        ..write(',')
        ..write(_ms(r.rasterUs))
        ..write(',')
        ..write(_ms(r.totalUs))
        ..write(',')
        ..write(
          note == null || note.gameDt < 0
              ? ''
              : (note.gameDt * 1000).toStringAsFixed(2),
        )
        ..write(',')
        ..write(note != null && note.held ? 1 : 0)
        ..write(',')
        ..write(
          costs == null
              ? ''
              : costs.entries.map((e) => '${e.key}=${_ms(e.value)}').join(';'),
        )
        ..write(',')
        ..write(
          counts == null
              ? ''
              : counts.entries.map((e) => '${e.key}=${e.value}').join(';'),
        )
        ..write(',"')
        ..write((note?.marks ?? const []).join(' | ').replaceAll('"', "'"))
        ..write('"\n');
    }
    try {
      File('$dir/frames.csv')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(out.toString(), flush: true);
      debugPrint('[frames] wrote $dir/frames.csv');
    } catch (error) {
      debugPrint('[frames] could not write frames.csv: $error');
    }
  }
}
