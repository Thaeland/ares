import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/normal_gateway_pending_store.dart';
import 'package:hermes_android/core/services/verbose_mode_preference.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/fake_voice_composer_adapter.dart';
import 'support/fake_voice_recorder.dart';
import 'support/ng_migration_d2_chat.dart';
import 'support/ng_migration_d2_chat_chat.dart';
import 'support/live_transcript_wire_peer.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

Map<String, dynamic> _row(
  int id,
  String role,
  String content, {
  Map<String, dynamic> extra = const {},
}) => {'id': id, 'role': role, 'content': content, ...extra};
Map<String, dynamic> _reportRow(int id) => _row(
  id,
  'assistant',
  'Internal report body',
  extra: {
    'display_kind': 'async_delegation_complete',
    'display_metadata': {'display_text': 'Internal report preview'},
  },
);
Finder _text(String text) => find.textContaining(text, findRichText: true);
Finder _transcript() => find.byKey(const ValueKey('ng-transcript'));
Finder _inTranscript(String text) =>
    find.descendant(of: _transcript(), matching: _text(text));
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
}

Future<void> _verbose(bool value) =>
    VerboseModePreferenceStore.setEnabled(value);

/// Check rendered prose, including rich spans, rather than treating controller
/// content (which must retain hidden details) as proof of visible content.
void _shown(List<String> text) {
  for (final value in text) {
    expect(_inTranscript(value), findsWidgets, reason: value);
  }
}

void _hidden(List<String> text) {
  for (final value in text) {
    expect(_inTranscript(value), findsNothing, reason: value);
  }
}

void _quiet() {
  expect(
    find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('ng-verbose-meta-'),
    ),
    findsNothing,
  );
}

void _stopped(WidgetTester tester, _Fixture f) {
  expect(f.chat.running, isFalse);
  expect(
    find.descendant(
      of: _transcript(),
      matching: find.byType(CircularProgressIndicator),
    ),
    findsNothing,
  );
}

void _notice(_Fixture f, String text) {
  expect(f.chat.error, contains(text));
  expect(_text(text), findsWidgets);
  expect(f.chat.running, isFalse, reason: 'terminal failure must not spin');
}

Future<void> _refresh(WidgetTester tester, _Fixture f) async {
  final reads = f.history.historyReads;
  if (f.sse) {
    await f.chat.reloadTranscript();
  } else {
    await tester.runAsync(f.chat.reloadTranscript);
  }
  await _frames(tester);
  expect(
    f.history.historyReads,
    greaterThan(reads),
    reason: 'actual HTTP refresh must run',
  );
}

Future<void> _tapDisclosure(
  WidgetTester tester,
  IconData icon, {
  int index = 0,
}) async {
  // A reverse lazy list visits elements newest-first. Index disclosures by
  // rendered source order, not framework element traversal order.
  final icons = find.byIcon(icon).evaluate().toList()
    ..sort(
      (a, b) => tester
          .getTopLeft(find.byElementPredicate((e) => identical(e, a)))
          .dy
          .compareTo(
            tester
                .getTopLeft(find.byElementPredicate((e) => identical(e, b)))
                .dy,
          ),
    );
  final target = find.byElementPredicate((e) => identical(e, icons[index]));
  final hit = find.ancestor(of: target, matching: find.byType(InkWell)).first;
  await tester.ensureVisible(hit);
  await tester.tap(hit);
  await _frames(tester);
}

class _Fixture {
  _Fixture({this.sse = false})
    : history = sse ? _SseClient() : NgD2HistoryClient();

  final bool sse;
  LiveTranscriptPeer? peer;

  Future<void> initialize(WidgetTester tester) async {
    if (!sse) {
      peer = await tester.runAsync(LiveTranscriptPeer.start);
      peer!
        ..runtime = 'rt-stored-chat'
        ..stored = 'stored-chat'
        ..autoStart = false
        ..readRows = () {
          history.historyReads++;
          return history.rows;
        }
        ..failHistory = () => history.fail;
    }
    gateway = sse
        ? NextGenGateway(
            SavedConnection(
              id: 'verbose-rest',
              label: 'REST',
              host: 'fixture.invalid',
              port: 8642,
              apiKey: 'fixture-key',
            ),
            restHttpClient: history,
          )
        : NextGenGateway(peer!.connection);
    if (!sse) {
      peer!.rpc = (method, params) async {
        if (method == 'session.resume') {
          resumeReads++;
          return resumeRead == null ? Map.of(resumeResult) : resumeRead!();
        }
        if (method == 'prompt.submit') {
          expectSync(params['session_id'], 'rt-stored-chat');
          expectSync(params['text'], isA<String>());
          final call = Completer<Map<String, dynamic>>();
          pending.add(call);
          turn = 'wire-turn-${pending.length}';
          if (autoStart) emit('message.start', {});
          final result = await call.future;
          return {
            ...result,
            'submission_id': params['submission_id'],
            'session_id': params['session_id'],
          };
        }
        if (method == 'session.steer') {
          steerParams.add(Map<String, dynamic>.from(params));
          return steerRead?.call() ?? {'status': 'queued'};
        }
        return switch (method) {
          'gateway.ping' => {'pong': true},
          'client.capabilities' => {'client_activity': false},
          _ => throw StateError('Unexpected transcript RPC $method'),
        };
      };
    }
    chat = NgChatController(
      gateway,
      sessionId: 'stored-chat',
      title: 'Fixture chat',
    );
  }

