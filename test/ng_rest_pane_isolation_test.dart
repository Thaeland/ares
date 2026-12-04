import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'two REST panes on one gateway retain independent live streams',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.close);
      expect(await fixture.a.send('pane A prompt'), isTrue);
      await _settle();
      expect(await fixture.b.send('pane B prompt'), isTrue);
      await _settle();
      expect(fixture.http.streams, hasLength(2));
      expect(fixture.http.cancelled, isEmpty);
      fixture.http.token(0, 'answer A');
      fixture.http.token(1, 'answer B');
      await _settle();
      expect(_answer(fixture.a), 'answer A');
      expect(_answer(fixture.b), 'answer B');
      fixture.http.finish(0);
      fixture.http.finish(1);
      await _settle();
      expect(fixture.a.running, isFalse);
      expect(fixture.b.running, isFalse);
    },
  );

  test(
    'stopping pane A never cancels pane B on the same REST account',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.close);
      await fixture.a.send('pane A prompt');
      await _settle();
      await fixture.b.send('pane B prompt');
      await _settle();
      await fixture.a.stop();
      await _settle();
      expect(fixture.http.cancelled, contains(0));
      expect(fixture.http.cancelled, isNot(contains(1)));
      expect(fixture.a.running, isFalse);
      expect(fixture.b.running, isTrue);
      fixture.http.token(1, 'B continues');
      fixture.http.finish(1);
      await _settle();
      expect(_answer(fixture.b), 'B continues');
      expect(fixture.b.running, isFalse);
    },
  );

  test(
    'disposing pane A cancels its own REST stream, not its sibling',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.close);
      await fixture.a.send('pane A prompt');
      await _settle();
      await fixture.b.send('pane B prompt');
      await _settle();
      expect(fixture.http.cancelled, isEmpty);
      fixture.disposeA();
      await _settle();
      expect(fixture.http.cancelled, contains(0));
      expect(fixture.http.cancelled, isNot(contains(1)));
      fixture.http.token(1, 'B survives disposal');
      fixture.http.finish(1);
      await _settle();
      expect(_answer(fixture.b), 'B survives disposal');
      expect(fixture.b.running, isFalse);
    },
  );
  test(
    'disposing the REST account releases every remaining pane stream',
    () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.close);
      await fixture.a.send('pane A prompt');
      await _settle();
      await fixture.b.send('pane B prompt');
      await _settle();
      expect(fixture.http.cancelled, isEmpty);
      fixture.disposeGateway();
      await _settle();
      expect(fixture.http.cancelled, containsAll([0, 1]));
    },
  );
}

String _answer(NgChatController chat) =>
    chat.items.whereType<NgAssistantItem>().map((item) => item.text).join();

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _Fixture {
  _Fixture(this.http, this.gateway, this.a, this.b);
  final _RestTransport http;
  final NextGenGateway gateway;
  final NgChatController a;
  final NgChatController b;
  bool _aDisposed = false;
  bool _gatewayDisposed = false;

  static Future<_Fixture> create() async {
    await SharedPreferences.getInstance();
    final transport = _RestTransport();
    final gateway = NextGenGateway(
      SavedConnection(
        id: 'rest-pane-isolation',
        label: 'REST',
        host: '127.0.0.1',
        port: 9,
        apiKey: 'fixture-key',
      ),
      restHttpClient: transport,
    );
    final a = NgChatController(gateway, sessionId: 'pane-a');
    final b = NgChatController(gateway, sessionId: 'pane-b');
    await a.open();
    await b.open();
    return _Fixture(transport, gateway, a, b);
  }

  void disposeA() {
    if (_aDisposed) return;
    _aDisposed = true;
    a.dispose();
  }

  Future<void> close() async {
    disposeA();
    b.dispose();
    disposeGateway();
    await _settle();
    for (final stream in http.streams) {
      await stream.close();
    }
  }

  void disposeGateway() {
    if (_gatewayDisposed) return;
    _gatewayDisposed = true;
    gateway.dispose();
  }
}

class _RestTransport extends http.BaseClient {
  final streams = <StreamController<List<int>>>[];
  final cancelled = <int>{};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.headers['Authorization'], 'Bearer fixture-key');
    if (request.method == 'GET') {
      return http.StreamedResponse(
        Stream.value(utf8.encode('[]')),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    expect(request.method, 'POST');
    expect(request.url.path, endsWith('/v1/chat/completions'));
    final index = streams.length;
    final stream = StreamController<List<int>>(
      onCancel: () => cancelled.add(index),
    );
    streams.add(stream);
    return http.StreamedResponse(
      stream.stream,
      200,
      headers: {'content-type': 'text/event-stream'},
    );
  }

  void token(int index, String text) {
    streams[index].add(
      utf8.encode(
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': text},
            },
          ],
        })}\n\n',
      ),
    );
  }

  void finish(int index) => streams[index].add(utf8.encode('data: [DONE]\n\n'));
}
