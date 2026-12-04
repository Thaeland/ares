// UNRECONCILED POLICY (second adaptation layer; original case IDs retained).
// Raw: p2a-unreconciled-_flkt2h9/raw/base.tar::test/normal_gateway_unknown_floor_lifecycle_test.dart
// Base 4a53e32 blob 883a7ca67cf2a1fac29f291086b79ecc79acad43; SHA256 dbb855e7206154c03e5748b1981f4eb26cb7c71f1b9b829f9623e64f60b1c688.
// See docs/unreconciled-output/ORACLE_MIGRATION.md; unchanged safety remains binding.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_voice_composer_adapter.dart';
import 'support/fake_voice_recorder.dart';
import 'package:hermes_android/core/utils/chat_display_items.dart';

import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/core/services/normal_gateway_pending_store.dart';
import 'package:hermes_android/core/services/verbose_mode_preference.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'support/ng_migration_d3_app.dart';
import 'support/ng_migration_d3_floor_wire.dart';
import 'support/unreconciled_policy.dart';

void main() {
  for (final mode in [
    'create',
    'create-missing-fields',
    'create-nonempty-history',
    'create-malformed-count',
    'create-malformed-messages',
    'resume-held-history',
    'resume-unavailable-history',
  ]) {
    testWidgets(
      'real $mode retains write-ahead receipt and both received/canonical provenance through route recreation',
      (tester) async {
        SharedPreferences.setMockInitialValues({'verbose_mode': true});
        final prior = verboseModeEnabled.value;
        verboseModeEnabled.value = true;
        addTearDown(() => verboseModeEnabled.value = prior);
        final previous = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previous);
        tester.view.physicalSize = const Size(1000, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final wire = NgD3FloorGateway(mode);
        await tester.runAsync(wire.start);
        final connection = wire.connection.copyWith(
          singleLogin: true,
          signInMethod: 'none',
          desktopGatewayUrl: wire.connection.baseUrl,
        );
        final gateway = NextGenGateway(connection);
        gateway.start();
        final chat = NgChatController(
          gateway,
          sessionId: wire.existing ? 'stored-first' : null,
          workingDirectory: '/fixture-project',
        );
        var disposed = false;
        void dispose() {
          if (disposed) return;
          disposed = true;
          chat.dispose();
          gateway.dispose();
        }

        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          dispose();
          await tester.runAsync(wire.close);
          await tester.pump(const Duration(seconds: 21));
        });
        final prefs = await SharedPreferences.getInstance();
        List<Map<String, dynamic>>? markersAtWire;
        wire.onSubmit = () async {
          final raw = prefs.getString(NormalGatewayPendingStore.preferenceKey);
          markersAtWire = raw == null
              ? []
              : (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
        };
        Widget view() => ngD3App(
          preferences: prefs,
          gateway: gateway,
          child: NgChatView(
            chat: chat,
            voiceComposerAdapter: FakeVoiceComposerAdapter(),
            voiceRecorder: FakeRecorder(),
          ),
        );
        unawaited(chat.open());
        await tester.pumpWidget(view());
        await ngD3Until(tester, () => gateway.socket?.isConnected ?? false);
        await tester.enterText(
          find.byKey(const ValueKey('ng-composer-field')),
          'First prompt',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await ngD3Until(tester, () => markersAtWire != null);
        expect(chat.storedId, 'stored-first');
        // Read the retained production WAL at the physical send boundary. A
        // missing receipt is not relabelled as an empty-history proof.
        expect(
          markersAtWire,
          hasLength(1),
          reason:
              'NextGen must preserve durable write-ahead admission before the real socket submit.',
        );
        expect(
          markersAtWire!.single['row_floor'],
          wire.provesEmpty ? 0 : isNull,
        );
        if (mode == 'resume-held-history') {
          expect(wire.initialHistory.isCompleted, isFalse);
        }
        wire.event('turn.start', {});
        wire.event('message.delta', {'text': 'First answer'});
        await ngD3Until(
          tester,
          () => chat.items.whereType<NgAssistantItem>().any(
            (i) => i.text == 'First answer',
          ),
        );
        wire.persisted = true;
        wire.event('message.complete', {'text': 'First answer'});
        wire.event('turn.end', {'status': 'completed'});
        if (!wire.initialHistory.isCompleted) {
          wire.initialHistory.complete();
        }
        await ngD3Until(tester, () => !chat.running);
        await tester.runAsync(chat.reloadTranscript);
        await tester.pump();
        void exactlyOnce() {
          for (final source in [
            ChatDisplaySource.canonical,
            ChatDisplaySource.received,
          ]) {
            expect(
              inChatSource(
                find.text('First prompt', findRichText: true),
                source,
              ),
              findsOneWidget,
            );
            expect(
              inChatSource(
                find.text('First answer', findRichText: true),
                source,
              ),
              findsOneWidget,
            );
          }
        }

        exactlyOnce();
        expect(chat.items.whereType<NgUserItem>().map((u) => u.text), [
          'First prompt',
        ]);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(view());
        await tester.pumpAndSettle();
        exactlyOnce();
        final creates = wire.requests
            .where((r) => r['method'] == 'session.create')
            .toList();
        expect(creates, hasLength(wire.existing ? 0 : 1));
        if (!wire.existing) {
          expect(creates.single['params'], {
            'source': 'desktop',
            'cwd': '/fixture-project',
          });
        }
        final submits = wire.requests
            .where((r) => r['method'] == 'prompt.submit')
            .toList();
        expect(submits, hasLength(1));
        expect(submits.single['params']['session_id'], 'runtime-first');
        expect(
          submits.single['params']['text'],
          'First prompt${AndroidPromptContext.suffix}',
        );
        expect(submits.single['params']['submission_id'], isA<String>());
        final pending = prefs.getString(
          NormalGatewayPendingStore.preferenceKey,
        );
        expect(pending == null ? [] : jsonDecode(pending), isEmpty);
        await tester.pumpWidget(const SizedBox());
        dispose();
        await tester.runAsync(wire.close);
        await tester.pump(const Duration(seconds: 21));
      },
    );
  }
}
