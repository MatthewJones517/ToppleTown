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

const double _microsPerSecond = 1e6;

/// Stands in for the game's delta time on a frame the game reported none for.
const double _gameDtNotReported = -1;

/// The phase of a frame the recorder made no note for.
const String _unknownPhase = '?';

/// The name of GamePhase.loading, which is what [FrameStats.describePhase]
/// answers while the game loads (this file does not import the game).
const String _loadingPhase = 'loading';

/// What the recorder knew about one frame at the moment it was made. The
/// engine's timings for the frame arrive later and are matched to it by
/// frame number.
class _FrameNote {
  /// What the game was doing ("aiming", "paused"); empty when nothing said.
  String phase = '';

  /// The delta time the game stepped by, when it reported one.
  double gameDtSeconds = _gameDtNotReported;

  /// True when the 3D view showed its previous picture again on this frame
  /// (see [FrameStats.heldFrameCount]).
  bool wasHeld = false;

  /// Microseconds of measured work per bucket, from [FrameStats.cost].
  Map<String, int>? costMicros;

  /// Plain numbers per name, from [FrameStats.count].
  Map<String, int>? counts;

  /// Labels from [FrameStats.mark].
  List<String>? marks;

  bool get hasGameDt => gameDtSeconds >= 0;
}

/// One frame of the report: the engine's timings joined with the note made
/// for the same frame, if there is one.
class _FrameRow {
  _FrameRow({
    required this.timing,
    required this.note,
    required this.intervalMicros,
    required this.presentGapMicros,
    required this.sinceStartMicros,
  });

  final FrameTiming timing;
  final _FrameNote? note;

  /// Vsync to vsync, from the frame before. Zero for the first frame.
  final int intervalMicros;

  /// Raster finish to raster finish, from the frame before.
  final int presentGapMicros;

  /// Since the first recorded frame.
  final int sinceStartMicros;

  int get buildMicros => timing.buildDuration.inMicroseconds;
  int get rasterMicros => timing.rasterDuration.inMicroseconds;
  int get vsyncWaitMicros => timing.vsyncOverhead.inMicroseconds;
  int get totalMicros => timing.totalSpan.inMicroseconds;

  /// The frame's own work, on both threads.
  int get workMicros => buildMicros + rasterMicros;

  String get phase => note?.phase ?? _unknownPhase;
  bool get wasHeld => note?.wasHeld ?? false;
}

/// The recorder. It is used through its static members, which do nothing
/// until [start] has been called.
class FrameStats {
  FrameStats._(this._outputDir);

  static FrameStats? _active;

  /// How long [finish] waits for the engine's last batch of timings.
  static const Duration _lastTimingsWait = Duration(milliseconds: 1400);

  /// True when --frame-stats was given. Callers may skip building labels
  /// when it is off; [mark] and [cost] are cheap no-ops either way.
  static bool get enabled => _active != null;

  /// Asked once per frame for what the game is doing ("aiming", "won").
  static String Function()? describePhase;

  /// Asked once per frame for Scene.pacedFrameCount: how many times the 3D
  /// view has shown its previous picture again instead of drawing a new one
  /// (the engine does that when the GPU work of earlier frames is still
  /// running). A frame on which it rose is a "held" frame. It looks like a
  /// dropped frame on screen although its timings are short, so frame times
  /// alone do not show it.
  static int Function()? heldFrameCount;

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
  static void Function()? onEndOfFrame;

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

  /// Records the delta time the game used for the frame being made.
  static void recordGameDt(double seconds) =>
      _active?._pendingGameDtSeconds = seconds;

  /// Stops recording, waits for the engine's last batch of timings (release
  /// builds report them once a second) and writes the report.
  static Future<void> finish() async {
    final stats = _active;
    if (stats == null || stats._lastFrameNumber != null) return;
    stats._lastFrameNumber = PlatformDispatcher.instance.frameData.frameNumber;
    await Future<void>.delayed(_lastTimingsWait);
    stats._report();
  }

