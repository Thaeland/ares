// The filename is historical. Every case below mounts the production NextGen
// controller/view over a real loopback WebSocket JSON-RPC peer.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/widgets/failure_recovery_card.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_voice_composer_adapter.dart';
import 'support/fake_voice_recorder.dart';

const _composer = ValueKey('ng-composer-field');

void main() {
  HttpOverrides? previous;
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDown(() => HttpOverrides.global = previous);

  testWidgets('NextGen detached socket failure raises the model-switch card', (
    tester,
  ) async {
    final h = await _Harness.mount(tester);
    h.server.event('error', _usageLimit(), h.runtime);
    await h.until(() => find.byType(FailureRecoveryCard).evaluate().isNotEmpty);
    expect(find.byType(FailureRecoveryCard), findsOneWidget);
    expect(find.text('Usage limit reached'), findsWidgets);
    expect(find.text('Switch to GPT-5 mini'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('failure-card-switch-no-retry')),
      findsNothing,
    );
    await h.close(tester);
  });

  testWidgets('live NextGen turn failure switches once then regenerates once', (
    tester,
  ) async {
    final h = await _Harness.mount(tester, rows: const []);
    await tester.enterText(find.byKey(_composer), 'first try');
    await h.pump();
    await tester.tap(find.byTooltip('Send'));
    await h.until(() => h.server.of('prompt.submit').isNotEmpty);
    await h.until(() => h.chat.running);
    h.server.event('message.start', const {}, h.runtime, turnId: 'w1');
    h.server.event('turn.error', _usageLimit(), h.runtime, turnId: 'w1');
    await h.until(() => find.byType(FailureRecoveryCard).evaluate().isNotEmpty);
    h.server.history = [
      {'role': 'user', 'text': 'first try', 'row_id': 9},
    ];
    await _confirmSwitch(tester, h);
    await h.until(() => h.server.of('prompt.submit').length == 2);
    final retries = h.server.of('prompt.submit');
    expect(retries, hasLength(2));
    final retry = retries.last['params'] as Map;
    expect(retry['text'], 'first try');
    expect(retry['confirm_truncate'], isTrue);
    expect(retry['truncate_before_row_id'], 9);
    expect(retry['confirm_empty_truncate'], isTrue);
    expect(h.server.of('config.set'), hasLength(1));
    await h.close(tester);
  });

  for (final first in [true, false]) {
    testWidgets(
      'NextGen switch-and-retry preserves a newer draft (${first ? 'first' : 'later'} turn)',
      (tester) async {
        final h = await _Harness.mount(tester);
        h.server.history = [
          if (!first) ...[
            {'role': 'user', 'text': 'older', 'row_id': 3},
            {'role': 'assistant', 'text': 'reply', 'row_id': 4},
          ],
          {'role': 'user', 'text': 'hello there', 'row_id': 7},
        ];
        h.chat.debugApplyHistory([
          {'id': 7, 'role': 'user', 'content': 'hello there'},
        ]);
        h.server.event('error', _usageLimit(), h.runtime);
        await h.until(
          () => find.byType(FailureRecoveryCard).evaluate().isNotEmpty,
        );
        await tester.enterText(find.byKey(_composer), 'my newer draft');
        await _confirmSwitch(tester, h);
        await h.until(() => h.server.of('prompt.submit').isNotEmpty);
        final methods = h.server.frames
            .map((frame) => frame['method'])
            .toList();
        expect(h.server.of('config.set'), hasLength(1));
        final submits = h.server.of('prompt.submit');
        expect(submits, hasLength(1));
        expect(submits.single['params']['text'], 'hello there');
        expect(submits.single['params']['confirm_truncate'], isTrue);
        expect(submits.single['params']['truncate_before_row_id'], 7);
        expect(
          methods.indexOf('config.set'),
          lessThan(methods.indexOf('prompt.submit')),
        );
        expect(
          tester.widget<TextField>(find.byKey(_composer)).controller!.text,
          'my newer draft',
        );
        await h.pump(rounds: 20);
        expect(h.server.of('prompt.submit'), hasLength(1));
        await h.close(tester);
      },
    );
  }

  testWidgets('cancelling model-switch confirmation sends nothing', (
    tester,
  ) async {
    final h = await _Harness.mount(tester);
    h.chat.debugApplyHistory([
      {'id': 7, 'role': 'user', 'content': 'hello there'},
    ]);
    h.server.history = [
      {'role': 'user', 'text': 'hello there', 'row_id': 7},
    ];
    h.server.event('error', _usageLimit(), h.runtime);
    await h.until(() => find.byType(FailureRecoveryCard).evaluate().isNotEmpty);
    await tester.tap(find.text('Switch to GPT-5 mini'));
    await h.pump();
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await h.pump();
    expect(h.server.of('config.set'), isEmpty);
    expect(h.server.of('prompt.submit'), isEmpty);
    expect(find.byType(FailureRecoveryCard), findsOneWidget);
    await h.close(tester);
  });

  testWidgets('disposing during config.set cannot send a retry', (
    tester,
  ) async {
    final h = await _Harness.mount(tester);
    h.chat.debugApplyHistory([
      {'id': 7, 'role': 'user', 'content': 'hello there'},
    ]);
    h.server.history = [
      {'role': 'user', 'text': 'hello there', 'row_id': 7},
    ];
    h.server.event('error', _usageLimit(), h.runtime);
    await h.until(() => find.byType(FailureRecoveryCard).evaluate().isNotEmpty);
    h.server.configGate = Completer<void>();
    await tester.tap(find.text('Switch to GPT-5 mini'));
    await h.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Switch model'));
    await h.until(() => h.server.of('config.set').isNotEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    h.chat.dispose();
    h.chatDisposed = true;
    h.server.configGate!.complete();
    await h.pump(rounds: 20);
    expect(h.server.of('prompt.submit'), isEmpty);
    await h.close(tester, chatDisposed: true);
  });

  testWidgets(
    'assistant Retry regenerates by durable row and preserves draft',
    (tester) async {
      final h = await _Harness.mount(
        tester,
        rows: const [
          {'id': 7, 'role': 'user', 'content': 'hello there'},
          {'id': 8, 'role': 'assistant', 'content': 'A saved answer'},
        ],
      );
      h.server.history = [
        {'role': 'user', 'text': 'hello there', 'row_id': 7},
      ];
      await tester.enterText(find.byKey(_composer), 'my newer draft');
      await tester.tap(find.byTooltip('Retry').hitTestable());
      await h.until(() => h.server.of('prompt.submit').isNotEmpty);
      final retry = h.server.of('prompt.submit').single['params'] as Map;
      expect(retry['text'], 'hello there');
      expect(retry['confirm_truncate'], isTrue);
      expect(retry['truncate_before_row_id'], 7);
      expect(
        tester.widget<TextField>(find.byKey(_composer)).controller!.text,
        'my newer draft',
      );
      await h.close(tester);
    },
  );

  testWidgets('assistant Retry with no durable row sends no plain resend', (
    tester,
  ) async {
    final h = await _Harness.mount(
      tester,
      rows: const [
        {'id': 1, 'role': 'user', 'content': 'hello there'},
        {'id': 2, 'role': 'assistant', 'content': 'A saved answer'},
      ],
    );
    h.server.history = const [];
    await tester.enterText(find.byKey(_composer), 'my newer draft');
    await tester.tap(find.byTooltip('Retry').hitTestable());
    await h.until(() => h.server.of('session.history').isNotEmpty);
    await h.pump();
    expect(h.server.of('prompt.submit'), isEmpty);
    expect(find.textContaining('Nothing was sent again'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(_composer)).controller!.text,
      'my newer draft',
    );
    await h.close(tester);
  });

  for (final (label, error, fallsBack) in [
    ('-32601', {'code': -32601, 'message': 'unknown method'}, true),
    (
      '4004 unknown method',
      {'code': 4004, 'message': 'unknown method: prompt.background'},
      true,
    ),
    ('4004 bad input', {'code': 4004, 'message': 'text is required'}, false),
  ]) {
    testWidgets(
      'NextGen /background $label ${fallsBack ? 'falls back once' : 'does not rerun'}',
      (tester) async {
        final h = await _Harness.mount(tester);
        h.server.errors['prompt.background'] = error;
        await tester.enterText(
          find.byKey(_composer),
          '/background summarise the repo',
        );
        await h.pump();
        await tester.tap(find.byTooltip('Send'));
        await h.until(() => h.server.of('prompt.background').isNotEmpty);
        await h.pump();
        expect(h.server.of('prompt.background'), hasLength(1));
        expect(
          h.server.of('prompt.background').single['params']['text'],
          'summarise the repo',
        );
        expect(h.server.of('slash.exec'), fallsBack ? hasLength(1) : isEmpty);
        expect(h.server.of('prompt.submit'), isEmpty);
        await h.close(tester);
      },
    );
  }
}

Future<void> _confirmSwitch(WidgetTester tester, _Harness h) async {
  await h.until(() => find.text('Switch to GPT-5 mini').evaluate().isNotEmpty);
  await tester.tap(find.text('Switch to GPT-5 mini'));
  await h.pump();
  await tester.tap(find.widgetWithText(FilledButton, 'Switch model'));
}

Map<String, dynamic> _usageLimit() => {
  'message': 'Usage limit reached',
  'surface': {
    'layer': 'provider',
    'code': 'usage_window',
    'message': 'Usage limit reached',
    'usage_limit': {
      'suggestions': [
        {'model': 'gpt-5-mini', 'label': 'GPT-5 mini', 'provider': 'openai'},
      ],
    },
  },
};

class _Harness {
  _Harness(this.server, this.gateway, this.chat, this.tester);
  final _Server server;
  final NextGenGateway gateway;
  final NgChatController chat;
  final WidgetTester tester;
  bool chatDisposed = false;
  bool _closed = false;
  String get runtime => chat.runtimeId!;

  static Future<_Harness> mount(
    WidgetTester tester, {
    List<Map<String, dynamic>> rows = const [
      {'id': 1, 'role': 'user', 'content': 'hello there'},
      {'id': 2, 'role': 'assistant', 'content': ''},
    ],
  }) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1200));
    final server = (await tester.runAsync(_Server.start))!;
    server.rows = rows;
    final gateway = NextGenGateway(server.connection);
    await tester.runAsync(() => gateway.connected());
    final chat = NgChatController(gateway, sessionId: 'stored', title: 'Chat');
    await tester.runAsync(chat.open);
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.light, NextGenLook.instance),
        builder: (_, child) => NgLocalizationScope(child: child!),
        home: NgScope(
          connManager: ConnectionManager(prefs),
          gateway: gateway,
          connections: [server.connection],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: NgChatView(
            chat: chat,
            voiceComposerAdapter: FakeVoiceComposerAdapter(),
            voiceRecorder: FakeRecorder(),
          ),
        ),
      ),
    );
    final harness = _Harness(server, gateway, chat, tester);
    addTearDown(() => harness.close(tester));
    await harness.pump();
    return harness;
  }

  Future<void> pump({int rounds = 6}) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> until(bool Function() condition) async {
    for (var i = 0; i < 200 && !condition(); i++) {
      await pump(rounds: 1);
    }
    expect(condition(), isTrue);
  }

  Future<void> close(WidgetTester tester, {bool chatDisposed = false}) async {
    if (_closed) {
      return;
    }
    _closed = true;
    await tester.pumpWidget(const SizedBox.shrink());
    if (!chatDisposed && !this.chatDisposed) {
      chat.dispose();
      this.chatDisposed = true;
    }
    gateway.dispose();
    await tester.runAsync(server.close);
    await tester.binding.setSurfaceSize(null);
    await tester.pump();
  }
}

