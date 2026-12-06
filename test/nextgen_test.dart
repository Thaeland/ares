import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/hermes_sign_in.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/main.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/model_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d2_wire_transport.dart';

SavedConnection _singleLogin() => SavedConnection(
  id: 'c1',
  label: 'Home',
  host: '10.0.0.5',
  port: 9119,
  apiKey: '',
  desktopGatewayUrl: 'http://10.0.0.5:9119',
  dashboardPortOverride: 9119,
  singleLogin: true,
  signInMethod: 'none',
);

NgServerRequest _request(String method, Map<String, dynamic> params) =>
    NgServerRequest(
      GatewayServerRequest.forTesting(id: 'r1', method: method, params: params),
    );

typedef _PromptCall =
    Future<Map<String, dynamic>> Function(
      String method,
      Map<String, dynamic> params,
    );

/// Real loopback WS plus the production retained-WAL admission path. Only the
/// prompt RPC is stubbed; resume/history and socket ownership remain real.
class _WireChatFixture {
  _WireChatFixture._(this.server, this.gateway, this.chat);

  final BindingServer server;
  final NextGenGateway gateway;
  final NgChatController chat;

  static Future<_WireChatFixture> open(_PromptCall onPrompt) async {
    final server = await BindingServer.start()
      ..creates = 1
      ..idleStatus = 'idle';
    server.rpc = (frame) async {
      if (frame['method'] != 'prompt.submit') return null;
      final params = Map<String, dynamic>.from(frame['params'] as Map);
      try {
        return {'result': await onPrompt('prompt.submit', params)};
      } on JsonRpcError catch (error) {
        return {
          'error': {
            'code': error.code,
            'message': error.message,
            'data': error.data,
          },
        };
      }
    };
    final gateway = NextGenGateway(server.connection);
    final chat = NgChatController(gateway, sessionId: 'stored');
    try {
      await chat.open();
      return _WireChatFixture._(server, gateway, chat);
    } catch (_) {
      chat.dispose();
      gateway.dispose();
      await server.close();
      rethrow;
    }
  }