  /// Where frames.csv is written. Null for no file, only the summary.
  final String? _outputDir;
  final Map<int, _FrameNote> _notesByFrameNumber = {};
  final List<FrameTiming> _timings = [];

  // What has been reported since the last frame was closed.
  List<String> _pendingMarks = [];
  Map<String, int> _pendingCosts = {};
  Map<String, int> _pendingCounts = {};
  double _pendingGameDtSeconds = _gameDtNotReported;

  int _heldFrameCountSeen = 0;

  /// The frame [finish] was called on, the last one in the report. Null
  /// while still recording.
  int? _lastFrameNumber;

  // Nothing else holds this object, so a young-generation garbage collection
  // clears the reference: that is how a frame learns one ran while it was
  // being made (release builds have no other way to see the collector).
  WeakReference<Object> _gcCanary = WeakReference(Object());

  // Runs after the frame's build, layout and paint (this callback is added
  // after the binding's own), so everything reported up to here belongs to
  // this frame; what comes later (timers, stream events) goes to the next.
  void _endOfFrame(Duration _) {
    onEndOfFrame?.call();
    final note = _FrameNote()
      ..phase = describePhase?.call() ?? ''
      ..gameDtSeconds = _pendingGameDtSeconds;
    _pendingGameDtSeconds = _gameDtNotReported;
    final hasCollectorRun = _gcCanary.target == null;
    if (hasCollectorRun) {
      _pendingCounts['gc'] = 1;
      _gcCanary = WeakReference(Object());
    }
    final heldFrames = heldFrameCount?.call() ?? 0;
    note.wasHeld = heldFrames > _heldFrameCountSeen;
    _heldFrameCountSeen = heldFrames;
    if (_pendingMarks.isNotEmpty) {
      note.marks = _pendingMarks;
      _pendingMarks = [];
    }
    if (_pendingCosts.isNotEmpty) {
      note.costMicros = _pendingCosts;
      _pendingCosts = {};
    }
    if (_pendingCounts.isNotEmpty) {
      note.counts = _pendingCounts;
      _pendingCounts = {};
    }
    final frameNumber = PlatformDispatcher.instance.frameData.frameNumber;
    _notesByFrameNumber[frameNumber] = note;
  }

  void _onTimings(List<FrameTiming> timings) => _timings.addAll(timings);

  void _report() {
    final timings = _timingsInFrameOrder();
    if (timings.length < 2) {
      debugPrint('[frames] no frames were recorded');
      return;
    }
    final refreshRateHz = _displayRefreshRateHz();
    final rows = _joinWithNotes(timings);
    _writeCsv(rows);
    for (final line in _FrameSummary(rows, refreshRateHz).lines()) {
      debugPrint('[frames] $line');
    }
  }

  /// The engine's timings up to the frame recording stopped on.
  List<FrameTiming> _timingsInFrameOrder() {
    final lastFrameNumber = _lastFrameNumber;
    return [
      for (final timing in _timings)
        if (lastFrameNumber == null || timing.frameNumber <= lastFrameNumber)
          timing,
    ]..sort((a, b) => a.frameNumber.compareTo(b.frameNumber));
  }

  static double _displayRefreshRateHz() {
    const fallbackRefreshRateHz = 60.0;
    final views = PlatformDispatcher.instance.views;
    final display = views.isEmpty ? null : views.first.display;
    if (display == null || display.refreshRate <= 0) {
      return fallbackRefreshRateHz;
    }
    return display.refreshRate;
  }

