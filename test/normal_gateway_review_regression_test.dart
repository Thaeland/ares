import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/notification_prefs.dart';
import 'package:hermes_android/core/services/turn_notification_service.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d6_wire_chat.dart';
import 'support/recording_turn_notification_sink.dart';
import 'support/strict_authority_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? previous;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    notificationPrefs.value = NotificationPrefs.defaults;
    nextGenOpenRequest.value = null;
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDown(() {
    notificationPrefs.value = NotificationPrefs.defaults;
    nextGenOpenRequest.value = null;
    TurnNotificationService.debugShared = null;
    HttpOverrides.global = previous;
  });

  testWidgets('NextGen pre-wire rejection never posts a turn error', (
    tester,
  ) async {
    final f = (await tester.runAsync(
      () => _MainFixture.start(
        handler: (method, _) => method == 'prompt.submit'
            ? {
                'error': {
                  'code': -32602,
                  'message': 'session setup rejected before prompt wire',
                  'data': {'reason': 'invalid_params'},
                },
              }
            : null,
      ),
    ))!;
    try {
      await f.mount(tester);
      await _send(tester, f, 'Not submitted');
      await pumpD6Wire(
        tester,
        until: () => f.chat.items.whereType<NgUserItem>().last.failure != null,
      );
      expect(f.server.calls('prompt.submit'), hasLength(1));
      expect(f.chat.items.whereType<NgUserItem>().last.failure, isNotNull);
      expect(f.chat.running, isFalse);
      expect(f.sink.shown, isEmpty);
    } finally {
      await f.dispose(tester);
    }
  });

  for (final status in [
    'error',
    'failed',
    'interrupted',
    'cancelled',
    'canceled',
  ]) {
    testWidgets('NextGen live $status alerts once as failure while absent', (
      tester,
    ) async {
      final f = (await tester.runAsync(_MainFixture.start))!;
      try {
        await f.mount(tester);
        await _send(tester, f, 'Prompt');
        f.emit('message.start', const {}, seq: 1);
        await _background(tester);
        f.emit('message.delta', {'text': 'Partial output'}, seq: 2);
        f.emit('message.complete', {
          'text': 'Partial output',
          'status': status,
        }, seq: 3);
        await pumpD6Wire(tester, until: () => !f.chat.running);
        // Duplicate terminal frames must be throttled by controller/service.
        f.emit('turn.end', {'status': status}, seq: 4);
        await pumpD6Wire(tester);
        expect(f.chat.lastTurnFailed, isTrue);
        expect(f.sink.shown, hasLength(1));
        expect(f.sink.shown.single.kind, HermesNotificationKind.turnError);
        // Preserve NextGen copy while asserting severity and action authority.
        expect(f.sink.shown.single.title, 'Hermes replied');
        final payload = jsonDecode(f.sink.shown.single.payload) as Map;
        expect(payload['sessionId'], 'canonical');
        expect(payload['connectionId'], f.connection.id);
        expect(payload['turnId'], 'nextgen-reply');
        expect(payload['profile'], f.connection.gatewayProfile);
        expect(f.server.calls('prompt.submit'), hasLength(1));
      } finally {
        await f.dispose(tester);
      }
    });
  }

  testWidgets('NextGen absent-route success alerts once with canonical link', (
    tester,
  ) async {
    final f = (await tester.runAsync(_MainFixture.start))!;
    try {
      await f.mount(tester);
      await _send(tester, f, 'Prompt');
      f.emit('message.start', const {}, seq: 1);
      await _background(tester);
      f.emit('message.complete', {
        'text': 'Done',
        'status': 'complete',
      }, seq: 2);
      await pumpD6Wire(tester, until: () => f.sink.shown.isNotEmpty);
      f.emit('message.complete', {
        'text': 'Done',
        'status': 'complete',
      }, seq: 3);
      f.emit('turn.end', {'status': 'completed'}, seq: 4);
      await pumpD6Wire(tester);
      expect(f.sink.shown, hasLength(1));
      expect(f.sink.shown.single.kind, HermesNotificationKind.turnDone);
      // Preserve NextGen copy while asserting severity and action authority.
      expect(f.sink.shown.single.title, 'Hermes replied');
      expect(f.sink.shown.single.body, 'Done');
      final payload = jsonDecode(f.sink.shown.single.payload) as Map;
      expect(payload['sessionId'], 'canonical');
      expect(payload['connectionId'], f.connection.id);
      expect(payload['turnId'], 'nextgen-reply');
      expect(f.server.calls('prompt.submit'), hasLength(1));
    } finally {
      await f.dispose(tester);
    }
  });

  testWidgets(
    'foreground and per-kind notification preferences suppress alerts',
    (tester) async {
      var f = (await tester.runAsync(_MainFixture.start))!;
      try {
        await f.mount(tester);
        await _send(tester, f, 'Foreground');
        f.emit('message.start', const {}, seq: 1);
        f.emit('message.complete', {
          'text': 'Seen',
          'status': 'complete',
        }, seq: 2);
        await pumpD6Wire(tester, until: () => !f.chat.running);
        expect(f.sink.shown, isEmpty);
        await f.dispose(tester);

        notificationPrefs.value = NotificationPrefs.defaults.copyWith(
          kind: HermesNotificationKind.turnDone,
          kindValue: false,
        );
        f = (await tester.runAsync(_MainFixture.start))!;
        await f.mount(tester);
        await _send(tester, f, 'Off');
        f.emit('message.start', const {}, seq: 1);
        await _background(tester);
        f.emit('message.complete', {
          'text': 'Done',
          'status': 'complete',
        }, seq: 2);
        await pumpD6Wire(tester, until: () => !f.chat.running);
        expect(f.sink.shown, isEmpty);
        await f.dispose(tester);

        notificationPrefs.value = NotificationPrefs.defaults.copyWith(
          kind: HermesNotificationKind.turnError,
          kindValue: false,
        );
        f = (await tester.runAsync(_MainFixture.start))!;
        await f.mount(tester);
        await _send(tester, f, 'Off failure');
        f.emit('message.start', const {}, seq: 1);
        await _background(tester);
        f.emit('turn.error', {'message': 'Failed'}, seq: 2);
        await pumpD6Wire(tester, until: () => !f.chat.running);
        expect(f.sink.shown, isEmpty);
      } finally {
        await f.dispose(tester);
      }
    },
  );

  testWidgets(
    'accepted RPC followed by socket loss stays unresolved and never resubmits',
    (tester) async {
      final f = (await tester.runAsync(_MainFixture.start))!;
      try {
        await f.mount(tester);
        await _send(tester, f, 'Unresolved');
        expect(f.chat.running, isTrue);
        f.gateway.debugDropSocket();
        await pumpD6Wire(tester);
        expect(
          f.chat.running,
          isTrue,
          reason:
              'an ACK plus transport loss is not an authoritative terminal outcome',
        );
        expect(nextGenTurnActive.value, isTrue);
        expect(f.chat.lastTurnFailed, isFalse);
        expect(f.chat.lastTurnInterrupted, isFalse);
        expect(f.sink.shown, isEmpty);
        expect(f.server.calls('prompt.submit'), hasLength(1));
      } finally {
        await f.dispose(tester);
      }
    },
  );

  for (final status in ['completed', 'failed', 'interrupted']) {
    testWidgets('NextGen recovered $status remains authoritative', (
      tester,
    ) async {
      final f = (await tester.runAsync(
        () => _MainFixture.start(
          handler: (method, _) => method == 'session.resume'
              ? {
                  'session_id': 'canonical',
                  'stored_session_id': 'canonical',
                  'running': false,
                  'status': status,
                  'replay_epoch': 'strict-epoch',
                  'last_sequence': 0,
                  'revision': 1,
                  'execution_generation': 1,
                  'open_requests': <Object>[],
                  'info': {
                    'model': 'gpt-test',
                    'provider': 'openai',
                    'cwd': '/work',
                  },
                }
              : null,
        ),
      ))!;
      try {
        await f.mount(tester);
        await _send(tester, f, 'Recover this turn');
        f.emit('message.start', const {}, seq: 1);
        await _background(tester);
        await _restartWire(tester, f.gateway);
        await _boundedRealIo(tester, until: () => !f.chat.running);
        expect(
          f.chat.running,
          isFalse,
          reason:
              'the recovered authoritative $status terminal must release '
              'the active admission',
        );
        await pumpD6Wire(tester);
        expect(f.sink.shown, hasLength(1));
        expect(
          f.sink.shown.single.kind,
          status == 'completed'
              ? HermesNotificationKind.turnDone
              : HermesNotificationKind.turnError,
        );
        expect(f.server.calls('prompt.submit'), hasLength(1));
      } finally {
        await f.dispose(tester);
      }
    });
  }

  for (final baseline in [false, true]) {
    testWidgets(
      'authoritative idle releases an unknown turn and keeps send usable; '
      'baseline=$baseline',
      (tester) async {
        var resumes = 0;
        final rows = <Map<String, dynamic>>[
          if (baseline)
            {
              'id': 1,
              'role': 'assistant',
              'content': 'Earlier durable baseline',
            },
        ];
        final f = (await tester.runAsync(
          () => _MainFixture.start(
            history: rows,
            handler: (method, _) {
              if (method != 'session.resume') return null;
              resumes++;
              return {
                'session_id': 'canonical',
                'stored_session_id': 'canonical',
                'running': false,
                'status': 'idle',
                'replay_epoch': 'strict-epoch',
                'last_sequence': 0,
                'revision': 1,
                'execution_generation': 1,
                'open_requests': <Object>[],
                'info': {
                  'model': 'gpt-test',
                  'provider': 'openai',
                  'cwd': '/work',
                },
              };
            },
          ),
        ))!;
        try {
          await f.mount(tester);
          await _send(tester, f, 'Outcome becomes unknown');
          f.emit('message.start', const {}, seq: 1);
          f.emit('message.delta', {'text': 'Durable partial'}, seq: 2);
          rows.add({
            'id': 99,
            'role': 'assistant',
            'content': 'Durable partial',
          });
          await _background(tester);
          await _restartWire(tester, f.gateway);
          await _boundedRealIo(
            tester,
            attempts: 500,
            until: () => resumes >= 2 && !f.chat.running,
          );
          expect(
            resumes,
            greaterThanOrEqualTo(2),
            reason: 'the dropped socket must reconnect and resume once',
          );
          expect(
            f.chat.running,
            isFalse,
            reason:
                'authoritative idle must release the unknown admission '
                'without manufacturing success',
          );
          expect(f.chat.lastTurnFailed, isFalse);
          expect(f.sink.shown, isEmpty);
          expect(find.text('Durable partial'), findsOneWidget);
          expect(f.server.calls('prompt.submit'), hasLength(1));

          _resume(tester);
          await tester.pump();
          await _send(tester, f, 'Explicit successor');
          expect(f.server.calls('prompt.submit'), hasLength(2));
          expect(
            f.server.calls('prompt.submit').last['text'],
            'Explicit successor',
          );
        } finally {
          await f.dispose(tester);
        }
      },
    );
  }

  for (final restart in [false, true]) {
    testWidgets(
      'NextGen next draft survives canonical reopen; restart=$restart',
      (tester) async {
        final f = (await tester.runAsync(_MainFixture.start))!;
        _MainFixture? reopened;
        try {
          await f.mount(tester);
          await _send(tester, f, 'Run');
          await tester.enterText(ngD6Composer(), 'Keep my next draft');
          await pumpD6Wire(tester);
          await tester.pumpWidget(const SizedBox.shrink());
          await pumpD6Wire(tester);
          expect(
            await ComposerDraftStore.read(
              connectionId: f.connection.id,
              profile: f.connection.gatewayProfile,
              sessionId: 'canonical',
            ),
            'Keep my next draft',
          );
          final prefs = await SharedPreferences.getInstance();
          final disk = {
            for (final key in prefs.getKeys()) key: prefs.get(key)!,
          };
          await f.dispose(tester);
          if (restart) SharedPreferences.setMockInitialValues(disk);

          reopened = (await tester.runAsync(_MainFixture.start))!;
          await reopened.mount(tester);
          expect(
            tester.widget<TextField>(ngD6Composer()).controller!.text,
            'Keep my next draft',
          );
          expect(reopened.server.calls('prompt.submit'), isEmpty);
        } finally {
          await reopened?.dispose(tester);
          await f.dispose(tester);
        }
      },
    );
  }
}

