// Dialog-route lifetime must not lend recovery authority to a replacement.
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/composer/failure_recovery.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/widgets/failure_recovery_card.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/error_details_wire.dart';

const _message = 'The retained failure has full diagnostics';
FailureSurface _failure([String code = 'timeout']) => FailureSurface(
  layer: 'provider',
  code: code,
  retryable: true,
  message: _message,
  usageLimit: code == 'usage_window'
      ? const UsageLimitInfo(
          suggestions: [
            ModelSuggestion(
              model: 'test-model',
              provider: 'test-provider',
              label: 'Test model',
            ),
          ],
        )
      : null,
);

class _Host {
  _Host(this.tester, this.aWire, this.bWire, this.manager) {
    a = NgChatController(aWire.gateway, sessionId: 'alpha');
    b = NgChatController(bWire.gateway, sessionId: 'beta');
    current = ValueNotifier(a);
    fail(a);
    fail(b);
  }
  final WidgetTester tester;
  final ErrorDetailsWire aWire, bWire;
  final ConnectionManager manager;
  late final NgChatController a, b;
  late final ValueNotifier<NgChatController?> current;
  int newChats = 0;
  void fail(NgChatController owner, [String code = 'timeout']) {
    owner.error = _message;
    owner.turnFailure = _failure(code);
  }

  Future<void> mount() async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(500, 560);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ValueListenableBuilder<NgChatController?>(
          valueListenable: current,
          builder: (context, chat, _) => chat == null
              ? const SizedBox()
              : NgScope(
                  connManager: manager,
                  gateway: chat.gateway,
                  connections: [aWire.connection, bWire.connection],
                  switchTo: (_) async {},
                  addGateway: () async {},
                  signOut: (_) async {},
                  reload: () async {},
                  signInAgain: () async {},
                  child: NgChatView(
                    key: const ValueKey('same-view'),
                    chat: chat,
                    onNewChat: () => newChats++,
                  ),
                ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(FailureRecoveryCard), findsNothing);
    await tester.tap(find.text(_message));
    await tester.pumpAndSettle();
    expect(find.byType(FailureRecoveryCard), findsOneWidget);
  }

  Future<void> swap(NgChatController? chat) async {
    current.value = chat;
    await tester.pump();
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    a.dispose();
    b.dispose();
    current.dispose();
    await tester.runAsync(() async {
      await aWire.gateway.call('gateway.ping', {});
      await bWire.gateway.call('gateway.ping', {});
    });
    await tester.pump();
  }
}