  final NgD2HistoryClient history;
  late final NextGenGateway gateway;
  late final NgChatController chat;
  final navigator = GlobalKey<NavigatorState>();
  final pending = <Completer<Map<String, dynamic>>>[];
  String turn = '';
  bool autoStart = true;
  int resumeReads = 0;
  Future<Map<String, dynamic>> Function()? resumeRead;
  Future<Map<String, dynamic>> Function()? steerRead;
  final steerParams = <Map<String, dynamic>>[];
  Map<String, dynamic> resumeResult = {
    'session_id': 'rt-stored-chat',
    'running': true,
  };
  _SseClient get client => history as _SseClient;
  int get submissions =>
      gateway.isRestOnly ? client.submissions : pending.length;
  Widget screen() => NgChatView(
    chat: chat,
    voiceComposerAdapter: FakeVoiceComposerAdapter(),
    voiceRecorder: FakeRecorder(),
  );
  Future<void> open(WidgetTester tester) async {
    await initialize(tester);
    var closed = false;
    Future<void> close() async {
      if (closed) return;
      closed = true;
      for (final call in pending) {
        if (!call.isCompleted) call.complete({'status': 'started'});
      }
      if (gateway.isRestOnly) {
        await tester.runAsync(client.closeBody);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      chat.dispose();
      gateway.dispose();
      if (peer != null) {
        await tester.runAsync(peer!.close);
        expect(peer!.refusals, isEmpty);
      }
      await tester.pump(const Duration(seconds: 1));
    }

    if (sse) {
      addTearDown(close);
    } else {
      liveTranscriptFinalizers.add(close);
    }
    final initialRunning = resumeResult['running'];
    resumeResult['running'] = false;
    if (sse) {
      await chat.open();
    } else {
      await tester.runAsync(chat.open);
    }
    resumeResult['running'] = initialRunning;
    final wrapped = await ngMigrationD2App(
      gateway,
      Navigator(
        key: navigator,
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: TextButton(
              onPressed: () => navigator.currentState!.push(
                MaterialPageRoute<void>(builder: (_) => screen()),
              ),
              child: const Text('Open fixture chat'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(wrapped);
    await tester.tap(find.text('Open fixture chat'));
    await _frames(tester);
  }

  Future<void> leave(WidgetTester tester) async {
    final visit = ModalRoute.of(tester.element(find.byType(NgChatView)))!;
    navigator.currentState!.removeRoute(visit);
    await _frames(tester);
    expect(find.byType(NgChatView), findsNothing);
  }

  Future<void> reopen(WidgetTester tester) async {
    await tester.tap(find.text('Open fixture chat'));
    await _frames(tester);
    expect(chat.storedId, 'stored-chat');
  }

  Future<void> send(WidgetTester tester, [String prompt = 'Question']) async {
    final before = submissions;
    await tester.enterText(
      find.byKey(const ValueKey('ng-composer-field')),
      prompt,
    );
    await tapD2ChatSend(tester);
    await _frames(tester);
    expect(
      submissions,
      before + 1,
      reason: 'real composer must issue exactly one request',
    );
    if (!sse) {
      expect(peer!.prompts, hasLength(submissions));
      expect(
        gateway
            .stockOwner()
            .session
            .findChat('stored-chat')!
            .snapshot
            .wireEmitted,
        isTrue,
        reason:
            'the real WsClient physical onSent must reach the retained owner',
      );
    }
  }

  void emit(String type, Map<String, dynamic> data) =>
      peer!.event(type, data, turnId: turn);
  void global(String type, Map<String, dynamic> data, {String? turn}) =>
      peer!.event(type, data, turnId: turn, global: true);
  void ack() {
    if (!pending.last.isCompleted) pending.last.complete({'status': 'started'});
  }

  Future<void> complete(WidgetTester tester, String text) async {
    emit('message.complete', {'text': text});
    emit('turn.end', {'status': 'completed'});
    ack();
    await _frames(tester);
    _stopped(tester, this);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40 && chat.running; i++) {
      await tester.runAsync(() async {});
      await tester.pump();
    }
    expect(chat.running, isFalse, reason: 'actual SSE consumer must settle');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    verboseModeEnabled.value = false;
    mockChatImageRecovery();
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = old);
  });
  // All short transcripts fit, so absence never accidentally passes due to
  // lazy-list eviction. Explicit eviction tests use their own smaller surface.
  Future<void> surface(
    WidgetTester tester, [
    Size size = const Size(1000, 2400),
  ]) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }

  liveTranscriptTestWidgets(
    'saved history keeps all user and assistant prose in receipt order',
    (tester) async {
      await surface(tester);
      final f = _Fixture();
      f.history.rows = [
        _row(1, 'user', 'Saved question'),
        _row(
          2,
          'assistant',
          'I will inspect',
          extra: {
            'tool_calls': [
              {
                'id': 'saved-tool',
                'function': {'name': 'terminal', 'arguments': '{}'},
              },
            ],
          },
        ),
        _row(
          3,
          'tool',
          'Saved tool output',
          extra: {'name': 'terminal', 'tool_call_id': 'saved-tool'},
        ),
        _row(
          4,
          'assistant',
          'Saved final',
          extra: {
            '_gateway_reasoning': 'Saved reasoning detail',
            'model': 'private-model-metadata',
            'status': 'completed',
          },
        ),
        _reportRow(5),
      ];
      await f.open(tester);
      _shown([
        'Saved question',
        'I will inspect',
        'Saved final',
        'Internal report preview',
      ]);
      _hidden([
        'Saved tool output',
        'Saved reasoning detail',
        'Internal report body',
        'private-model-metadata',
      ]);
      _quiet();
      _stopped(tester, f);
      expect(f.history.historyReads, 1);
    },
  );

  liveTranscriptTestWidgets(
    'cold-open interrupted stock history keeps prose without deleting raw content',
    (tester) async {
      await surface(tester);
      final stock =
          jsonDecode(
                File(
                  'test/fixtures/normal_gateway_interrupted_stock.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final rows = (stock['history'] as List)
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList();
      final partial = rows.last['content'] as String;
      final f = _Fixture()..history.rows = rows;
      await f.open(tester);
      _shown(['Prompt']);
      _shown([partial]);
      expect(f.history.rows.last['content'], partial);
      await f.leave(tester);
      await _verbose(true);
      await f.reopen(tester);
      _shown(['Prompt', partial]);
      _stopped(tester, f);
      expect(f.submissions, 0);
    },
  );

  liveTranscriptTestWidgets(
    'saved prose preserves order across commentary and tools',
    (tester) async {
      await surface(tester);
      final f = _Fixture()
        ..history.rows = [
          _row(1, 'user', 'Saved question'),
          _row(2, 'assistant', 'First final', extra: {'completed': true}),
          _row(3, 'assistant', 'Unconfirmed commentary'),
          _row(4, 'tool', 'Tool result', extra: {'name': 'terminal'}),
          _row(
            5,
            'assistant',
            'Second final',
            extra: {'finish_reason': 'stop'},
          ),
          _row(6, 'assistant', 'Unconfirmed tail'),
        ];
      await f.open(tester);
      _shown([
        'Saved question',
        'First final',
        'Unconfirmed commentary',
        'Second final',
        'Unconfirmed tail',
      ]);
      _hidden(['Tool result']);
      expect(
        tester.getTopLeft(_inTranscript('First final').first).dy,
        lessThan(tester.getTopLeft(_inTranscript('Second final').first).dy),
      );
      expect(f.submissions, 0);
      _quiet();
    },
  );

  for (final verbose in [false, true]) {
    liveTranscriptTestWidgets(
      'current work and detail follow live reasoning/tools/subagents: verbose=$verbose',
      (tester) async {
        await surface(tester);
        await _verbose(verbose);
        final f = _Fixture();
        await f.open(tester);
        await f.send(tester);
        expect(f.chat.running, isTrue);
        f.emit('reasoning.delta', {
          'text': 'Hidden reasoning body',
          'verbose': true,
        });
        await _frames(tester);
        _hidden(['Hidden reasoning body']);
        f.emit('tool.start', {
          'name': 'terminal',
          'tool_id': 't1',
          'context': 'Running the regression tests',
        });
        f.emit('tool.start', {'name': 'read_file', 'tool_id': 't2'});
        await _frames(tester);
        expect(
          f.chat.items
              .whereType<NgAssistantItem>()
              .expand((r) => r.tools)
              .where((t) => t.running)
              .map((t) => t.id),
          ['t1', 't2'],
        );
        expect(_text('read_file'), findsWidgets);
        f.emit('tool.complete', {'name': 'read_file', 'tool_id': 't2'});
        await _frames(tester);
        expect(_text('Running the regression tests'), findsWidgets);
        f.emit('tool.progress', {
          'name': 'terminal',
          'tool_id': 't1',
          'preview': 'Checking the Android build',
        });
        await _frames(tester);
        expect(_text('Checking the Android build'), findsWidgets);
        f.emit('tool.complete', {'name': 'terminal', 'tool_id': 't1'});
        f.emit('reasoning.delta', {'text': 'Reasoning resumes'});
        f.emit('subagent.start', {
          'subagent_id': 'child',
          'goal': 'Inspect child',
        });
        await _frames(tester);
        expect(_text('Inspect child'), findsWidgets);
        f.emit('subagent.complete', {
          'subagent_id': 'child',
          'status': 'completed',
        });
        f.emit('message.delta', {'text': 'Active commentary'});
        f.emit('message.interim', {
          'text': 'Active commentary',
          'already_streamed': true,
        });
        f.emit('message.delta', {'text': 'Partial draft'});
        await _frames(tester);
        _shown(['Active commentary', 'Partial draft']);
        _quiet();
        await f.complete(tester, 'Final answer');
        _shown(['Question', 'Final answer']);
        f.global('subagent.complete', {
          'subagent_id': 'child',
          'status': 'completed',
        });
        await _frames(tester);
        _stopped(tester, f);
        expect(f.submissions, 1);
      },
    );

    liveTranscriptTestWidgets(
      'parent settlement ignores running and late children: verbose=$verbose',
      (tester) async {
        await surface(tester);
        await _verbose(verbose);
        final f = _Fixture();
        await f.open(tester);
        await f.send(tester);
        f.emit('subagent.start', {
          'subagent_id': 'child',
          'goal': 'Slow child',
        });
        await _frames(tester);
        expect(f.chat.subagents, isNotEmpty);
        await f.complete(tester, 'Parent done');
        f.global('subagent.start', {
          'subagent_id': 'late-child',
          'goal': 'Late observer',
        });
        f.global('subagent.complete', {
          'subagent_id': 'child',
          'status': 'completed',
        });
        await _frames(tester);
        _stopped(tester, f);
        await f.send(tester, 'Next question');
        f.global('subagent.update', {
          'subagent_id': 'late-child',
          'goal': 'Previous parent observer',
        });
        f.emit('tool.start', {'name': 'read_file', 'tool_id': 'next-tool'});
        await _frames(tester);
        expect(f.chat.running, isTrue);
        expect(_text('read_file'), findsWidgets);
        await f.complete(tester, 'Next final');
        expect(f.submissions, 2);
      },
    );

    liveTranscriptTestWidgets(
      'leave, fail, reopen retains a non-spinning error: verbose=$verbose',
      (tester) async {
        await surface(tester);
        await _verbose(verbose);
        final f = _Fixture();
        await f.open(tester);
        await f.send(tester);
        f.emit('message.delta', {'text': 'Interrupted received partial'});
        await f.leave(tester);
        f.emit('turn.error', {
          'error': 'Retained gateway failure',
          'message': 'Retained gateway failure',
        });
        f.ack();
        await _frames(tester);
        expect(find.byType(SnackBar), findsNothing);
        await f.reopen(tester);
        _notice(f, 'Retained gateway failure');
        _shown(['Interrupted received partial']);
        expect(f.submissions, 1);
      },
    );

    for (final io in ['held', 'rejected']) {
      liveTranscriptTestWidgets(
        'owned failure revokes prose before $io durable receipt: verbose=$verbose',
        (tester) async {
          await surface(tester);
          await _verbose(verbose);
          final original = SharedPreferencesStorePlatform.instance;
          final platform = _TerminalReceiptPlatform(await original.getAll());
          SharedPreferencesStorePlatform.instance = platform;
          addTearDown(() {
            platform.reject = false;
            if (!platform.release.isCompleted) platform.release.complete();
            SharedPreferencesStorePlatform.instance = original;
          });
          final f = _Fixture();
          await f.open(tester);
          liveTranscriptFinalizers.add(() async {
            platform.reject = false;
            if (!platform.release.isCompleted) platform.release.complete();
          });
          await f.send(tester, 'Prior question');
          await f.complete(tester, 'Prior successful final');
          await f.send(tester, 'Failing question');
          f.emit('message.delta', {'text': 'Revoked current reply'});
          f.emit('message.complete', {'text': 'Revoked current reply'});
          await _frames(tester);
          _shown(['Revoked current reply']);
          platform
            ..armed = true
            ..hold = io == 'held'
            ..reject = io == 'rejected';
          f.emit('turn.error', {
            'message': 'Authoritative current failure',
            'error': 'Authoritative current failure',
          });
          f.ack();
          await _frames(tester);
          _notice(f, 'Authoritative current failure');
          _shown([
            'Revoked current reply',
            'Prior successful final',
            'Failing question',
          ]);
          unawaited(f.chat.send('Must remain fenced until receipt is durable'));
          await _frames(tester);
          expect(
            f.submissions,
            2,
            reason: 'failed receipt persistence must not admit a new turn',
          );
          expect(
            platform.entered.isCompleted,
            isTrue,
            reason:
                'terminal receipt must be durably fenced, including across a cold restart',
          );
          if (io == 'rejected') {
            expect(platform.attempts, greaterThanOrEqualTo(2));
          }
          await f.leave(tester);
          await f.reopen(tester);
          _notice(f, 'Authoritative current failure');
          _shown(['Revoked current reply']);
          platform.reject = false;
          platform.release.complete();
          await _frames(tester);
          expect(f.submissions, 2);
        },
      );
    }
  }

  liveTranscriptTestWidgets(
    'chronological active reattachment retains stored owner without resending',
    (tester) async {
      await surface(tester);
      final f = _Fixture();
      await f.open(tester);
      await f.send(tester);
      f.emit('message.delta', {'text': 'Hidden live prose'});
      f.emit('tool.start', {'name': 'terminal', 'tool_id': 'active'});
      await _frames(tester);
      final owner = f.chat;
      await f.leave(tester);
      await f.reopen(tester);
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat,
        same(owner),
      );
      expect(f.chat.storedId, 'stored-chat');
      expect(f.gateway.storedIdFor('rt-stored-chat'), 'stored-chat');
      expect(f.chat.running, isTrue);
      _shown(['Hidden live prose']);
      _shown(['Question']);
      expect(_text('terminal'), findsWidgets);
      await f.complete(tester, 'Done after reattachment');
      _shown(['Done after reattachment']);
      expect(f.submissions, 1);
    },
  );

  liveTranscriptTestWidgets(
    'message.complete is a reply receipt, not RPC or lifecycle settlement',
    (tester) async {
      await surface(tester);
      final f = _Fixture();
      await f.open(tester);
      await f.send(tester);
      f.emit('message.delta', {'text': 'Answer'});
      f.emit('message.complete', {'text': 'Answer'});
      await _frames(tester);
      _shown(['Question', 'Answer']);
      expect(
        f.chat.running,
        isTrue,
        reason: 'receipt alone must not release active turn ownership',
      );
      f.ack();
      await _frames(tester);
      expect(f.chat.running, isTrue);
      f.history.rows = [
        _row(1, 'user', 'Question'),
        _row(2, 'assistant', 'Saved answer', extra: {'status': 'completed'}),
      ];
      f.resumeResult = {
        'session_id': 'rt-stored-chat',
        'running': false,
        'status': 'completed',
      };
      await tester.runAsync(f.chat.open);
      await _frames(tester);
      _stopped(tester, f);
      _shown(['Saved answer', 'Answer']);
      expect(f.submissions, 1);
    },
  );

  liveTranscriptTestWidgets(
    'owned successful turn.end promotes final deltas once and survives reopen',
    (tester) async {
      await surface(tester);
      final f = _Fixture();
      await f.open(tester);
      await f.send(tester);
      f.emit('message.delta', {'text': 'Final deltas'});
      await _frames(tester);
      _shown(['Final deltas']);
      f.emit('turn.end', {'status': 'completed'});
      f.ack();
      await _frames(tester);
      expect(_inTranscript('Final deltas'), findsOneWidget);
      _stopped(tester, f);
      await f.leave(tester);
      await f.reopen(tester);
      expect(_inTranscript('Final deltas'), findsOneWidget);
      expect(f.submissions, 1);
    },
  );

  for (final flag in [
    'response_previewed',
    'response_reused',
    'response_transformed',
  ]) {
    liveTranscriptTestWidgets(
      'NextGen $flag keeps preview and commentary in receipt order',
      (tester) async {
        await surface(tester);
        final f = _Fixture();
        await f.open(tester);
        await f.send(tester);
        for (final text in [
          'Unselected commentary',
          'Selected final preview',
        ]) {
          f.emit('message.delta', {'text': text});
          f.emit('message.interim', {'text': text, 'already_streamed': true});
        }
        await _frames(tester);
        _shown(['Unselected commentary', 'Selected final preview']);
        f.emit('message.complete', {
          'text': 'Selected final preview',
          flag: true,
        });
        f.emit('turn.end', {'status': 'completed'});
        f.ack();
        await _frames(tester);
        _shown(['Unselected commentary']);
        expect(_inTranscript('Selected final preview'), findsOneWidget);
        await f.leave(tester);
        await f.reopen(tester);
        _shown(['Unselected commentary']);
        expect(_inTranscript('Selected final preview'), findsOneWidget);
      },
    );
  }

  for (final status in ['failed', 'interrupted', 'unknown']) {
    liveTranscriptTestWidgets(
      'NextGen $status completion retains prose without unknown artifacts',
      (tester) async {
        await surface(tester);
        final f = _Fixture();
        await f.open(tester);
        await f.send(tester);
        f.emit('message.delta', {'text': 'Incomplete answer'});
        f.emit('message.complete', {
          'text': 'Incomplete answer',
          'status': status,
        });
        f.resumeResult = {
          'session_id': 'rt-stored-chat',
          'running': false,
          'status': status == 'unknown' ? 'idle' : status,
          if (status != 'unknown')
            'inflight': {'status': status, 'error': 'Terminal $status'},
        };
        f.ack();
        await _frames(tester);
        _shown(['Incomplete answer']);
        if (status == 'unknown') {
          _stopped(tester, f);
          expect(f.chat.error, isNull);
          expect(_text('could not be confirmed'), findsNothing);
        } else {
          _notice(f, 'Terminal $status');
        }
      },
    );
  }

  liveTranscriptTestWidgets(
    'admission ACK alone never starts an unsolicited resume or history flight',
    (tester) async {
      await surface(tester);
      final f = _Fixture();
      await f.open(tester);
      await f.send(tester);
      final resumes = f.resumeReads;
      final history = f.history.historyReads;
      f.ack();
      await _frames(tester);
      expect(f.resumeReads, resumes);
      expect(f.history.historyReads, history);
      expect(f.chat.running, isTrue);
      expect(f.submissions, 1);
      f.emit('message.delta', {'text': 'A received reply'});
      f.emit('message.complete', {'text': 'A received reply'});
      await _frames(tester);
      expect(f.chat.running, isTrue);
      f.emit('turn.end', {'status': 'completed'});
      await _frames(tester);
      _stopped(tester, f);
      _shown(['A received reply']);
    },
  );

  for (final staleStatus in ['error', 'completed']) {
    liveTranscriptTestWidgets(
      'real admission ACK queues fresh idle recovery but never adopts held pre-ACK $staleStatus',
      (tester) async {
        await surface(tester);
        final f = _Fixture();
        await f.open(tester);
        await f.send(tester, 'Unconfirmed prompt');
        f.emit('message.delta', {'text': 'Unconfirmed received prose'});
        await _frames(tester);
        final owner = f.gateway.stockOwner().session.findChat('stored-chat')!;
        final turn = owner.snapshot.turnId;
        final held = Completer<Map<String, dynamic>>();
        var entered = false;
        final before = f.resumeReads;
        f.resumeRead = () {
          if (!entered) {
            entered = true;
            return held.future;
          }
          return Future.value({
            'session_id': 'rt-stored-chat',
            'running': false,
            'status': 'idle',
          });
        };
        liveTranscriptFinalizers.add(() async {
          if (!held.isCompleted) {
            held.complete({'session_id': 'rt-stored-chat', 'running': true});
          }
        });
        owner.requestRecovery();
        for (var i = 0; i < 20 && !entered; i++) {
          await _frames(tester);
        }
        expect(entered, isTrue);
        expect(f.resumeReads, before + 1);
        f.ack();
        await _frames(tester);
        expect(
          owner.snapshot.hasActiveTurn,
          isTrue,
          reason: 'ACK grants fresh observation, never terminal success',
        );
        expect(owner.snapshot.turnId, turn);
        expect(f.chat.error, isNull);
        held.complete({
          'session_id': 'rt-stored-chat',
          'running': false,
          'status': staleStatus,
          if (staleStatus == 'error')
            'inflight': {'status': 'error', 'error': 'Foreign old failure'},
        });
        for (var i = 0; i < 20 && f.chat.running; i++) {
          await _frames(tester);
        }
        expect(f.resumeReads, greaterThanOrEqualTo(before + 2));
        expect(f.chat.error, isNull);
        expect(_text('could not be confirmed'), findsNothing);
        _stopped(tester, f);
        expect(owner.snapshot.terminal!.completed, isNull);
        expect(f.chat.error, isNot(contains('Foreign old failure')));
        _shown(['Unconfirmed received prose']);
        expect(f.submissions, 1);
        await f.send(tester, 'Genuinely new prompt');
        await f.complete(tester, 'Genuinely new final');
        _shown(['Unconfirmed received prose']);
        _shown(['Genuinely new final']);
        expect(f.submissions, 2);
      },
    );
  }

  for (final unknownFloor in [false, true]) {
    liveTranscriptTestWidgets(
      'idle recovery keeps interrupted prose in the chronological timeline: unknownFloor=$unknownFloor',
      (tester) async {
        await surface(tester);
        final f = _Fixture();
        f.history.rows = [
          _row(10, 'user', 'Older question'),
          _row(
            11,
            'assistant',
            'Older confirmed answer',
            extra: {'completed': true},
          ),
        ];
        f.history.fail = unknownFloor;
        await f.open(tester);
        await f.send(tester);
        f.emit('message.delta', {'text': 'Interrupted received prose'});
        f.history.fail = false;
        f.history.rows = [
          ...f.history.rows,
          _row(12, 'user', 'Question'),
          _row(13, 'assistant', 'Interrupted saved prose'),
        ];
        f.resumeResult = {
          'session_id': 'rt-stored-chat',
          'running': false,
          'status': 'idle',
        };
        f.ack();
        await tester.runAsync(f.chat.open);
        await _frames(tester);
        _shown(['Interrupted received prose', 'Interrupted saved prose']);
        _shown(['Older confirmed answer']);
        expect(f.chat.error, isNull);
        expect(_text('could not be confirmed'), findsNothing);
        _stopped(tester, f);
        await f.leave(tester);
        await f.reopen(tester);
        _shown(['Interrupted received prose', 'Interrupted saved prose']);
        await f.send(tester, 'Next question');
        f.history.rows = [
          ...f.history.rows,
          _row(14, 'user', 'Next question'),
          _row(
            15,
            'assistant',
            'Saved next final',
            extra: {'status': 'completed'},
          ),
        ];
        await f.complete(tester, 'Next final');
        _shown(['Interrupted received prose', 'Interrupted saved prose']);
        _shown(['Next final', 'Older confirmed answer']);
        await f.leave(tester);
        await f.reopen(tester);
        _shown(['Interrupted received prose', 'Interrupted saved prose']);
        expect(f.submissions, 2);
      },
    );
  }

  for (final terminal in ['message.complete', 'turn.end']) {
    for (final identified in [false, true]) {
      liveTranscriptTestWidgets(
        'successful A $terminal cannot complete B: identified=$identified',
        (tester) async {
          await surface(tester);
          final f = _Fixture();
          await f.open(tester);
          await f.send(tester);
          final a = f.turn;
          await f.complete(tester, 'A final');
          f.autoStart = false;
          await f.send(tester, 'B question');
          final b = f.turn;
          f.global(terminal, {
            'status': 'completed',
            'text': 'Late A final',
          }, turn: identified ? a : null);
          f.ack();
          await _frames(tester);
          expect(f.chat.running, isTrue);
          _hidden(['Late A final']);
          _shown(['Question', 'A final', 'B question']);
          f.global('message.start', {}, turn: b);
          f.global('message.delta', {'text': 'B final'}, turn: b);
          f.global('turn.end', {'status': 'completed'}, turn: b);
          await _frames(tester);
          _shown(['B final']);
          _stopped(tester, f);
        },
      );
    }
  }

  liveTranscriptTestWidgets(
    'verbose exposes saved details while private tool bodies still require a gesture',
    (tester) async {
      await surface(tester, const Size(1000, 4000));
      await _verbose(true);
      final f = _Fixture()
        ..history.rows = [
          _row(1, 'user', 'Saved question'),
          _row(
            2,
            'assistant',
            'Saved answer',
            extra: {
              '_gateway_reasoning': 'Sidecar reasoning body',
              '_gateway_reasoning_verbose': true,
              'model': 'metadata-model',
            },
          ),
          _reportRow(3),
        ];
      await f.open(tester);
      // A stored sidecar must survive the migration just as live reasoning does.
      expect(
        f.chat.items
            .whereType<NgAssistantItem>()
            .map((r) => r.reasoning)
            .join(),
        contains('Sidecar reasoning body'),
      );
      // Reasoning and model-facing reports are collapsed independently of
      // the verbose preference.
      _hidden(['Sidecar reasoning body', 'Internal report body']);
      await tester.tap(find.text('Background task finished'));
      await _frames(tester);
      _shown(['Saved answer', 'Internal report body']);
      _hidden(['Sidecar reasoning body']);
      final report = find
          .ancestor(
            of: find.text('Background task finished'),
            matching: find.byType(InkWell),
          )
          .first;
      await tester.tap(report);
      await _frames(tester);
      _hidden(['Internal report body']);
      expect(_text('Internal report preview'), findsWidgets);
      await tester.tap(report);
      await _frames(tester);
      _shown(['Internal report body']);
      await _tapDisclosure(tester, Icons.psychology_outlined);
      _shown(['Sidecar reasoning body']);
      await f.send(tester);
      f.emit('reasoning.delta', {
        'text': 'Live reasoning body',
        'verbose': true,
      });
      f.emit('tool.start', {
        'name': 'read_file',
        'tool_id': 'live',
        'args_text': 'private tool args',
      });
      f.emit('subagent.start', {
        'subagent_id': 'child',
        'goal': 'Private delegated goal',
      });
      f.global('background.complete', {
        'text': 'Private background notice',
        'task_id': 'background',
      });
      await _frames(tester);
      _hidden(['Live reasoning body']);
      _shown(['Private background notice']);
      final liveReasoning = f.chat.items
          .whereType<NgAssistantItem>()
          .singleWhere((item) => item.reasoning == 'Live reasoning body');
      final liveDisclosure = find.descendant(
        of: find.byKey(ValueKey(liveReasoning.key)),
        matching: find.byIcon(Icons.psychology_outlined),
      );
      await tester.ensureVisible(liveDisclosure);
      await tester.tap(liveDisclosure);
      await _frames(tester);
      _shown(['Live reasoning body']);
      final notice = find
          .descendant(
            of: find.byKey(const ValueKey('ng-command-card')),
            matching: find.byType(InkWell),
          )
          .first;
      final noticeBody = find.byWidgetPredicate(
        (w) => w is SelectableText && w.data == 'Private background notice',
      );
      expect(noticeBody, findsOneWidget);
      await tester.tap(notice);
      await _frames(tester);
      // Short previews may equal the raw string; the private selectable body
      // itself must be absent when collapsed.
      expect(noticeBody, findsNothing);
      await tester.tap(notice);
      await _frames(tester);
      expect(noticeBody, findsOneWidget);
      _shown(['Private background notice']);
      _hidden(['private tool args']);
      expect(f.chat.subagents, isNotEmpty);
      final tool = find
          .ancestor(
            of: find.text('read_file').last,
            matching: find.byType(InkWell),
          )
          .first;
      await tester.tap(tool);
      await _frames(tester);
      await tester.tap(tool);
      await _frames(tester);
      _shown(['private tool args']);
      await f.complete(tester, 'Done');
    },
  );

  liveTranscriptTestWidgets(
    'message metadata survives refresh and lazy eviction and manual detail resets on reopen',
    (tester) async {
      await surface(tester, const Size(900, 1300));
      await _verbose(true);
      final f = _Fixture()
        ..history.rows = [
          _row(1, 'user', 'Saved question'),
          _row(
            2,
            'assistant',
            'Saved answer',
            extra: {'reasoning': 'Saved reasoning', 'model': 'first-model'},
          ),
        ];
      await f.open(tester);
      _hidden(['Saved reasoning']);
      await _tapDisclosure(tester, Icons.psychology_outlined);
      _shown(['Saved reasoning']);
      f.history.rows = [
        _row(1, 'user', 'Saved question'),
        _row(
          2,
          'assistant',
          'Saved answer',
          extra: {'reasoning': 'Saved reasoning', 'model': 'updated-model'},
        ),
      ];
      await _refresh(tester, f);
      _shown(['Saved reasoning']);
      // Original model/role provenance was inspectable; retaining only a token
      // count would not preserve the metadata contract.
      expect(_text('updated-model'), findsWidgets);
      final before = tester.element(_inTranscript('Saved reasoning').first);
      await f.send(tester);
      f.emit('message.delta', {'text': 'Receipt paragraph.\n\n' * 180});
      await _frames(tester);
      final scroll = tester.widget<ListView>(_transcript()).controller!;
      scroll.jumpTo(0);
      await _frames(tester);
      expect(before.mounted, isFalse);
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await _frames(tester);
      _shown(['Saved reasoning']);
      await _tapDisclosure(tester, Icons.psychology_outlined);
      _hidden(['Saved reasoning']);
      await f.leave(tester);
      await f.reopen(tester);
      final reopenedScroll = tester.widget<ListView>(_transcript()).controller!;
      reopenedScroll.jumpTo(reopenedScroll.position.maxScrollExtent);
      await _frames(tester);
      _hidden(['Saved reasoning']);
      expect(f.submissions, 1);
      await f.complete(tester, 'Done');
    },
  );

  for (final flag in ['response_previewed', 'response_reused']) {
    liveTranscriptTestWidgets(
      'verbose preview preserves distinct reasoning pins and source order: $flag',
      (tester) async {
        await surface(tester);
        await _verbose(true);
        final f = _Fixture();
        await f.open(tester);
        await f.send(tester);
        f.emit('reasoning.delta', {'text': 'First reasoning', 'verbose': true});
        f.emit('message.delta', {'text': 'Final preview'});
        f.emit('message.interim', {
          'text': 'Final preview',
          'already_streamed': true,
        });
        f.emit('tool.start', {'name': 'read_file', 'tool_id': 'preview-tool'});
        f.emit('reasoning.delta', {
          'text': 'Second reasoning',
          'verbose': true,
        });
        await _frames(tester);
        final disclosures = find.byIcon(Icons.psychology_outlined);
        expect(
          disclosures,
          findsNWidgets(2),
          reason: 'two source-local reasoning segments need independent pins',
        );
        await _tapDisclosure(tester, Icons.psychology_outlined);
        _shown(['First reasoning']);
        _hidden(['Second reasoning']);
        final keys = f.chat.items.map((i) => i.key).toList();
        f.emit('message.complete', {'text': 'Final preview', flag: true});
        f.emit('turn.end', {'status': 'completed'});
        f.ack();
        await _frames(tester);
        expect(f.chat.items.map((i) => i.key), keys);
        _shown(['First reasoning']);
        _hidden(['Second reasoning']);
        expect(_inTranscript('Final preview'), findsOneWidget);
        final firstReasoning = f.chat.items
            .whereType<NgAssistantItem>()
            .singleWhere((i) => i.reasoning == 'First reasoning');
        final secondReasoning = f.chat.items
            .whereType<NgAssistantItem>()
            .singleWhere((i) => i.reasoning == 'Second reasoning');
        final firstY = tester
            .getTopLeft(find.byKey(ValueKey(firstReasoning.key)))
            .dy;
        final toolY = tester.getTopLeft(_text('read_file').first).dy;
        final secondY = tester
            .getTopLeft(find.byKey(ValueKey(secondReasoning.key)))
            .dy;
        expect(firstY, lessThan(toolY));
        expect(toolY, lessThan(secondY));
        _stopped(tester, f);
      },
    );
  }

  for (final completedAway in [false, true]) {
    liveTranscriptTestWidgets(
      'manual detail choices survive updates and real lazy eviction, reset on reopen: completedAway=$completedAway',
      (tester) async {
        await surface(tester, const Size(900, 1300));
        await _verbose(true);
        final f = _Fixture();
        await f.open(tester);
        await f.send(tester);
        f.emit('reasoning.delta', {
          'text': 'Pinned reasoning',
          'verbose': true,
        });
        f.emit('tool.start', {
          'name': 'terminal',
          'tool_id': 'pin-tool',
          'args_text': 'Pinned tool arguments',
        });
        f.emit('tool.complete', {
          'name': 'terminal',
          'tool_id': 'pin-tool',
          'result_text': 'Tool output',
        });
        f.emit('subagent.start', {
          'subagent_id': 'pin-child',
          'goal': 'Pinned child goal',
        });
        await _frames(tester);
        _hidden(['Pinned reasoning']);
        await tester.tap(find.byKey(const ValueKey('ng-dock-subagents')));
        await _frames(tester);
        expect(
          find.byKey(const ValueKey('ng-subagent-pin-child')),
          findsOneWidget,
        );
        await _tapDisclosure(tester, Icons.build_outlined);
        final toolHit = find
            .ancestor(
              of: find.text('terminal').last,
              matching: find.byType(InkWell),
            )
            .first;
        await tester.tap(toolHit);
        await _frames(tester);
        _shown(['Pinned tool arguments']);
        await _tapDisclosure(tester, Icons.psychology_outlined);
        _shown(['Pinned reasoning']);
        // An authoritative snapshot updates the same reasoning run after a
        // tool boundary; a delta there intentionally creates a distinct pin.
        f.emit('reasoning.available', {
          'text': 'Pinned reasoning updated',
          'verbose': true,
        });
        f.emit('tool.update', {
          'name': 'terminal',
          'tool_id': 'pin-tool',
          'detail': 'Updated tool',
        });
        f.emit('subagent.update', {
          'subagent_id': 'pin-child',
          'goal': 'Updated child goal',
        });
        await _frames(tester);
        _shown(['Pinned reasoning updated', 'Pinned tool arguments']);
        expect(f.chat.subagents.single.goal, 'Updated child goal');
        expect(
          find.byKey(const ValueKey('ng-subagent-pin-child')),
          findsOneWidget,
        );
        final priorElement = tester.element(
          _inTranscript('Pinned reasoning updated').first,
        );
        // Complete this block and start another long turn, so the reasoning row
        // actually leaves the cache instead of merely scrolling inside a row.
        await f.complete(tester, 'First final');
        await f.send(tester, 'Long next question');
        f.emit('message.delta', {'text': 'Long receipt line.\n\n' * 180});
        await _frames(tester);
        final scroll = tester.widget<ListView>(_transcript()).controller!;
        scroll.jumpTo(0);
        await _frames(tester);
        expect(priorElement.mounted, isFalse);
        expect(
          find.byKey(const ValueKey('ng-subagent-pin-child')),
          findsOneWidget,
          reason:
              'delegation moved to the non-lazy dock and must retain its manual choice',
        );
        // Separate source-local cells update the lazy extent as they rebuild.
        for (
          var i = 0;
          i < 12 &&
              _inTranscript('Pinned reasoning updated').evaluate().isEmpty;
          i++
        ) {
          scroll.jumpTo(scroll.position.maxScrollExtent);
          await _frames(tester);
        }
        _shown(['Pinned reasoning updated', 'Pinned tool arguments']);
        await _tapDisclosure(tester, Icons.psychology_outlined);
        _hidden(['Pinned reasoning updated']);
        await tester.tap(find.byKey(const ValueKey('ng-dock-subagents')));
        await _frames(tester);
        expect(
          find.byKey(const ValueKey('ng-subagent-pin-child')),
          findsNothing,
        );
        await f.leave(tester);
        if (completedAway) await f.complete(tester, 'Completed while away');
        await f.reopen(tester);
        final back = tester.widget<ListView>(_transcript()).controller!;
        for (
          var i = 0;
          i < 12 &&
              _inTranscript('Pinned reasoning updated').evaluate().isEmpty;
          i++
        ) {
          back.jumpTo(back.position.maxScrollExtent);
          await _frames(tester);
        }
        // Disclosures default collapsed on a new visit; pins are visit-local.
        _hidden(['Pinned reasoning updated']);
        _hidden(['Pinned tool arguments']);
        expect(
          find.byKey(const ValueKey('ng-subagent-pin-child')),
          findsNothing,
        );
        expect(f.submissions, 2);
        if (!completedAway) await f.complete(tester, 'Done');
      },
    );
  }

  liveTranscriptTestWidgets(
    'preference changes retain collapsed details without resending',
    (tester) async {
      await surface(tester);
      final f = _Fixture();
      await f.open(tester);
      await f.send(tester);
      f.emit('reasoning.delta', {
        'text': 'Retained quiet reasoning',
        'verbose': true,
      });
      f.emit('tool.start', {
        'name': 'terminal',
        'tool_id': 'retained-tool',
        'args_text': 'Retained tool args',
      });
      f.emit('subagent.start', {
        'subagent_id': 'child',
        'goal': 'Retained quiet child',
      });
      f.global('background.complete', {
        'text': 'Retained quiet notice',
        'task_id': 'quiet-notice',
      });
      await _frames(tester);
      _hidden(['Retained quiet reasoning', 'Retained tool args']);
      _shown(['Retained quiet notice']);
      _quiet();
      await f.leave(tester);
      await _verbose(true);
      await f.reopen(tester);
      _hidden(['Retained quiet reasoning']);
      await _tapDisclosure(tester, Icons.psychology_outlined);
      _shown(['Retained quiet reasoning']);
      expect(_text('terminal'), findsWidgets);
      expect(f.chat.subagents, isNotEmpty);
      expect(
        f.chat.items.whereType<NgCommandItem>().map((i) => i.output).join(),
        contains('Retained quiet notice'),
      );
      expect(f.submissions, 1);
      await f.complete(tester, 'Retained final');
      await f.leave(tester);
      await _verbose(false);
      await f.reopen(tester);
      _shown(['Question', 'Retained final']);
      _hidden(['Retained quiet reasoning', 'Retained tool args']);
      _shown(['Retained quiet notice']);
      _quiet();
    },
  );

  liveTranscriptTestWidgets(
    'received and saved prose coexist without Classic output badges',
    (tester) async {
      await surface(tester);
      await _verbose(true);
      final f = _Fixture();
      await f.open(tester);
      await f.send(tester);
      await f.complete(tester, 'Received answer');
      f.history.rows = [
        _row(1, 'user', 'Question'),
        _row(
          2,
          'assistant',
          'Different saved answer',
          extra: {'status': 'completed'},
        ),
      ];
      await _refresh(tester, f);
      _shown(['Received answer', 'Different saved answer']);
      expect(_text('Received · match unconfirmed'), findsNothing);
      expect(find.text('Received output'), findsNothing);
      expect(f.submissions, 1);
    },
  );

  for (final verbose in [false, true]) {
    testWidgets(
      'SSE activity follows reasoning, tool previews and status: verbose=$verbose',
      (tester) async {
        await surface(tester);
        await _verbose(verbose);
        final f = _Fixture(sse: true);
        await f.open(tester);
        await f.send(tester);
        f.client.fragment(
          'data: {"choices":[{"delta":{"reasoning_content":"Private reasoning body"}}]}\r\n\r\n',
        );
        await _frames(tester);
        _hidden(['Private reasoning body']);
        _quiet();
        expect(f.chat.running, isTrue);
        f.client.fragment(
          'event: hermes.tool.progress\ndata: {"tool":"web_search","toolCallId":"sse-work","label":"Searching the documentation","status":"running"}\n\n',
        );
        await _frames(tester);
        expect(_text('Searching the documentation'), findsWidgets);
        f.client.fragment(
          'event: hermes.tool.progress\r\ndata: {"tool":"web_search","toolCallId":"sse-work","status":"completed"}\r\n\r\n',
        );
        await _frames(tester);
        expect(
          f.chat.items
              .whereType<NgAssistantItem>()
              .expand((r) => r.tools)
              .where((t) => t.running),
          isEmpty,
        );
        f.client.fragment(
          'event: hermes.status\ndata: {"kind":"compacting","text":"Compacting conversation context…"}\n\n',
        );
        await _frames(tester);
        expect(_text('Compacting conversation context…'), findsWidgets);
        f.client.fragment(
          'data: {"choices":[{"delta":{"reasoning_content":"More private reasoning"}}]}\n\n',
        );
        f.client.fragment(
          'data: {"choices":[{"delta":{"content":"Completed answer"}}]}\n\n',
        );
        await _frames(tester);
        _shown(['Completed answer']);
        _hidden(['More private reasoning']);
        f.client.fragment(
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n',
        );
        await f.client.closeBody();
        await _frames(tester);
        await f.settle(tester);
        _shown(['Question', 'Completed answer']);
        _stopped(tester, f);
        expect(f.submissions, 1);
      },
    );
  }

  testWidgets(
    'verbose SSE retains text-tool-text source order through stale success and refresh',
    (tester) async {
      await surface(tester);
      await _verbose(true);
      final f = _Fixture(sse: true);
      await f.open(tester);
      await f.send(tester);
      f.client.fragment(
        'data: {"choices":[{"delta":{"content":"Before tool"}}]}\r\n\r\n',
      );
      f.client.fragment(
        'event: hermes.tool.progress\r\ndata: {"name":"terminal","tool_id":"ordered-tool","status":"running"}\r\n\r\n',
      );
      await _frames(tester);
      f.client.fragment(
        'event: hermes.tool.progress\ndata: {"name":"terminal","tool_id":"ordered-tool","status":"completed"}\n\n',
      );
      f.client.fragment(
        'data: {"choices":[{"delta":{"content":"After tool"}}]}\n\n',
      );
      f.client.fragment(
        'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n',
      );
      await f.client.closeBody();
      await _frames(tester);
      await f.settle(tester);
      void order() {
        _shown(['Question', 'Before tool', 'After tool']);
        final before = tester.getTopLeft(_inTranscript('Before tool').first).dy;
        expect(
          _text('terminal'),
          findsWidgets,
          reason:
              'the completed SSE tool must remain in the ordered transcript',
        );
        final tool = tester.getTopLeft(_text('terminal').first).dy;
        final after = tester.getTopLeft(_inTranscript('After tool').first).dy;
        expect(before, lessThan(tool));
        expect(tool, lessThan(after));
        _stopped(tester, f);
      }

      order();
      await _refresh(tester, f);
      order();
      expect(f.submissions, 1);
    },
  );

  for (final failure in [
    'named error',
    'JSON error',
    'bare EOF',
    'truncated EOF',
  ]) {
    testWidgets('REST/SSE partial + $failure stays visible with a terminal error', (
      tester,
    ) async {
      await surface(tester);
      final f = _Fixture(sse: true);
      await f.open(tester);
      await f.send(tester);
      f.client.fragment(
        'data: {"choices":[{"delta":{"content":"Incomplete SSE answer"}}]}\r\n\r\n',
      );
      await _frames(tester);
      _shown(['Incomplete SSE answer']);
      expect(f.chat.running, isTrue);
      switch (failure) {
        case 'named error':
          f.client.fragment(
            'event: error\r\ndata: {"message":"SSE failed visibly"}\r\n\r\ndata: [DONE]\r\n\r\n',
          );
        case 'JSON error':
          f.client.fragment(
            'data: {"error":{"message":"SSE failed visibly"}}\n\ndata: [DONE]\n\n',
          );
        case 'bare EOF':
          break;
        case 'truncated EOF':
          f.client.fragment(
            'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\r\n',
          );
      }
      await f.client.closeBody();
      await _frames(tester);
      await f.settle(tester);
      _shown(['Incomplete SSE answer']);
      _notice(
        f,
        failure.contains('error') ? 'SSE failed visibly' : 'Stream ended',
      );
      expect(f.submissions, 1);
    });
  }

  for (final outcome in [
    'empty',
    'previous',
    'user-only',
    'failed',
    'untyped',
    'partial',
    'commentary',
    'typed-unrelated',
  ]) {
    testWidgets(
      'successful SSE survives $outcome history and a rejected later send',
      (tester) async {
        await surface(tester);
        final f = _Fixture(sse: true);
        final previous = [
          _row(1, 'user', 'Older question'),
          _row(2, 'assistant', 'Older answer', extra: {'status': 'completed'}),
        ];
        f.history.rows = previous;
        await f.open(tester);
        await f.send(tester);
        f.client.fragment(
          'event: hermes.tool.progress\r\ndata: {"name":"terminal","tool_id":"sse-tool","status":"running"}\r\n\r\n',
        );
        f.client.fragment(
          'data: {"choices":[{"delta":{"content":"Retained SSE final"}}]}\n\n',
        );
        await _frames(tester);
        _shown(['Older question', 'Older answer', 'Question']);
        _shown(['Retained SSE final']);
        f.history.fail = outcome == 'failed';
        f.history.rows = switch (outcome) {
          'empty' => [],
          'user-only' => [...previous, _row(3, 'user', 'Question')],
          'untyped' => [
            ...previous,
            _row(3, 'user', 'Delayed prior question'),
            _row(4, 'assistant', 'Delayed prior untyped prose'),
          ],
          'partial' => [
            ...previous,
            _row(3, 'user', 'Delayed prior question'),
            _row(
              4,
              'assistant',
              'Delayed prior partial',
              extra: {'partial': true},
            ),
          ],
          'commentary' => [
            ...previous,
            _row(3, 'user', 'Delayed prior question'),
            _row(
              4,
              'assistant',
              'Delayed prior commentary',
              extra: {'interim': true},
            ),
          ],
          'typed-unrelated' => [
            ...previous,
            _row(3, 'user', 'Unrelated question'),
            _row(
              4,
              'assistant',
              'Retained SSE final',
              extra: {'status': 'completed'},
            ),
          ],
          _ => previous,
        };
        f.client.fragment(
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\r\n\r\ndata: [DONE]\r\n\r\n',
        );
        await f.client.closeBody();
        await _frames(tester);
        await f.settle(tester);
        _shown([
          'Older question',
          'Older answer',
          'Question',
          'Retained SSE final',
        ]);
        expect(_inTranscript('Retained SSE final'), findsOneWidget);
        _stopped(tester, f);
        f.client.rejectSubmissions = true;
        await f.send(tester, 'Rejected later prompt');
        await f.settle(tester);
        _shown(['Older question', 'Older answer', 'Retained SSE final']);
        _notice(f, 'Rejected next send');
        f.history.fail = false;
        await _refresh(tester, f);
        _shown(['Older question', 'Older answer', 'Retained SSE final']);
        final delayedProse = switch (outcome) {
          'untyped' => 'Delayed prior untyped prose',
          'partial' => 'Delayed prior partial',
          'commentary' => 'Delayed prior commentary',
          _ => null,
        };
        if (delayedProse != null) _shown([delayedProse]);
        expect(_inTranscript('Retained SSE final'), findsOneWidget);
        expect(f.submissions, 2);
        _quiet();
      },
    );
  }

  test('verbose preference is off on a fresh install', () async {
    SharedPreferences.setMockInitialValues({});
    verboseModeEnabled.value = true;
    await VerboseModePreferenceStore.load();
    expect(verboseModeEnabled.value, isFalse);
  });

  liveTranscriptTestWidgets(
    'NextGen keeps prompt steer tool and reply in receipt order with quiet tools',
    (tester) async {
      await surface(tester);
      final f = _Fixture();
      f.resumeResult['execution_generation'] = 1;
      await f.open(tester);
      await f.send(tester, 'Original request');
      f.emit('message.delta', {'text': 'Commentary before steering'});
      await _frames(tester);

      f.steerRead = () async => {'status': 'queued'};
      await tester.runAsync(() => f.chat.steer('Focus on the timeline'));
      await _frames(tester);
      _shown(['Focus on the timeline']);
      final steer = f.chat.items.whereType<NgUserItem>().singleWhere(
        (item) => item.steered,
      );

      f.emit('tool.start', {
        'name': 'read_file',
        'tool_id': 'ordered-tool',
        'args_text': 'private tool arguments',
      });
      f.emit('tool.complete', {
        'name': 'read_file',
        'tool_id': 'ordered-tool',
        'result_text': 'private tool output',
        'summary': 'Safe tool summary',
      });
      await f.complete(tester, 'Final ordered reply');

      final original = f.chat.items.whereType<NgUserItem>().singleWhere(
        (item) => item.text == 'Original request',
      );
      final commentary = f.chat.items.whereType<NgAssistantItem>().singleWhere(
        (item) => item.text.contains('Commentary before steering'),
      );
      final toolOwner = f.chat.items.whereType<NgAssistantItem>().singleWhere(
        (item) => item.tools.any((tool) => tool.id == 'ordered-tool'),
      );
      final reply = f.chat.items.whereType<NgAssistantItem>().singleWhere(
        (item) => item.text.contains('Final ordered reply'),
      );
      final positions = [
        f.chat.items.indexOf(original),
        f.chat.items.indexOf(commentary),
        f.chat.items.indexOf(steer),
        f.chat.items.indexOf(toolOwner),
        f.chat.items.indexOf(reply),
      ];
      expect(
        positions,
        orderedEquals([...positions]..sort()),
        reason: 'one source must retain actual receipt order',
      );
      expect(f.steerParams.single['text'], 'Focus on the timeline');
      expect(steer.pending, isFalse);
      expect(steer.failure, isNull);

      _shown([
        'Original request',
        'Commentary before steering',
        'Focus on the timeline',
        'Final ordered reply',
      ]);
      _hidden(['private tool arguments', 'private tool output']);
      final originalY = tester.getTopLeft(_inTranscript('Original request')).dy;
      final steerY = tester
          .getTopLeft(_inTranscript('Focus on the timeline'))
          .dy;
      final replyY = tester.getTopLeft(_inTranscript('Final ordered reply')).dy;
      expect(originalY, lessThan(steerY));
      expect(steerY, lessThan(replyY));

      final steerRow = find.byKey(ValueKey('ng-user-item-${steer.key}'));
      expect(
        find.descendant(
          of: steerRow,
          matching: find.byKey(const Key('ng-user-edit')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: steerRow,
          matching: find.byKey(const Key('ng-user-restore')),
        ),
        findsNothing,
      );

      await _tapDisclosure(tester, Icons.build_outlined);
      _hidden(['private tool arguments', 'private tool output']);
      final tool = find.ancestor(
        of: find.text('read_file'),
        matching: find.byType(InkWell),
      );
      await tester.tap(tool.first);
      await _frames(tester);
      _shown(['private tool arguments', 'private tool output']);
    },
  );
}

class _TerminalReceiptPlatform extends InMemorySharedPreferencesStore {
  _TerminalReceiptPlatform(super.data) : super.withData();
  bool armed = false;
  bool hold = false;
  bool reject = false;
  int attempts = 0;
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (armed && key == 'flutter.${NormalGatewayPendingStore.preferenceKey}') {
      final rows = jsonDecode(value as String) as List;
      if (rows.any((row) => (row as Map)['phase'] == 'settled')) {
        attempts++;
        if (!entered.isCompleted) entered.complete();
        // Keep the first failed write real, then hold the retry rather than
        // allowing an in-memory immediate-rejection microtask loop to starve UI.
        if (hold || reject && attempts > 1) await release.future;
        if (reject) return false;
      }
    }
    return super.setValue(valueType, key, value);
  }
}

class _SseClient extends NgD2HistoryClient {
  StreamController<List<int>>? body;
  bool rejectSubmissions = false;
  int submissions = 0;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expectSync(request.headers['authorization'], 'Bearer fixture-key');
    if (request.method != 'POST') return super.send(request);
    expectSync(request.url.path, endsWith('/v1/chat/completions'));
    final bodyJson =
        jsonDecode((request as http.Request).body) as Map<String, dynamic>;
    expectSync(request.headers['x-hermes-session-id'], 'stored-chat');
    expectSync(bodyJson['stream'], isTrue);
    expectSync(
      (bodyJson['messages'] as List).last,
      containsPair('role', 'user'),
    );
    submissions++;
    if (rejectSubmissions) {
      return http.StreamedResponse(
        Stream.value(utf8.encode('{"error":{"message":"Rejected next send"}}')),
        409,
        headers: {'content-type': 'application/json'},
      );
    }
    body = StreamController<List<int>>();
    return http.StreamedResponse(
      body!.stream,
      200,
      headers: {'content-type': 'text/event-stream'},
    );
  }

  void fragment(String frame) {
    final bytes = utf8.encode(frame);
    // Split LF/CRLF delimiters and JSON fields across genuine transport chunks.
    for (var i = 0; i < bytes.length; i += 7) {
      body!.add(bytes.sublist(i, (i + 7).clamp(0, bytes.length)));
    }
  }

  Future<void> closeBody() async {
    final current = body;
    if (current != null && !current.isClosed) await current.close();
  }
}
