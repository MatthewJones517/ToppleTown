/// What the player has achieved, per level.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
      bestStars: stars is int ? stars.clamp(0, 3) : 0,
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
    final old = progressFor(levelId);
    final next = LevelProgress(
      bestScore: score > old.bestScore ? score : old.bestScore,
      bestStars: stars > old.bestStars ? stars : old.bestStars,
      cleared: true,
    );
    if (next == old) return false;
    _levels[levelId] = next;
    changed();
    return old.cleared && score > old.bestScore;
  }

  @override
  bool get muted => _muted;

  @override
  set muted(bool value) {
    if (_muted == value) return;
    _muted = value;
    changed();
  }

  @override
  bool get fullscreen => _fullscreen;

  @override
  set fullscreen(bool value) {
    if (_fullscreen == value) return;
    _fullscreen = value;
    changed();
  }

  @override
  void reset() {
    _levels.clear();
    _muted = false;
    _fullscreen = false;
    changed();
  }

  /// Called after every change; subclasses save here.
  @protected
  void changed() => notifyListeners();

  /// Everything as plain JSON-encodable data.
  @protected
  Map<String, Object> snapshot() => {
    'muted': _muted,
    'fullscreen': _fullscreen,
    'levels': {for (final e in _levels.entries) e.key: e.value.toJson()},
  };

  /// Merges saved data in, keeping whichever side is better per level.
  @protected
  void mergeSnapshot(Object? json) {
    if (json is! Map) return;
    final levels = json['levels'];
    if (levels is Map) {
      for (final entry in levels.entries) {
        final id = entry.key;
        if (id is! String) continue;
        final saved = LevelProgress.fromJson(entry.value);
        final mine = progressFor(id);
        _levels[id] = LevelProgress(
          bestScore: saved.bestScore > mine.bestScore
              ? saved.bestScore
              : mine.bestScore,
          bestStars: saved.bestStars > mine.bestStars
              ? saved.bestStars
              : mine.bestStars,
          cleared: saved.cleared || mine.cleared,
        );
      }
    }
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
  bool _loading = true;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _prefs = prefs;
      final raw = prefs.getString(storageKey);
      if (raw != null) mergeSnapshot(jsonDecode(raw));
    } catch (error) {
      debugPrint('Progress could not be loaded: $error');
    }
    _loading = false;
    // Anything recorded while loading is now merged with what was saved.
    changed();
  }

  @override
  void changed() {
    super.changed();
    if (_loading) return;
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
