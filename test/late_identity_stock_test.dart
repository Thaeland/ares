// NextGen's canonical tool protocol requires a stable tool_id at start. The
// removed Classic presentation layer used anonymous local identities and late
// binding; these tests map those safety requirements to the real canonical
// controller and keep the old retention budgets as executable product probes.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d6_chat.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': true}));

  testWidgets('canonical anonymous tool frames cannot steal a later tool ID', (
    tester,
  ) async {
    final h = await _mount(tester);
    _event(h, 'message.start', const {});
    _event(h, 'tool.start', const {'name': 'terminal'});
    _event(h, 'tool.progress', const {
      'name': 'terminal',
      'tool_id': 'late-id',
      'detail': 'bound ID',
    });
    await pumpD6(tester);
    expect(_tools(h.chat), isEmpty, reason: 'anonymous starts are inert');

    _event(h, 'tool.start', const {'name': 'terminal', 'tool_id': 'new-call'});
    _event(h, 'tool.complete', const {
      'name': 'terminal',
      'tool_id': 'late-id',
      'summary': 'late terminal',
    });
    await pumpD6(tester);

    expect(_tools(h.chat).map((tool) => tool.id), ['new-call', 'late-id']);
    expect(_tool(h.chat, 'new-call').running, isTrue);
    expect(_tool(h.chat, 'late-id').running, isFalse);
    expect(_tool(h.chat, 'late-id').summary, 'late terminal');
  });

  for (final remount in [false, true]) {
    testWidgets(
      'durable tool hydration keeps correlation and resets only expansion remount=$remount',
      (tester) async {
        final history = _history(output: 'summary\nOUTPUT_SENTINEL');
        var h = await _mount(tester);
        _event(h, 'message.start', const {});
        _event(h, 'tool.start', const {
          'name': 'terminal',
          'tool_id': 'hydrated-tool',
        });
        _event(h, 'tool.complete', const {
          'name': 'terminal',
          'tool_id': 'hydrated-tool',
          'result_text': 'live output',
        });
        _event(h, 'message.complete', const {
          'text': 'Wire reply',
          'status': 'completed',
        });
        await pumpD6(tester);
        await tester.tap(find.text('terminal').hitTestable());
        await tester.pumpAndSettle();
        expect(find.textContaining('live output'), findsOneWidget);

        // The same controller receives its durable projection after the live
        // receipt. Correlation and this visit's disclosure choice survive.
        h.chat.debugApplyHistory(history);
        await pumpD6(tester);
        expect(
          _tool(h.chat, 'hydrated-tool').output,
          'summary\nOUTPUT_SENTINEL',
        );
        expect(find.textContaining('OUTPUT_SENTINEL'), findsOneWidget);

        if (remount) {
          await tester.pumpWidget(const SizedBox.shrink());
          h.dispose();
          h = await _mount(tester, history: history);
          expect(find.textContaining('OUTPUT_SENTINEL'), findsNothing);
          await tester.tap(find.text('terminal').hitTestable());
          await tester.pumpAndSettle();
          expect(find.textContaining('OUTPUT_SENTINEL'), findsOneWidget);
        }
        expect(_tool(h.chat, 'hydrated-tool').running, isFalse);
        expect(
          _tool(h.chat, 'hydrated-tool').output,
          'summary\nOUTPUT_SENTINEL',
        );
        expect(find.text('Canonical reply'), findsOneWidget);
      },
    );
  }

  testWidgets('separate canonical IDs never inherit another tool expansion', (
    tester,
  ) async {
    final h = await _mount(tester);
    _event(h, 'message.start', const {});
    _event(h, 'tool.start', const {'name': 'terminal', 'tool_id': 'first'});
    _event(h, 'tool.start', const {'name': 'terminal', 'tool_id': 'second'});
    _event(h, 'tool.complete', const {
      'name': 'terminal',
      'tool_id': 'ambiguous-call',
    });
    await pumpD6(tester);
    expect(_tools(h.chat).map((tool) => tool.id), [
      'first',
      'second',
      'ambiguous-call',
    ]);
    expect(_tool(h.chat, 'first').running, isTrue);
    expect(_tool(h.chat, 'second').running, isTrue);
    expect(_tool(h.chat, 'ambiguous-call').running, isFalse);
  });

  testWidgets(
    'stock multi-turn saturation stays within the inherited 1024 run budget',
    (tester) async {
      final h = await _mount(tester);
      _event(h, 'message.start', const {});
      for (var i = 0; i < 100; i++) {
        _event(h, 'message.delta', {'text': i == 0 ? 'EVICTED_OLD_TEXT' : 'x'});
        _event(h, 'tool.complete', {'name': 'terminal', 'tool_id': 'turn1-$i'});
      }
      _event(h, 'turn.end', const {'status': 'completed'});
      _event(h, 'message.start', const {});
      for (var i = 0; i < 1700; i++) {
        _event(h, 'message.delta', const {'text': 'y'});
        _event(h, 'tool.start', {'name': 'terminal', 'tool_id': 'turn2-$i'});
      }
      await pumpD6(tester);

      expect(
        _runCount(h.chat),
        lessThanOrEqualTo(1024),
        reason: 'the removed Classic cap remains a NextGen memory contract',
      );
      expect(
        h.chat.items.whereType<NgAssistantItem>().any(
          (item) => item.text.contains('EVICTED_OLD_TEXT'),
        ),
        isFalse,
      );

      final retained = _tools(h.chat).last.id;
      final before = _runCount(h.chat);
      _event(h, 'tool.complete', const {
        'name': 'terminal',
        'tool_id': 'turn1-0',
      });
      _event(h, 'tool.complete', const {
        'name': 'terminal',
        'tool_id': 'evicted-current',
      });
      _event(h, 'tool.complete', const {
        'name': 'terminal',
        'tool_id': 'unknown-completed-only',
      });
      _event(h, 'tool.complete', {
        'name': 'terminal',
        'tool_id': retained,
        'summary': 'valid update',
      });
      await pumpD6(tester);
      expect(_runCount(h.chat), before);
      expect(_tool(h.chat, retained).summary, 'valid update');
      expect(_tools(h.chat).any((tool) => tool.id == 'turn1-0'), isFalse);
      expect(
        _tools(h.chat).any(
          (tool) => const {
            'evicted-current',
            'unknown-completed-only',
          }.contains(tool.id),
        ),
        isFalse,
      );
      _event(h, 'tool.start', const {
        'name': 'terminal',
        'tool_id': 'fresh-running',
      });
      _event(h, 'tool.complete', const {
        'name': 'terminal',
        'tool_id': 'fresh-running',
      });
      await pumpD6(tester);
      expect(_tool(h.chat, 'fresh-running').running, isFalse);
      expect(_runCount(h.chat), lessThanOrEqualTo(1024));
    },
  );

  testWidgets('tool input and output retain bounded canonical data', (
    tester,
  ) async {
    final h = await _mount(tester);
    final huge = 'z' * 30000;
    _event(h, 'message.start', const {});
    _event(h, 'tool.start', {
      'name': 'terminal',
      'tool_id': 'bounded',
      'args_text': huge,
    });
    _event(h, 'tool.complete', {
      'name': 'terminal',
      'tool_id': 'bounded',
      'result_text': huge,
    });
    await pumpD6(tester);
    final tool = _tool(h.chat, 'bounded');
    expect(tool.input!.length, ngStoredToolChars + 1);
    expect(tool.output!.length, ngStoredToolChars + 1);
    expect(tool.input, endsWith('…'));
    expect(tool.output, endsWith('…'));
  });

  testWidgets(
    'stock newest-text budget remains bounded across interim scopes',
    (tester) async {
      final h = await _mount(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      _event(h, 'message.start', const {});
      for (var i = 0; i < 5; i++) {
        final value =
            '${i == 0 ? 'EVICTED_PREFIX' : 'MARK$i'}'
            '${' ' * 300000}'
            '${i == 4 ? 'LATEST_SUFFIX' : ' END$i'}';
        _event(h, 'message.delta', {'text': value});
        if (i < 4) {
          _event(h, 'message.interim', {
            'text': value,
            'already_streamed': true,
          });
        }
      }
      await pumpD6(tester);
      String retainedText() => h.chat.items
          .whereType<NgAssistantItem>()
          .map((item) => item.text)
          .join();
      final text = retainedText();
      expect(text.length, lessThanOrEqualTo(1048576));
      expect(text, isNot(contains('EVICTED_PREFIX')));
      expect(text, endsWith('LATEST_SUFFIX'));
      _event(h, 'message.delta', const {'text': 'tail'});
      await pumpD6(tester);
      final after = retainedText();
      expect(after.length, lessThanOrEqualTo(1048576));
      expect(after, endsWith('tail'));
    },
  );
}

