// Protocol fixture counters, not real inference. Real HTTP/ticket/WS and native UI.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/strict_authority_server.dart';
import 'support/pump_chat_updates.dart';

void main() {
  testWidgets(
    'serialized Python producer reaches native context header over actual WS; replay and account fences',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      mockChatImageRecovery();
      final oldHttp = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = oldHttp);
      await tester.binding.setSurfaceSize(const Size(900, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final payload =
          jsonDecode(
                File(
                  'test/fixtures/generation_speed_producer.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final peer = await tester.runAsync(
        () => StrictAuthorityGateway.start(
          handler: (method, _) =>
              method == 'session.stats' ? <String, dynamic>{} : null,
          http: (request) => (
            200,
            request.uri.path.endsWith('/messages')
                ? {'data': <Object>[]}
                : <String, dynamic>{},
          ),
        ),
      );
      final gateway = NextGenGateway(peer!.connection(id: 'speed-loopback'));
      await tester.runAsync(() async {
        gateway.start();
        await gateway.connected();
      });
      final chat = NgChatController(gateway, sessionId: 'session-speed');
      await tester.runAsync(chat.open);
      expect(chat.error, isNull);
      expect(chat.runtimeId, 'session-speed');
      expect(peer.calls('session.resume'), isNotEmpty);
      expect(peer.refused, isEmpty);
      final manager = ConnectionManager(await SharedPreferences.getInstance());
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: NgScope(
            connManager: manager,
            gateway: gateway,
            connections: [gateway.connection],
            switchTo: (_) async {},
            addGateway: () async {},
            signOut: (_) async {},
            reload: () async {},
            signInAgain: () async {},
            child: NgChatView(chat: chat),
          ),
        ),
      );
      Future<void> deliver(
        Map<String, dynamic> data, {
        String sid = 'session-speed',
      }) async {
        await tester.runAsync(() async {
          peer.emit('session.usage', sessionId: sid, payload: data);
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        await tester.pump();
      }

      await deliver(payload, sid: 'foreign-sibling');
      expect(find.text('Last 30.0 tok/s'), findsNothing);
      await deliver(payload);
      expect(find.text('Last 30.0 tok/s'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('composer-context-breakdown-toggle')),
      );
      await tester.pump();
      expect(find.text('Session avg · 20.0 tok/s'), findsOneWidget);
      expect(
        find.text('openai / fixture-model-a · 10.0 tok/s'),
        findsOneWidget,
      );
      // Duplicate snapshots replace, never add. Older snapshots cannot roll back.
      await deliver(payload);
      expect(find.textContaining('2 measured calls'), findsOneWidget);
      final older = jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;
      (older['usage'] as Map)['generation_speed']['revision'] = 1;
      (older['usage'] as Map)['generation_speed']['latest']['output_tokens'] =
          999;
      await deliver(older);
      expect(find.text('Last 30.0 tok/s'), findsOneWidget);
      final lease = ConnectionMutationBarrier.begin([gateway.connection.id]);
      await tester.pump();
      await deliver(payload);
      expect(find.text('Last 30.0 tok/s'), findsNothing);
      lease.release();
      await deliver(payload);
      expect(find.text('Last 30.0 tok/s'), findsNothing);
      // Only an authoritative post-transaction owner binding re-enables reads.
      gateway.bindRuntime('post-transaction-runtime', 'session-speed');
      await tester.pump();
      await deliver(payload, sid: 'post-transaction-runtime');
      expect(find.text('Last 30.0 tok/s'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      chat.dispose();
      gateway.dispose();
      await tester.runAsync(peer.close);
      await tester.pump();
    },
  );
}
