// UNRECONCILED POLICY (second adaptation layer; original case IDs retained).
// Raw: p2a-unreconciled-_flkt2h9/raw/base.tar::test/chat_history_widget_test.dart
// Base 4a53e32 blob d9ab33d2ecc9b84ed810f8d6da3ec2e4e6918cbb; SHA256 1c6a3e4307b3ec1cd87d4f34f5da73a4811de1af67f7ea2e08fd35e83837b8b1.
// See docs/unreconciled-output/ORACLE_MIGRATION.md; unchanged safety remains binding.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'support/ng_migration_c_chat.dart';
import 'support/ng_migration_d1_wire.dart';
import 'support/ng_migration_d1_api.dart';
import 'dart:io';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/pump_chat_updates.dart';

class _HistoryHttpClient extends http.BaseClient {
  _HistoryHttpClient(this.rows);

  List<Map<String, dynamic>> rows;
  final List<int> offsets = [];
  final List<Uri> requests = [];
  Completer<void>? responseGate;
  bool failNextRequest = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'GET' &&
        request.url.path == '/api/sessions/stored-history-fixture') {
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            jsonEncode({
              'session': {'id': 'stored-history-fixture', 'archived': false},
            }),
          ),
        ),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    if (request.method != 'GET' || !request.url.path.endsWith('/messages')) {
      return http.StreamedResponse(Stream.value(utf8.encode('{}')), 404);
    }
    requests.add(request.url);
    final gate = responseGate;
    if (gate != null) await gate.future;
    if (failNextRequest) {
      failNextRequest = false;
      return http.StreamedResponse(Stream.value(utf8.encode('{}')), 503);
    }

    final offset = int.parse(request.url.queryParameters['offset'] ?? '0');
    offsets.add(offset);
    final end = rows.length - offset;
    final page = end <= 0
        ? <Map<String, dynamic>>[]
        : rows.sublist(
            (end -
                    int.parse(
                      request.url.queryParameters['limit'] ?? '$ngHistoryPage',
                    ))
                .clamp(0, end),
            end,
          );
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode({'data': page}))),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

List<Map<String, dynamic>> _toolHeavyRows(int lastToolId) => [
  {'id': 1, 'role': 'user', 'content': 'Earlier question'},
  {'id': 2, 'role': 'assistant', 'content': 'Earlier answer'},
  for (var id = 3; id <= lastToolId; id++)
    {
      'id': id,
      'role': 'tool',
      'name': 'fixture_tool',
      'tool_call_id': 'tool-$id',
      'content': 'Tool output $id',
    },
];

Future<void> _chat(
  WidgetTester tester,
  _HistoryHttpClient client, {
  Key? key,
}) async {
  final gateway = NgMigrationD1ApiGateway(
    ApiClient(
      baseUrl: 'http://history.fixture',
      apiKey: 'fixture-key',
      httpClient: client,
    ),
  );
  final fixture = NgMigrationCChat.withGateway(
    gateway,
    sessionId: 'stored-history-fixture',
    title: 'History fixture',
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });
  unawaited(fixture.chat.open());
  await fixture.pump(tester);
  await pumpChatUpdates(tester);
}

NgChatController _owner(WidgetTester tester) =>
    tester.widget<NgChatView>(find.byType(NgChatView)).chat;
Future<void> _refresh(WidgetTester tester) async {
  unawaited(_owner(tester).open());
  await pumpChatUpdates(tester);
}

class _HistoryServer extends BindingServer {
  _HistoryServer(super.server, this.history);
  final _HistoryHttpClient history;
  static Future<_HistoryServer> start(_HistoryHttpClient history) async {
    final server = _HistoryServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      history,
    )..creates = 1;
    server.server.listen(server.handle);
    return server;
  }

  @override
  Future<void> handle(HttpRequest request) async {
    if (request.uri.path.endsWith('/messages')) {
      final response = await history.send(
        http.Request('GET', request.requestedUri),
      );
      request.response.statusCode = response.statusCode;
      request.response.headers.contentType = ContentType.json;
      await request.response.addStream(response.stream);
      await request.response.close();
      return;
    }
    await super.handle(request);
  }
}

