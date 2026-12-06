// Transport-only fixture. The controller, view, gateway, history decoder and
// WsClient (including pending-RPC rejection at close) are production objects.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_voice_composer_adapter.dart';
import 'fake_voice_recorder.dart';
import 'ng_migration_d3_app.dart';

const recoveryComposer = ValueKey('ng-composer-field');
const recoveryTranscript = ValueKey('ng-transcript');
const recoveryAnswer = 'Server-side final response';

/// Gates are bounded in the real IO zone, and always released at teardown.
class RecoveryGate {
  final _release = Completer<void>();
  bool get released => _release.isCompleted;
  Future<void> get wait => _release.future.timeout(const Duration(seconds: 15));
  void release() {
    if (!_release.isCompleted) _release.complete();
  }
}

class RecoveryWire {
  RecoveryWire._(this.server, this.storedId);
  final HttpServer server;
  final String storedId;
  final sockets = <WebSocket>[];
  final frames = <Map<String, dynamic>>[];
  final historyUris = <Uri>[];
  final historySnapshots = <List<Map<String, dynamic>>>[];
  final gates = <RecoveryGate>[];
  final transportErrors = <Object>[];
  final historyGates = <int, RecoveryGate>{};
  final pendingPrompts = <(WebSocket, Object?)>[];
  void Function(Map<String, dynamic> params)? onPrompt;
  List<Map<String, dynamic>> rows = [
    {'id': 1, 'role': 'user', 'content': 'Earlier question'},
    {'id': 2, 'role': 'assistant', 'content': 'Earlier answer'},
  ];
  int historyStatus = 200;
  bool running = false;
  String status = 'idle';
  String? retainedError;
  bool acknowledgePrompts = false;
  bool rejectPrompts = false;
  bool _closed = false;
  RecoveryGate? ticketGate;
  RecoveryGate? createGate;
  RecoveryGate? metadataGate;

  String get runtime => 'runtime-${sockets.length}';
  int get reads => historyUris
      .where(
        (u) =>
            u.queryParameters['offset'] == null ||
            u.queryParameters['offset'] == '0',
      )
      .length;
  List<Map<String, dynamic>> calls(String method) =>
      frames.where((f) => f['method'] == method).toList();
  List<Map<String, dynamic>> get prompts => calls(
    'prompt.submit',
  ).map((f) => Map<String, dynamic>.from(f['params'] as Map)).toList();
  int get resumes => calls('session.resume').length;
  RecoveryGate gate() {
    final value = RecoveryGate();
    gates.add(value);
    return value;
  }

  SavedConnection get connection => SavedConnection(
    id: 'ng-d3-recovery',
    label: 'Recovery fixture',
    host: '127.0.0.1',
    port: server.port,
    apiKey: 'recovery-fixture-key',
    dashboardPortOverride: server.port,
    dashboardProxied: true,
  );

