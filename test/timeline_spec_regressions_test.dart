// NextGen replacement for the old Classic append-timeline probes. The
// controlled object is only the remote JSON-RPC peer; projection and rendering
// are production NgChatController/NgChatView.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/dashboard_api_client.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d4_wire_chat.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': true}));

  for (final flag in [
    'response_previewed',
    'response_reused',
    'response_transformed',
  ]) {
    testWidgets(
      'SPEC NextGen receipt keeps reasoning/tool/text identity: $flag',
      (tester) async {
        final submit = Completer<Map<String, dynamic>>();
        final gateway = _gateway((method, params) async {
          if (method == 'prompt.submit') return submit.future;
          return {'ok': true};
        });
        final h = await NgD4ChatHarness.mount(
          tester,
          gateway: gateway,
          sessionId: 'stored-chat',
          open: false,
        );
        addTearDown(() {
          if (!submit.isCompleted) submit.complete({'status': 'accepted'});
        });
        h.chat.runtimeId = 'runtime';

        final sending = h.chat.send('One prompt');
        await pumpNgD4(tester);
        gateway.event('reasoning.delta', {'text': 'R1'}, turnId: 'owned-turn');
        gateway.event('message.delta', {'text': 'A'}, turnId: 'owned-turn');
        gateway.event('message.interim', {
          'text': 'A',
          'already_streamed': true,
        }, turnId: 'owned-turn');
        gateway.event('tool.start', {
          'name': 'read_file',
          'tool_id': 't1',
        }, turnId: 'owned-turn');
        gateway.event('reasoning.delta', {'text': 'R2'}, turnId: 'owned-turn');
        await pumpNgD4(tester);

        final reply = h.chat.items.whereType<NgAssistantItem>().single;
        final key = reply.key;
        expect(reply.reasoning, 'R1R2');
        expect(reply.text, 'A');
        expect(reply.tools.map((tool) => tool.id), ['t1']);
        expect(find.textContaining('R1'), findsWidgets);
        expect(find.text('A'), findsOneWidget);
        expect(find.textContaining('read_file'), findsWidgets);
        // Original append-timeline contract: reasoning on either side of a
        // tool/text run must remain independently ordered, never merged.
        expect(
          find.text('R1'),
          findsOneWidget,
          reason: 'reasoning before text/tool must keep its own run',
        );
        expect(
          find.text('R2'),
          findsOneWidget,
          reason: 'reasoning after the tool must not merge into R1',
        );
        expect(
          tester.getTopLeft(find.text('R1')).dy,
          lessThan(tester.getTopLeft(find.text('A')).dy),
        );
        expect(
          tester.getTopLeft(find.text('A')).dy,
          lessThan(
            tester.getTopLeft(find.textContaining('read_file').first).dy,
          ),
        );
        expect(
          tester.getTopLeft(find.textContaining('read_file').first).dy,
          lessThan(tester.getTopLeft(find.text('R2')).dy),
        );

        gateway.event('message.complete', {
          'text': 'A',
          flag: true,
        }, turnId: 'owned-turn');
        submit.complete({'status': 'accepted'});
        await sending;
        await pumpNgD4(tester);

        final settled = h.chat.items.whereType<NgAssistantItem>().single;
        expect(settled.key, key);
        expect(settled.reasoning, 'R1R2');
        expect(settled.text, 'A');
        expect(settled.tools.map((tool) => tool.id), ['t1']);
        expect(gateway.paramsFor('prompt.submit'), hasLength(1));
        expect(gateway.paramsFor('prompt.submit').single['text'], 'One prompt');
      },
    );
  }

  testWidgets(
    'SPEC NextGen canonical read cannot retire an unproven received projection',
    (tester) async {
      final gateway = _gateway((method, params) async {
        if (method == 'prompt.submit') return {'status': 'accepted'};
        return {'ok': true};
      });
      final h = await NgD4ChatHarness.mount(
        tester,
        gateway: gateway,
        sessionId: 'stored-chat',
        open: false,
      );
      h.chat.runtimeId = 'runtime';

      await h.chat.send('One prompt');
      gateway.event('message.delta', {
        'text': 'Wire reply',
      }, turnId: 'owned-turn');
      gateway.event('tool.start', {
        'name': 'read_file',
        'tool_id': 'optimistic-only',
      }, turnId: 'owned-turn');
      gateway.event('message.complete', {
        'text': 'Wire reply',
      }, turnId: 'owned-turn');
      await pumpNgD4(tester);
      expect(_content(h.chat), [
        'user:One prompt',
        'assistant:Wire reply|optimistic-only',
      ]);

      // reloadTranscript is the real NextGen authoritative history boundary;
      // unlike Classic there is no duplicate toolbar Refresh action.
      gateway.api = _historyApi([
        {'id': 1, 'role': 'user', 'content': 'One prompt'},
        {'id': 2, 'role': 'assistant', 'content': 'Canonical reply'},
      ]);
      await h.chat.reloadTranscript();
      await pumpNgD4(tester);

      expect(
        _content(h.chat),
        [
          'user:One prompt',
          'assistant:Canonical reply|',
          'user:One prompt',
          'assistant:Wire reply|optimistic-only',
        ],
        reason:
            'Full canonical history precedes the received run; text '
            'similarity or a later saved answer does not prove its row receipt.',
      );
      expect(find.text('Canonical reply'), findsOneWidget);
      expect(find.text('Wire reply'), findsOneWidget);
      expect(find.textContaining('optimistic-only'), findsWidgets);
      expect(gateway.paramsFor('prompt.submit'), hasLength(1));
    },
  );
}

NgD4ScriptedGateway _gateway(NgD4Call call) => NgD4ScriptedGateway(
  SavedConnection(
    id: 'spec-timeline-review',
    label: 'Fixture',
    host: 'fixture.invalid',
    port: 8642,
    apiKey: 'test',
    desktopGatewayUrl: 'http://fixture.invalid:8642',
    singleLogin: true,
    signInMethod: 'none',
    deploymentToken: 'timeline-token',
  ),
  onCall: call,
  dashboard: _historyApi(const []).dashboard,
);

List<String> _content(NgChatController chat) => [
  for (final item in chat.items)
    switch (item) {
      NgUserItem() => 'user:${item.text}',
      NgAssistantItem() =>
        'assistant:${item.text}|${item.tools.map((tool) => tool.id).join(',')}',
      _ => 'other:${item.runtimeType}',
    },
];

DashboardApiClient _historyApi(List<Map<String, dynamic>> rows) =>
    DashboardApiClient.withDashboard(
      DashboardClient(
        host: 'fixture.invalid',
        port: 8642,
        deploymentToken: 'timeline-token',
        httpClient: MockClient((request) async {
          expect(request.headers['authorization'], 'Bearer timeline-token');
          return http.Response(
            jsonEncode({'data': rows}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
    );
