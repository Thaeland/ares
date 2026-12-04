import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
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
import 'support/ng_migration_d6_wire_chat.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? previous;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDown(() => HttpOverrides.global = previous);

  for (final profile in <String?>[null, 'secondary']) {
    for (final scenario in _Scenario.values) {
      final dashboard = scenario != _Scenario.apiOnly;
      testWidgets('NextGen stored send scenario=$scenario profile=$profile', (
        tester,
      ) async {
        final wire = (await tester.runAsync(_PrincipalGateway.start))!;
        wire.scenario = scenario;
        final connection = SavedConnection(
          id: 'routing',
          label: 'Routing fixture',
          host: '127.0.0.1',
          port: wire.server.port,
          apiKey: 'fixture-key',
          dashboardPortOverride: wire.server.port,
          dashboardUsername: dashboard ? 'admin' : null,
          dashboardPassword: dashboard ? 'fixture-password' : null,
          gatewayProfile: profile,
        );
        late final NextGenGateway gateway;
        await tester.runAsync(() async {
          gateway = NextGenGateway(connection)..start();
          if (!gateway.isRestOnly) await gateway.connected();
        });
        final chat = NgChatController(
          gateway,
          sessionId: 'S1',
          title: 'Stored dashboard chat',
        );
        try {
          await tester.runAsync(chat.open);
          final prefs = await SharedPreferences.getInstance();
          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
              builder: (_, child) => NgLocalizationScope(child: child!),
              home: NgScope(
                connManager: ConnectionManager(prefs),
                gateway: gateway,
                connections: [connection],
                switchTo: (_) async {},
                addGateway: () async {},
                signOut: (_) async {},
                reload: () async {},
                signInAgain: () async {},
                child: NgChatView(
                  chat: chat,
                  voiceComposerAdapter: FakeVoiceComposerAdapter(),
                ),
              ),
            ),
          );
          await pumpD6Wire(tester);
          await tester.enterText(ngD6Composer(), 'Routing probe');
          await tester.pump();
          await tester.tap(find.byTooltip('Send'));
          await pumpD6Wire(
            tester,
            attempts: 180,
            until: () =>
                wire.completions.isNotEmpty ||
                wire.calls('prompt.submit').isNotEmpty ||
                chat.error != null ||
                chat.items.whereType<NgUserItem>().any(
                  (item) => item.failure != null,
                ),
          );

          // Server receipt is not proof that its reply reached the client.
          // Await the actual transport outcome before asserting failure state.
          await pumpD6Wire(
            tester,
            attempts: 240,
            until: () {
              final user = chat.items.whereType<NgUserItem>().lastOrNull;
              return user != null && !user.pending && !chat.running;
            },
          );

          expect(wire.apiReads, isNotEmpty);
          if (dashboard) {
            expect(wire.completions, isEmpty);
            expect(wire.loginBodies, [
              {
                'provider': 'basic',
                'username': 'admin',
                'password': 'fixture-password',
              },
            ]);
            expect(wire.ticketCookies, isNotEmpty);
            expect(
              wire.ticketCookies,
              everyElement('hermes_session_at=fixture-cookie'),
            );
            final resumes = wire.calls('session.resume');
            expect(resumes, isNotEmpty);
            for (final resume in resumes) {
              expect((resume['params'] as Map)['session_id'], 'S1');
              // This fixture advertises legacy authority; the compatibility
              // resume key is therefore meaningful and still required.
              expect((resume['params'] as Map)['inline_images'], isFalse);
            }
            final submits = wire.calls('prompt.submit');
            expect(
              submits,
              hasLength(scenario == _Scenario.resumeDenied ? 0 : 1),
            );
            if (submits.isNotEmpty) {
              expect(
                (submits.single['params'] as Map)['session_id'],
                'runtime-S1',
              );
              expect(
                (submits.single['params'] as Map)['text'],
                'Routing probe',
              );
            }
            for (final frame in [...resumes, ...submits]) {
              expect((frame['params'] as Map)['profile'], profile);
            }
            expect(wire.calls('session.create'), isEmpty);
            expect(wire.calls('session.open'), isEmpty);
            expect(wire.calls('turn.reconcile'), isEmpty);
            switch (scenario) {
              case _Scenario.dashboard:
                await pumpD6Wire(tester, until: () => !chat.running);
                expect(ngD6AssistantText(chat), contains('Dashboard reply'));
                expect(chat.lastTurnFailed, isFalse);
              case _Scenario.resumeDenied:
                expect(chat.runtimeId, isNull);
                expect(chat.error, contains('permission_denied'));
              case _Scenario.submitDenied:
                expect(
                  chat.items.whereType<NgUserItem>().last.failure,
                  contains('permission_denied'),
                );
                expect(chat.running, isFalse);
              case _Scenario.deliveryUnknown:
                expect(
                  chat.items.whereType<NgUserItem>().last.failure,
                  isNotNull,
                  reason:
                      'a lost RPC admission remains failed/unknown, never success',
                );
                expect(chat.lastTurnFailed, isFalse);
              case _Scenario.apiOnly:
                fail('dashboard branch received the REST-only scenario');
            }
          } else {
            expect(wire.loginBodies, isEmpty);
            expect(wire.ticketCookies, isEmpty);
            expect(wire.requests, isEmpty);
            expect(wire.completions, hasLength(1));
            expect(
              wire.completions.single['authorization'],
              'Bearer fixture-key',
            );
            expect(
              wire.completions.single['body'].toString(),
              contains('Routing probe'),
            );
            expect(find.textContaining('permission_denied'), findsWidgets);
            expect(chat.lastTurnFailed, isTrue);
          }
        } finally {
          await tester.runAsync(() async {
            chat.dispose();
            gateway.dispose();
            await wire.close();
          });
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        }
      });
    }
  }
}

