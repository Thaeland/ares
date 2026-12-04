import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/android_share_intent_service.dart';
import 'package:hermes_android/core/services/attachment_draft_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/core/widgets/voice_recording_controls.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_voice_composer_adapter.dart';
import 'support/fake_voice_recorder.dart';

const _field = ValueKey('ng-composer-field');

SavedConnection _restConnection() => SavedConnection(
  id: 'voice-rest',
  label: 'Voice REST',
  host: 'voice.fixture',
  port: 8642,
  apiKey: 'voice-key',
);

SavedConnection _gatewayConnection() => SavedConnection(
  id: 'voice-gateway',
  label: 'Voice gateway',
  host: 'voice.fixture',
  port: 9119,
  apiKey: 'voice-key',
  desktopGatewayUrl: 'http://voice.fixture:9119',
  singleLogin: true,
  signInMethod: 'none',
);

class _Call {
  const _Call(this.method, this.params);
  final String method;
  final Map<String, dynamic> params;
}

class _VoiceGateway extends NextGenGateway {
  _VoiceGateway({required this.refuse, this.mismatchedReceipt = false})
    : super(_gatewayConnection());

  final bool refuse;
  final bool mismatchedReceipt;
  final calls = <_Call>[];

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
    if (method == 'prompt.submit') {
      if (refuse) {
        throw JsonRpcError(
          method,
          'voice submission refused',
          code: 4030,
          reason: 'permission_denied',
        );
      }
      return {
        'submission_id': mismatchedReceipt
            ? 'different-submission'
            : params['submission_id'],
        'status': 'started',
      };
    }
    return const {};
  }
}

class _MountedVoice {
  _MountedVoice(this.gateway, this.chat, this.recorder);
  final NextGenGateway gateway;
  final NgChatController chat;
  final FakeRecorder recorder;

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    chat.dispose();
    gateway.dispose();
    await tester.pump();
  }
}

Future<_MountedVoice> _mount(
  WidgetTester tester, {
  required NextGenGateway gateway,
  required Future<String> Function(String path) transcribe,
  FakeRecorder? recorder,
  AttachmentDraftService? attachmentService,
  AndroidSharePayload? initialSharedPayload,
}) async {
  final voice = recorder ?? FakeRecorder();
  final chat = NgChatController(
    gateway,
    sessionId: 'voice-session',
    attachmentService: attachmentService,
  )..runtimeId = gateway.isRestOnly ? null : 'voice-runtime';
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    MaterialApp(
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
          voiceComposerAdapter: FakeVoiceComposerAdapter(),
          voiceRecorder: voice,
          voiceTranscription: transcribe,
          initialSharedPayload: initialSharedPayload,
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
  for (var i = 0; i < 24; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1)),
    );
    await tester.pump();
  }
  return _MountedVoice(gateway, chat, voice);
}

Future<void> _recordAndReview(WidgetTester tester) async {
  await tester.tap(find.byType(PopupMenuButton<String>));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Record voice message'));
  await tester.pump();
  await tester.pump();
  expect(find.byType(VoiceRecordingControls), findsOneWidget);
  expect(tester.widget<TextField>(find.byKey(_field)).enabled ?? true, isTrue);
  final typedSend = find.byWidgetPredicate(
    (widget) => widget is IconButton && widget.tooltip == 'Send',
  );
  expect(typedSend, findsOneWidget);
  expect(
    tester.widget<IconButton>(typedSend).onPressed,
    isNull,
    reason: 'the microphone owns submission while typed editing stays enabled',
  );
  await tester.tap(find.byKey(const Key('voice-recording-stop')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('voice-recording-play')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('voice-recording-resume')));
  await tester.pump();
  await tester.tap(find.byKey(const Key('voice-recording-stop')));
  await tester.pumpAndSettle();
}

String _composer(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(_field)).controller!.text;

