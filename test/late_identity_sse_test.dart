import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_c_chat.dart';
import 'support/ng_migration_d5_pump.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

NgChatController _chat(WidgetTester tester) =>
    tester.widget<NgChatView>(find.byType(NgChatView)).chat;
List<NgTool> _tools(WidgetTester tester) => _chat(
  tester,
).items.whereType<NgAssistantItem>().expand((i) => i.tools).toList();
// The real disclosure removes its tool-row children when collapsed. Inspect
// those production children, not a copied expansion/presentation model.
bool _expanded() => find
    .byWidgetPredicate((w) => w.runtimeType.toString() == '_ToolRow')
    .evaluate()
    .isNotEmpty;
Future<void> _toggle(WidgetTester tester) async {
  await tester.tap(find.textContaining('terminal').first);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<NgMigrationCChat> _open(WidgetTester tester, _Client client) async {
  final fixture = NgMigrationCChat(
    connection: _connection,
    sessionId: 'stored',
    restClient: client,
  );
  addTearDown(() {
    if (!fixture.gateway.isDisposed) fixture.dispose();
  });
  await fixture.chat.open();
  await fixture.pump(tester);
  await pumpNgD5(tester);
  return fixture;
}

Future<void> _send(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const Key('ng-composer-field')),
    'One prompt',
  );
  await tester.pump();
  await tester.tap(find.byTooltip('Send'));
  await pumpNgD5(tester);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    mockChatImageRecovery();
  });
  for (final lateId in [false, true]) {
    testWidgets('NextGen SSE pin follows durable identity and canonical reload '
        'lateId=$lateId', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final client = _Client();
      final fixture = await _open(tester, client);
      await _send(tester);
      client.emit(_tool('running', id: lateId ? null : 'hydrated-tool'));
      await pumpNgD5(tester);
      final first = _tools(tester).single;
      expect(_expanded(), isFalse);
      await _toggle(tester);
      expect(_expanded(), isTrue);
      await _toggle(tester);
      await _toggle(tester);
      client.emit(_tool('progress', id: 'hydrated-tool'));
      await pumpNgD5(tester);
      expect(_tools(tester).single, same(first), reason: 'learn id in place');
      expect(_tools(tester).single.id, 'hydrated-tool');
      expect(_expanded(), isTrue);
      client.emit(_tool('completed', id: 'hydrated-tool'));
      await pumpNgD5(tester);
      expect(_tools(tester).single.running, isFalse);
      expect(_expanded(), isTrue);
      await client.finish();
      await pumpNgD5(tester);
      client.history = [
        {'id': 1, 'role': 'user', 'content': 'One prompt'},
        {
          'id': 2,
          'role': 'tool',
          'tool_call_id': 'hydrated-tool',
          'name': 'terminal',
          'content': 'ok',
        },
        {'id': 3, 'role': 'assistant', 'content': 'Canonical reply'},
      ];
      final state = tester.state(find.byType(NgChatView));
      final reads = client.historyRequests;
      await fixture.chat.reloadTranscript();
      await pumpNgD5(tester);
      expect(client.historyRequests, greaterThan(reads));
      expect(tester.state(find.byType(NgChatView)), same(state));
      expect(
        _expanded(),
        isTrue,
        reason: 'canonical import keeps the live pin',
      );
      expect(_tools(tester).single.id, 'hydrated-tool');
      final canonicalKey = _chat(
        tester,
      ).items.whereType<NgAssistantItem>().first.key;
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.dispose();
      await _open(tester, client);
      expect(
        _expanded(),
        isFalse,
        reason: 'a new visit has no inherited UI pin',
      );
      expect(
        _chat(tester).items.whereType<NgAssistantItem>().first.key,
        canonicalKey,
      );
      await _toggle(tester);
      expect(_expanded(), isTrue);
      expect(_tools(tester).single.id, 'hydrated-tool');
      expect(find.text('Canonical reply'), findsOneWidget);
      expect(client.submissions, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'NextGen SSE learned alias stays evicted after the retention bound',
    (tester) async {
      final client = _Client();
      await _open(tester, client);
      await _send(tester);
      client.emit(_tool('running') + _tool('progress', id: 'late-id'));
      await pumpNgD5(tester);
      expect(_tools(tester).single.id, 'late-id');
      final frames = StringBuffer();
      for (var i = 0; i < 520; i++) {
        frames.write(_token('x'));
        frames.write(_tool('completed', id: 'bulk-$i'));
      }
      client.emit(frames.toString());
      await pumpNgD5(tester);
      client.emit(_token('new call') + _tool('running'));
      await pumpNgD5(tester);
      final before = _tools(tester).toList();
      expect(before.length, lessThanOrEqualTo(512));
      expect(before.any((t) => t.id == 'late-id'), isFalse);
      client.emit(_tool('completed', id: 'late-id'));
      await pumpNgD5(tester);
      expect(_tools(tester), orderedEquals(before));
      expect(_tools(tester).last.running, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await client.finish();
      await pumpNgD5(tester);
    },
  );

  testWidgets(
    'NextGen SSE ambiguous same-name calls do not steal anonymous pins',
    (tester) async {
      final client = _Client();
      await _open(tester, client);
      await _send(tester);
      client.emit(_tool('running'));
      await pumpNgD5(tester);
      final anonymous = _tools(tester).single;
      await _toggle(tester);
      expect(_expanded(), isTrue);
      client.emit(_token('separate group') + _tool('running', id: 'unrelated'));
      await pumpNgD5(tester);
      expect(_tools(tester), hasLength(2));
      expect(_tools(tester).first, same(anonymous));
      expect(_tools(tester).last.id, 'unrelated');
      expect(
        find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ToolRow'),
        findsOneWidget,
        reason: 'a separate call does not inherit the anonymous group pin',
      );
      client.emit(_tool('progress', id: 'ambiguous'));
      await pumpNgD5(tester);
      expect(_tools(tester), hasLength(3));
      expect(_tools(tester).first, same(anonymous));
      expect(_tools(tester).first.id, isNot('ambiguous'));
      expect(_tools(tester).last.id, 'ambiguous');
      expect(_expanded(), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await client.finish();
      await pumpNgD5(tester);
    },
  );
}

String _tool(String status, {String? id}) =>
    'event: hermes.tool.progress\ndata: ${jsonEncode({'tool': 'terminal', 'status': status, 'toolCallId': ?id})}\n\n';
String _token(String text) =>
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': text},
        },
      ],
    })}\n\n';
final _connection = SavedConnection(
  id: 'late-alias-sse',
  label: 'Fixture',
  host: 'fixture.invalid',
  port: 8642,
  apiKey: 'fixture',
);

class _Client extends http.BaseClient {
  final stream = StreamController<List<int>>();
  List<Map<String, dynamic>> history = [];
  int submissions = 0;
  int historyRequests = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'POST') {
      submissions++;
      return http.StreamedResponse(
        stream.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    historyRequests++;
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode({'data': history}))),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  void emit(String text) => stream.add(utf8.encode(text));
  Future<void> finish() async {
    emit('data: [DONE]\n\n');
    await stream.close();
  }
}
