import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/config_backup_io.dart';

void main() {
  test('zeroAndDelete overwrites the bytes and removes the file', () {
    final dir = Directory.systemTemp.createTempSync('zero-delete-test');
    try {
      final file = File('${dir.path}/hermes-config-secret.json');
      file.writeAsStringSync('super secret contents ' * 100);
      zeroAndDelete(file);
      expect(file.existsSync(), isFalse);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('zeroAndDelete is best-effort and never throws', () {
    zeroAndDelete(File('/nonexistent/hermes-config-none.json'));
  });
}
