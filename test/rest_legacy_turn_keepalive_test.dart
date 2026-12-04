// Regression tests for issue #225: an API-server (REST SSE) send must
// register as app-wide turn activity so Settings → Background work can
// engage the foreground service on the stock-gateway transport. Before
// this fix the only writers of stock-turn activity
// (beginLegacyTurn/endLegacyTurn) had no production caller and REST sends
// never registered, so the keep-alive was a no-op on exactly the transport
// the app ships against.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_home.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/pump_chat_updates.dart';

void main() {
  setUp(mockChatImageRecovery);
  setUp(() {
    SharedPreferences.setMockInitialValues({
      NextGenPreferences.reopenKey: false,
    });
    FlutterSecureStorage.setMockInitialValues({});
    nextGenOngoingActivities.value = const [];
  });

  testWidgets(
    'REST send registers app-wide turn activity until the stream settles',
    (tester) async {
      final client = _SseClient();
      await _pumpApiChat(tester, client, 'settle');
      await tester.enterText(
        find.byKey(const ValueKey('ng-composer-field')),
        'Long REST turn',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      for (var i = 0; i < 40 && !client.started.isCompleted; i++) {
        await pumpChatUpdates(tester);
      }
      expect(client.started.isCompleted, isTrue);
      expect(
        nextGenOngoingActivities.value.isNotEmpty,
        isTrue,
        reason:
            'a stock-gateway API-server send must register as turn '
            'activity while the SSE stream is in flight (issue #225)',
      );
      client.emit('${_token('A')}data: [DONE]\n\n');
      await pumpChatUpdates(tester);
      expect(nextGenOngoingActivities.value.isNotEmpty, isFalse);
      expect(client.requests, 1, reason: 'settle must not replay the prompt');
    },
  );

  testWidgets('REST disconnect never overwrites a newer composer revision', (
    tester,
  ) async {
    final client = _SseClient();
    await _pumpApiChat(tester, client, 'newer-draft');
    final field = find.byKey(const ValueKey('ng-composer-field'));
    await tester.enterText(field, 'Original interrupted prompt');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    // The active NextGen turn animates indefinitely: wait only for its wire
    // admission, not global animation idle.
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    }
    expect(client.started.isCompleted, isTrue);
    expect(client.requests, 1);
    await tester.enterText(field, 'Newer unsent draft');
    await tester.pump();
    client.stream.addError(http.ClientException('Connection closed'));
    client.stream.close();
    await pumpChatUpdates(tester);
    expect(nextGenOngoingActivities.value, isEmpty);
    expect(
      tester.widget<TextField>(field).controller!.text,
      'Newer unsent draft',
    );
    expect(client.requests, 1);
  });

  testWidgets('mid-turn SSE disconnect releases the REST turn registration', (
    tester,
  ) async {
    final client = _SseClient();
    await _pumpApiChat(tester, client, 'drop');
    await tester.enterText(
      find.byKey(const ValueKey('ng-composer-field')),
      'Interrupted REST turn',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    for (var i = 0; i < 40 && !client.started.isCompleted; i++) {
      await pumpChatUpdates(tester);
    }
    expect(client.started.isCompleted, isTrue);
    expect(nextGenOngoingActivities.value.isNotEmpty, isTrue);
    // The issue's exact failure: the server reads the dropped socket as an
    // interrupt and the client reports "Connection closed while receiving
    // data". The registration must be released by the same settle.
    client.stream.addError(
      http.ClientException('Connection closed while receiving data'),
    );
    client.stream.close();
    await pumpChatUpdates(tester);
    expect(nextGenOngoingActivities.value.isNotEmpty, isFalse);
    expect(client.requests, 1, reason: 'disconnect must not replay the prompt');
    // The rejected send restores the draft rather than losing the prompt.
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Interrupted REST turn',
    );
  });
}

String _token(String text) =>
    'data: ${jsonEncode({
      'choices': [
        {
          'delta': {'content': text},
        },
      ],
    })}\n\n';

Future<void> _pumpApiChat(
  WidgetTester tester,
  _SseClient client,
  String id,
) async {
  addTearDown(() => _teardown(tester, client));
  final connection = SavedConnection(
    id: 'rest-keepalive-$id',
    label: 'Fixture',
    host: 'fixture.invalid',
    port: 8642,
    apiKey: 'fixture-key',
  );
  final manager = ConnectionManager(await SharedPreferences.getInstance());
  await manager.saveConnection(
    connection.label,
    connection.host,
    connection.port,
    connection.apiKey,
  );
  final saved = manager.getConnections().single;
  final gateway = NextGenGateway(saved, restHttpClient: client);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: NextGenHome(
        connManager: manager,
        testGatewayFactory: (_) => gateway,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('New chat').first);
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('ng-composer-field')), findsOneWidget);
}

Future<void> _teardown(WidgetTester tester, _SseClient client) async {
  await tester.pumpWidget(const SizedBox.shrink());
  // Emit the protocol terminal before closing, mirroring the retention
  // harness: a producer that closes without its [DONE] frame leaves the
  // fake-async pump unable to settle after the screen is disposed. The
  // disconnect test already closed its stream with the error event.
  if (!client.stream.isClosed) {
    client.stream
      ..add(utf8.encode('data: [DONE]\n\n'))
      ..close();
  }
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
}

class _SseClient extends http.BaseClient {
  final started = Completer<void>();
  final stream = StreamController<List<int>>();
  int requests = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'POST') {
      expect(request.url.path, '/v1/chat/completions');
      expect(request.headers['Authorization'], 'Bearer fixture-key');
      requests++;
      started.complete();
      return http.StreamedResponse(
        stream.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode('{"data":[]}')),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  void emit(String frames) => stream.add(utf8.encode(frames));
}
