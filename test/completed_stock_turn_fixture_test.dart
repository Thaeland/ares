import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/ws_client.dart';

import 'support/completed_stock_turn.dart';

void main() {
  test('absent completed transport fixture stays absent', () {
    expect(completedStockTurn(null), isNull);
  });

  test(
    'completed fixture preserves callback arguments and correlated lifecycle',
    () async {
      final events = <StreamEvent>[];
      var sent = 0;
      final submit = completedStockTurn(({
        required sessionId,
        required text,
        required onEvent,
        required onSent,
      }) async {
        expect(sessionId, 'session-a');
        expect(text, 'hello');
        onSent();
        expect(sent, 1);
        expect(events.map((event) => event.type), ['message.start']);
      });
      await submit!(
        sessionId: 'session-a',
        text: 'hello',
        onEvent: events.add,
        onSent: () => sent++,
      );
      expect(sent, 1);
      expect(events.map((event) => event.type), ['message.start', 'turn.end']);
      expect(events.first.turnId, isNotEmpty);
      expect(events.last.turnId, events.first.turnId);
      expect(events.last.data, {'status': 'completed'});
    },
  );

  test(
    'a failed fixture operation never fabricates a completed turn',
    () async {
      final events = <StreamEvent>[];
      final failure = StateError('transport failed');
      final submit = completedStockTurn(({
        required sessionId,
        required text,
        required onEvent,
        required onSent,
      }) async {
        onSent();
        throw failure;
      });
      await expectLater(
        submit!(
          sessionId: 'session-a',
          text: 'hello',
          onEvent: events.add,
          onSent: () {},
        ),
        throwsA(same(failure)),
      );
      expect(events.map((event) => event.type), ['message.start']);
    },
  );
}