final _connection = SavedConnection(
  id: 'spec-timeline-review',
  label: 'Fixture',
  host: 'fixture.invalid',
  port: 8642,
  apiKey: 'spec-fixture',
  desktopGatewayUrl: 'http://fixture.invalid:8642',
  singleLogin: true,
  signInMethod: 'none',
);

Future<D6ChatFixture> _mount(
  WidgetTester tester, {
  List<Map<String, dynamic>> history = const [],
}) => D6ChatFixture.mount(
  tester,
  gateway: D6Gateway(_connection),
  history: history,
);

void _event(D6ChatFixture h, String type, Map<String, dynamic> data) {
  (h.gateway as D6Gateway).event(type, data, sessionId: 'runtime-stored-chat');
}

List<NgTool> _tools(NgChatController chat) => chat.items
    .whereType<NgAssistantItem>()
    .expand((item) => item.tools)
    .toList();

NgTool _tool(NgChatController chat, String id) =>
    _tools(chat).singleWhere((tool) => tool.id == id);

int _runCount(NgChatController chat) =>
    chat.items.whereType<NgAssistantItem>().fold<int>(
      0,
      (count, item) => count + (item.text.isEmpty ? 0 : 1) + item.tools.length,
    );

List<Map<String, dynamic>> _history({required String output}) => [
  {'id': 1, 'role': 'user', 'content': 'One prompt'},
  {
    'id': 2,
    'role': 'assistant',
    'content': '',
    'tool_calls': [
      {
        'id': 'hydrated-tool',
        'function': {'name': 'terminal', 'arguments': '{}'},
      },
    ],
  },
  {'id': 3, 'role': 'tool', 'tool_call_id': 'hydrated-tool', 'content': output},
  {'id': 4, 'role': 'assistant', 'content': 'Canonical reply'},
];
