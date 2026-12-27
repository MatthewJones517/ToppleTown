import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slingshot/ui/dev/fake_game_controller.dart';
import 'package:slingshot/ui/progress.dart';
import 'package:slingshot/ui/screens/level_select.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MemoryProgressStore', () {
    test('starts empty', () {
      final store = MemoryProgressStore();
      expect(store.progressFor('a'), LevelProgress.none);
      expect(store.muted, isFalse);
    });

    test('keeps the best score and the best stars separately', () {
      final store = MemoryProgressStore();
      var notified = 0;
      store.addListener(() => notified++);

      expect(store.record('a', score: 5000, stars: 1, cleared: true), isFalse);
      expect(
        store.progressFor('a'),
        const LevelProgress(bestScore: 5000, bestStars: 1, cleared: true),
      );
      expect(notified, 1);

      // Fewer points but more stars: stars go up, score stays.
      expect(store.record('a', score: 4000, stars: 3, cleared: true), isFalse);
      expect(
        store.progressFor('a'),
        const LevelProgress(bestScore: 5000, bestStars: 3, cleared: true),
      );

      // More points: a new best.
      expect(store.record('a', score: 9000, stars: 2, cleared: true), isTrue);
      expect(
        store.progressFor('a'),
        const LevelProgress(bestScore: 9000, bestStars: 3, cleared: true),
      );

      // Same again: nothing changes and nobody is told.
      final before = notified;
      expect(store.record('a', score: 9000, stars: 3, cleared: true), isFalse);
      expect(notified, before);
    });

    test('a failed attempt changes nothing', () {
      final store = MemoryProgressStore();
      expect(store.record('a', score: 1500, stars: 0, cleared: false), isFalse);
      expect(store.progressFor('a'), LevelProgress.none);
      store.record('a', score: 3000, stars: 1, cleared: true);
      expect(
        store.record('a', score: 99999, stars: 0, cleared: false),
        isFalse,
      );
      expect(store.progressFor('a').bestScore, 3000);
    });

    test('reset forgets everything', () {
      final store = MemoryProgressStore()
        ..record('a', score: 1, stars: 1, cleared: true)
        ..muted = true;
      store.reset();
      expect(store.progressFor('a'), LevelProgress.none);
      expect(store.muted, isFalse);
    });
  });

  group('unlocking', () {
    test('the first level is open; each clear opens the next', () {
      final store = MemoryProgressStore();
      const levels = kFakeLevels;
      expect(
        [for (var i = 0; i < 4; i++) isLevelUnlocked(levels, store, i)],
        [true, false, false, false],
      );
      store.record(levels[0].id, score: 10, stars: 1, cleared: true);
      expect(
        [for (var i = 0; i < 4; i++) isLevelUnlocked(levels, store, i)],
        [true, true, false, false],
      );
      // Clearing a later level out of order does not open the gap.
      store.record(levels[2].id, score: 10, stars: 1, cleared: true);
      expect(
        [for (var i = 0; i < 4; i++) isLevelUnlocked(levels, store, i)],
        [true, true, false, true],
      );
      expect(isLevelUnlocked(levels, store, 4), isFalse);
    });
  });

  group('SharedPrefsProgressStore', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('what one store records the next one loads', () async {
      final first = SharedPrefsProgressStore(storageKey: 'test.progress');
      await first.ready;
      first.record('a', score: 7000, stars: 2, cleared: true);
      first.muted = true;
      await pumpEventQueue();

      final second = SharedPrefsProgressStore(storageKey: 'test.progress');
      expect(
        second.progressFor('a'),
        LevelProgress.none,
        reason: 'not loaded yet',
      );
      var notified = 0;
      second.addListener(() => notified++);
      await second.ready;
      expect(notified, greaterThan(0), reason: 'listeners hear about the load');
      expect(
        second.progressFor('a'),
        const LevelProgress(bestScore: 7000, bestStars: 2, cleared: true),
      );
      expect(second.muted, isTrue);
    });

    test(
      'a result recorded before loading finishes is merged, not lost',
      () async {
        SharedPreferences.setMockInitialValues({
          'test.progress':
              '{"muted":false,"levels":{"a":{"score":7000,"stars":1,"cleared":true},'
              '"b":{"score":50,"stars":3,"cleared":true}}}',
        });
        final store = SharedPrefsProgressStore(storageKey: 'test.progress');
        store.record('a', score: 2000, stars: 3, cleared: true);
        store.record('c', score: 10, stars: 1, cleared: true);
        await store.ready;
        await pumpEventQueue();
        expect(
          store.progressFor('a'),
          const LevelProgress(bestScore: 7000, bestStars: 3, cleared: true),
        );
        expect(store.progressFor('b').bestStars, 3);
        expect(store.progressFor('c').cleared, isTrue);

        final again = SharedPrefsProgressStore(storageKey: 'test.progress');
        await again.ready;
        expect(again.progressFor('a'), store.progressFor('a'));
        expect(again.progressFor('c'), store.progressFor('c'));
      },
    );

    test('garbage on disk is ignored', () async {
      SharedPreferences.setMockInitialValues({'test.progress': 'not json {'});
      final store = SharedPrefsProgressStore(storageKey: 'test.progress');
      await store.ready;
      expect(store.progressFor('a'), LevelProgress.none);
      store.record('a', score: 1, stars: 1, cleared: true);
      await pumpEventQueue();
      final again = SharedPrefsProgressStore(storageKey: 'test.progress');
      await again.ready;
      expect(again.progressFor('a').cleared, isTrue);
    });

    test('reset clears the saved copy too', () async {
      final store = SharedPrefsProgressStore(storageKey: 'test.progress');
      await store.ready;
      store.record('a', score: 1, stars: 1, cleared: true);
      await pumpEventQueue();
      store.reset();
      await pumpEventQueue();
      final again = SharedPrefsProgressStore(storageKey: 'test.progress');
      await again.ready;
      expect(again.progressFor('a'), LevelProgress.none);
    });
  });
}
