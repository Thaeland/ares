import 'package:flutter_test/flutter_test.dart';

/// NextGen's running progress animates indefinitely. Drain transport and the
/// 120ms controller projection debounce, without waiting for global UI idle.
Future<void> pumpNgD5(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}
