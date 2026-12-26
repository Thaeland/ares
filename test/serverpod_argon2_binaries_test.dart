import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Provenance gate for the committed `libserverpod_argon2.so` prebuilts.
///
/// A glibc dynamic loader cannot resolve bionic-only symbols, so a blob that
/// was linked for Android (for example one referencing `getauxval` with no
/// `NEEDED` libc entry, as `binary/linux-arm64` once was) fails at `dlopen`
/// and the app dies with "Could not load serverpod_argon2" at runtime. The
/// scan below is a deliberately blunt proxy for that check — a plain ASCII
/// substring search over each blob — scoped to the `linux-*` targets where
/// the failure applies. On `android-*` targets `getauxval` is legitimately
/// exported by bionic libc, so banning it there would reject correct builds;
/// those blobs must declare `NEEDED libc.so`, which the NDK toolchain does
/// and the rebuild script verifies.
void main() {
  test('committed linux argon2 prebuilts carry no bionic symbols', () {
    final binaryRoot = Directory('third_party/serverpod_argon2/binary');
    expect(binaryRoot.existsSync(), isTrue, reason: 'run from the repo root');
    final libraries = binaryRoot
        .listSync()
        .whereType<Directory>()
        .where(
          // Directory.path ends with a separator, so pathSegments.last would
          // be empty; take the last non-empty segment.
          (target) {
            final segments = target.uri.pathSegments.where((s) => s.isNotEmpty);
            return segments.last.startsWith('linux-');
          },
        )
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
            '${library.path} references getauxval; rebuild it with '
            'zig cc --target=<triple> (see '
            'third_party/serverpod_argon2/native_src/build_binaries.sh)',
      );
    }
  });
}
