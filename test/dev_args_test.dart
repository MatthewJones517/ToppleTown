import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/dev/dev_args.dart';

void main() {
  test('parses capture and scenario arguments', () {
    final args = DevArgs.parse([
      '--scenario=perf150',
      '--capture-dir=C:/tmp/cap',
      '--capture-at=4.0, 1.0,2.5',
      '--exit-after-capture',
      '--log-fps',
      '--time-scale=0.25',
      '--something-else',
    ]);
    expect(args.scenario, 'perf150');
    expect(args.captureDir, 'C:/tmp/cap');
    expect(args.captureAt, [1.0, 2.5, 4.0]);
    expect(args.exitAfterCapture, isTrue);
    expect(args.logFps, isTrue);
    expect(args.timeScale, 0.25);
    expect(args.logFile, 'C:/tmp/cap/app.log');
    expect(args.wantsTimedCaptures, isTrue);
    expect(args.extra, ['--something-else']);
  });

  test('capture times survive flutter run splitting them at commas', () {
    // flutter run -a --capture-at=0.5,2.2 -a --log-fps arrives like this.
    final split = DevArgs.parse(['--capture-at=0.5', '2.2', '--log-fps']);
    expect(split.captureAt, [0.5, 2.2]);
    expect(split.logFps, isTrue);
    expect(split.extra, isEmpty);

    expect(DevArgs.parse(['--capture-at=3:1']).captureAt, [1.0, 3.0]);
  });

  test('defaults when no arguments are given', () {
    final args = DevArgs.parse(const []);
    expect(args.scenario, '');
    expect(args.wantsTimedCaptures, isFalse);
    expect(args.logFile, isNull);
    expect(args.timeScale, 1.0);
  });
}