void main() {
  setUp(mockChatImageRecovery);
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': true}));

  for (final width in [390.0, 1050.0]) {
    testWidgets(
      'Classic mounted transcript find and prompt jump at $width',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 780));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final client = _HistoryHttpClient([
          for (int i = 0; i < 22; i++) ...[
            {
              'id': i * 2 + 1,
              'role': 'user',
              'content': i == 0
                  ? 'Target first Target'
                  : i == 21
                  ? 'Target last'
                  : 'Prompt $i',
            },
            {'id': i * 2 + 2, 'role': 'assistant', 'content': 'Reply $i'},
          ],
        ]);
        await _chat(tester, client);
        await pumpChatUpdates(tester);
        if (width > 1000) {
          await tester.tap(find.byType(TextField).last);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        } else {
          await tester.tap(find.byTooltip('Find in transcript'));
        }
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('transcript-query')),
          'Target',
        );
        await tester.pumpAndSettle();
        expect(find.text('1/3'), findsOneWidget);
        expect(find.text('Target first Target').hitTestable(), findsOneWidget);
        await tester.tap(find.byTooltip('Next match'));
        await tester.pumpAndSettle();
        expect(find.text('2/3'), findsOneWidget);
        await tester.tap(find.byTooltip('Next match'));
        await tester.pumpAndSettle();
        expect(find.text('3/3'), findsOneWidget);
        expect(find.text('Target last').hitTestable(), findsOneWidget);
        await tester.tap(find.byTooltip('Previous match'));
        await tester.pumpAndSettle();
        expect(find.text('Target first Target').hitTestable(), findsOneWidget);
        await tester.tap(find.byTooltip('Prompt timeline'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, 'Prompt 2'));
        await tester.pumpAndSettle();
        expect(find.text('Prompt 2').hitTestable(), findsOneWidget);
        await tester.tap(find.byTooltip('Close find'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('transcript-query')), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await _chat(tester, client);
        await pumpChatUpdates(tester);
        expect(find.text('Prompt 2').hitTestable(), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  for (final verbose in [false, true]) {
    testWidgets(
      'persisted times survive refresh and reopen verbose=$verbose',
      (tester) async {
        SharedPreferences.setMockInitialValues({'verbose_mode': verbose});
        await tester.binding.setSurfaceSize(const Size(800, 1800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final client = _HistoryHttpClient([
          {
            'id': 1,
            'role': 'user',
            'content': 'Recorded question',
            'timestamp': 1718456700,
          },
          {
            'id': 2,
            'role': 'assistant',
            'content': 'Recorded reply',
            'timestamp': 1718456760.125,
            'completed': true,
          },
          {'id': 3, 'role': 'user', 'content': 'No recorded time'},
          {
            'id': 4,
            'role': 'assistant',
            'content': 'Invalid recorded time',
            'timestamp': 'not a time',
            'completed': true,
          },
        ]);
        await _chat(tester, client, key: const ValueKey('timed-first'));
        await pumpChatUpdates(tester);
        final footers = find.byWidgetPredicate(
          (w) =>
              w.key == const ValueKey('ng-user-time') ||
              w.key == const ValueKey('ng-reply-time'),
        );
        expect(footers, findsNWidgets(2));
        final labels = tester
            .widgetList<Text>(footers)
            .map((w) => w.data)
            .toList();
        await tester.pump(const Duration(hours: 3));
        final reads = client.requests.length;
        await _refresh(tester);
        await pumpChatUpdates(tester);
        expect(client.requests.length, greaterThan(reads));
        expect(tester.widgetList<Text>(footers).map((w) => w.data), labels);
        await tester.pumpWidget(const SizedBox.shrink());
        await _chat(tester, client, key: const ValueKey('timed-reopen'));
        await pumpChatUpdates(tester);
        expect(footers, findsNWidgets(2));
        expect(tester.widgetList<Text>(footers).map((w) => w.data), labels);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }

  testWidgets('tool-heavy reopen restores earlier bubbles; sliding refresh '
      'retains them and adds the completed reply', (tester) async {
    final client = _HistoryHttpClient(_toolHeavyRows(124));
    await _chat(tester, client, key: const ValueKey('first-open'));
    await pumpChatUpdates(tester);
    expect(client.offsets, [0, ngHistoryPage, 2 * ngHistoryPage]);
    expect(find.text('Earlier question'), findsOneWidget);
    expect(find.text('Earlier answer'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await _chat(tester, client, key: const ValueKey('reopen'));
    await pumpChatUpdates(tester);
    expect(client.offsets, [
      0,
      ngHistoryPage,
      2 * ngHistoryPage,
      0,
      ngHistoryPage,
      2 * ngHistoryPage,
    ]);
    expect(find.text('Earlier question'), findsOneWidget);

    client.rows = [
      ...client.rows,
      for (var id = 125; id <= 184; id++)
        {
          'id': id,
          'role': 'tool',
          'name': 'fixture_tool',
          'tool_call_id': 'tool-$id',
          'content': 'Tool output $id',
        },
      {'id': 185, 'role': 'assistant', 'content': 'Completed answer'},
    ];
    final priorOffsets = client.offsets.length;
    await _refresh(tester);
    await pumpChatUpdates(tester);
    expect(client.offsets[priorOffsets], 0);
    expect(find.text('Earlier question'), findsOneWidget);
    expect(find.text('Earlier answer'), findsOneWidget);
    // Source labels and collapsed metadata change the visible row heights.
    // Verify the retained final row through the real lazy list, not a viewport
    // assumption that every bubble fits at once.
    await tester.scrollUntilVisible(
      find.text('Completed answer'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Completed answer'), findsOneWidget);
  }, timeout: const Timeout(Duration(seconds: 45)));

  testWidgets(
    'refresh keeps dialogue visible while loading and on failure',
    (tester) async {
      final client = _HistoryHttpClient([
        {'id': 1, 'role': 'user', 'content': 'Keep this question'},
        {'id': 2, 'role': 'assistant', 'content': 'Keep this answer'},
      ]);
      await _chat(tester, client);
      await pumpChatUpdates(tester);
      expect(find.text('Keep this question'), findsOneWidget);

      final gate = client.responseGate = Completer<void>();
      await _refresh(tester);
      await tester.pump();
      expect(find.text('Keep this question'), findsOneWidget);
      expect(_owner(tester).loadingHistory, isTrue);

      client.failNextRequest = true;
      gate.complete();
      await pumpChatUpdates(tester);
      expect(find.text('Keep this question'), findsOneWidget);
      expect(find.text('Keep this answer'), findsOneWidget);
      expect(_owner(tester).historyError, isNotNull);
      expect(find.text(_owner(tester).historyError!), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'bounded open exposes Load more and fetches older conversation',
    (tester) async {
      final client = _HistoryHttpClient(_toolHeavyRows(612));
      await _chat(tester, client);
      await pumpChatUpdates(tester);
      expect(client.offsets, [
        for (
          var offset = 0;
          offset < 5 * ngHistoryPage;
          offset += ngHistoryPage
        )
          offset,
      ]);
      expect(find.text('Earlier question'), findsNothing);

      // NextGen pages on scroll, not the Classic Load more row.
      for (
        var i = 0;
        i < 12 &&
            !_owner(tester).items.whereType<NgUserItem>().any(
              (item) => item.text == 'Earlier question',
            );
        i++
      ) {
        await _owner(tester).loadOlder();
        await pumpChatUpdates(tester);
      }
      expect(client.offsets.last, 10 * ngHistoryPage);
      expect(find.text('Earlier question'), findsOneWidget);
      expect(find.text('Earlier answer'), findsOneWidget);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'reattach keeps backfilled bubbles when its latest page slides',
    (tester) async {
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      final client = _HistoryHttpClient(_toolHeavyRows(124));
      final server = (await tester.runAsync(
        () => _HistoryServer.start(client),
      ))!;
      final fixture = NgMigrationCChat(
        connection: server.connection,
        sessionId: 'stored',
        title: 'History fixture',
      );
      try {
        fixture.gateway.start();
        var opened = false;
        unawaited(fixture.chat.open().then((_) => opened = true));
        await fixture.pump(tester);
        await widgetUntil(
          tester,
          () => opened && fixture.chat.runtimeId != null,
        );
        debugPrint(
          'NG history reconnect open offsets=${client.offsets} historyError=${fixture.chat.historyError} items=${fixture.chat.items.map((i) => switch (i) {
            NgUserItem() => i.text,
            NgAssistantItem() => i.text,
            _ => i.key,
          }).toList()}',
        );
        expect(find.text('Earlier question'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('ng-composer-field')),
          'Pending prompt',
        );
        await tester.pump();
        await tester.tap(
          find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Send'),
        );
        await widgetUntil(tester, () => server.prompts.length == 1);
        server.event('message.delta', {
          'text': 'Detached partial',
        }, turnId: 'wire-1');
        await tester.runAsync(() async {
          for (final socket in List.of(server.sockets)) {
            await socket.close();
          }
        });
        await tester.pump();
        expect(
          fixture.chat.running,
          isTrue,
          reason: 'transport departure is not a turn terminal',
        );
        client.rows = [
          ...client.rows,
          for (var id = 125; id <= 184; id++)
            {
              'id': id,
              'role': 'tool',
              'name': 'fixture_tool',
              'tool_call_id': 'tool-$id',
              'content': 'Tool output $id',
            },
          {'id': 185, 'role': 'assistant', 'content': 'Detached final reply'},
        ];
        server.running = false;
        final resumes = server.resumes;
        await tester.pump(const Duration(seconds: 3));
        await widgetUntil(
          tester,
          () => server.resumes > resumes && !fixture.chat.running,
        );
        expect(
          server.prompts.map((p) => p['text']),
          ['Pending prompt'],
          reason: 'reconnection must never replay a submitted prompt',
        );
        expect(
          client.offsets.where((offset) => offset == 0).length,
          greaterThan(1),
        );
        expect(
          client.requests.every(
            (uri) =>
                uri.queryParameters['limit'] == '$ngHistoryPage' &&
                uri.queryParameters['order'] == 'latest',
          ),
          isTrue,
        );
        final texts = fixture.chat.items
            .map(
              (item) => switch (item) {
                NgUserItem() => item.text,
                NgAssistantItem() => item.text,
                _ => '',
              },
            )
            .toList();
        expect(
          texts,
          containsAll([
            'Earlier question',
            'Earlier answer',
            'Detached final reply',
          ]),
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.dispose();
        await tester.runAsync(server.close);
        HttpOverrides.global = overrides;
        await tester.pump(const Duration(seconds: 21));
      }
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
