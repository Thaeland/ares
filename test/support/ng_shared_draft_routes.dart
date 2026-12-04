// Real NextGen composer/routes over the shared core draft registry.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/chat_presentation_state.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/gateway_turn_application_controller.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_voice_composer_adapter.dart';
import 'fake_voice_recorder.dart';
import 'ng_migration_d6_chat.dart';

final connection = SavedConnection(
  id: 'quality-owner-drafts',
  label: 'Fixture',
  host: 'fixture.invalid',
  port: 8642,
  apiKey: 'fixture',
  desktopGatewayUrl: 'http://fixture.invalid:8642',
  singleLogin: true,
  signInMethod: 'none',
);

// The same held transport can also seed core receipt-recovery tests.
class Remote {
  int submissions = 0;
  final rpc = Completer<void>();
  final promptEntered = Completer<void>();
  Future<Map<String, dynamic>> nextgenSubmit() async {
    submissions++;
    if (!promptEntered.isCompleted) promptEntered.complete();
    await rpc.future;
    return {'status': 'accepted'};
  }

  Future<void> submit({
    required String sessionId,
    required String text,
    required StreamCallback onEvent,
    required void Function() onSent,
  }) {
    submissions++;
    onSent();
    return rpc.future;
  }
}

class _DraftGateway extends D6Gateway {
  _DraftGateway(GatewayTurnApplicationController owner, Remote remote)
    : presentation = owner.presentationFor(connection),
      super(
        connection,
        onCall: (method, params) async {
          if (method == 'session.create' || method == 'session.resume') {
            return {
              'session_id': 'runtime',
              'stored_session_id': 'stored',
              'running': false,
            };
          }
          if (method == 'prompt.submit') {
            return remote.nextgenSubmit();
          }
          return {};
        },
      );
  final ChatPresentationRegistry presentation;
  // Deliberately share the *real* registry with the core receipt-recovery
  // producer under test. No draft writer or composer behavior is substituted.
  @override
  ChatPresentationRegistry get draftPresentation => presentation;
}

final _gateways = Expando<_DraftGateway>();
final _chats = Expando<NgChatController>();
NgChatController chatFor(GatewayTurnApplicationController owner) =>
    _chats[owner]!;
Future<void> seedDraft(
  GatewayTurnApplicationController owner,
  String id,
  String text,
) async {
  final writer = owner
      .presentationFor(connection)
      .chatFor(id)
      .openWriter(deviceLocal: true);
  writer.edit(text);
  await writer.close();
}

Future<void> open(
  WidgetTester tester,
  GatewayTurnApplicationController owner,
  Remote remote, {
  String id = 'local',
  bool draft = false,
  bool push = false,
}) async {
  // Start the actual core receipt producer whose shared registry the view
  // consumes; do not replace recovery with a test-owned bind callback.
  owner.normalSessionFor(
    connection,
    submit: remote.submit,
    resume: ({required localSessionId, required storedSessionId}) async =>
        const ResumedGatewaySession(runtimeSessionId: 'runtime', running: true),
  );
  var gateway = _gateways[owner];
  if (gateway == null) {
    gateway = _DraftGateway(owner, remote);
    _gateways[owner] = gateway;
    addTearDown(gateway.dispose);
  }
  // A known local draft key is a harness precondition, not a replacement
  // writer: the production controller supplies draftKey from sessionId.
  final chat = NgChatController(gateway, sessionId: id, title: 'Draft');
  _chats[owner] = chat;
  if (draft) {
    chat.storedId = null;
  } else {
    chat.runtimeId = 'runtime';
  }
  addTearDown(chat.dispose);
  final prefs = await SharedPreferences.getInstance();
  final view = NgScope(
    connManager: ConnectionManager(prefs),
    gateway: gateway,
    connections: [connection],
    switchTo: (_) async {},
    addGateway: () async {},
    signOut: (_) async {},
    reload: () async {},
    signInAgain: () async {},
    child: NgChatView(
      key: ObjectKey(chat),
      chat: chat,
      voiceComposerAdapter: FakeVoiceComposerAdapter(),
      voiceRecorder: FakeRecorder(),
    ),
  );
  if (push) {
    unawaited(
      Navigator.of(
        tester.element(find.byType(TextField)),
      ).push<void>(MaterialPageRoute(builder: (_) => view)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  } else {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.light, NextGenLook.instance),
        builder: (_, child) => NgLocalizationScope(child: child!),
        home: view,
      ),
    );
  }
  await tester.pump(const Duration(milliseconds: 350));
  await pumpD6(tester);
}
