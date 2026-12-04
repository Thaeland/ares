import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/connection.dart';
import 'package:hermes_android/core/services/completion_cue_player.dart';
import 'package:hermes_android/core/services/completion_tones.dart';
import 'package:hermes_android/core/services/notification_prefs.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_a_chat.dart';
import 'support/parallel_workspace_fixture.dart';

class _Recorder implements CompletionCueOutput {
  final played = <Uint8List>[];
  @override
  Future<void> play(Uint8List wav) async => played.add(wav);
}

void _choose(WindowsCompletionSound sound, {bool mute = false}) {
  notificationPrefs.value = NotificationPrefs.defaults.copyWith(
    completionSound: sound,
    muteAppSounds: mute,
  );
}

void main() {
  late _Recorder cue;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    notificationPrefs.value = NotificationPrefs.defaults;
    cue = _Recorder();
    CompletionCuePlayer.instance.debugOutput = cue;
  });
  tearDown(() {
    notificationPrefs.value = NotificationPrefs.defaults;
    CompletionCuePlayer.instance.debugOutput = null;
  });

  testWidgets('the in-app cue follows the sound choice, Silent and the mute', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final player = CompletionCuePlayer.instance;
    for (final (sound, tone) in [
      (WindowsCompletionSound.system, CompletionTone.chime),
      (WindowsCompletionSound.mail, CompletionTone.mail),
      (WindowsCompletionSound.reminder, CompletionTone.reminder),
    ]) {
      _choose(sound);
      player.turnFinished('c|${sound.name}');
      expect(cue.played.last, completionToneWav(tone), reason: sound.name);
    }
    expect(cue.played, hasLength(3));
    _choose(WindowsCompletionSound.silent);
    player.turnFinished('c|silent');
    _choose(WindowsCompletionSound.mail, mute: true);
    player.turnFinished('c|muted');
    expect(cue.played, hasLength(3), reason: 'Silent and the mute play none');
    // One chat's turn end reported twice plays once; another chat plays.
    _choose(WindowsCompletionSound.mail);
    player.turnFinished('c|twice');
    player.turnFinished('c|twice');
    player.turnFinished('other|twice');
    expect(cue.played, hasLength(5));
    // Out of sight the completion notification plays instead.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    player.turnFinished('c|background');
    expect(cue.played, hasLength(5));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('NextGen plays the cue for a live reply, not a stopped or failed '
      'one', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    _choose(WindowsCompletionSound.reminder);
    final g = ParallelFixtureGateway(
      ParallelFixture(dashboard: true, profile: 'pane-test'),
    );
    addTearDown(g.dispose);
    final chat = NgChatController(g, sessionId: 'alpha');
    addTearDown(chat.dispose);
    await chat.open();
    void emit(String type, [Map<String, dynamic> data = const {}]) =>
        g.debugEmit(
          StreamEvent(type: type, sessionId: 'runtime-alpha', data: data),
        );
    for (final status in ['interrupted', 'error']) {
      emit('message.start');
      emit('message.complete', {'text': 'Partial', 'status': status});
      await tester.pump();
    }
    expect(cue.played, isEmpty);
    // A completion replayed while nothing was running is not a live reply.
    emit('message.complete', {'text': 'Old'});
    await tester.pump();
    expect(cue.played, isEmpty);
    emit('message.start');
    emit('message.delta', {'text': 'Done'});
    emit('message.complete', {'text': 'Done'});
    emit('turn.end');
    await tester.pump();
    expect(cue.played, [completionToneWav(CompletionTone.reminder)]);
  });

  testWidgets(
    'a NextGen REST reply plays the cue only when its SSE completes',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      _choose(WindowsCompletionSound.mail);
      StreamController<List<int>>? stream;
      final connection = SavedConnection(
        id: 'cue-rest',
        label: 'REST cue',
        host: 'cue.invalid',
        port: 8642,
        apiKey: 'cue-key',
      );
      final fixture = await NgMigrationAChat.mount(
        tester,
        connection: connection,
        sessionId: 'cue-session',
        client: MockClient.streaming((req, body) async {
          expect(req.headers['authorization'], 'Bearer cue-key');
          if (req.method == 'POST' && req.url.path == '/v1/chat/completions') {
            stream = StreamController<List<int>>();
            return http.StreamedResponse(
              stream!.stream,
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
      expect(fixture.chat.storedId, 'cue-session');
      await tester.enterText(
        find.byKey(const ValueKey('ng-composer-field')),
        'Prompt',
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      stream!.add(
        utf8.encode('data: {"choices":[{"delta":{"content":"Reply"}}]}\n\n'),
      );
      await tester.pump();
      expect(cue.played, isEmpty, reason: 'still streaming');
      stream!
        ..add(utf8.encode('data: [DONE]\n\n'))
        ..close();
      for (var i = 0; fixture.chat.running && i < 12; i++) {
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      }
      await tester.pump();
      expect(cue.played, [completionToneWav(CompletionTone.mail)]);
    },
  );

  group('NextGen application visibility', () {
    for (final background in [false, true]) {
      test('a settled reply plays the cue in front=${!background}', () async {
        final binding = TestWidgetsFlutterBinding.ensureInitialized();
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        _choose(WindowsCompletionSound.system);
        final gateway = ParallelFixtureGateway(
          ParallelFixture(dashboard: true, profile: 'visibility'),
        );
        final chat = NgChatController(gateway, sessionId: 'alpha')
          ..runtimeId = 'runtime-alpha';
        addTearDown(() {
          chat.dispose();
          gateway.dispose();
        });
        gateway.debugEmit(
          StreamEvent(
            type: 'message.start',
            sessionId: 'runtime-alpha',
            data: const {},
          ),
        );
        if (background) {
          binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        }
        gateway.debugEmit(
          StreamEvent(
            type: 'message.complete',
            sessionId: 'runtime-alpha',
            data: {'text': 'Answer', 'status': 'completed'},
          ),
        );
        await pumpEventQueue();
        expect(
          cue.played,
          background ? isEmpty : [completionToneWav(CompletionTone.chime)],
        );
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      });
    }
  });

  test('the mute persists and silences the cue', () async {
    await NotificationPrefsStore.setMuteAppSounds(true);
    expect(notificationPrefs.value.muteAppSounds, isTrue);
    expect(
      NotificationPrefs.fromJson(
        notificationPrefs.value.toJson(),
      ).muteAppSounds,
      isTrue,
    );
    expect(CompletionCuePlayer.tone, isNull);
  });
}