  static Future<RecoveryWire> start(String storedId) async {
    final fixture = RecoveryWire._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      storedId,
    );
    fixture.server.listen((request) {
      unawaited(
        fixture._http(request).catchError((Object error) {
          if (!fixture._closed) fixture.transportErrors.add(error);
        }),
      );
    });
    return fixture;
  }

  Future<void> _json(
    HttpRequest request,
    Object body, {
    int status = 200,
  }) async {
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(body));
    await request.response.close();
  }

  Future<void> _http(HttpRequest request) async {
    final path = request.uri.path;
    if (path == '/api/auth/ws-ticket') {
      await ticketGate?.wait;
      if (!_closed) await _json(request, {'ticket': 'fixture'});
      return;
    }
    if (path.endsWith('/messages')) {
      historyUris.add(request.uri);
      // Capture at request start: a held older read must NOT turn into a fresh
      // response just because the test advances the server's current rows.
      final source = rows;
      final capped = source.skip(math.max(0, source.length - 500)).toList();
      final offset =
          int.tryParse(request.uri.queryParameters['offset'] ?? '') ?? 0;
      final limit =
          int.tryParse(request.uri.queryParameters['limit'] ?? '') ?? 500;
      final end = math.max(0, capped.length - offset);
      final page = capped.sublist(math.max(0, end - limit), end);
      historySnapshots.add(List<Map<String, dynamic>>.from(page));
      final responseStatus = path.contains('/$storedId/') ? historyStatus : 404;
      await historyGates[historyUris.length]?.wait;
      if (!_closed) {
        await _json(
          request,
          responseStatus == 200
              ? {'data': page}
              : {'error': 'history unavailable'},
          status: responseStatus,
        );
      }
      return;
    }
    if (path != '/api/ws') {
      await _json(request, {
        'error': 'unsupported fixture endpoint',
      }, status: 404);
      return;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    sockets.add(socket);
    _event(socket, 'gateway.ready', const {}, session: false);
    socket.listen((raw) {
      final frame = Map<String, dynamic>.from(jsonDecode(raw as String) as Map);
      frames.add(frame);
      unawaited(
        _rpc(socket, frame).catchError((Object error) {
          if (!_closed) transportErrors.add(error);
        }),
      );
    });
  }

  void _reply(
    WebSocket socket,
    Object? id,
    Map<String, dynamic> result, {
    bool error = false,
  }) {
    if (_closed || socket.readyState != WebSocket.open) return;
    socket.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        error ? 'error' : 'result': result,
      }),
    );
  }

  Future<void> _rpc(WebSocket socket, Map<String, dynamic> frame) async {
    final method = frame['method'];
    if (method == null) return;
    final id = frame['id'];
    switch (method) {
      case 'session.create':
        await createGate?.wait;
        _reply(socket, id, {
          'session_id': runtime,
          'stored_session_id': storedId,
          'running': false,
          'messages': [],
        });
      case 'session.resume':
        _reply(socket, id, {
          'session_id': runtime,
          'stored_session_id': storedId,
          'running': running,
          'status': status,
          'open_requests': [],
          if (retainedError != null)
            'inflight': {'status': 'error', 'error': retainedError},
        });
      case 'prompt.submit':
        onPrompt?.call(Map<String, dynamic>.from(frame['params'] as Map));
        if (rejectPrompts) {
          _reply(socket, id, {
            'code': 4000,
            'message': 'Prompt refused before admission',
          }, error: true);
        } else {
          running = true;
          status = 'running';
          pendingPrompts.add((socket, id));
          if (acknowledgePrompts) _reply(socket, id, {'status': 'accepted'});
        }
      case 'projects.list':
        await metadataGate?.wait;
        _reply(socket, id, {
          'projects': [
            {
              'id': 'project-latency',
              'name': 'Metadata arrived later',
              'slug': 'latency',
            },
          ],
        });
      case 'config.get':
        _reply(socket, id, {'config': <String, dynamic>{}});
      case 'gateway.ping':
      case 'session.presence':
        _reply(socket, id, {'ok': true});
      default:
        _reply(socket, id, {
          'code': -32601,
          'message': 'Unsupported $method',
        }, error: true);
    }
  }

  void _event(
    WebSocket socket,
    String type,
    Map<String, dynamic> payload, {
    String? turnId,
    bool session = true,
  }) {
    if (_closed || socket.readyState != WebSocket.open) return;
    socket.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          'type': type,
          if (session) 'session_id': runtime,
          'turn_id': ?turnId,
          'payload': payload,
        },
      }),
    );
  }

  void event(String type, Map<String, dynamic> payload, {String? turnId}) =>
      _event(sockets.last, type, payload, turnId: turnId);

  Future<void> drop() async {
    ticketGate = gate();
    await sockets.last
        .close(WebSocketStatus.goingAway, 'fixture outage')
        .timeout(const Duration(seconds: 3));
  }

  void completeHistory({
    String role = 'assistant',
    bool toolCalls = false,
    String prompt = 'Long running task',
  }) {
    rows = [
      ...rows.where((r) => (r['id'] as int) < 3),
      {'id': 3, 'role': 'user', 'content': prompt},
      {
        'id': 4,
        'role': role,
        'content': recoveryAnswer,
        if (toolCalls)
          'tool_calls': [
            {
              'id': 'tc1',
              'function': {'name': 'terminal', 'arguments': '{}'},
            },
          ],
      },
    ];
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final gate in gates) {
      gate.release();
    }
    for (final socket in sockets) {
      await socket.close().timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
    }
    await server.close(force: true).timeout(const Duration(seconds: 3));
  }
}

// Only the transport notification multiplicity is varied. All socket creation,
// close ordering, RPC calls, REST reads and recovery remain production code.
// This is the old duplicate connection-callback contract at NextGen's public
// transport event boundary, not repeated lookups of an already-open socket.
class RecoveryDuplicateNotificationsGateway extends NextGenGateway {
  RecoveryDuplicateNotificationsGateway(super.connection);

  @override
  Stream<void> get reconnected =>
      super.reconnected.expand<void>((_) => const [null, null]);
}

class RecoveryChat {
  RecoveryChat._(this.wire, this.gateway, this.chat, this.preferences);
  final RecoveryWire wire;
  final NextGenGateway gateway;
  final NgChatController chat;
  final SharedPreferences preferences;
  bool _disposed = false;

