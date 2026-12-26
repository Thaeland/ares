import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Provenance gate for the committed `libserverpod_argon2.so` prebuilts.
///
/// The Android NDK builds must declare their libc dependency (`NEEDED`) and
/// never reference `getauxval` directly: an unresolvable symbol makes the
/// dynamic loader fail at `dlopen`, and the app then dies with "Could not
/// load serverpod_argon2" instead of a Dart error. One broken committed blob
/// would ship to every device of that ABI because hook/build.dart prefers a
/// committed prebuilt over a source build.
void main() {
  test('committed argon2 prebuilts have no unresolved getauxval', () {
    final binaryRoot = Directory('third_party/serverpod_argon2/binary');
    expect(binaryRoot.existsSync(), isTrue, reason: 'run from the repo root');
    final libraries = binaryRoot
        .listSync()
        .whereType<Directory>()
        .expand(
          (target) => target.listSync().whereType<File>().where(
            (f) => f.path.endsWith('.so'),
          ),
        )
        .toList();
    expect(libraries, isNotEmpty);
    for (final library in libraries) {
      final bytes = library.readAsBytesSync();
      expect(
        String.fromCharCodes(bytes),
        isNot(contains('getauxval')),
        reason:
            '${library.path} references getauxval; rebuild it with the NDK '
            'via third_party/serverpod_argon2/native_src/build_binaries.sh',
      );
    }
  });
}