class _Server {
  _Server(this.server);
  final HttpServer server;
  final sockets = <WebSocket>[];
  final frames = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> history = [];
  List<Map<String, dynamic>> rows = [];
  final errors = <String, Map<String, dynamic>>{};
  Completer<void>? configGate;
  bool closed = false;

  SavedConnection get connection => SavedConnection(
    id: 'switch-retry-${server.port}',
    label: 'Fixture',
    host: '127.0.0.1',
    port: server.port,
    apiKey: 'fixture',
    dashboardPortOverride: server.port,
    dashboardProxied: true,
  );

  static Future<_Server> start() async {
    final result = _Server(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    result.server.listen(result.handle);
    return result;
  }

  List<Map<String, dynamic>> of(String method) =>
      frames.where((frame) => frame['method'] == method).toList();

  Future<void> handle(HttpRequest request) async {
    if (request.uri.path == '/api/auth/ws-ticket') {
      request.response.headers.contentType = ContentType.json;
      request.response.write('{"ticket":"fixture"}');
      await request.response.close();
      return;
    }
    if (request.uri.path != '/api/ws') {
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'data': request.uri.path.endsWith('/messages') ? rows : const [],
        }),
      );
      await request.response.close();
      return;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    sockets.add(socket);
    socket.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {'type': 'gateway.ready', 'payload': {}},
      }),
    );
    socket.listen((raw) async {
      if (closed) {
        return;
      }
      final frame = Map<String, dynamic>.from(jsonDecode(raw as String) as Map);
      final method = frame['method']?.toString();
      if (method == null) {
        return;
      }
      frames.add(frame);
      final response = <String, dynamic>{'jsonrpc': '2.0', 'id': frame['id']};
      if (errors[method] case final error?) {
        response['error'] = error;
      } else {
        response['result'] = switch (method) {
          'session.resume' => {
            'session_id': 'runtime-${frame['params']['session_id']}',
            'stored_session_id': frame['params']['session_id'],
            'running': false,
            'status': 'idle',
          },
          'config.get' => {'config': <String, dynamic>{}},
          'session.history' => {'messages': history},
          'commands.catalog' => {
            'pairs': [
              ['/background', 'Run a prompt in the background'],
            ],
            'canon': {'/bg': '/background'},
          },
          'slash.exec' => {'output': 'Background task started.'},
          _ => {'ok': true, 'status': 'accepted'},
        };
      }
      if (method == 'config.set' && configGate != null) {
        await configGate!.future;
      }
      if (!closed && socket.readyState == WebSocket.open) {
        socket.add(jsonEncode(response));
      }
    });
  }

  void event(
    String type,
    Map<String, dynamic> payload,
    String sessionId, {
    String? turnId,
  }) {
    sockets.last.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          'type': type,
          'session_id': sessionId,
          'turn_id': ?turnId,
          'payload': payload,
        },
      }),
    );
  }

  Future<void> close() async {
    if (closed) {
      return;
    }
    closed = true;
    final gate = configGate;
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
  }
}