  /// Makes a row of every timing: its note, and how far it is in time from
  /// the frame before it and from the first frame.
  List<_FrameRow> _joinWithNotes(List<FrameTiming> timings) {
    final rows = <_FrameRow>[];
    final startMicros = timings.first.timestampInMicroseconds(
      FramePhase.vsyncStart,
    );
    for (var i = 0; i < timings.length; i++) {
      final timing = timings[i];
      final previous = i == 0 ? null : timings[i - 1];
      final vsyncMicros = timing.timestampInMicroseconds(FramePhase.vsyncStart);
      final shownMicros = timing.timestampInMicroseconds(
        FramePhase.rasterFinish,
      );
      rows.add(
        _FrameRow(
          timing: timing,
          note: _notesByFrameNumber[timing.frameNumber],
          intervalMicros: previous == null
              ? 0
              : vsyncMicros -
                    previous.timestampInMicroseconds(FramePhase.vsyncStart),
          presentGapMicros: previous == null
              ? 0
              : shownMicros -
                    previous.timestampInMicroseconds(FramePhase.rasterFinish),
          sinceStartMicros: vsyncMicros - startMicros,
        ),
      );
    }
    return rows;
  }

  void _writeCsv(List<_FrameRow> rows) {
    final outputDir = _outputDir;
    if (outputDir == null) return;
    final csv = StringBuffer(
      'frame,t_ms,phase,gap_ms,present_gap_ms,wait_ms,build_ms,raster_ms,'
      'total_ms,game_dt_ms,held,costs,counts,marks\n',
    );
    for (final row in rows) {
      csv.write(_csvLine(row));
    }
    try {
      File('$outputDir/frames.csv')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(csv.toString(), flush: true);
      debugPrint('[frames] wrote $outputDir/frames.csv');
    } catch (error) {
      debugPrint('[frames] could not write frames.csv: $error');
    }
  }

  /// One line of frames.csv, with its values in the order of the header.
  static String _csvLine(_FrameRow row) {
    final note = row.note;
    final costs = note?.costMicros;
    final counts = note?.counts;
    final marks = note?.marks ?? const [];
    final values = [
      '${row.timing.frameNumber}',
      _formatMs(row.sinceStartMicros),
      row.phase,
      _formatMs(row.intervalMicros),
      _formatMs(row.presentGapMicros),
      _formatMs(row.vsyncWaitMicros),
      _formatMs(row.buildMicros),
      _formatMs(row.rasterMicros),
      _formatMs(row.totalMicros),
      note == null || !note.hasGameDt
          ? ''
          : (note.gameDtSeconds * 1000).toStringAsFixed(2),
      row.wasHeld ? '1' : '0',
      costs == null
          ? ''
          : costs.entries
                .map((cost) => '${cost.key}=${_formatMs(cost.value)}')
                .join(';'),
      counts == null
          ? ''
          : counts.entries
                .map((count) => '${count.key}=${count.value}')
                .join(';'),
      // In quotes, because a mark is free text that can hold commas.
      '"${marks.join(' | ').replaceAll('"', "'")}"',
    ];
    return '${values.join(',')}\n';
  }
}

/// The lines of the "[frames]" summary of a run.
class _FrameSummary {
  _FrameSummary(this.rows, this.refreshRateHz)
    : budgetMicros = (_microsPerSecond / refreshRateHz).round(),
      rowsAfterLoading = [
        for (final row in rows)
          if (_isAfterLoading(row)) row,
      ];

  /// A frame counts as late when the gap from the frame before it is over
  /// this many refreshes of the display. The summary's text names the
  /// number too.
  static const double _lateGapInRefreshes = 1.5;

  static const int _worstFramesListed = 25;
  static const int _maxMarkCharacters = 150;

  /// The names in front of the spread lines are padded to line up.
  static const int _spreadNameWidth = 6;

  /// Every frame of the run, in frame order.
  final List<_FrameRow> rows;
  final double refreshRateHz;

  /// The time one refresh of the display leaves for a frame.
  final int budgetMicros;

  /// The frames most of the summary is about: those made once loading was
  /// over, in frame order.
  final List<_FrameRow> rowsAfterLoading;

  static bool _isAfterLoading(_FrameRow row) =>
      row.phase != _loadingPhase &&
      row.phase != _unknownPhase &&
      row.phase != '';