Future<void> _ngVoiceFrames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/image_picker'),
          (_) async => null,
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/image_picker'),
          null,
        );
  });

  testWidgets(
    'NextGen gateway records, reviews and submits only the transcribed voice prompt',
    (tester) async {
      final gateway = _VoiceGateway(refuse: false);
      var transcriptions = 0;
      final root = await tester.runAsync(
        () => Directory.systemTemp.createTemp('recorded-voice-attachment-'),
      );
      final attachmentRoot = root!;
      addTearDown(() async => attachmentRoot.delete(recursive: true));
      final source = await tester.runAsync(
        () => File('${attachmentRoot.path}/existing.png').writeAsBytes(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+j4L8AAAAASUVORK5CYII=',
          ),
        ),
      );
      final sourceFile = source!;
      final sourceLength = await tester.runAsync(sourceFile.length);
      final mounted = await _mount(
        tester,
        gateway: gateway,
        transcribe: (_) async {
          transcriptions++;
          return 'Recognized voice';
        },
        attachmentService: AttachmentDraftService(
          cacheDirectoryProvider: () async =>
              Directory('${attachmentRoot.path}/cache'),
        ),
        initialSharedPayload: AndroidSharePayload(
          files: [
            AndroidSharedFile(
              path: sourceFile.path,
              name: 'existing.png',
              mediaType: 'image/png',
              byteLength: sourceLength!,
            ),
          ],
        ),
      );
      for (
        var i = 0;
        i < 20 && find.text('existing.png').evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('existing.png'), findsOneWidget);
      await tester.enterText(find.byKey(_field), 'Unsent typed draft');
      await _recordAndReview(tester);
      expect(mounted.recorder.continuations, 1);
      expect(transcriptions, 0, reason: 'review remains local until Send');
      await tester.tap(find.byKey(const Key('voice-recording-send')));
      await tester.pump();
      await tester.pump();

      final submit = gateway.calls.singleWhere(
        (call) => call.method == 'prompt.submit',
      );
      expect(submit.params['session_id'], 'voice-runtime');
      expect(submit.params['text'], 'Recognized voice');
      expect(submit.params['submission_id'], isNotEmpty);
      expect(transcriptions, 1);
      expect(_composer(tester), 'Unsent typed draft');
      expect(
        find.text('existing.png'),
        findsOneWidget,
        reason: 'voice submission never consumes unrelated attachments',
      );
      expect(mounted.recorder.deleted, 1);
      await mounted.close(tester);
    },
  );

  testWidgets(
    'NextGen gateway refusal preserves the voice draft and the typed composer',
    (tester) async {
      final gateway = _VoiceGateway(refuse: true);
      final mounted = await _mount(
        tester,
        gateway: gateway,
        transcribe: (_) async => 'Recognized voice',
      );
      await tester.enterText(find.byKey(_field), 'Unsent typed draft');
      await _recordAndReview(tester);
      await tester.tap(find.byKey(const Key('voice-recording-send')));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(
        gateway.calls.where((call) => call.method == 'prompt.submit'),
        hasLength(1),
      );
      expect(_composer(tester), 'Unsent typed draft');
      expect(mounted.recorder.draft, isTrue);
      expect(mounted.recorder.deleted, 0);
      expect(
        tester
            .widget<VoiceRecordingControls>(find.byType(VoiceRecordingControls))
            .controller
            .busy,
        isFalse,
      );
      await mounted.close(tester);
    },
  );

  testWidgets(
    'NextGen mismatched canonical receipt cannot consume the voice draft',
    (tester) async {
      final gateway = _VoiceGateway(refuse: false, mismatchedReceipt: true);
      final mounted = await _mount(
        tester,
        gateway: gateway,
        transcribe: (_) async => 'Recognized voice',
      );
      await tester.enterText(find.byKey(_field), 'Unsent typed draft');
      await _recordAndReview(tester);
      await tester.tap(find.byKey(const Key('voice-recording-send')));
      await _ngVoiceFrames(tester);

      final submit = gateway.calls.singleWhere(
        (call) => call.method == 'prompt.submit',
      );
      expect(submit.params['submission_id'], isNot('different-submission'));
      expect(_composer(tester), 'Unsent typed draft');
      expect(mounted.recorder.draft, isTrue);
      expect(mounted.recorder.deleted, 0);
      await mounted.close(tester);
    },
  );

  for (final mode in [
    'success',
    'typed-during-transcription',
    'http-refusal',
    'stream-refusal',
    'terminal-without-receipt',
  ]) {
    testWidgets('NextGen REST voice submission safety: $mode', (tester) async {
      final prompts = <String>[];
      final requests = <http.BaseRequest>[];
      final stream = StreamController<List<int>>();
      final transcriptionGate = Completer<void>();
      final gateway = NextGenGateway(
        _restConnection(),
        restHttpClient: MockClient.streaming((request, bytes) async {
          requests.add(request);
          expect(request.headers['authorization'], 'Bearer voice-key');
          if (request.method == 'POST' &&
              request.url.path == '/v1/chat/completions') {
            final body = jsonDecode(utf8.decode(await bytes.toBytes())) as Map;
            final messages = body['messages'] as List;
            prompts.add(
              AndroidPromptContext.userContent(
                    (messages.last as Map)['content'],
                  )
                  as String,
            );
            if (mode == 'http-refusal') {
              return http.StreamedResponse(
                Stream.value(utf8.encode('{}')),
                503,
              );
            }
            if (mode == 'stream-refusal') {
              return http.StreamedResponse(
                Stream.value(
                  utf8.encode(
                    'event: error\ndata: {"error":{"message":"Synthetic rejection"}}\n\n',
                  ),
                ),
                200,
                headers: {'content-type': 'text/event-stream'},
              );
            }
            if (mode == 'terminal-without-receipt') {
              return http.StreamedResponse(
                Stream.value(utf8.encode('data: [DONE]\n\n')),
                200,
                headers: {'content-type': 'text/event-stream'},
              );
            }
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
        }),
      );
      final mounted = await _mount(
        tester,
        gateway: gateway,
        transcribe: (_) async {
          if (mode == 'typed-during-transcription') {
            await transcriptionGate.future;
          }
          return 'Recognized voice';
        },
      );
      await tester.enterText(find.byKey(_field), 'Unsent typed draft');
      await _recordAndReview(tester);
      await tester.tap(find.byKey(const Key('voice-recording-send')));
      if (mode == 'typed-during-transcription') {
        await tester.pump();
        await tester.enterText(
          find.byKey(_field),
          'Edited during transcription',
        );
        transcriptionGate.complete();
      }
      for (var i = 0; i < 12 && prompts.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      expect(prompts, ['Recognized voice']);
      expect(
        _composer(tester),
        mode == 'typed-during-transcription'
            ? 'Edited during transcription'
            : 'Unsent typed draft',
      );
      expect(
        requests.where((request) => request.method == 'POST'),
        hasLength(1),
      );

      if (mode == 'success') {
        expect(
          mounted.recorder.deleted,
          0,
          reason: 'HTTP headers alone are not an accepted voice receipt',
        );
        stream.add(
          utf8.encode('data: {"choices":[{"delta":{"content":"Answer"}}]}\n\n'),
        );
        await tester.pump();
        expect(mounted.recorder.deleted, 1);
        stream
          ..add(utf8.encode('data: [DONE]\n\n'))
          ..close();
      } else {
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 10));
        }
        expect(mounted.recorder.draft, isTrue);
        expect(mounted.recorder.deleted, 0);
        if (!stream.isClosed) await stream.close();
      }
      await mounted.close(tester);
    });
  }

  testWidgets(
    'NextGen transcription failure keeps the local voice draft and sends nothing',
    (tester) async {
      final gateway = _VoiceGateway(refuse: false);
      final mounted = await _mount(
        tester,
        gateway: gateway,
        transcribe: (_) async => throw StateError('synthetic transcription'),
      );
      await tester.enterText(find.byKey(_field), 'Unsent typed draft');
      await _recordAndReview(tester);
      await tester.tap(find.byKey(const Key('voice-recording-send')));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(
        gateway.calls.where((call) => call.method == 'prompt.submit'),
        isEmpty,
      );
      expect(_composer(tester), 'Unsent typed draft');
      expect(mounted.recorder.draft, isTrue);
      expect(mounted.recorder.deleted, 0);
      await mounted.close(tester);
    },
  );
}
