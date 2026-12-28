/// What the player has achieved, per level.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The most stars one level can award.
const int kMaxStarsPerLevel = 3;

/// The player's best result on one level.
@immutable
class LevelProgress {
  const LevelProgress({
    this.bestScore = 0,
    this.bestStars = 0,
    this.cleared = false,
  });

  static const LevelProgress none = LevelProgress();

  final int bestScore;
  final int bestStars;
  final bool cleared;

  Map<String, Object> toJson() => {
    'score': bestScore,
    'stars': bestStars,
    'cleared': cleared,
  };

  static LevelProgress fromJson(Object? json) {
    if (json is! Map) return none;
    final score = json['score'];
    final stars = json['stars'];
    return LevelProgress(
      bestScore: score is int ? score : 0,
      bestStars: stars is int ? stars.clamp(0, kMaxStarsPerLevel) : 0,
      cleared: json['cleared'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LevelProgress &&
      other.bestScore == bestScore &&
      other.bestStars == bestStars &&
      other.cleared == cleared;

  @override
  int get hashCode => Object.hash(bestScore, bestStars, cleared);

  /// The better of this and [other], field by field.
  LevelProgress _mergedWith(LevelProgress other) => LevelProgress(
    bestScore: math.max(bestScore, other.bestScore),
    bestStars: math.max(bestStars, other.bestStars),
    cleared: cleared || other.cleared,
  );

  @override
  String toString() =>
      'LevelProgress($bestScore pts, $bestStars stars, cleared: $cleared)';
}

/// Best results per level id, plus the one setting the interface owns.
/// Notifies listeners whenever anything changes.
abstract interface class ProgressStore implements Listenable {
  LevelProgress progressFor(String levelId);

  /// Merges one finished attempt into the bests. A failed attempt never
  /// changes anything. Returns true when [score] beat an earlier cleared
  /// score for this level.
  bool record(
    String levelId, {
    required int score,
    required int stars,
    required bool cleared,
  });

  /// Whether the player switched sound off.
  bool get muted;
  set muted(bool value);

  /// Whether the player chose to play fullscreen.
  bool get fullscreen;
  set fullscreen(bool value);

  /// Forgets everything.
  void reset();
}

/// Keeps progress for the lifetime of the object. For tests and previews.
class MemoryProgressStore extends ChangeNotifier implements ProgressStore {
  MemoryProgressStore([Map<String, LevelProgress> initial = const {}])
    : _levels = Map.of(initial);

  final Map<String, LevelProgress> _levels;
  bool _muted = false;
  bool _fullscreen = false;

  @override
  LevelProgress progressFor(String levelId) =>
      _levels[levelId] ?? LevelProgress.none;

  @override
  bool record(
    String levelId, {
    required int score,
    required int stars,
    required bool cleared,
  }) {
    if (!cleared) return false;
    final previous = progressFor(levelId);
    final attempt = LevelProgress(
      bestScore: score,
      bestStars: stars,
      cleared: true,
    );
    final updated = previous._mergedWith(attempt);
    if (updated == previous) return false;
    _levels[levelId] = updated;
    didChange();
    final beatEarlierClearedScore =
        previous.cleared && score > previous.bestScore;
    return beatEarlierClearedScore;
  }

  @override
  bool get muted => _muted;

  @override
  set muted(bool value) {
    if (_muted == value) return;
    _muted = value;
    didChange();
  }

  @override
  bool get fullscreen => _fullscreen;

  @override
  set fullscreen(bool value) {
    if (_fullscreen == value) return;
    _fullscreen = value;
    didChange();
  }

  @override
  void reset() {
    _levels.clear();
    _muted = false;
    _fullscreen = false;
    didChange();
  }

  /// Called after every change; subclasses save here.
  @protected
  void didChange() => notifyListeners();

  /// Everything as plain JSON-encodable data.
  @protected
  Map<String, Object> snapshot() => {
    'muted': _muted,
    'fullscreen': _fullscreen,
    'levels': {
      for (final MapEntry(key: levelId, value: progress) in _levels.entries)
        levelId: progress.toJson(),
    },
  };

  /// Merges saved data in, keeping whichever side is better per level.
  @protected
  void mergeSnapshot(Object? json) {
    if (json is! Map) return;
    final savedLevels = json['levels'];
    if (savedLevels is Map) {
      for (final entry in savedLevels.entries) {
        final levelId = entry.key;
        if (levelId is! String) continue;
        final saved = LevelProgress.fromJson(entry.value);
        _levels[levelId] = saved._mergedWith(progressFor(levelId));
      }
    }
    // A setting switched on in either place stays on.
    if (json['muted'] == true) _muted = true;
    if (json['fullscreen'] == true) _fullscreen = true;
  }
}

/// Progress saved on the device with shared_preferences.
///
/// Usable straight away: it starts empty, loads in the background and
/// notifies listeners when the saved data arrives. Await [ready] if you want
/// the saved data before the first frame.
class SharedPrefsProgressStore extends MemoryProgressStore {
  SharedPrefsProgressStore({this.storageKey = 'topple_town.progress.v1'}) {
    ready = _load();
  }

  final String storageKey;

  /// Completes when saved progress has been read (or reading failed, in
  /// which case the store simply stays empty).
  late final Future<void> ready;

  SharedPreferences? _prefs;
  bool _isLoading = true;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _prefs = prefs;
      final savedJson = prefs.getString(storageKey);
      if (savedJson != null) mergeSnapshot(jsonDecode(savedJson));
    } catch (error) {
      debugPrint('Progress could not be loaded: $error');
    }
    _isLoading = false;
    // Anything recorded while loading is now merged with what was saved.
    didChange();
  }

  @override
  void didChange() {
    super.didChange();
    // Saving now would overwrite the saved data before it has been merged in.
    if (_isLoading) return;
    final prefs = _prefs;
    if (prefs == null) return;
    final String encoded = jsonEncode(snapshot());
    unawaited(
      prefs.setString(storageKey, encoded).catchError((Object error) {
        debugPrint('Progress could not be saved: $error');
        return false;
      }),
    );
  }

  @override
  void reset() {
    super.reset();
    final prefs = _prefs;
    if (prefs != null) unawaited(prefs.remove(storageKey));
  }
}