enum _Scenario {
  apiOnly,
  dashboard,
  resumeDenied,
  submitDenied,
  deliveryUnknown,
}

/// Principal selection is exercised at real HTTP/SSE and password-ticket/WS
/// boundaries. No controller call or transport callback is replaced.
class _PrincipalGateway {
  _PrincipalGateway(this.server);
  final HttpServer server;
  final sockets = <WebSocket>[];
  final loginBodies = <Object?>[];
  final ticketCookies = <String?>[];
  final apiReads = <String>[];
  final completions = <Map<String, dynamic>>[];
  final requests = <Map<String, dynamic>>[];
  _Scenario scenario = _Scenario.dashboard;
  bool _closed = false;

  static Future<_PrincipalGateway> start() async {
    final gateway = _PrincipalGateway(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    gateway.server.listen(gateway.handle);
    return gateway;
  }

  List<Map<String, dynamic>> calls(String method) =>
      requests.where((frame) => frame['method'] == method).toList();

  Future<void> handle(HttpRequest request) async {
    final path = request.uri.path;
    request.response.headers.contentType = ContentType.json;
    if (path == '/auth/password-login') {
      loginBodies.add(jsonDecode(await utf8.decoder.bind(request).join()));
      request.response.cookies.add(
        Cookie('hermes_session_at', 'fixture-cookie'),
      );
      request.response.write('{"ok":true}');
    } else if (path == '/api/auth/ws-ticket') {
      ticketCookies.add(request.headers.value('cookie'));
      request.response.write('{"ticket":"fixture-ticket"}');
    } else if (path == '/api/ws') {
      expect(request.uri.hasQuery, isFalse);
      expect(
        request.headers.value('sec-websocket-protocol'),
        contains('hermes-gateway-ticket.fixture-ticket'),
      );
      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);
      void send(Object value) {
        if (_closed) return;
        try {
          socket.add(jsonEncode(value));
        } on StateError {
          // A request already in the socket queue may finish after teardown
          // has closed its sink.  Teardown is intentionally idempotent.
        }
      }

      send({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          'type': 'gateway.ready',
          'payload': {
            'change_events': true,
            'heartbeat': true,
            'replay_epoch': 'fixture',
            'skin': <String, dynamic>{},
          },
        },
      });
      socket.listen((raw) {
        final frame = jsonDecode(raw as String) as Map<String, dynamic>;
        requests.add(frame);
        final method = frame['method'];
        if (scenario == _Scenario.deliveryUnknown &&
            method == 'prompt.submit') {
          socket.close();
          return;
        }
        if (scenario == _Scenario.resumeDenied && method == 'session.resume' ||
            scenario == _Scenario.submitDenied && method == 'prompt.submit') {
          send({
            'jsonrpc': '2.0',
            'id': frame['id'],
            'error': {
              'code': 4001,
              'message': 'permission_denied',
              'data': {'reason': 'permission_denied'},
            },
          });
          return;
        }
        send({
          'jsonrpc': '2.0',
          'id': frame['id'],
          'result': switch (method) {
            'session.resume' => {
              'session_id': 'runtime-S1',
              'resumed': 'S1',
              'running': false,
              'status': 'idle',
              'message_count': 2,
              'messages': <Object>[],
            },
            'config.get' => {'config': <String, dynamic>{}},
            'commands.catalog' => {'pairs': <Object>[]},
            'subagent.list' => {'subagents': <Object>[]},
            'session.control.read' => <String, dynamic>{},
            'prompt.submit' => {'status': 'streaming'},
            _ => <String, dynamic>{},
          },
        });
        if (method == 'prompt.submit') {
          send({
            'jsonrpc': '2.0',
            'method': 'event',
            'params': {
              'type': 'message.complete',
              'session_id': 'runtime-S1',
              'payload': {'text': 'Dashboard reply', 'status': 'complete'},
            },
          });
        }
      });
      return;
    } else if (path == '/v1/chat/completions') {
      completions.add({
        'authorization': request.headers.value('authorization'),
        'body': jsonDecode(await utf8.decoder.bind(request).join()),
      });
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
      );
      request.response.write(
        'data: {"choices":[{"delta":{"role":"assistant"}}]}\n\n'
        'data: {"choices":[{"delta":{},"finish_reason":"error"}],'
        '"usage":{"prompt_tokens":0,"completion_tokens":0,"total_tokens":0},'
        '"error":{"message":"permission_denied","type":"RuntimeStoreError"}}\n\n'
        'data: [DONE]\n\n',
      );
    } else if (request.method == 'GET') {
      apiReads.add(path);
      request.response.write(
        jsonEncode({
          'object': 'list',
          'data': <Object>[],
          'session': {'id': 'S1', 'user_id': 'basic:admin', 'archived': false},
        }),
      );
    } else {
      request.response.statusCode = 404;
    }
    await request.response.close();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
  }
}
