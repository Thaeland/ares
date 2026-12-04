import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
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

class _HeldGateway extends NextGenGateway {
  factory _HeldGateway(SavedConnection connection) =>
      _HeldGateway._(connection, WsClient(connection.desktopGatewayUrl!));

  _HeldGateway._(super.connection, this._socket);

  final submit = Completer<Map<String, dynamic>>();
  final WsClient _socket;
  final calls = <({String method, Map<String, dynamic> params})>[];

  @override
  void start() {}

  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);

  @override
  WsClient? get socket => _socket;

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => _socket;

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) {
    calls.add((method: method, params: Map<String, dynamic>.from(params)));
    if (method == 'session.create') {
      return Future.value({
        'session_id': 'runtime',
        'stored_session_id': 'canonical',
        'info': {'model': 'fixture'},
      });
    }
    if (method == 'prompt.submit') return submit.future;
    return Future.value(<String, dynamic>{});
  }

  Iterable<Map<String, dynamic>> paramsFor(String method) =>
      calls.where((call) => call.method == method).map((call) => call.params);

  @override
  void dispose() {
    _socket.close();
    super.dispose();
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  int frames = 24,
}) async {
  for (var i = 0; i < frames && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 10));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  expect(done(), isTrue, reason: 'bounded wait did not observe prompt.submit');
}

void main() {
  for (final nextDraft in ['Newer canonical draft', '']) {
    testWidgets(
      'older mounted NextGen route rejection cannot overwrite newer canonical '
      'draft "$nextDraft"',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final connection = SavedConnection(
          id: 'late-rejection-review',
          label: 'Review',
          host: 'review.invalid',
          port: 9119,
          apiKey: 'fixture',
          desktopGatewayUrl: 'http://review.invalid:9119',
          singleLogin: true,
          signInMethod: 'none',
        );
        final gateway = _HeldGateway(connection);
        final local = NgChatController(gateway, title: 'Review');
        final canonical = NgChatController(
          gateway,
          sessionId: 'canonical',
          title: 'Review',
        );
        final selected = ValueNotifier<int>(0);
        final addCanonical = ValueNotifier<bool>(false);
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          if (!gateway.submit.isCompleted) {
            gateway.submit.complete(<String, dynamic>{});
            await tester.pump();
            await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          }
          local.dispose();
          canonical.dispose();
          gateway.dispose();
          selected.dispose();
          addCanonical.dispose();
        });

        Widget view(NgChatController chat) => NgChatView(
          key: ObjectKey(chat),
          chat: chat,
          voiceComposerAdapter: FakeVoiceComposerAdapter(),
        );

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
              child: ValueListenableBuilder<bool>(
                valueListenable: addCanonical,
                builder: (_, add, _) => ValueListenableBuilder<int>(
                  valueListenable: selected,
                  builder: (_, index, _) => IndexedStack(
                    index: index,
                    children: [view(local), if (add) view(canonical)],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.enterText(
          find.byKey(const ValueKey('ng-composer-field')),
          'Original rejected prompt',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await _pumpUntil(
          tester,
          () => gateway.paramsFor('prompt.submit').isNotEmpty,
        );

        expect(gateway.paramsFor('prompt.submit'), hasLength(1));
        final submitCall = gateway.paramsFor('prompt.submit').single;
        expect(submitCall['session_id'], 'runtime');
        expect(submitCall['text'], 'Original rejected prompt');
        expect(local.storedId, 'canonical');

        addCanonical.value = true;
        selected.value = 1;
        await tester.pump();
        final composer = find.byKey(const ValueKey('ng-composer-field'));
        await tester.enterText(composer, 'Newer canonical draft');
        if (nextDraft.isEmpty) {
          await tester.enterText(composer, '');
        }
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        final before = await ComposerDraftStore.read(
          connectionId: connection.id,
          sessionId: 'canonical',
        );
        expect(before, nextDraft.isEmpty ? isNull : nextDraft);

        gateway.submit.completeError(
          StateError('definite setup rejection before receipt'),
        );
        for (var i = 0; i < 8; i++) {
          await tester.pump();
        }

        final visible = tester.widget<TextField>(composer).controller!.text;
        final durable = await ComposerDraftStore.read(
          connectionId: connection.id,
          sessionId: 'canonical',
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        expect(visible, nextDraft);
        expect(
          durable,
          nextDraft.isEmpty ? isNull : nextDraft,
          reason:
              'the hidden rejected route must not reclaim the canonical '
              'NextGen draft lease from a newer visible route',
        );
        expect(gateway.paramsFor('prompt.submit'), hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
