// NextGen owns one REST stream wrapper per controller and the underlying HTTP
// client per gateway. Leaving only the view must not cancel its retained
// controller. Settlement releases the stream; gateway disposal closes HTTP.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'support/ng_migration_d3_app.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

import 'support/fake_voice_composer_adapter.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const picker = MethodChannel('plugins.flutter.io/image_picker');
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      picker,
      (_) async => null,
    );
  });
  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(picker, null);
  });

  testWidgets(
    'disposing a sibling controller cannot abort the active REST pane',
    (tester) async {
      final client = _StreamLifecycleHttpClient();
      await _pumpChat(tester, client: client);
      await _sendPrompt(tester, 'Active pane');
      await client.postStarted.future;
      final gateway = _owners[client]!;
      final active = gateway.transport!;
      final sibling = NgChatController(gateway, sessionId: 'mob-sibling');
      sibling.dispose();
      await tester.pump();
      expect(gateway.transports, hasLength(2));
      expect(identical(active, gateway.transports.last), isFalse);
      expect(active.isStreaming, isTrue);
      expect(gateway.transports.last.isStreaming, isFalse);
      expect(client.closed, isFalse);
      client.finish();
      await _drainDetachedClose(tester, client);
      expect(client.closed, isTrue);
    },
  );

  group('leaving a chat mid-turn', () {
    testWidgets('keeps the SSE connection open while the turn is streaming', (
      tester,
    ) async {
      final client = _StreamLifecycleHttpClient();
      await _pumpChat(tester, client: client);

      await _sendPrompt(tester, 'Long running task');
      await client.postStarted.future;
      await tester.pump();

      await _dispose(tester);
      expect(
        client.closed,
        isFalse,
        reason:
            'disposing the screen must not abort a running turn: the server '
            'reads that disconnect as an interrupt',
      );

      client.finish();
      await _drainDetachedClose(tester, client);
      expect(
        client.closed,
        isTrue,
        reason: 'the HTTP owner can close after its controller stream settles',
      );
    });

    testWidgets('closes the detached client when the stream fails', (
      tester,
    ) async {
      final client = _StreamLifecycleHttpClient();
      await _pumpChat(tester, client: client);

      await _sendPrompt(tester, 'Long running task');
      await client.postStarted.future;
      await tester.pump();

      await _dispose(tester);
      expect(client.closed, isFalse);

      client.fail();
      await _drainDetachedClose(tester, client);
      expect(
        client.closed,
        isTrue,
        reason: 'a failed stream is a settled stream',
      );
    });

    testWidgets('closes the client on dispose when no turn is streaming', (
      tester,
    ) async {
      final client = _StreamLifecycleHttpClient();
      await _pumpChat(tester, client: client);

      await _dispose(tester);
      expect(_owners[client]!.transport?.isStreaming ?? false, isFalse);
      _closeOwner(client);
      expect(
        client.closed,
        isTrue,
        reason: 'an idle screen keeps no connection open',
      );
    });

    testWidgets('does not hold the client open forever on a stalled stream', (
      tester,
    ) async {
      final client = _StreamLifecycleHttpClient();
      await _pumpChat(tester, client: client);

      await _sendPrompt(tester, 'Long running task');
      await client.postStarted.future;
      await tester.pump();

      await _dispose(tester);
      expect(client.closed, isFalse);

      // The stream never settles: the backstop must still release the client.
      await tester.pump(const Duration(minutes: 31));
      await _drainDetachedClose(tester, client);
      expect(client.closed, isTrue);
    });

    testWidgets('releases the client when the request dies before any reply', (
      tester,
    ) async {
      final client = _StreamLifecycleHttpClient(
        answer: _PostAnswer.failBeforeHeaders,
      );
      await _pumpChat(tester, client: client);

      await _sendPrompt(tester, 'Long running task');
      await client.postStarted.future;
      await tester.pump();

      await _dispose(tester);
      expect(client.closed, isFalse);

      // No response headers ever arrived: the send is over, but nothing ever
      // completed the SSE subscription the detached closer is waiting on.
      client.failSend();
      await _drainDetachedClose(tester, client);
      expect(
        client.closed,
        isTrue,
        reason:
            'a send that never reached the response headers is a settled '
            'send, so the detached closer must not sit out the backstop',
      );
    });

    testWidgets(
      'releases the client when a non-200 reply outlives the screen',
      (tester) async {
        final client = _StreamLifecycleHttpClient(
          answer: _PostAnswer.statusError,
        );
        await _pumpChat(tester, client: client);

        await _sendPrompt(tester, 'Long running task');
        await client.postStarted.future;
        await tester.pump();

        await _dispose(tester);
        expect(client.closed, isFalse);

        // The rejection finishes arriving only after the screen is gone.
        client.finishErrorBody();
        await _drainDetachedClose(tester, client);
        expect(
          client.closed,
          isTrue,
          reason: 'a non-200 reply took the early return, not the SSE path',
        );
      },
    );
  });
}

class _ObservedGateway extends NextGenGateway {
  _ObservedGateway(super.connection, {super.restHttpClient});
  final transports = <GatewayChatClient>[];
  GatewayChatClient? get transport => transports.firstOrNull;
  @override
  GatewayChatClient? createRestChatClient() {
    final client = super.createRestChatClient();
    if (client != null) transports.add(client);
    return client;
  }
}