class _MainFixture {
  _MainFixture._(
    this.server,
    this.connection,
    this.gateway,
    this.preferences,
    this.manager,
    this.sink,
  );
  final StrictAuthorityGateway server;
  final SavedConnection connection;
  final NextGenGateway gateway;
  final SharedPreferences preferences;
  final ConnectionManager manager;
  final RecordingTurnNotificationSink sink;
  bool _disposed = false;
  NgChatController get chat =>
      (find.byType(NgChatView).evaluate().single.widget as NgChatView).chat;

  static Future<_MainFixture> start({
    StrictHandler? handler,
    List<Map<String, dynamic>> history = const [],
  }) async {
    final server = await StrictAuthorityGateway.start(
      handler: (method, params) async {
        final answer = await handler?.call(method, params);
        if (answer != null) return answer;
        if (method == 'prompt.submit') {
          return {
            'status': 'started',
            'execution_generation': 1,
            'admission_id': 'adm-review',
            'ref': {'profile_id': '/home/hermes', 'session_id': 'canonical'},
            'sequence': 1,
          };
        }
        return null;
      },
      http: (request) async {
        if (request.uri.path.endsWith('/messages')) {
          return (200, {'data': history});
        }
        if (request.uri.path == '/api/sessions') {
          return (
            200,
            {
              'sessions': [
                {
                  'id': 'canonical',
                  'title': 'Review chat',
                  'model': 'gpt-test',
                  'source': 'desktop',
                  'message_count': 0,
                  'started_at': 1,
                },
              ],
              'total': 1,
            },
          );
        }
        if (request.uri.path == '/api/model/info') {
          return (200, {'model': 'gpt-test', 'provider': 'openai'});
        }
        return null;
      },
    );
    final connection = server.connection(
      id: 'review',
      profile: 'review-profile',
    );
    final gateway = NextGenGateway(connection)..start();
    await gateway.connected();
    final preferences = await SharedPreferences.getInstance();
    final manager = ConnectionManager(preferences);
    final sink = RecordingTurnNotificationSink()..permissionResult = true;
    final service = TurnNotificationService(sink: sink);
    await service.ensureInitialized();
    TurnNotificationService.debugShared = service;
    nextGenOpenRequest.value = (
      connectionId: connection.id,
      sessionId: 'canonical',
      profile: connection.gatewayProfile,
      hasProfile: true,
      accountBinding: null,
      originMutation: null,
    );
    return _MainFixture._(
      server,
      connection,
      gateway,
      preferences,
      manager,
      sink,
    );
  }

