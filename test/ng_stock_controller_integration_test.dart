import 'dart:async';
import 'dart:io';

import 'package:hermes_android/core/services/normal_gateway_pending_store.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d2_wire_transport.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'product controller submits ordinary text through retained WAL owner',
    () async {
      final server = (await BindingServer.start())..creates = 1;
      final gateway = NextGenGateway(server.connection);
      final chat = NgChatController(gateway, sessionId: 'stored');
      addTearDown(() async {
        chat.dispose();
        gateway.dispose();
        await server.close();
      });
      await chat.open();
      expect(server.resumes, 1, reason: 'NextGen and WAL share one resume');
      expect(await chat.send('ordinary text'), isTrue);
      final owner = gateway.stockOwner().session.findChat('stored');
      expect(owner, isNotNull);
      expect(owner!.snapshot.wireEmitted, isTrue);
      expect(
        await gateway.stockOwner().session.pendingStore.load(
          gateway.stockOwner().session.scope,
        ),
        isNotEmpty,
      );
      expect(server.prompts, hasLength(1));
    },
  );

  test(
    'duplicate product routes cannot bypass shared owner admission',
    () async {
      final server = (await BindingServer.start())..creates = 1;
      final gateway = NextGenGateway(server.connection);
      final first = NgChatController(gateway, sessionId: 'stored');
      final alias = NgChatController(gateway, sessionId: 'stored');
      addTearDown(() async {
        first.dispose();
        alias.dispose();
        gateway.dispose();
        await server.close();
      });
      await first.open();
      await alias.open();
      expect(await first.send('first'), isTrue);
      expect(await alias.send('must not emit'), isFalse);
      expect(server.prompts, hasLength(1));
      expect(alias.running, isTrue);
    },
  );
  test(
    'ordinary text WAL ACK gates emission and route aliases during preparation',
    () async {
      final server = (await BindingServer.start())..creates = 1;
      final pending = _GatedPending();
      final gateway = NextGenGateway(server.connection);
      final adapter = gateway.stockOwner(pendingStore: pending);
      final first = NgChatController(gateway, sessionId: 'stored');
      final alias = NgChatController(gateway, sessionId: 'stored');
      addTearDown(() async {
        if (!pending.release.isCompleted) pending.release.complete();
        first.dispose();
        alias.dispose();
        gateway.dispose();
        await server.close();
      });
      await first.open();
      await alias.open();
      final sending = first.send('WAL first');
      await pending.entered.future;
      expect(server.prompts, isEmpty);
      expect(adapter.session.findChat('stored')!.snapshot.wireEmitted, isFalse);
      expect(await alias.send('forbidden alias'), isFalse);
      pending.release.complete();
      expect(await sending, isTrue);
      expect(server.prompts, hasLength(1));
      expect(adapter.session.findChat('stored')!.snapshot.wireEmitted, isTrue);
    },
  );

  test(
    'route detaches but cold gateway restores ordinary-text uncertainty without resubmit',
    () async {
      final server = (await BindingServer.start())..creates = 1;
      final firstGateway = NextGenGateway(server.connection);
      final first = NgChatController(firstGateway, sessionId: 'stored');
      await first.open();
      expect(await first.send('must not replay'), isTrue);
      final owner = firstGateway.stockOwner().session.findChat('stored')!;
      first.dispose();
      expect(owner.snapshot.hasActiveTurn, isTrue);
      final pending = await firstGateway.stockOwner().session.pendingStore.load(
        firstGateway.stockOwner().session.scope,
      );
      expect(pending, hasLength(1));
      expect(pending.single.phase, 'emitted');
      firstGateway.dispose();
      final secondGateway = NextGenGateway(server.connection);
      final reopened = NgChatController(secondGateway, sessionId: 'stored');
      addTearDown(() async {
        reopened.dispose();
        secondGateway.dispose();
        await server.close();
      });
      await reopened.open();
      expect(await reopened.send('not admitted after restart'), isFalse);
      expect(server.prompts, hasLength(1));
      expect(reopened.running, isTrue);
    },
  );

  test(
    'prepared port retains display/model text, submission ID and params on aliases',
    () async {
      final server = (await BindingServer.start())..creates = 1;
      final gateway = NextGenGateway(server.connection);
      final first = NgChatController(gateway, sessionId: 'stored');
      final alias = NgChatController(gateway, sessionId: 'stored');
      addTearDown(() async {
        first.dispose();
        alias.dispose();
        gateway.dispose();
        await server.close();
      });
      await first.open();
      await alias.open();
      expect(
        await first.send(
          'model-facing directive',
          display: '/skill visible',
          submissionId: 'submission-explicit',
          promptParams: {'surface': 'widget'},
        ),
        isTrue,
      );
      expect(
        server.prompts.single,
        containsPair(
          'text',
          AndroidPromptContext.forModel('model-facing directive'),
        ),
      );
      expect(
        server.prompts.single,
        containsPair('submission_id', 'submission-explicit'),
      );
      expect(server.prompts.single, containsPair('surface', 'widget'));
      final projected = alias.items.whereType<NgUserItem>().single;
      expect(projected.text, '/skill visible');
      expect(projected.sentText, 'model-facing directive');
      expect(projected.submissionId, 'submission-explicit');
      expect(projected.promptParams, {'surface': 'widget'});
    },
  );
  test(
    'product presenter retains exact tool diagnostics from the single core ingress',
    () async {
      final server = (await BindingServer.start())..creates = 1;
      final gateway = NextGenGateway(server.connection);
      final chat = NgChatController(gateway, sessionId: 'stored');
      addTearDown(() async {
        chat.dispose();
        gateway.dispose();
        await server.close();
      });
      await chat.open();
      expect(await chat.send('use tool'), isTrue);
      server.event('message.start', {});
      server.event('tool.start', {
        'tool_id': 'diagnostic-tool',
        'name': 'shell',
        'args_text': '{"command":"safe diagnostic"}',
      });
      server.event('tool.complete', {
        'tool_id': 'diagnostic-tool',
        'name': 'shell',
        'result_text': 'exact output',
        'summary': 'read-only result',
        'duration_s': 1.5,
      });
      for (
        var i = 0;
        i < 100 &&
            !chat.items
                .whereType<NgAssistantItem>()
                .expand((item) => item.tools)
                .any((tool) => tool.output == 'exact output');
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final tool = chat.items
          .whereType<NgAssistantItem>()
          .expand((item) => item.tools)
          .single;
      expect(tool.id, 'diagnostic-tool');
      expect(tool.input, '{"command":"safe diagnostic"}');
      expect(tool.output, 'exact output');
      expect(tool.summary, 'read-only result');
      expect(tool.running, isFalse);
      expect(tool.durationSeconds, 1.5);
      final snapshot = gateway
          .stockOwner()
          .session
          .findChat('stored')!
          .snapshot;
      expect(() => snapshot.toolDiagnostics.clear(), throwsUnsupportedError);
    },
  );

  test(
    'unknown owner outcomes never become recurring NextGen errors',
    () async {
      final server = (await BindingServer.start())
        ..creates = 1
        ..running = true;
      final gateway = NextGenGateway(server.connection);
      final chat = NgChatController(gateway, sessionId: 'stored');
      addTearDown(() async {
        chat.dispose();
        gateway.dispose();
        await server.close();
      });
      await chat.open();
      expect(chat.running, isTrue);
      server.running = false;
      server.event('turn.end', {'status': 'interrupted'});
      for (var i = 0; i < 100 && chat.running; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await pumpEventQueue();
      expect(chat.running, isFalse);
      expect(chat.error, isNull);
    },
  );

  test(
    'BLOCKER: preexisting remote running binding must veto local admission',
    () async {
      final server = (await BindingServer.start())
        ..creates = 1
        ..running = true;
      final gateway = NextGenGateway(server.connection);
      final chat = NgChatController(gateway, sessionId: 'stored');
      addTearDown(() async {
        chat.dispose();
        gateway.dispose();
        await server.close();
      });
      await chat.open();
      // Remote work is busy without manufacturing a local emitted admission.
      expect(chat.running, isTrue);
      expect(await chat.send('must not race a remote turn'), isFalse);
      expect(server.prompts, isEmpty);
    },
  );
}

class _GatedPending extends NormalGatewayPendingStore {
  final entered = Completer<void>();
  final release = Completer<void>();
  @override
  Future<void> put(NormalGatewayPendingMarker marker) async {
    if (marker.phase == 'write_ahead') {
      if (!entered.isCompleted) entered.complete();
      await release.future;
    }
    await super.put(marker);
  }
}