final _owners = Expando<_ObservedGateway>();
final _chats = Expando<NgChatController>();
final _ownerClosed = Expando<bool>();
void _closeOwner(_StreamLifecycleHttpClient client) {
  if (_ownerClosed[client] == true) return;
  _ownerClosed[client] = true;
  _chats[client]!.dispose();
  _owners[client]!.dispose();
}

Future<void> _pumpChat(
  WidgetTester tester, {
  required _StreamLifecycleHttpClient client,
}) async {
  final gateway = _ObservedGateway(
    SavedConnection(
      id: 'conn-fixture',
      label: 'Fixture',
      host: 'fixture.example',
      port: 8642,
      apiKey: 'synth...ey',
    ),
    restHttpClient: client,
  );
  _owners[client] = gateway;
  final chat = NgChatController(gateway, sessionId: 'mob-fixture');
  _chats[client] = chat;
  addTearDown(() {
    _closeOwner(client);
  });
  await tester.pumpWidget(
    ngD3App(
      preferences: await SharedPreferences.getInstance(),
      gateway: gateway,
      child: NgChatView(
        chat: chat,
        voiceComposerAdapter: FakeVoiceComposerAdapter(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _sendPrompt(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).first, text);
  await tester.pump();
  final sendButton = tester.widget<IconButton>(
    find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
  );
  sendButton.onPressed!();
  await tester.pump();
}

/// Replaces the tree so the chat screen's [State.dispose] runs.
Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SizedBox.shrink(),
    ),
  );
  await tester.pump();
}

/// Subscription.cancel can complete in the root zone even for mock streams.
/// Drain both zones so the joined detached owner can close, without a timing
/// sleep or weakening the observable closed/not-closed lifecycle assertions.
Future<void> _drainDetachedClose(
  WidgetTester tester,
  _StreamLifecycleHttpClient client,
) async {
  final gateway = _owners[client]!;
  for (var turn = 0; turn < 20 && gateway.transport!.isStreaming; turn++) {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  expect(
    gateway.transport!.isStreaming,
    isFalse,
    reason:
        'The controller-owned REST transport must settle after its view leaves.',
  );
  _closeOwner(client);
  await tester.pump();
}

/// How the fixture answers a chat-completions POST.
enum _PostAnswer {
  /// 200 + an SSE body the test drives.
  stream,

  /// The request dies before the response headers: no reply ever arrives.
  failBeforeHeaders,

  /// A non-200 reply whose body the test holds open, so the client is still
  /// reading the rejection when the screen goes away.
  statusError,
}

/// SSE fixture that records whether the screen closed its connection while a
/// turn was still streaming.
class _StreamLifecycleHttpClient extends http.BaseClient {
  _StreamLifecycleHttpClient({this.answer = _PostAnswer.stream});

  final _PostAnswer answer;
  final Completer<void> postStarted = Completer<void>();
  final Completer<void> _sendFailure = Completer<void>();
  StreamController<List<int>>? _completionStream;
  StreamController<List<int>>? _errorBodyStream;
  bool closed = false;

  @override
  void close() {
    closed = true;
    super.close();
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'POST' &&
        request.url.path.endsWith('/v1/chat/completions')) {
      if (!postStarted.isCompleted) postStarted.complete();
      switch (answer) {
        case _PostAnswer.stream:
          _completionStream = StreamController<List<int>>();
          return http.StreamedResponse(
            _completionStream!.stream,
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        case _PostAnswer.failBeforeHeaders:
          await _sendFailure.future;
          throw http.ClientException(
            'Connection closed before full header was received',
            request.url,
          );
        case _PostAnswer.statusError:
          _errorBodyStream = StreamController<List<int>>();
          return http.StreamedResponse(
            _errorBodyStream!.stream,
            400,
            headers: {'content-type': 'application/json'},
          );
      }
    }
    if (request.method == 'GET') {
      return _jsonResponse({'data': const []});
    }
    return _jsonResponse({'error': 'unexpected request'}, statusCode: 404);
  }

  /// The server answered and closed the turn.
  void finish() {
    _completionStream!
      ..add(
        utf8.encode(
          'data: {"choices":[{"delta":{"content":"Finished reply"}}]}\n\n'
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
          'data: [DONE]\n\n',
        ),
      )
      ..close();
  }

  /// The connection died without a terminal frame.
  void fail() {
    _completionStream!
      ..addError(Exception('connection lost'))
      ..close();
  }

  /// The request gave up before the server answered.
  void failSend() {
    if (!_sendFailure.isCompleted) _sendFailure.complete();
  }

  /// The non-200 reply finishes arriving.
  void finishErrorBody() {
    _errorBodyStream!
      ..add(
        utf8.encode(
          jsonEncode({
            'error': {'message': 'model is not loaded'},
          }),
        ),
      )
      ..close();
  }

  http.StreamedResponse _jsonResponse(Object body, {int statusCode = 200}) {
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      statusCode,
      headers: {'content-type': 'application/json'},
    );
  }
}
