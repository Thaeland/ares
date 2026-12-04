import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/controllers/hands_free_conversation_controller.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/services/hands_free_preference.dart';
import 'package:hermes_android/core/services/hands_free_route_observer.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/data/read_aloud.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_hands_free_voice.dart';
import 'support/fake_voice_composer_adapter.dart';

const _field = ValueKey('ng-composer-field');

class _HttpFixture extends http.BaseClient {
  final stream = StreamController<List<int>>.broadcast();
  final sent = <Map<String, dynamic>>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.headers['authorization'], 'Bearer voice-key');
    if (request.method == 'POST') {
      sent.add(
        jsonDecode((request as http.Request).body) as Map<String, dynamic>,
      );
      return http.StreamedResponse(
        stream.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    return http.StreamedResponse(
      Stream.value(
        utf8.encode(
          '{"data":[{"id":1,"role":"assistant","content":"historic answer"}]}',
        ),
      ),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  void done([String text = 'owned public final']) {
    stream.add(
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
    stream
      ..add(
        utf8.encode(
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
          'data: [DONE]\n\n',
        ),
      )
      ..close();
  }

  void error() {
    stream
      ..add(
        utf8.encode(
          'event: error\n'
          'data: {"error":{"message":"refused","type":"permission_denied"}}\n\n',
        ),
      )
      ..close();
  }
}

class _Call {
  const _Call(this.method, this.params);
  final String method;
  final Map<String, dynamic> params;
}

class _HandsFreeGateway extends NextGenGateway {
  _HandsFreeGateway()
    : super(
        _gatewayConnection(),
        dashboard: DashboardClient.fromConnection(
          _gatewayConnection(),
          httpClient: MockClient(
            (_) async => http.Response(
              jsonEncode({'messages': _recoveryHistory}),
              200,
              headers: {'content-type': 'application/json'},
            ),
          ),
        ),
      );

  static final _recoveryHistory = <Map<String, dynamic>>[];
  final calls = <_Call>[];
  final reconnects = StreamController<void>.broadcast();
  final _socket = WsClient('http://voice.fixture:9119');

  @override
  WsClient? get socket => _socket;

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => _socket;

  @override
  Stream<void> get reconnected => reconnects.stream;

  @override
  bool get sessionAuthority => true;

  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add(_Call(method, Map<String, dynamic>.of(params)));
    if (method == 'session.resume') {
      return {
        'session_id': 'voice-runtime',
        'stored_session_id': 'voice-chat',
        'running': false,
      };
    }
    if (method == 'prompt.submit') {
      return {'submission_id': params['submission_id'], 'status': 'started'};
    }
    return const {};
  }

  void recoverWith(String text) {
    _recoveryHistory
      ..clear()
      ..addAll([
        {'id': 1, 'role': 'user', 'content': 'spoken prompt'},
        {'id': 2, 'role': 'assistant', 'content': text},
      ]);
    reconnects.add(null);
  }

  void recoverWithoutAssistant() {
    _recoveryHistory
      ..clear()
      ..add({'id': 1, 'role': 'user', 'content': 'spoken prompt'});
    reconnects.add(null);
  }

  @override
  void dispose() {
    unawaited(reconnects.close());
    _recoveryHistory.clear();
    super.dispose();
  }
}

SavedConnection _gatewayConnection() => SavedConnection(
  id: 'hf-gateway',
  label: 'Voice gateway',
  host: 'voice.fixture',
  port: 9119,
  apiKey: 'voice-key',
  desktopGatewayUrl: 'http://voice.fixture:9119',
  singleLogin: true,
  signInMethod: 'none',
);

class _Rig {
  _Rig._({
    required this.kind,
    required this.gateway,
    required this.chat,
    required this.httpFixture,
  });

  final String kind;
  final NextGenGateway gateway;
  final NgChatController chat;
  final _HttpFixture? httpFixture;
  final native = FakeHandsFreeVoicePlatform();
  final speaker = FakeVoiceReplySpeaker();
  final manual = FakeVoiceComposerAdapter();
  final navigator = GlobalKey<NavigatorState>();

  static _Rig create(String kind) {
    if (kind == 'rest') {
      final httpFixture = _HttpFixture();
      final gateway = NextGenGateway(
        SavedConnection(
          id: 'hf-rest',
          label: 'Voice REST',
          host: 'voice.fixture',
          port: 8642,
          apiKey: 'voice-key',
        ),
        restHttpClient: httpFixture,
      );
      return _Rig._(
        kind: kind,
        gateway: gateway,
        chat: NgChatController(gateway, sessionId: 'voice-chat'),
        httpFixture: httpFixture,
      );
    }
    final gateway = _HandsFreeGateway();
    return _Rig._(
      kind: kind,
      gateway: gateway,
      chat: NgChatController(gateway, sessionId: 'voice-chat')
        ..runtimeId = 'voice-runtime',
      httpFixture: null,
    );
  }

  _HandsFreeGateway get socketGateway => gateway as _HandsFreeGateway;

  int get posts => kind == 'rest'
      ? httpFixture!.sent.length
      : socketGateway.calls
            .where((call) => call.method == 'prompt.submit')
            .length;

  Future<void> pump(WidgetTester tester, {double textScale = 1}) async {
    await chat.open();
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [handsFreeRouteObserver],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
        home: NgScope(
          connManager: ConnectionManager(prefs),
          gateway: gateway,
          connections: [gateway.connection],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: NgChatView(
            chat: chat,
            handsFreePlatform: native,
            voiceComposerAdapter: manual,
            readAloudFactory: () =>
                NgReadAloud(speaker: speaker, android: true),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> start(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('hands-free-composer-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('hands-free-confirm-start')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(native.count('armWake'), 1);
    native.armed();
    await tester.pump();
  }

  Future<void> prompt(WidgetTester tester) async {
    native.wake();
    await tester.pump();
    native.ready();
    native.emit('speechResult', {
      'transcript': 'preview only',
      'isFinal': false,
    });
    await tester.pump();
    expect(composer(tester), isEmpty);
    expect(posts, 0);
    native.finalAndEnd('spoken prompt');
    for (var i = 0; i < 6 && posts == 0; i++) {
      await tester.pump();
    }
    expect(posts, 1);
    if (kind == 'rest') {
      final body = httpFixture!.sent.single;
      final messages = body['messages'] as List;
      expect(
        (messages.last as Map)['content'].toString(),
        contains('spoken prompt'),
      );
    } else {
      final submit = socketGateway.calls.singleWhere(
        (call) => call.method == 'prompt.submit',
      );
      expect(submit.params['session_id'], 'voice-runtime');
      expect(submit.params['text'], 'spoken prompt');
    }
  }

  String composer(WidgetTester tester) =>
      tester.widget<TextField>(find.byKey(_field)).controller!.text;

  Future<void> finish(
    WidgetTester tester, [
    String text = 'owned public final',
  ]) async {
    if (kind == 'rest') {
      httpFixture!.done(text);
    } else {
      for (final event in [
        StreamEvent(
          type: 'message.start',
          sessionId: 'voice-runtime',
          data: {},
        ),
        StreamEvent(
          type: 'message.delta',
          sessionId: 'voice-runtime',
          data: {'text': text},
        ),
        StreamEvent(
          type: 'message.complete',
          sessionId: 'voice-runtime',
          data: {'text': text, 'status': 'completed'},
        ),
      ]) {
        socketGateway.debugEmit(event);
      }
    }
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.pump();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    chat.dispose();
    gateway.dispose();
    if (httpFixture != null && !httpFixture!.stream.isClosed) {
      await httpFixture!.stream.close();
    }
    await native.stream.close();
    await tester.pump();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    handsFreeEnabled.value = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/image_picker'),
          (_) async => null,
        );
  });

  tearDown(() {
    handsFreeEnabled.value = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/image_picker'),
          null,
        );
  });

  for (final phase in ['wake', 'waiting', 'playback']) {
    testWidgets(
      'HF05 NextGen compact keyboard retains editor and Stop during $phase',
      (tester) async {
        tester.view.physicalSize = const Size(320, 860);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final rig = _Rig.create('rest');
        await rig.pump(tester, textScale: 2);
        await rig.start(tester);
        if (phase != 'wake') await rig.prompt(tester);
        if (phase == 'playback') {
          rig.speaker.held = Completer<HandsFreeSpeechOutcome>();
          await rig.finish(tester);
          expect(rig.speaker.playing, isTrue);
        }
        tester.view.viewInsets = const FakeViewPadding(bottom: 340);
        await tester.pump();
        final stop = find.byKey(const Key('hands-free-composer-button'));
        expect(
          (tester.widget<IconButton>(stop).icon as Icon).icon,
          Icons.stop_circle_outlined,
        );
        expect(stop.hitTestable(), findsOneWidget);
        expect(tester.getSize(stop), const Size(48, 48));
        expect(tester.getRect(stop).bottom, lessThanOrEqualTo(520));
        expect(tester.getSize(find.byKey(_field)).width, greaterThan(80));
        if (phase == 'waiting') {
          final responseStop = find.byTooltip('Stop');
          final send = find.byTooltip('Send');
          expect(responseStop.hitTestable(), findsWidgets);
          expect(send.hitTestable(), findsOneWidget);
          expect(tester.getRect(stop).overlaps(tester.getRect(send)), isFalse);
        }
        await tester.tap(stop);
        await tester.pump();
        expect(rig.native.audio, 'none');
        expect(rig.speaker.playing, isFalse);
        expect(tester.takeException(), isNull);
        await rig.close(tester);
      },
    );
  }

  testWidgets('HF05 NextGen fixed Stop stays visible at compact large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final rig = _Rig.create('rest');
    await rig.pump(tester, textScale: 2);
    await rig.start(tester);
    final stop = find.byKey(const Key('hands-free-composer-button'));
    expect(
      (tester.widget<IconButton>(stop).icon as Icon).icon,
      Icons.stop_circle_outlined,
    );
    expect(stop.hitTestable(), findsOneWidget);
    expect(tester.getSize(stop), const Size(48, 48));
    await tester.tap(stop);
    await tester.pump();
    expect(rig.native.audio, 'none');
    expect(tester.takeException(), isNull);
    await rig.close(tester);
  });

  for (final kind in ['rest', 'gateway']) {
    testWidgets(
      'HF04 NextGen $kind exact local voice turn speaks once, never history or duplicate',
      (tester) async {
        final rig = _Rig.create(kind);
        await rig.pump(tester);
        expect(rig.speaker.texts, isEmpty);
        await rig.start(tester);
        await rig.prompt(tester);
        expect(rig.composer(tester), isEmpty);
        if (kind == 'gateway') {
          rig.socketGateway.debugEmit(
            StreamEvent(
              type: 'message.complete',
              sessionId: 'sibling-runtime',
              data: const {'text': 'sibling answer', 'status': 'completed'},
            ),
          );
          await tester.pump();
          expect(rig.speaker.texts, isEmpty);
        }
        rig.speaker.held = Completer<HandsFreeSpeechOutcome>();
        await rig.finish(tester);
        expect(rig.speaker.texts, ['owned public final']);
        if (kind == 'gateway') await rig.finish(tester);
        expect(rig.speaker.texts, hasLength(1));
        rig.speaker.held!.complete(HandsFreeSpeechOutcome.completed);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 299));
        expect(rig.native.count('recognizeOnce'), 1);
        await tester.pump(const Duration(milliseconds: 1));
        expect(rig.native.count('recognizeOnce'), 2);
        await rig.close(tester);
      },
    );

    testWidgets(
      'HF04 NextGen $kind newer manual draft revokes voice without clearing or resending',
      (tester) async {
        final rig = _Rig.create(kind);
        await rig.pump(tester);
        await rig.start(tester);
        await rig.prompt(tester);
        await tester.enterText(find.byKey(_field), 'new manual edit');
        await tester.pump();
        await rig.finish(tester);
        expect(rig.speaker.texts, isEmpty);
        expect(rig.composer(tester), 'new manual edit');
        expect(rig.posts, 1);
        expect(rig.native.audio, 'none');
        await rig.close(tester);
      },
    );
  }

  testWidgets('HF04 NextGen REST failure cannot speak an old history answer', (
    tester,
  ) async {
    final rig = _Rig.create('rest');
    await rig.pump(tester);
    await rig.start(tester);
    await rig.prompt(tester);
    rig.httpFixture!.error();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.pump();
    expect(rig.speaker.texts, isEmpty);
    expect(rig.posts, 1);
    await rig.close(tester);
  });

  testWidgets(
    'HF04 NextGen reconnect recovery speaks the owned public final once without resubmission',
    (tester) async {
      final rig = _Rig.create('gateway');
      await rig.pump(tester);
      await rig.start(tester);
      await rig.prompt(tester);
      rig.socketGateway.recoverWith('recovered owned public final');
      for (var i = 0; i < 12 && rig.speaker.texts.isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
      expect(rig.posts, 1, reason: 'recovery never replays the prompt');
      expect(rig.speaker.texts, ['recovered owned public final']);
      await rig.close(tester);
    },
  );

  testWidgets(
    'HF04 NextGen unresolved reconnect cannot speak history or resubmit',
    (tester) async {
      final rig = _Rig.create('gateway');
      await rig.pump(tester);
      await rig.start(tester);
      await rig.prompt(tester);
      rig.socketGateway.recoverWithoutAssistant();
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
      expect(rig.posts, 1, reason: 'recovery never replays the prompt');
      expect(rig.speaker.texts, isEmpty);
      expect(rig.native.audio, 'none');
      await rig.close(tester);
    },
  );

  for (final outcome in ['failed', 'needsInput', 'hidden']) {
    testWidgets(
      'HF04 NextGen gateway $outcome terminal cannot speak or resend',
      (tester) async {
        final rig = _Rig.create('gateway');
        await rig.pump(tester);
        await rig.start(tester);
        await rig.prompt(tester);
        switch (outcome) {
          case 'failed':
            rig.socketGateway.debugEmit(
              StreamEvent(
                type: 'turn.error',
                sessionId: 'voice-runtime',
                data: {'message': 'fixture failure'},
              ),
            );
          case 'needsInput':
            rig.socketGateway.debugEmit(
              StreamEvent(
                type: 'approval.request',
                sessionId: 'voice-runtime',
                data: {'server_request_id': 'fixture:42', 'command': 'test'},
              ),
            );
          case 'hidden':
            rig.socketGateway.debugEmit(
              StreamEvent(
                type: 'message.start',
                sessionId: 'voice-runtime',
                data: {},
              ),
            );
            rig.socketGateway.debugEmit(
              StreamEvent(
                type: 'message.complete',
                sessionId: 'voice-runtime',
                data: {
                  'text': 'private model text',
                  'status': 'completed',
                  'display_content': '',
                  'display_kind': 'hidden',
                },
              ),
            );
        }
        await tester.pump();
        await tester.pump();
        expect(rig.speaker.texts, isEmpty);
        expect(rig.native.audio, 'none');
        expect(rig.posts, 1);
        await rig.close(tester);
      },
    );
  }

  for (final action in [
    'covered',
    'inactive',
    'paused',
    'account',
    'pop',
    'root replacement',
  ]) {
    testWidgets(
      'HF05 NextGen $action revokes held native Start; resume never restarts',
      (tester) async {
        final rig = _Rig.create('rest');
        await rig.pump(tester);
        final load = rig.native.holds['armWake'] = Completer<void>();
        await rig.start(tester);
        ConnectionMutationLease? lease;
        switch (action) {
          case 'covered':
            unawaited(
              showDialog<void>(
                context: tester.element(find.byType(NgChatView)),
                builder: (_) => const AlertDialog(content: Text('Covered')),
              ),
            );
          case 'inactive':
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
          case 'paused':
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.hidden,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.paused,
            );
          case 'account':
            lease = ConnectionMutationBarrier.begin([
              rig.gateway.connection.id,
            ]);
          case 'pop':
            rig.navigator.currentState!.pushReplacement(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('Elsewhere')),
              ),
            );
          case 'root replacement':
            await tester.pumpWidget(
              MaterialApp(
                key: const ValueKey('replacement-root'),
                navigatorObservers: [handsFreeRouteObserver],
                home: const Scaffold(body: Text('New root')),
              ),
            );
        }
        await tester.pump();
        expect(rig.native.revoked, isNotEmpty);
        load.complete();
        await tester.pump();
        expect(rig.native.audio, 'none');
        expect(rig.native.count('stop'), greaterThanOrEqualTo(1));
        if (action == 'covered') rig.navigator.currentState!.pop();
        lease?.release();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(rig.native.count('armWake'), 1);
        expect(rig.speaker.texts, isEmpty);
        await rig.close(tester);
      },
    );
  }

  testWidgets(
    'HF05 paused root never captures; resumed NextGen draft refuses Start',
    (tester) async {
      final rig = _Rig.create('rest');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await rig.pump(tester);
      expect(rig.native.calls, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(rig.native.calls, isEmpty);
      await tester.enterText(find.byKey(_field), 'keep me');
      await tester.tap(find.byKey(const Key('hands-free-composer-button')));
      await tester.pump();
      expect(
        find.byKey(const Key('hands-free-confirm-start')),
        findsNothing,
        reason: 'a non-empty draft must be rejected before voice consent',
      );
      expect(rig.native.calls, isEmpty);
      expect(rig.composer(tester), 'keep me');
      await rig.close(tester);
    },
  );
}