  static Future<RecoveryChat> create(
    WidgetTester tester, {
    String storedId = 'stored_sess_recovery',
    bool fresh = false,
    bool duplicateReconnects = false,
    void Function(RecoveryWire)? configure,
  }) async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final wire = (await tester.runAsync(() => RecoveryWire.start(storedId)))!;
    configure?.call(wire);
    final preferences = await SharedPreferences.getInstance();
    final gateway = duplicateReconnects
        ? RecoveryDuplicateNotificationsGateway(wire.connection)
        : NextGenGateway(wire.connection);
    var handedOff = false;
    addTearDown(() async {
      if (handedOff) return;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        gateway.dispose();
        await wire.close();
      });
    });
    // Connect before subscribing the chat: a root-zone initial ready event
    // must not sit in the widget fake-zone queue until AFTER open completes
    // and accidentally masquerade as a second connection/recovery read.
    await tester.runAsync(
      () => gateway.connected().timeout(const Duration(seconds: 5)),
    );
    final chat = NgChatController(
      gateway,
      sessionId: fresh ? null : storedId,
      title: 'Recovery chat',
    );
    final fixture = RecoveryChat._(wire, gateway, chat, preferences);
    addTearDown(() => fixture.close(tester));
    handedOff = true;
    await tester.runAsync(
      () => chat.open().timeout(const Duration(seconds: 5)),
    );
    await fixture.mount(tester);
    return fixture;
  }

  NgChatView view() => NgChatView(
    key: ObjectKey(chat),
    chat: chat,
    voiceComposerAdapter: FakeVoiceComposerAdapter(),
    voiceRecorder: FakeRecorder(),
  );
  Widget app({Widget? home}) => ngD3App(
    preferences: preferences,
    gateway: gateway,
    child: home ?? view(),
  );
  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(app());
    await recoveryPump(tester);
  }

  String composer(WidgetTester tester) =>
      tester.widget<TextField>(find.byKey(recoveryComposer)).controller!.text;
  List<String> get replies =>
      chat.items.whereType<NgAssistantItem>().map((i) => i.text).toList();
  List<String> get users =>
      chat.items.whereType<NgUserItem>().map((i) => i.text).toList();

  Future<void> send(WidgetTester tester, String text) async {
    final count = wire.prompts.length;
    await tester.enterText(find.byKey(recoveryComposer), text);
    await tester.pump();
    await tester.tap(find.byTooltip('Send').last);
    await recoveryUntil(
      tester,
      () => wire.prompts.length > count,
      'prompt.submit crosses real socket',
    );
    expect(wire.prompts.last['session_id'], chat.runtimeId);
    expect(wire.prompts.last['text'], AndroidPromptContext.forModel(text));
    expect(wire.prompts.last['submission_id'], isNotEmpty);
  }

  Future<void> drop(WidgetTester tester) async {
    await tester.runAsync(wire.drop);
    await recoveryUntil(
      tester,
      () => !gateway.state.isConnected,
      'WsClient observes physical close',
    );
    await recoveryPump(tester);
  }

  Future<void> reconnect(WidgetTester tester) async {
    wire.ticketGate?.release();
    gateway.retry();
    await recoveryUntil(
      tester,
      () => gateway.state.isConnected,
      'fresh socket connects',
    );
    await recoveryPump(tester);
  }

  Future<void> close(WidgetTester tester) async {
    if (_disposed) return;
    _disposed = true;
    await tester.pumpWidget(const SizedBox.shrink());
    for (final gate in wire.gates) {
      gate.release();
    }
    await tester.runAsync(() async {
      chat.dispose();
      gateway.dispose();
      await wire.close();
    });
    await tester.pump();
    expect(
      wire.transportErrors,
      isEmpty,
      reason: 'fixture gates/transport must not fail',
    );
  }
}

Future<void> recoveryPump(
  WidgetTester tester, {
  Duration advance = Duration.zero,
  int frames = 8,
}) async {
  await tester.pump(advance);
  for (var i = 0; i < frames; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

Future<void> recoveryUntil(
  WidgetTester tester,
  bool Function() ready,
  String reason,
) async {
  for (var i = 0; i < 100 && !ready(); i++) {
    await recoveryPump(tester, frames: 1);
  }
  expect(ready(), isTrue, reason: reason);
}

ScrollPosition recoveryPosition(WidgetTester tester) => tester
    .widget<ListView>(find.byKey(recoveryTranscript))
    .controller!
    .position;
