// App Store export signs every code object in the app and refuses an unsigned
// script inside it ("Code object is not signed at all"). Flutter copies asset
// folders verbatim into App.framework, so no bundled asset may carry a script
// or binary extension; ship such text under .txt instead.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no bundled asset looks like code to the App Store exporter', () {
    final pubspec = File('pubspec.yaml').readAsLinesSync();
    final start = pubspec.indexWhere((l) => l.trim() == 'assets:');
    expect(start, isNonNegative);
    final entries = <String>[];
    for (final line in pubspec.skip(start + 1)) {
      final m = RegExp(r'^\s+-\s+(\S+)\s*$').firstMatch(line);
      if (m == null) break;
      entries.add(m.group(1)!);
    }
    expect(entries, isNotEmpty);
    final code = RegExp(
      r'\.(py|pyc|sh|bash|zsh|rb|pl|command|ps1|bat|cmd|dylib|so|bundle)$',
    );
    final offenders = <String>[];
    for (final entry in entries) {
      final type = FileSystemEntity.typeSync(entry);
      final files = type == FileSystemEntityType.directory
          ? Directory(
              entry,
            ).listSync(recursive: true).whereType<File>().map((f) => f.path)
          : [entry];
      offenders.addAll(files.where(code.hasMatch));
    }
    expect(offenders, isEmpty);
  });
}