  Future<void> waitForStockIdle([String label = '']) async {
    final stock = gateway.stockOwner().session.findChat('stored')!;
    for (var i = 0; i < 500 && stock.snapshot.hasActiveTurn; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(
      stock.snapshot.hasActiveTurn,
      isFalse,
      reason: '$label phase=${stock.snapshot.phase}, resumes=${server.resumes}',
    );
  }

  Future<void> close() async {
    chat.dispose();
    gateway.dispose();
    await server.close();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    HermesSignInVault.resetForTesting(MemorySignInSecretStore());
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = old);
  });

  group('SavedConnection single login', () {
    test('round-trips and authenticates the dashboard', () {
      final conn = _singleLogin();
      final restored = SavedConnection.fromMap(conn.toMap());
      expect(restored.singleLogin, isTrue);
      expect(restored.signInMethod, 'none');
      expect(restored.singleLoginUrl, 'http://10.0.0.5:9119');
      expect(restored.hasDashboardAuth, isTrue);
      expect(restored.usesBrowserSignIn, isFalse);
      expect(
        restored.copyWith(signInMethod: 'browser').usesBrowserSignIn,
        isTrue,
      );
    });

    test('ApiClient.forConnection reads chats from the dashboard', () {
      final api = ApiClient.forConnection(_singleLogin());
      expect(api.baseUrl, 'http://10.0.0.5:9119');
    });
  });

  group('NgInputRequest', () {
    test('approval offers once, session, always and deny in order', () {
      final parsed = NgInputRequest.parse(
        _request('approval', {
          'session_id': 's',
          'command': 'rm -rf build',
          'description': 'Clean the build',
        }),
      )!;
      expect(parsed.kind, NgRequestKind.approval);
      expect(parsed.choices, ['once', 'session', 'always', 'deny']);
      expect(parsed.command, 'rm -rf build');
      expect(parsed.body, 'Clean the build');
    });

    test('smart-denied approval only allows once or deny', () {
      final parsed = NgInputRequest.parse(
        _request('approval', {'smart_denied': true}),
      )!;
      expect(parsed.choices, ['once', 'deny']);
    });

    test('clarify reads a question batch', () {
      final parsed = NgInputRequest.parse(
        _request('clarify', {
          'questions': [
            {
              'qid': 'a',
              'question': 'Which branch?',
              'choices': ['main', 'dev'],
            },
            {'qid': 'b', 'question': 'Why?'},
          ],
        }),
      )!;
      expect(parsed.kind, NgRequestKind.clarify);
      expect(parsed.questions, hasLength(2));
      expect(parsed.questions.first.choices, ['main', 'dev']);
    });

    test('sudo and vault prompts are secrets', () {
      expect(
        NgInputRequest.parse(_request('sudo', {}))!.kind,
        NgRequestKind.secret,
      );
      final code = NgInputRequest.parse(
        _request('vault.code', {'site': 'github.com'}),
      )!;
      expect(code.masked, isFalse);
      expect(
        NgInputRequest.parse(_request('vault.save_login', {}))!.kind,
        NgRequestKind.saveLogin,
      );
      expect(NgInputRequest.parse(_request('unknown', {})), isNull);
    });
  });

  test('NgUsage reads the gateway usage fields', () {
    final u = NgUsage.parse({
      'input_tokens': 1200,
      'output_tokens': 300,
      'estimated_cost_usd': 0.0123,
      'context_used': 5000,
      'context_max': 200000,
      'api_calls': 2,
    })!;
    expect(u.input, 1200);
    expect(u.output, 300);
    expect(u.cost, closeTo(0.0123, 1e-9));
    expect(u.contextMax, 200000);
    expect(u.calls, 2);
    expect(NgUsage.parse('nope'), isNull);
  });

  test('parseModelOptions drops unavailable models and empty providers', () {
    final providers = parseModelOptions({
      'providers': [
        {
          'slug': 'openrouter',
          'name': 'OpenRouter',
          'models': ['a/b', 'c/d', 'a/b'],
          'unavailable_models': ['c/d'],
        },
        {'slug': 'empty', 'models': []},
        {
          'slug': 'anthropic',
          'models': [
            {'id': 'claude-x'},
          ],
        },
      ],
    });
    expect(providers.map((p) => p.slug), ['openrouter', 'anthropic']);
    expect(providers.first.models, ['a/b']);
    expect(providers.last.name, 'anthropic');
    expect(ngEffortLabel('xhigh'), 'Extra high');
    expect(ngEffortLabel(null), 'Default');
  });

  group('NgChatController', () {
    late NextGenGateway gateway;
    late NgChatController chat;

    setUp(() {
      gateway = NextGenGateway(_singleLogin());
      chat = NgChatController(gateway, sessionId: 'stored');
      chat.runtimeId = 'rt';
    });

    tearDown(() {
      chat.dispose();
      gateway.dispose();
    });

    StreamEvent ev(String type, [Map<String, dynamic> data = const {}]) =>
        StreamEvent(type: type, data: data, sessionId: 'rt');

    test('streams a reply with reasoning and a tool call', () async {
      gateway.debugEmit(ev('message.start'));
      gateway.debugEmit(ev('reasoning.delta', {'text': 'Thinking '}));
      gateway.debugEmit(
        ev('tool.start', {
          'tool_id': 't1',
          'name': 'terminal',
          'context': 'ls -la',
        }),
      );
      gateway.debugEmit(ev('status.update', {'text': 'running ls'}));
      await pumpEventQueue();
      expect(chat.running, isTrue);
      expect(chat.status, 'running ls');
      final reasoning = chat.items.whereType<NgAssistantItem>().singleWhere(
        (item) => item.reasoning == 'Thinking ',
      );
      expect(reasoning.reasoning, 'Thinking ');
      final toolReply = chat.items.whereType<NgAssistantItem>().singleWhere(
        (item) => item.tools.isNotEmpty,
      );
      expect(toolReply.tools.single.running, isTrue);
      expect(toolReply.tools.single.detail, 'ls -la');

      gateway.debugEmit(
        ev('tool.complete', {
          'tool_id': 't1',
          'duration_s': 0.4,
          'result': 'two files',
        }),
      );
      gateway.debugEmit(ev('message.delta', {'text': 'Done '}));
      gateway.debugEmit(ev('message.delta', {'text': 'here.'}));
      gateway.debugEmit(
        ev('message.complete', {
          'usage': {'input_tokens': 10, 'output_tokens': 4},
        }),
      );
      gateway.debugEmit(ev('turn.end'));
      await pumpEventQueue();
      final reply = chat.items.whereType<NgAssistantItem>().singleWhere(
        (item) => item.text == 'Done here.',
      );
      expect(reply.text, 'Done here.');
      expect(toolReply.tools.single.running, isFalse);
      expect(toolReply.tools.single.output, 'two files');
      expect(toolReply.tools.single.durationSeconds, 0.4);
      expect(reply.outputTokens, 4);
      expect(chat.running, isFalse);
      expect(reply.open, isFalse);
    });

    test('ignores events for other sessions', () async {
      gateway.debugEmit(
        StreamEvent(
          type: 'message.delta',
          data: const {'text': 'x'},
          sessionId: 'someone-else',
        ),
      );
      await pumpEventQueue();
      expect(chat.items, isEmpty);
    });

    test('routes an approval to the chat and answers it', () async {
      Map<String, dynamic>? answered;
      gateway.debugRequest(
        GatewayServerRequest.forTesting(
          id: 'ap1',
          method: 'approval',
          params: {'session_id': 'rt', 'command': 'git push'},
          respond: (result) {
            answered = result;
            return true;
          },
        ),
      );
      await pumpEventQueue();
      expect(chat.request?.kind, NgRequestKind.approval);
      expect(gateway.needsYou, contains('rt'));
      expect(chat.answerApproval('session'), isTrue);
      expect(answered, {'choice': 'session'});
      expect(chat.request, isNull);
      expect(gateway.openRequests, isEmpty);
    });

    test('a turn error ends the turn and keeps queued prompts', () async {
      gateway.debugEmit(ev('message.start'));
      await pumpEventQueue();
      chat.enqueue('next one');
      expect(chat.queued.single.text, 'next one');
      gateway.debugEmit(ev('turn.error', {'message': 'Provider down'}));
      await pumpEventQueue();
      expect(chat.running, isFalse);
      expect(chat.error, 'Provider down');
      expect(chat.localQueuePaused, isTrue);
    });

    test(
      'pause wins a scheduled local drain; resume sends edited head once',
      () async {
        final sends = <String>[];
        final legacy = await _WireChatFixture.open((method, params) async {
          if (method == 'prompt.submit') {
            sends.add(AndroidPromptContext.userText(params['text']));
          }
          return {'status': 'queued'};
        });
        final owner = legacy.chat;
        addTearDown(legacy.close);
        owner.enqueue('first');
        owner.enqueue('second');
        owner.setLocalQueuePaused(false);
        owner.setLocalQueuePaused(true);
        await pumpEventQueue();
        expect(sends, isEmpty);
        owner.unqueue(owner.queued.first);
        final old = owner.queued.single;
        owner.editLocalQueue(old, 'new second');
        owner.editLocalQueue(old, 'stale');
        owner.setLocalQueuePaused(false);
        owner.setLocalQueuePaused(false);
        await pumpEventQueue();
        expect(sends, ['new second']);
        expect(owner.queued, isEmpty);
      },
    );

    test('an empty device queue cannot be parked', () {
      chat.setLocalQueuePaused(true);
      expect(chat.localQueuePaused, isFalse);
    });

    test(
      'queueing a fresh prompt lifts a park without sending mid-turn',
      () async {
        gateway.debugEmit(ev('message.start'));
        await pumpEventQueue();
        chat.enqueue('held');
        chat.setLocalQueuePaused(true);
        chat.enqueue('fresh');
        await pumpEventQueue();
        expect(chat.running, isTrue);
        expect(chat.localQueuePaused, isFalse);
        expect(chat.queued.map((row) => row.text), ['held', 'fresh']);
      },
    );

    test('removing the last held prompt clears the park', () {
      chat.enqueue('only');
      chat.setLocalQueuePaused(true);
      chat.unqueue(chat.queued.single);
      expect(chat.localQueuePaused, isFalse);
      expect(chat.queued, isEmpty);
    });

    test(
      'row send while busy unparks, promotes, and admits the row once',
      () async {
        final sends = <String>[];
        final legacy = await _WireChatFixture.open((method, params) async {
          if (method == 'prompt.submit') {
            sends.add(AndroidPromptContext.userText(params['text']));
          }
          return {'status': 'queued'};
        });
        final owner = legacy.chat;
        addTearDown(legacy.close);
        legacy.gateway.debugEmit(
          StreamEvent(
            type: 'message.start',
            data: const {},
            sessionId: 'runtime',
          ),
        );
        await pumpEventQueue();
        owner.enqueue('first');
        owner.enqueue('second');
        owner.setLocalQueuePaused(true);
        final second = owner.queued.last;
        await owner.sendQueuedNow(second);
        expect(owner.localQueuePaused, isFalse);
        expect(owner.queued.first.text, 'second');
        expect(sends, isEmpty);
        legacy.gateway.debugEmit(
          StreamEvent(
            type: 'message.complete',
            data: const {},
            sessionId: 'runtime',
          ),
        );
        legacy.gateway.debugEmit(
          StreamEvent(type: 'turn.end', data: const {}, sessionId: 'runtime'),
        );
        await pumpEventQueue();
        expect(sends, ['second']);
        expect(owner.queued.single.text, 'first');
        expect(owner.running, isTrue);
      },
    );

    test(
      'send includes submission_id and retries without it on legacy gateway',
      () async {
        final calls = <Map<String, dynamic>>[];
        final legacyGateway = await _WireChatFixture.open((
          method,
          params,
        ) async {
          calls.add({'method': method, ...params});
          if (method == 'prompt.submit' &&
              params.containsKey('submission_id')) {
            throw JsonRpcError(
              'prompt.submit',
              'Invalid params: submission_id: Extra inputs are not permitted',
              code: 4000,
            );
          }
          return {'ok': true};
        });
        final localChat = legacyGateway.chat;
        addTearDown(legacyGateway.close);

        final accepted = await localChat.send('hello');
        expect(accepted, isTrue);
        expect(calls, hasLength(2));
        expect(calls[0]['method'], 'prompt.submit');
        expect(calls[0]['submission_id'], isA<String>());
        expect((calls[0]['submission_id'] as String).isNotEmpty, isTrue);
        expect(calls[1]['method'], 'prompt.submit');
        expect(calls[1].containsKey('submission_id'), isFalse);
        expect(calls[1]['text'], AndroidPromptContext.forModel('hello'));
        expect(calls[1]['session_id'], 'runtime');
      },
    );

    test(
      'send does not retry on unrelated 4000 error and retryLast reuses submission_id',
      () async {
        var shouldFail = true;
        final calls = <Map<String, dynamic>>[];
        final errGateway = await _WireChatFixture.open((method, params) async {
          calls.add({'method': method, ...params});
          if (method == 'prompt.submit' && shouldFail) {
            throw JsonRpcError('prompt.submit', 'Session busy', code: 4000);
          }
          return {'ok': true};
        });
        final localChat = errGateway.chat;
        addTearDown(errGateway.close);

        final first = await localChat.send('hello');
        expect(first, isFalse);
        expect(calls, hasLength(1));
        final firstSubId = calls.single['submission_id'] as String;

        await errGateway.waitForStockIdle('before retry');
        shouldFail = false;
        await localChat.retryLast();
        expect(calls, hasLength(2));
        expect(calls[1]['submission_id'], firstSubId);

        errGateway.server.event('turn.end', {'status': 'interrupted'});
        await errGateway.waitForStockIdle('before new send');
        await localChat.send('second message');
        expect(calls, hasLength(3));
        expect(calls[2]['submission_id'], isNot(firstSubId));
      },
    );
  });

  test('NextGenPreferences persist look and recent models', () async {
    final prefs = await SharedPreferences.getInstance();
    await NextGenPreferences.setAccent(prefs, NgAccent.green);
    await NextGenPreferences.setThemeMode(prefs, ThemeMode.dark);
    await NextGenPreferences.pushRecentModel(prefs, 'a/b');
    await NextGenPreferences.pushRecentModel(prefs, 'c/d');
    await NextGenPreferences.pushRecentModel(prefs, 'a/b');
    NextGenPreferences.load(prefs);
    expect(NextGenLook.instance.accent, NgAccent.green);
    expect(NextGenLook.instance.themeMode, ThemeMode.dark);
    expect(NextGenPreferences.recentModels(prefs), ['a/b', 'c/d']);
    await NextGenPreferences.setAccent(prefs, NgAccent.blue);
    await NextGenPreferences.setThemeMode(prefs, ThemeMode.system);
  });

  test('nextGenTheme keeps the shared tokens and adds NgColors', () {
    final theme = nextGenTheme(Brightness.dark, NextGenLook.instance);
    expect(theme.extension<NgColors>(), isNotNull);
    expect(theme.extensions.length, greaterThan(1));
  });

  testWidgets('setup opens directly into Ares with no interface chooser', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(HermesApp(connManager: ConnectionManager(prefs)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setup-interface-choice')), findsNothing);
    expect(find.byKey(const Key('setup-interface-classic')), findsNothing);
    expect(find.byKey(const Key('setup-interface-nextgen')), findsNothing);
    expect(find.text('Welcome to Ares'), findsOneWidget);
    // The setup brand header can push the address form below the fold.
    expect(find.text('Dashboard address', skipOffstage: false), findsOneWidget);
    expect(
      find.text('Find on my network', skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets('connect screen explains an unreachable address', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(HermesApp(connManager: ConnectionManager(prefs)));
    await tester.pumpAndSettle();
    // The setup brand header can push the address form below the fold.
    final field = find.byType(TextField, skipOffstage: false).first;
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'ftp://nope');
    await tester.tap(find.text('Test'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'must start with http:// or https://',
        skipOffstage: false,
      ),
      findsOneWidget,
    );
  });
}
