import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The platform seam is the only way to hold the real reload performed by
// ComposerDraftStore.read; the widget is not given an injected draft reader.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/fake_voice_composer_adapter.dart';
import 'support/fake_voice_recorder.dart';
import 'support/ng_migration_d6_chat.dart';

final _connection = SavedConnection(
  id: 'quality-owner-drafts',
  label: 'Fixture',
  host: 'fixture.invalid',
  port: 8642,
  apiKey: 'fixture',
  desktopGatewayUrl: 'http://fixture.invalid:8642',
  singleLogin: true,
  signInMethod: 'none',
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': false}));

  testWidgets(
    'a newer NextGen clear fences an older route, then explicit editing reclaims authority',
    (tester) async {
      await ComposerDraftStore.save(
        connectionId: _connection.id,
        sessionId: 'stored',
        text: 'Obsolete hydration',
      );
      final originalPlatform = SharedPreferencesStorePlatform.instance;
      final heldPlatform = _HeldReloadPreferences(
        await originalPlatform.getAll(),
      )..holdNextReload = true;
      SharedPreferencesStorePlatform.instance = heldPlatform;
      addTearDown(() {
        heldPlatform.release();
        SharedPreferencesStorePlatform.instance = originalPlatform;
      });

      final routes = await _DraftRoutes.open(tester, sessionId: 'stored');
      await heldPlatform.reloadEntered.future;
      await routes.push('stored');
      await tester.enterText(routes.field, 'New intent');
      await tester.enterText(routes.field, '');
      await routes.pop();
      heldPlatform.release();
      await routes.until(
        () => heldPlatform.reloadReturned.isCompleted && routes.text.isEmpty,
      );

      expect(
        await ComposerDraftStore.read(
          connectionId: _connection.id,
          sessionId: 'stored',
        ),
        isNull,
      );

      // The older still-mounted route is not permanently disqualified. A new
      // user edit is a fresh lease claim, unlike its stale dispose callback.
      await tester.enterText(routes.field, 'Resumed explicit instruction');
      await routes.close();
      expect(
        await ComposerDraftStore.read(
          connectionId: _connection.id,
          sessionId: 'stored',
        ),
        'Resumed explicit instruction',
      );
      expect(routes.submits, 0);
    },
  );

  testWidgets('local draft alias survives a fresh NextGen application owner', (
    tester,
  ) async {
    final first = await _DraftRoutes.open(tester, sessionId: null);
    final local = first.current.draftKey;
    await tester.enterText(first.field, 'Submitted once');
    await first.flush();
    await tester.tap(find.byTooltip('Send'));
    await first.until(() => first.current.storedId == 'stored');
    expect(first.current.storedId, 'stored');
    await tester.enterText(first.field, 'Next after restart');
    await first.close(disposeGateway: true);

    final prefs = await SharedPreferences.getInstance();
    SharedPreferences.setMockInitialValues({
      for (final key in prefs.getKeys()) key: prefs.get(key)!,
    });
    final second = await _DraftRoutes.open(tester, sessionId: 'stored');
    expect(second.text, 'Next after restart');
    expect(
      await ComposerDraftStore.read(
        connectionId: _connection.id,
        sessionId: local,
      ),
      'Next after restart',
    );
    expect(first.submits, 1);
    await second.close();
  });

  testWidgets('local-to-canonical NextGen reattachment preserves next draft', (
    tester,
  ) async {
    final routes = await _DraftRoutes.open(tester, sessionId: null);
    final local = routes.current.draftKey;
    await tester.enterText(routes.field, 'Submitted prompt');
    await routes.flush();
    await tester.tap(find.byTooltip('Send'));
    await routes.until(() => routes.current.storedId == 'stored');
    expect(routes.current.storedId, 'stored');
    expect(routes.submits, 1);

    await tester.enterText(routes.field, 'Unsent next instruction');
    await routes.close();
    expect(
      await ComposerDraftStore.read(
        connectionId: _connection.id,
        sessionId: local,
      ),
      'Unsent next instruction',
    );

    final reopened = await _DraftRoutes.open(tester, sessionId: 'stored');
    expect(reopened.text, 'Unsent next instruction');
    await reopened.close();
  });

  testWidgets('older mounted route cannot erase a newer NextGen route draft', (
    tester,
  ) async {
    final routes = await _DraftRoutes.open(tester, sessionId: 'stored');
    await tester.enterText(routes.field, 'Submitted prompt');
    await routes.flush();
    await tester.tap(find.byTooltip('Send'));
    await routes.until(() => routes.submits == 1);
    await routes.push('stored');
    await tester.enterText(routes.field, 'Newer route instruction');
    await routes.pop();
    await routes.flush();

    expect(
      await ComposerDraftStore.read(
        connectionId: _connection.id,
        sessionId: 'stored',
      ),
      'Newer route instruction',
    );
    await routes.close();
    expect(routes.submits, 1);
    expect(
      await ComposerDraftStore.read(
        connectionId: _connection.id,
        sessionId: 'stored',
      ),
      'Newer route instruction',
    );
  });
}