Future<_Host> _host(
  WidgetTester tester, {
  String code = 'timeout',
  bool untyped = false,
}) async {
  final a = await ErrorDetailsWire.start(tester, 'owner-a');
  final b = await ErrorDetailsWire.start(tester, 'owner-b');
  final host = _Host(
    tester,
    a,
    b,
    ConnectionManager(await SharedPreferences.getInstance()),
  );
  await tester.runAsync(() async {
    await host.a.open();
    await host.b.open();
  });
  host.fail(host.a, code);
  host.fail(host.b, code);
  if (untyped) host.a.turnFailure = null;
  await host.mount();
  return host;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': false}));
  for (final action in ['Dismiss', 'Retry']) {
    for (final transition in [
      'A-B',
      'A-B-A',
      'new-identical-failure',
      'failure-A-B-A',
      'untyped-identical-notified',
      'new-turn',
      'account',
      'dispose',
    ]) {
      errorDetailsTestWidgets('old details $action rejects $transition', (
        tester,
      ) async {
        final h = await _host(
          tester,
          untyped: transition == 'untyped-identical-notified',
        );
        try {
          final state = tester.state(find.byType(NgChatView));
          if (transition == 'A-B' || transition == 'A-B-A') {
            await h.swap(h.b);
            expect(tester.state(find.byType(NgChatView)), same(state));
            if (transition == 'A-B-A') await h.swap(h.a);
          } else if (transition == 'new-identical-failure') {
            h.fail(h.a); // New raw object; identical text is not authority.
          } else if (transition == 'failure-A-B-A') {
            final original = h.a.turnFailure;
            h.fail(h.a);
            h.a.showCommandNotice('a newer failure was observed');
            h.a.turnFailure = original;
          } else if (transition == 'untyped-identical-notified') {
            h.a.error = _message;
            h.a.showCommandNotice('a newer untyped warning was observed');
          } else if (transition == 'new-turn') {
            h.a.turnStartedAt = DateTime.fromMillisecondsSinceEpoch(
              1730000000000,
            );
          } else if (transition == 'account') {
            ConnectionMutationBarrier.begin([h.aWire.connection.id]).release();
          } else {
            await h.swap(null); // Root navigator/dialog survives view disposal.
            expect(find.byType(NgChatView), findsNothing);
          }
          final aFailure = h.a.turnFailure, bFailure = h.b.turnFailure;
          final beforeA = h.aWire.frames.length,
              beforeB = h.bWire.frames.length;
          if (transition != 'dispose') {
            final field = tester.widget<TextField>(
              find.byKey(const ValueKey('ng-composer-field')),
            );
            field.controller!.text = 'replacement draft';
          }
          if (action == 'Dismiss') {
            await tester.tap(find.byTooltip('Dismiss'));
          } else {
            await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
          }
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(h.a.error, _message);
          expect(h.a.turnFailure, same(aFailure));
          expect(h.b.error, _message);
          expect(h.b.turnFailure, same(bFailure));
          expect(
            h.aWire.frames.length,
            beforeA,
            reason: 'no stale A wire action',
          );
          expect(
            h.bWire.frames.length,
            beforeB,
            reason: 'no B physical emission',
          );
          if (transition != 'dispose') {
            expect(
              tester
                  .widget<TextField>(
                    find.byKey(const ValueKey('ng-composer-field')),
                  )
                  .controller!
                  .text,
              'replacement draft',
            );
          }
        } finally {
          await h.close();
        }
      });
    }
  }
  errorDetailsTestWidgets(
    'unchanged details Retry emits exactly one canonical prompt and preserves draft',
    (tester) async {
      final h = await _host(tester);
      try {
        final field = tester.widget<TextField>(
          find.byKey(const ValueKey('ng-composer-field')),
        );
        field.controller!.text = 'newer draft';
        await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
        await detailsUntil(tester, () => h.aWire.prompts.isNotEmpty);
        expect(h.aWire.prompts, hasLength(1));
        final prompt = h.aWire.prompts.single;
        expect(prompt['session_id'], 'runtime-alpha');
        expect(
          prompt['text'],
          AndroidPromptContext.forModel('History owner-a alpha'),
        );
        final rewind = h.aWire.frames.singleWhere(
          (f) => f['method'] == 'session.mutate',
        );
        expect(rewind['params']['payload']['target_message_id'], 1);
        expect(rewind['params']['expected_revision'], 1);
        expect(rewind['params']['expected_generation'], 1);
        expect(prompt.containsKey('truncate_before_row_id'), isFalse);
        expect(h.bWire.prompts, isEmpty);
        expect(field.controller!.text, 'newer draft');
        expect(tester.takeException(), isNull);
      } finally {
        await h.close();
      }
    },
  );
  for (final transition in [
    'A-B',
    'new-identical-failure',
    'dispose',
    'unchanged',
  ]) {
    errorDetailsTestWidgets(
      'held details model switch fences $transition before retry',
      (tester) async {
        final h = await _host(tester, code: 'usage_window');
        h.aWire.holdModel = Completer<void>();
        try {
          // Capture the actual mounted card's production callback so its
          // terminal Future, not a pump or server-entry event, is the barrier.
          // The separate stale-control cases exercise the real confirmation UI.
          final card = tester.widget<FailureRecoveryCard>(
            find.byType(FailureRecoveryCard),
          );
          late Future<void> switching;
          await tester.runAsync(() async {
            switching = card.onSwitchTo!(card.recovery.suggestion!);
          });
          await detailsUntil(tester, () => h.aWire.modelEntered);
          final bHistory = h.bWire.frames
              .where((f) => f['method'] == 'session.history')
              .length;
          if (transition == 'A-B') await h.swap(h.b);
          if (transition == 'new-identical-failure') {
            h.fail(h.a, 'usage_window');
          }
          if (transition == 'dispose') await h.swap(null);
          h.aWire.holdModel!.complete();
          await tester.runAsync(() => switching);
          await tester.pump();
          if (transition == 'unchanged') {
            await detailsUntil(tester, () => h.aWire.prompts.isNotEmpty);
            expect(h.aWire.prompts, hasLength(1));
          } else {
            await tester.runAsync(() async {
              await h.aWire.gateway.call('gateway.ping', {});
              await h.bWire.gateway.call('gateway.ping', {});
            });
            await tester.pump();
            expect(h.aWire.prompts, isEmpty);
          }
          expect(h.bWire.prompts, isEmpty);
          expect(
            h.bWire.frames
                .where((f) => f['method'] == 'session.history')
                .length,
            bHistory,
          );
          expect(h.b.error, _message);
          expect(tester.takeException(), isNull);
        } finally {
          if (!h.aWire.holdModel!.isCompleted) h.aWire.holdModel!.complete();
          await h.close();
        }
      },
    );
  }
  for (final entry in {
    'Compress': 'context_overflow',
    'New chat': 'context_overflow',
    'Edit message': 'content_policy_blocked',
    'Switch model': 'model_not_found',
    'Switch to Test model': 'usage_window',
  }.entries) {
    errorDetailsTestWidgets('old details ${entry.key} rejects rebound owner', (
      tester,
    ) async {
      final h = await _host(tester, code: entry.value);
      try {
        await h.swap(h.b);
        final field = tester.widget<TextField>(
          find.byKey(const ValueKey('ng-composer-field')),
        );
        field.controller!.text = 'B draft';
        await tester.tap(
          find.descendant(
            of: find.byType(FailureRecoveryCard),
            matching: find.text(entry.key),
          ),
        );
        await tester.pump();
        if (entry.key == 'Compress' || entry.key == 'Switch to Test model') {
          await tester.pumpAndSettle();
          await tester.tap(
            find
                .widgetWithText(
                  FilledButton,
                  entry.key == 'Compress' ? 'Compress' : 'Switch model',
                )
                .last,
          );
          await tester.pump();
        }
        await tester.runAsync(() async {
          await h.aWire.gateway.call('gateway.ping', {});
          await h.bWire.gateway.call('gateway.ping', {});
        });
        expect(field.controller!.text, 'B draft');
        expect(h.newChats, 0);
        expect(h.aWire.prompts, isEmpty);
        expect(h.bWire.prompts, isEmpty);
        expect(
          h.aWire.frames.where(
            (f) => ['session.compress', 'config.set'].contains(f['method']),
          ),
          isEmpty,
        );
        expect(
          h.bWire.frames.where(
            (f) => ['session.compress', 'config.set'].contains(f['method']),
          ),
          isEmpty,
        );
        expect(h.b.error, _message);
        expect(find.byType(BottomSheet), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await h.close();
      }
    });
  }
  errorDetailsTestWidgets(
    'retained details Close cannot pop a replacement route',
    (tester) async {
      final h = await _host(tester);
      try {
        final close = tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Close'))
            .onPressed!;
        unawaited(
          showDialog<void>(
            context: tester.element(find.byType(FailureRecoveryCard)),
            builder: (_) =>
                const AlertDialog(content: Text('Replacement route')),
          ),
        );
        await tester.pumpAndSettle();
        close();
        await tester.pumpAndSettle();
        expect(find.text('Replacement route'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await h.close();
      }
    },
  );
  errorDetailsTestWidgets(
    'unchanged details can dismiss and retain readable copy diagnostics',
    (tester) async {
      final h = await _host(tester);
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      try {
        await tester.tap(find.widgetWithText(TextButton, 'Details'));
        await tester.pump();
        expect(find.byType(SelectableText), findsWidgets);
        await tester.ensureVisible(find.text('Copy diagnostics'));
        await tester.tap(find.text('Copy diagnostics'));
        await tester.pump();
        expect(copied.single, contains(_message));
        await tester.ensureVisible(find.byTooltip('Dismiss'));
        await tester.tap(find.byTooltip('Dismiss'));
        await tester.pump();
        expect(h.a.error, isNull);
        expect(h.a.turnFailure, isNull);
        expect(h.b.error, _message);
        expect(tester.takeException(), isNull);
      } finally {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
        await h.close();
      }
    },
  );
}
