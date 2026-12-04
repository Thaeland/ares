import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:hermes_android/core/controllers/hands_free_conversation_controller.dart'
    show HandsFreeSpeechOutcome;
import 'package:hermes_android/core/models/attachment_draft.dart';
import 'package:hermes_android/core/services/android_share_intent_service.dart';
import 'package:hermes_android/core/services/attachment_draft_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/hands_free_speech.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/data/read_aloud.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_voice_composer_adapter.dart';
import 'fake_voice_recorder.dart';

SavedConnection d6RenderConnection({
  String id = 'd6-render',
  String? profile = 'work',
}) => SavedConnection(
  id: id,
  label: 'Render fixture',
  host: 'fixture.invalid',
  port: 9119,
  apiKey: 'fixture-key',
  desktopGatewayUrl: 'http://fixture.invalid:9119',
  singleLogin: true,
  signInMethod: 'none',
  gatewayProfile: profile,
);

/// Production NextGen transport owner with a deterministic RPC boundary.
/// Tests still drive the real controller projection and view.
class D6RenderGateway extends NextGenGateway {
  D6RenderGateway({SavedConnection? connection, this.onCall})
    : super(connection ?? d6RenderConnection());

  final Future<Map<String, dynamic>> Function(
    String method,
    Map<String, dynamic> params,
  )?
  onCall;
  final calls = <({String method, Map<String, dynamic> params})>[];
  final _dummySocket = WsClient('http://fixture.invalid:9119');

  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((method: method, params: Map<String, dynamic>.from(params)));
    return await onCall?.call(method, params) ?? const <String, dynamic>{};
  }

  List<Map<String, dynamic>> callsFor(String method) => [
    for (final call in calls)
      if (call.method == method) call.params,
  ];

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => _dummySocket;
}

/// Attachment preparation boundary used only to feed native shared files into
/// the real NextGen composer intake and ownership checks.
class D6RenderAttachmentService extends AttachmentDraftService {
  final removed = <String>[];
  var _sequence = 0;

  AttachmentDraft _draft(String name, String mediaType) => AttachmentDraft(
    id: 'd6-${_sequence++}',
    cachedPath: '/private/d6/$name',
    name: name,
    byteLength: 100,
    mediaType: mediaType,
    kind: mediaType.startsWith('image/')
        ? AttachmentDraftKind.image
        : AttachmentDraftKind.genericFile,
    sanitized: mediaType.startsWith('image/'),
    status: AttachmentDraftStatus.attached,
  );

  @override
  Future<AttachmentDraft> prepareImage({
    required String sourcePath,
    required String displayName,
    required Iterable<AttachmentDraft> existingDrafts,
    required AttachmentDraftMode mode,
    int maxTotalBytes = maxRemoteAttachmentDraftBytes,
  }) async => _draft(displayName, 'image/png');

  @override
  Future<AttachmentDraft> prepareGenericFile({
    required String sourcePath,
    required String displayName,
    String mediaType = 'application/octet-stream',
    required Iterable<AttachmentDraft> existingDrafts,
    int maxFileBytes = maxGenericAttachmentBytes,
    int maxTotalBytes = maxRemoteAttachmentDraftBytes,
  }) async => _draft(displayName, mediaType);

  @override
  Future<void> removeCachedFile(AttachmentDraft draft) async {
    removed.add(draft.id);
  }
}

class D6RenderSpeaker implements VoiceReplySpeaker {
  final spoken = <String>[];
  final started = Completer<void>();
  var stops = 0;

  @override
  Future<bool> prepare() async => true;

  @override
  Future<HandsFreeSpeechOutcome> speak(
    String text, {
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) return HandsFreeSpeechOutcome.canceled;
    spoken.add(text);
    if (!started.isCompleted) started.complete();
    return HandsFreeSpeechOutcome.completed;
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}

/// Completes the platform-configuration phase before the injected speaker is
/// called. The test still goes through the real [NgReadAloud] controller and
/// UI action; only the unavailable host TTS method channel is replaced.
class D6RenderTts extends FlutterTts {
  @override
  Future<dynamic> setLanguage(String language) async => 1;

