// Retained expansion/append-run/canonical-reopen contracts on real NextGen.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/services/verbose_mode_preference.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_c_chat.dart';
import 'support/ng_migration_d1_chat.dart';

class _Remote {
  _Remote() {
    gateway = NgD1Gateway(
      DashboardClient(
        host: 'fixture.invalid',
        proxied: true,
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/messages')) historyRequests++;
          return http.Response(jsonEncode({'data': history}), 200);
        }),
      ),
    );
    fixture = NgMigrationCChat.withGateway(gateway, sessionId: 'stored-chat');
    fixture.chat.runtimeId = 'rt-1';
    gateway.handlers['session.resume'] = (_) => {
      'session_id': 'rt-1',
      'running': fixture.chat.running,
    };
    gateway.handlers['prompt.submit'] = (p) {
      expect(p['session_id'], 'rt-1');
      expect(p['text'], 'One prompt');
      submits++;
      return {'status': 'started'};
    };
  }
  late final NgD1Gateway gateway;
  late final NgMigrationCChat fixture;
  List<Map<String, dynamic>> history = [];
  int historyRequests = 0;
  int submits = 0;
  void event(String type, Map<String, dynamic> data) =>
      gateway.debugEmit(StreamEvent(type: type, data: data, sessionId: 'rt-1'));
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump();
  }
}

Future<void> _open(
  WidgetTester tester,
  _Remote remote, {
  bool reload = false,
}) async {
  if (reload) unawaited(remote.fixture.chat.open());
  await remote.fixture.pump(tester);
  await _frames(tester);
}

Future<void> _send(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const ValueKey('ng-composer-field')),
    'One prompt',
  );
  await tester.pump();
  await tester.tap(
    find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Send'),
  );
  await _frames(tester);
}

List<String> _labels(_Remote remote) => [
  for (final item in remote.fixture.chat.items)
    ...switch (item) {
      NgUserItem() => [item.text],
      NgAssistantItem() => [
        if (item.reasoning.isNotEmpty) 'reasoning:${item.reasoning}',
        for (final tool in item.tools) tool.id,
        if (item.text.isNotEmpty) item.text,
      ],
      _ => <String>[],
    },
];

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    verboseModeEnabled.value = false;
  });
  for (final reasoning in [true, false]) {
    testWidgets(
      'QUALITY explicit expansion resets on actual route disposal but retained bodies and identities survive: reasoning=$reasoning',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1000, 2400));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final remote = _Remote();
        addTearDown(remote.fixture.dispose);
        await _open(tester, remote);
        await _send(tester);
        remote.event('message.delta', {'text': 'A'});
        remote.event('reasoning.delta', {'text': 'Exposed R'});
        remote.event('tool.start', {
          'name': 'read_file',
          'tool': 'read_file',
          'tool_id': 't1',
        });
        await _frames(tester);
        Finder header() => find
            .ancestor(
              of: reasoning
                  ? find.byIcon(Icons.psychology_outlined)
                  : find.text('read_file').first,
              matching: find.byType(InkWell),
            )
            .first;
        bool expanded() => find
            .descendant(of: header(), matching: find.byIcon(Icons.expand_less))
            .evaluate()
            .isNotEmpty;
        final keys = remote.fixture.chat.items.map((item) => item.key).toList();
        expect(expanded(), isFalse);
        await tester.tap(header());
        await _frames(tester);
        expect(expanded(), isTrue);
        final bodies = _labels(remote);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        remote.event('message.delta', {'text': 'B'});
        await _frames(tester);
        await _open(tester, remote);
        expect(remote.fixture.chat.items.map((item) => item.key), keys);
        expect(_labels(remote).join(' '), contains('Exposed R'));
        expect(bodies.join(' '), contains('Exposed R'));
        expect(
          expanded(),
          isFalse,
          reason:
              'manual disclosure override resets only on actual view disposal',
        );
        expect(remote.submits, 1);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  for (final flag in [
    'response_previewed',
    'response_reused',
    'response_transformed',
  ]) {
    testWidgets(
      'SPEC preview keeps append reasoning receipt runs: $flag',
      (tester) async {
        final remote = _Remote();
        addTearDown(remote.fixture.dispose);
        await _open(tester, remote);
        await _send(tester);
        remote.event('reasoning.delta', {'text': 'R1'});
        remote.event('message.delta', {'text': 'A'});
        remote.event('message.interim', {
          'text': 'A',
          'already_streamed': true,
        });
        remote.event('tool.start', {
          'name': 'read_file',
          'tool': 'read_file',
          'tool_id': 't1',
        });
        remote.event('reasoning.delta', {'text': 'R2'});
        await _frames(tester);
        final before = _labels(remote);
        final keys = remote.fixture.chat.items.map((item) => item.key).toList();
        remote.event('message.complete', {'text': 'A', flag: true});
        await _frames(tester);
        final after = _labels(remote);
        expect(before, [
          'One prompt',
          'reasoning:R1',
          'A',
          't1',
          'reasoning:R2',
        ]);
        expect(
          after,
          before,
          reason:
              'completion cannot merge/reorder reasoning across text and a tool',
        );
        expect(remote.fixture.chat.items.map((item) => item.key), keys);
        expect(remote.submits, 1);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  testWidgets(
    'SPEC latest route hydration retains independent received presentation without guessing a saved match',
    (tester) async {
      final remote = _Remote();
      addTearDown(remote.fixture.dispose);
      await _open(tester, remote);
      await _send(tester);
      remote.event('message.delta', {'text': 'Wire reply'});
      remote.event('tool.start', {
        'name': 'read_file',
        'tool': 'read_file',
        'tool_id': 'optimistic-only',
      });
      remote.event('message.complete', {'text': 'Wire reply'});
      await _frames(tester);
      expect(remote.fixture.chat.running, isFalse);
      final before = _labels(remote);
      final reads = remote.historyRequests;
      remote.history = [
        {'id': 1, 'role': 'user', 'content': 'One prompt'},
        {'id': 2, 'role': 'assistant', 'content': 'Canonical reply'},
      ];
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await _open(tester, remote, reload: true);
      expect(remote.historyRequests, greaterThan(reads));
      expect(before, ['One prompt', 'Wire reply', 'optimistic-only']);
      expect(
        _labels(remote),
        [
          'One prompt',
          'Canonical reply',
          'One prompt',
          'Wire reply',
          'optimistic-only',
        ],
        reason:
            'full saved C precedes independently retained R until persistence is proven',
      );
      expect(remote.submits, 1);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