/// Returns the physical snapshot captured at reload entry only after the test
/// has allowed a newer mounted composer to claim the shared writer lease.
class _HeldReloadPreferences extends InMemorySharedPreferencesStore {
  _HeldReloadPreferences(super.data) : super.withData();

  bool holdNextReload = false;
  final reloadEntered = Completer<void>();
  final reloadReturned = Completer<void>();
  final _releaseReload = Completer<void>();

  @override
  Future<Map<String, Object>> getAll() async {
    final snapshot = Map<String, Object>.of(await super.getAll());
    if (holdNextReload) {
      holdNextReload = false;
      if (!reloadEntered.isCompleted) reloadEntered.complete();
      await _releaseReload.future;
      if (!reloadReturned.isCompleted) reloadReturned.complete();
    }
    return snapshot;
  }

  void release() {
    if (!_releaseReload.isCompleted) _releaseReload.complete();
  }
}

class _DraftRoutes {
  _DraftRoutes._(this.tester, this.gateway, this.manager);

  final WidgetTester tester;
  final D6Gateway gateway;
  final ConnectionManager manager;
  final List<NgChatController> chats = [];
  late NgChatController current;
  int submits = 0;
  bool _closed = false;

  Finder get field => find.byKey(const ValueKey('ng-composer-field'));
  String get text => tester.widget<TextField>(field).controller!.text;

  static Future<_DraftRoutes> open(
    WidgetTester tester, {
    required String? sessionId,
  }) async {
    late final _DraftRoutes routes;
    final gateway = D6Gateway(
      _connection,
      onCall: (method, params) async {
        if (method == 'session.create') {
          return {
            'session_id': 'runtime',
            'stored_session_id': 'stored',
            'running': false,
          };
        }
        if (method == 'session.resume') {
          return {
            'session_id': 'runtime',
            'stored_session_id': params['session_id'],
            'running': false,
          };
        }
        if (method == 'prompt.submit') {
          routes.submits++;
          return {'status': 'accepted', 'execution_generation': routes.submits};
        }
        return <String, dynamic>{};
      },
    );
    final prefs = await SharedPreferences.getInstance();
    routes = _DraftRoutes._(tester, gateway, ConnectionManager(prefs));
    addTearDown(routes.close);
    final first = routes._newChat(sessionId);
    routes.current = first;
    await tester.pumpWidget(routes._app(routes._view(first)));
    await routes.flush();
    return routes;
  }

  NgChatController _newChat(String? sessionId) {
    final chat = NgChatController(
      gateway,
      sessionId: sessionId,
      title: 'Draft',
    );
    if (sessionId != null) {
      chat.runtimeId = 'runtime';
    }
    chats.add(chat);
    return chat;
  }

  Widget _view(NgChatController chat) => NgScope(
    connManager: manager,
    gateway: gateway,
    connections: [_connection],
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

  Widget _app(Widget home) => MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: nextGenTheme(Brightness.light, NextGenLook.instance),
    builder: (_, child) => NgLocalizationScope(child: child!),
    home: home,
  );

  Future<void> push(String sessionId) async {
    final chat = _newChat(sessionId);
    unawaited(
      Navigator.of(
        tester.element(field),
      ).push<void>(MaterialPageRoute(builder: (_) => _view(chat))),
    );
    current = chat;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await flush();
  }

  Future<void> pop() async {
    final removed = chats.last;
    Navigator.of(tester.element(field)).pop();
    current = chats[chats.length - 2];
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    chats.removeLast();
    removed.dispose();
  }

  Future<void> flush() async {
    await tester.pump(const Duration(milliseconds: 350));
    await pumpD6(tester);
  }

  Future<void> until(bool Function() condition) async {
    for (var i = 0; i < 30 && !condition(); i++) {
      await flush();
    }
    expect(condition(), isTrue);
  }

  Future<void> close({bool disposeGateway = true}) async {
    if (_closed) {
      return;
    }
    _closed = true;
    await tester.pumpWidget(const SizedBox.shrink());
    await flush();
    for (final chat in chats) {
      chat.dispose();
    }
    chats.clear();
    if (disposeGateway) {
      gateway.dispose();
    }
  }
}