  @override
  Future<dynamic> setSpeechRate(double rate) async => 1;

  @override
  Future<dynamic> setVolume(double volume) async => 1;

  @override
  Future<dynamic> setPitch(double pitch) async => 1;

  @override
  Future<dynamic> setVoice(Map<String, String> voice) async => 1;
}

class D6RenderChat {
  D6RenderChat._({
    required this.prefs,
    required this.gateway,
    required this.chat,
    required this.attachments,
    required this.speaker,
  });

  final SharedPreferences prefs;
  final D6RenderGateway gateway;
  final NgChatController chat;
  final D6RenderAttachmentService attachments;
  final D6RenderSpeaker speaker;
  bool _disposed = false;

  static Future<D6RenderChat> create({
    D6RenderGateway? gateway,
    String? sessionId = 'stored',
    List<Map<String, dynamic>> history = const [],
    String? initialText,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final owner = gateway ?? D6RenderGateway();
    final attachments = D6RenderAttachmentService();
    final chat = NgChatController(
      owner,
      sessionId: sessionId,
      attachmentService: attachments,
      initialText: initialText,
    )..runtimeId = sessionId == null ? 'draft-runtime' : 'rt-$sessionId';
    chat.debugApplyHistory(history);
    return D6RenderChat._(
      prefs: prefs,
      gateway: owner,
      chat: chat,
      attachments: attachments,
      speaker: D6RenderSpeaker(),
    );
  }

  Widget app({
    Brightness brightness = Brightness.light,
    NgAccent accent = NgAccent.blue,
    double textScale = 1,
    AndroidSharePayload? initialSharedPayload,
    VoidCallback? onNewChat,
    Future<List<Session>> Function()? loadSessions,
  }) {
    NextGenLook.instance
      ..themeMode = brightness == Brightness.dark
          ? ThemeMode.dark
          : ThemeMode.light
      ..accent = accent
      ..pureBlack = false
      ..glow = false;
    return MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: nextGenTheme(brightness, NextGenLook.instance),
      builder: (context, child) => NgLocalizationScope(
        child: MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
      home: NgScope(
        connManager: ConnectionManager(prefs),
        gateway: gateway,
        connections: [gateway.connection],
        switchTo: (_) async {},
        addGateway: () async {},
        signOut: (_) async {},
        reload: () async {},
        signInAgain: () async {},
        child: Scaffold(
          body: NgChatView(
            key: ObjectKey(chat),
            chat: chat,
            onOpenSidebar: () {},
            onNewChat: onNewChat,
            loadSessions: loadSessions,
            readAloudFactory: () =>
                NgReadAloud(tts: D6RenderTts(), speaker: speaker),
            voiceComposerAdapter: FakeVoiceComposerAdapter(),
            voiceRecorder: FakeRecorder(),
            initialSharedPayload: initialSharedPayload,
          ),
        ),
      ),
    );
  }

  Future<void> pump(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
    NgAccent accent = NgAccent.blue,
    double textScale = 1,
    AndroidSharePayload? initialSharedPayload,
    VoidCallback? onNewChat,
    Future<List<Session>> Function()? loadSessions,
  }) async {
    await tester.pumpWidget(
      app(
        brightness: brightness,
        accent: accent,
        textScale: textScale,
        initialSharedPayload: initialSharedPayload,
        onNewChat: onNewChat,
        loadSessions: loadSessions,
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    chat.dispose();
    gateway.dispose();
  }
}

Future<void> disposeD6RenderChat(
  WidgetTester tester,
  D6RenderChat fixture,
) async {
  await tester.pumpWidget(const SizedBox.shrink());
  fixture.dispose();
  await tester.pump(const Duration(milliseconds: 100));
}