  // A frame is late when the one before it took a refresh slot too many,
  // and over budget when its own work did not fit in one refresh.
  bool _isLate(_FrameRow row) =>
      row.intervalMicros > budgetMicros * _lateGapInRefreshes;
  bool _isOverBudget(_FrameRow row) => row.workMicros > budgetMicros;

  List<String> lines() => [
    _totalsLine(),
    _problemFramesLine(),
    _spreadLine('gap   ', rowsAfterLoading.map((row) => row.intervalMicros)),
    _spreadLine('build ', rowsAfterLoading.map((row) => row.buildMicros)),
    _spreadLine('raster', rowsAfterLoading.map((row) => row.rasterMicros)),
    ..._spreadLinePerName((row) => row.note?.costMicros),
    ..._spreadLinePerName((row) => row.note?.counts, asPlainNumbers: true),
    ..._gameDtSkewLines(),
    ..._phaseTableLines(),
    ..._worstFrameLines(),
  ];

  String _totalsLine() {
    final runSeconds = rows.last.sinceStartMicros / _microsPerSecond;
    return 'display ${refreshRateHz.toStringAsFixed(1)} Hz, '
        'budget ${_formatMs(budgetMicros)} ms; '
        '${rows.length} frames over ${runSeconds.toStringAsFixed(1)} s, '
        '${rowsAfterLoading.length} after loading';
  }

  String _problemFramesLine() {
    final lateCount = rowsAfterLoading.where(_isLate).length;
    final overBudgetCount = rowsAfterLoading.where(_isOverBudget).length;
    final heldCount = rowsAfterLoading.where((row) => row.wasHeld).length;
    return 'after loading: $lateCount late frames '
        '(gap over 1.5 refreshes), $overBudgetCount over budget '
        '(build + raster), $heldCount held '
        '(3D picture shown again, not redrawn)';
  }

  /// One spread line for every name some frame reported a value under, in
  /// name order. A frame that reported nothing under a name counts as zero.
  List<String> _spreadLinePerName(
    Map<String, int>? Function(_FrameRow row) valuesOf, {
    bool asPlainNumbers = false,
  }) {
    final names = <String>{
      for (final row in rowsAfterLoading) ...?valuesOf(row)?.keys,
    }.toList()..sort();
    return [
      for (final name in names)
        _spreadLine(
          name.padRight(_spreadNameWidth),
          rowsAfterLoading.map((row) => valuesOf(row)?[name] ?? 0),
          asPlainNumbers: asPlainNumbers,
        ),
    ];
  }

  /// How far the time the game stepped by was from the time between the
  /// frames shown: motion integrated over an uneven step looks uneven even
  /// when no frame is late. No line when the game reported no delta times.
  List<String> _gameDtSkewLines() {
    final skewsMicros = <int>[];
    for (final row in rowsAfterLoading) {
      final note = row.note;
      if (note == null || !note.hasGameDt || row.intervalMicros <= 0) continue;
      final gameDtMicros = (note.gameDtSeconds * _microsPerSecond).round();
      skewsMicros.add((gameDtMicros - row.intervalMicros).abs());
    }
    if (skewsMicros.isEmpty) return const [];
    return [_spreadLine('|game dt - gap|', skewsMicros)];
  }

  /// A table with one line per phase, loading included, in the order the
  /// phases first came up.
  List<String> _phaseTableLines() {
    final rowsByPhase = <String, List<_FrameRow>>{};
    for (final row in rows) {
      rowsByPhase.putIfAbsent(row.phase, () => []).add(row);
    }
    return [
      'phase          frames  late  over  held  worst gap  build  raster',
      for (final MapEntry(key: phase, value: phaseRows) in rowsByPhase.entries)
        _phaseTableLine(phase, phaseRows),
    ];
  }

