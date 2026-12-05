// Stock success requires its received completion and a fresh saved response;
// an idle snapshot alone is not evidence that an interrupted turn succeeded.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d2_wire_transport.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

void main() {
  testWidgets(
    'successful stock completion followed by resumed idle shows no unknown-outcome warning',
    (tester) async {
      SharedPreferences.setMockInitialValues({'verbose_mode': true});
      mockChatImageRecovery();
      final old = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = old);
      await tester.binding.setSurfaceSize(const Size(1000, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final wire = (await tester.runAsync(BindingServer.start))!
        ..idleStatus = 'idle';
      final h = WireChat(tester, wire, sessionId: null);
      Future<void> closeFixture() async {
        await h.close();
        await tester.runAsync(wire.close);
      }

      addTearDown(closeFixture);
      try {
        await h.mount();
        await tester.enterText(wireComposer(), 'First prompt');
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await widgetUntil(tester, () => wire.createEntered.isCompleted);
        expect(
          wire.prompts,
          isEmpty,
          reason: 'no submit before durable create binding',
        );
        wire.releaseCreate();
        await widgetUntil(tester, () => wire.prompts.length == 1);
        expect(h.chat.storedId, 'stored');
        expect(h.chat.runtimeId, 'runtime');
        expect(
          wire.prompts.single['text'],
          AndroidPromptContext.forModel('First prompt'),
        );
        expect(wire.prompts.single['session_id'], 'runtime');
        wire.finish('Final answer');
        await widgetUntil(tester, () => !h.chat.running);
        await wirePump(tester);
        // Core settled history refresh publishes canonical rows alongside the
        // uncorrelated received copy without text-equality receipt adoption.
        final assistants = h.chat.items
            .whereType<NgAssistantItem>()
            .where((i) => i.text.isNotEmpty)
            .toList();
        final receipt = assistants.where((i) => i.receivedUnconfirmed).single;
        expect(receipt.text, 'Final answer');
        expect(receipt.open, isFalse);
        expect(
          assistants.where((i) => !i.receivedUnconfirmed).map((i) => i.text),
          ['Final answer'],
        );
        expect(
          wireTexts(h.chat).where((t) => t == 'First prompt'),
          hasLength(2),
        );
        h.chat.resync();
        await widgetUntil(tester, () => wire.resumes > 0);
        await wirePump(tester);
        expect(h.chat.running, isFalse);
        expect(h.chat.lastTurnFailed, isFalse);
        expect(h.chat.lastTurnInterrupted, isFalse);
        expect(h.chat.error, isNull);
        expect(
          find.text(
            'The gateway is idle. The previous turn’s outcome could not be confirmed.',
          ),
          findsNothing,
        );
        // Content alone is not a receipt-to-row correlation. Keep independent
        // canonical and received copies until the gateway supplies identity proof.
        expect(
          wireTexts(h.chat).where((t) => t == 'Final answer'),
          hasLength(2),
        );
        expect(
          wireTexts(h.chat).where((t) => t == 'First prompt'),
          hasLength(2),
        );
        expect(find.byTooltip('Stop response'), findsNothing);
        expect(h.chat.queued, isEmpty);
        expect(
          h.chat.items.whereType<NgUserItem>().where((i) => i.pending),
          isEmpty,
        );
        expect(wire.creates, 1);
        expect(wire.prompts, hasLength(1));
        expect(tester.takeException(), isNull);
      } finally {
        await closeFixture();
      }
    },
  );
}
