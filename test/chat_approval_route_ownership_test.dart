import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/gateway_approval.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/remote_files_client.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/widgets/gateway_approval_dialog.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_voice_composer_adapter.dart';
import 'support/ng_migration_c_chat.dart';

const _priorChatKey = Key('prior-chat');
const _targetChatKey = Key('notification-target-chat');
const _targetSessionId = 'approval-target-session';
const _requestId = 'approval-route-fixture:1';

void main() {
  for (final cancelDuringResponse in [false, true]) {
    testWidgets(
      cancelDuringResponse
          ? 'NextGen cancellation during Deny keeps notification-targeted chat'
          : 'NextGen Deny closes only its panel and keeps notification-targeted chat',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1000, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        SharedPreferences.setMockInitialValues({'verbose_mode': false});
        final gateway = NgMigrationCTranscriptGateway(
          RemoteFilesClient(
            dashboard: DashboardClient(host: 'fixture.invalid'),
          ),
        );
        final prior = NgChatController(
          gateway,
          sessionId: 'prior-session',
          title: 'Prior chat',
        )..runtimeId = 'prior-runtime';
        final target = NgChatController(
          gateway,
          sessionId: _targetSessionId,
          title: 'Target chat',
        )..runtimeId = 'target-runtime';
        final manager = ConnectionManager(
          await SharedPreferences.getInstance(),
        );
        final navigatorKey = GlobalKey<NavigatorState>();
        final observer = _RouteObserver();
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          target.dispose();
          prior.dispose();
          gateway.dispose();
          await tester.pump();
        });
        Widget view(NgChatController chat, Key key) => NgChatView(
          key: key,
          chat: chat,
          voiceComposerAdapter: FakeVoiceComposerAdapter(),
        );
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigatorKey,
            navigatorObservers: [observer],
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (_, child) => NgScope(
              connManager: manager,
              gateway: gateway,
              connections: [gateway.connection],
              switchTo: (_) async {},
              addGateway: () async {},
              signOut: (_) async {},
              reload: () async {},
              signInAgain: () async {},
              child: child!,
            ),
            home: view(prior, _priorChatKey),
          ),
        );
        await _pumpFrames(tester);
        final targetRoute = MaterialPageRoute<bool>(
          settings: const RouteSettings(name: '/notification-target-chat'),
          builder: (_) => view(target, _targetChatKey),
        );
        unawaited(navigatorKey.currentState!.push(targetRoute));
        await _pumpFrames(tester, const Duration(milliseconds: 400));
        expect(targetRoute.isCurrent, isTrue);
        expect(find.byKey(_targetChatKey), findsOneWidget);
        expect(find.byKey(_priorChatKey), findsNothing);
        expect(find.byKey(_priorChatKey, skipOffstage: false), findsOneWidget);

        final answers = <Map<String, dynamic>>[];
        final request = GatewayServerRequest.forTesting(
          id: _requestId,
          method: 'approval',
          params: const {
            'session_id': 'target-runtime',
            'command': 'echo fixture',
            'description': 'Approve fixture command?',
            'choices': ['once', 'deny'],
          },
          respond: (answer) {
            answers.add(Map.of(answer));
            // NextGen answers synchronously on the owning request/socket;
            // withdraw inside that callback to reproduce same-frame cleanup.
            if (cancelDuringResponse) gateway.resolveRequest(_requestId);
            return true;
          },
        );
        gateway.debugRequest(request);
        await _pumpFrames(tester, const Duration(milliseconds: 200));
        expect(target.request?.request.id, _requestId);
        expect(
          prior.request,
          isNull,
          reason: 'Only the immutable target runtime owns this request.',
        );
        expect(gateway.openRequests.keys, [_requestId]);
        expect(find.text('Deny'), findsOneWidget);
        final deny = tester.widget<OutlinedButton>(
          find.widgetWithText(OutlinedButton, 'Deny'),
        );
        await tester.tap(find.text('Deny'));
        // Exercise a stale still-mounted callback before another frame. It
        // cannot answer a settled request or pop any Navigator route.
        deny.onPressed!();
        await _pumpFrames(tester, const Duration(milliseconds: 400));
        expect(answers, [
          {'choice': 'deny'},
        ], reason: 'Deny sends exactly once.');
        expect(target.request, isNull);
        expect(prior.request, isNull);
        expect(gateway.openRequests, isEmpty);
        expect(find.text('Deny'), findsNothing);
        expect(targetRoute.isCurrent, isTrue);
        expect(observer.dismissed, isNot(contains(same(targetRoute))));
        expect(find.byKey(_targetChatKey), findsOneWidget);
        expect(find.byKey(_priorChatKey), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('approval response closes its own route below a newer prompt', (
    tester,
  ) async {
    final response = Completer<void>();
    var sends = 0;
    final navigatorKey = GlobalKey<NavigatorState>();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      if (!response.isCompleted) response.complete();
      await tester.pump();
    });
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Text('Underlying chat')),
      ),
    );
    final navigator = navigatorKey.currentState!;
    final approvalRoute = DialogRoute<bool>(
      context: navigator.context,
      builder: (_) => GatewayApprovalDialog(
        request: GatewayApprovalRequest.fromEventData({
          'command': 'echo fixture',
          'choices': ['deny'],
        }),
        onRespond: (_) async {
          sends++;
          await response.future;
        },
      ),
    );
    unawaited(navigator.push(approvalRoute));
    await _pumpFrames(tester, const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const Key('approval-deny')));
    await tester.pump();
    expect(sends, 1);

    final newerRoute = DialogRoute<bool>(
      context: navigator.context,
      builder: (_) => const AlertDialog(title: Text('Newer prompt')),
    );
    unawaited(navigator.push(newerRoute));
    await _pumpFrames(tester, const Duration(milliseconds: 200));
    expect(newerRoute.isCurrent, isTrue);

    response.complete();
    await _pumpFrames(tester, const Duration(milliseconds: 400));
    expect(
      newerRoute.isCurrent,
      isTrue,
      reason: 'The older approval response must not pop a newer prompt.',
    );
    expect(approvalRoute.isActive, isFalse);
    expect(find.text('Newer prompt'), findsOneWidget);
    expect(sends, 1);
    expect(tester.takeException(), isNull);
  });
}

// Explicit frames exercise inline request removal and shared modal cleanup.
// Avoid pumpAndSettle while the intentionally held response shows a spinner.
Future<void> _pumpFrames(
  WidgetTester tester, [
  Duration step = const Duration(milliseconds: 20),
]) async {
  for (var i = 0; i < 3; i++) {
    tester.binding.scheduleFrame();
    await tester.pump(step);
  }
}

class _RouteObserver extends NavigatorObserver {
  final pushed = <Route<dynamic>>[];
  final dismissed = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    dismissed.add(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    dismissed.add(route);
  }
}