  String _phaseTableLine(String phase, List<_FrameRow> phaseRows) {
    final frameCount = phaseRows.length;
    final lateCount = phaseRows.where(_isLate).length;
    final overBudgetCount = phaseRows.where(_isOverBudget).length;
    final heldCount = phaseRows.where((row) => row.wasHeld).length;
    final worstGapMicros = phaseRows
        .map((row) => row.intervalMicros)
        .reduce(math.max);
    final worstBuildMicros = phaseRows
        .map((row) => row.buildMicros)
        .reduce(math.max);
    final worstRasterMicros = phaseRows
        .map((row) => row.rasterMicros)
        .reduce(math.max);
    return '${phase.padRight(14)} ${frameCount.toString().padLeft(6)} '
        '${lateCount.toString().padLeft(5)} '
        '${overBudgetCount.toString().padLeft(5)} '
        '${heldCount.toString().padLeft(5)} '
        '${_formatMs(worstGapMicros).padLeft(10)} '
        '${_formatMs(worstBuildMicros).padLeft(6)} '
        '${_formatMs(worstRasterMicros).padLeft(7)}';
  }

  /// The late and over-budget frames after loading, worst first.
  List<String> _worstFrameLines() {
    int badness(_FrameRow row) => math.max(row.intervalMicros, row.workMicros);
    final worstFirst = [...rowsAfterLoading]
      ..sort((a, b) => badness(b).compareTo(badness(a)));
    final problemFrames = worstFirst
        .take(_worstFramesListed)
        .takeWhile((row) => _isLate(row) || _isOverBudget(row));
    return [
      'worst frames after loading (t s, gap, build, raster ms):',
      for (final row in problemFrames) _worstFrameLine(row),
    ];
  }

  String _worstFrameLine(_FrameRow row) {
    final seconds = row.sinceStartMicros / _microsPerSecond;
    return '  t=${seconds.toStringAsFixed(3)} #${row.timing.frameNumber} '
        '${row.phase.padRight(9)} gap ${_formatMs(row.intervalMicros)} '
        'build ${_formatMs(row.buildMicros)} '
        'raster ${_formatMs(row.rasterMicros)}'
        '${_marksAround(row)}';
  }

  /// The marks of [row] and of the frame before it (a slow frame shows up
  /// as the gap to the next one), cut short when there are many.
  String _marksAround(_FrameRow row) {
    final index = rows.indexOf(row);
    final marks = <String>[
      if (index > 0) ...?rows[index - 1].note?.marks,
      ...?row.note?.marks,
    ];
    if (marks.isEmpty) return '';
    final text = marks.join(' | ');
    final shown = text.length > _maxMarkCharacters
        ? '${text.substring(0, _maxMarkCharacters)}...'
        : text;
    return '  <$shown>';
  }
}

/// Microseconds as milliseconds with two decimals, the way every time in
/// the report is written.
String _formatMs(num micros) => (micros / 1000).toStringAsFixed(2);

/// The value [fraction] of the way through [sorted]: 0.5 is the median,
/// 0.99 the 99th percentile. Zero for an empty list.
int _percentile(List<int> sorted, double fraction) {
  if (sorted.isEmpty) return 0;
  final lastIndex = sorted.length - 1;
  return sorted[(lastIndex * fraction).round().clamp(0, lastIndex)];
}

/// How [values] are spread: the median, the high percentiles and the
/// largest. They are microseconds, shown as milliseconds, unless
/// [asPlainNumbers] is set.
String _spreadLine(
  String name,
  Iterable<int> values, {
  bool asPlainNumbers = false,
}) {
  final sorted = values.toList()..sort();
  String show(int value) => asPlainNumbers ? '$value' : _formatMs(value);
  final largest = sorted.isEmpty ? 0 : sorted.last;
  final unit = asPlainNumbers ? '' : ' ms';
  return '$name p50 ${show(_percentile(sorted, 0.5))}  '
      'p90 ${show(_percentile(sorted, 0.9))}  '
      'p99 ${show(_percentile(sorted, 0.99))}  '
      'p99.9 ${show(_percentile(sorted, 0.999))}  '
      'max ${show(largest)}$unit';
}
