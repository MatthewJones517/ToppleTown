import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/game/contract/audio.dart';
import 'package:topple_town/ui/sounds.dart';
import 'package:vector_math/vector_math.dart' as vm;

/// Writes down each sound and each loop level it is asked for.
class _CallLogAudio implements GameAudio {
  /// Such as "play uiClick" and "music 0.35", oldest first.
  final List<String> calls = [];

  @override
  Future<void> load() async {}

  @override
  void play(
    Sfx sfx, {
    double volume = 1,
    double pitch = 1,
    vm.Vector3? position,
  }) => calls.add('play ${sfx.name}');

  @override
  void setLoop(SfxLoop loop, {required double volume, double pitch = 1}) =>
      calls.add('${loop.name} ${volume.toStringAsFixed(2)}');

  @override
  void setListener(vm.Vector3 position, vm.Vector3 forward) {}

  @override
  void dispose() {}
}

void main() {
  group('MuteGate', () {
    test('with a silence switch the loops play on through a mute', () {
      final inner = _CallLogAudio();
      // Each value the gate's silence switch was thrown to.
      final silenced = <bool>[];
      final gate = MuteGate(inner, silence: silenced.add);
      gate.setLoop(SfxLoop.music, volume: 0.35);
      gate.setLoop(SfxLoop.ambientMeadow, volume: 0.5);
      inner.calls.clear();

      gate.muted.value = true;
      expect(silenced, [true]);
      expect(inner.calls, isEmpty, reason: 'no loop is stopped');

      // A loop changed while muted is still passed on at its real level.
      gate.setLoop(SfxLoop.rockWhoosh, volume: 0.4);
      expect(inner.calls, ['rockWhoosh 0.40']);
      // One-shots are not started while nobody can hear them.
      gate.play(Sfx.explosion);
      expect(inner.calls, ['rockWhoosh 0.40']);
      inner.calls.clear();

      gate.muted.value = false;
      expect(silenced, [true, false]);
      expect(inner.calls, isEmpty, reason: 'no loop is started again');
      gate.play(Sfx.uiClick);
      expect(inner.calls, ['play uiClick']);
      gate.dispose();
    });

    test('a gate that starts muted silences the player at once', () {
      final silenced = <bool>[];
      final gate = MuteGate(
        _CallLogAudio(),
        muted: true,
        silence: silenced.add,
      );
      expect(silenced, [true]);
      gate.dispose();
    });

    test('without a silence switch loops are turned down and back up', () {
      final inner = _CallLogAudio();
      final gate = MuteGate(inner);
      gate.setLoop(SfxLoop.music, volume: 0.35);
      inner.calls.clear();
      gate.muted.value = true;
      expect(inner.calls, ['music 0.00']);
      gate.muted.value = false;
      expect(inner.calls, ['music 0.00', 'music 0.35']);
      gate.dispose();
    });
  });
}