  Future<void> mount(WidgetTester tester) async {
    _resume(tester);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
        builder: (_, child) => NgLocalizationScope(child: child!),
        home: NgScope(
          connManager: manager,
          gateway: gateway,
          connections: [connection],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: const NgMainPage(coldStart: false),
        ),
      ),
    );
    await pumpD6Wire(
      tester,
      attempts: 240,
      until: () => find.byType(NgChatView).evaluate().isNotEmpty,
    );
    await pumpD6Wire(tester);
  }

  void emit(String type, Map<String, dynamic> payload, {required int seq}) {
    server.emit(
      type,
      sessionId: chat.runtimeId ?? 'canonical',
      payload: payload,
      envelope: {
        'replay_epoch': 'strict-epoch',
        'seq': seq,
        'execution_generation': 1,
      },
    );
  }

  Future<void> dispose(WidgetTester tester) async {
    if (_disposed) return;
    _disposed = true;
    _resume(tester);
    await tester.runAsync(() async {
      gateway.dispose();
      await server.close();
    });
    await tester.pumpWidget(const SizedBox.shrink());
    TurnNotificationService.debugShared = null;
    await tester.pump();
  }
}

Future<void> _send(WidgetTester tester, _MainFixture f, String text) async {
  await tester.enterText(ngD6Composer(), text);
  await tester.pump();
  await tester.tap(find.byTooltip('Send'));
  await pumpD6Wire(
    tester,
    until: () => f.server.calls('prompt.submit').isNotEmpty,
  );
}

Future<void> _background(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pump();
}

void _resume(WidgetTester tester) {
  final state = tester.binding.lifecycleState;
  if (state == AppLifecycleState.paused) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  }
  if (tester.binding.lifecycleState == AppLifecycleState.hidden) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  }
  if (tester.binding.lifecycleState != AppLifecycleState.resumed) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }
}

Future<void> _boundedRealIo(
  WidgetTester tester, {
  required bool Function() until,
  int attempts = 300,
}) async {
  for (var i = 0; i < attempts && !until(); i++) {
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
}

Future<void> _restartWire(WidgetTester tester, NextGenGateway gateway) async {
  await tester.runAsync(() async {
    gateway.stop();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    gateway.start();
    await gateway.connected();
  });
}
