import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:topple_town/game/contract/audio.dart';

/// The real sound files on disk. Nothing else looks at them: the other audio
/// tests load through a fake, pubspec.yaml lists the whole assets/audio
/// folder so a missing file does not fail the build, and at run time a sound
/// without its file only stays silent.
///
/// The files are copies of what tools/audio/build.py builds; its --install
/// option makes the copy.
void main() {
  /// Every base name the game can ask for, as SoloudGameAudio.load builds it.
  final wanted = <String>{
    for (final sfx in Sfx.values) ...sfx.files,
    for (final loop in SfxLoop.values) loop.file,
  };

  /// Base name to file, from the names as the disk spells them (Windows
  /// would find `Poof.ogg` when asked for `poof.ogg`; the asset bundle
  /// would not).
  final onDisk = <String, File>{};
  for (final entry in Directory('assets/audio').listSync()) {
    if (entry is! File) continue;
    final fileName = entry.uri.pathSegments.last;
    if (!fileName.endsWith('.ogg')) continue;
    final baseName = fileName.replaceFirst(RegExp(r'\.ogg$'), '');
    onDisk[baseName] = entry;
  }

  test('every sound the game can ask for has its file', () {
    expect(
      wanted.difference(onDisk.keys.toSet()),
      isEmpty,
      reason:
          'no assets/audio/<name>.ogg for these: '
          'python tools/audio/build.py --install',
    );
    for (final name in wanted) {
      expect(onDisk[name]?.lengthSync(), greaterThan(0), reason: '$name.ogg');
    }
  });

  test('no sound file is left over that the game never asks for', () {
    expect(
      onDisk.keys.toSet().difference(wanted),
      isEmpty,
      reason: 'assets/audio/<name>.ogg that neither Sfx nor SfxLoop names',
    );
  });
}
