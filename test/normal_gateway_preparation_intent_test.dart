import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/services/normal_gateway_application_session.dart';
import 'package:hermes_android/core/services/normal_gateway_pending_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Restoration extends NormalGatewayPendingStore {
  final loaded = Completer<void>();
  @override
  Future<List<NormalGatewayPendingMarker>> load(String scope) async {
    await loaded.future;
    return super.load(scope);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  var sequence = 0;
  NormalGatewayApplicationSession session(_Restoration store) =>
      NormalGatewayApplicationSession(
        connection: SavedConnection(
          id: 'intent-${sequence++}',
          label: 'intent',
          host: 'localhost',
          port: 1,
          apiKey: '',
        ),
        scope: 'intent',
        pendingStore: store,
        submit:
            ({
              required sessionId,
              required text,
              required onEvent,
              required onSent,
            }) async {
              fail('Preparation intent must never submit.');
            },
        resume: ({required localSessionId, required storedSessionId}) async =>
            const ResumedGatewaySession(runtimeSessionId: 'restored'),
        history: (_) async => [],
      );

  test(
    'readiness intent is synchronous exclusive but is not a turn or WAL',
    () async {
      final store = _Restoration();
      final app = session(store);
      addTearDown(app.close);
      final chat = app.chatFor('draft', title: 'draft');
      final first = chat.reserveWhenReady(mayReserve: () => true);
      expect(chat.hasPendingPreparation, true);
      expect(chat.snapshot.hasActiveTurn, false);
      expect(chat.turnId, isNull);
      expect(chat.reserve(), isNull);
      expect(await chat.reserveWhenReady(mayReserve: () => true), isNull);
      store.loaded.complete();
      final token = await first;
      expect(token, isNotNull);
      expect(chat.snapshot.hasActiveTurn, true);
      chat.cancelPreparation(Object());
      expect(chat.hasPendingPreparation, true);
      chat.cancelPreparation(token!);
      expect(chat.hasPendingPreparation, false);
      final retry = await chat.reserveWhenReady(mayReserve: () => true);
      expect(retry, isNotNull);
      expect(identical(token, retry), false);
      chat.cancelPreparation(token);
      expect(chat.hasPendingPreparation, true);
      chat.cancelPreparation(retry!);
    },
  );

  for (final phase in ['write_ahead', 'emitted']) {
    test('restored uncertain $phase beats pending initial gesture', () async {
      final store = _Restoration();
      final app = session(store);
      addTearDown(app.close);
      final chat = app.chatFor('draft', title: 'draft');
      final first = chat.reserveWhenReady(mayReserve: () => true);
      expect(chat.hasPendingPreparation, true);
      final marker = NormalGatewayPendingMarker(
        scope: 'intent',
        localSessionId: 'draft',
        storedSessionId: 'stored',
        turnId: 'uncertain',
        rowFloor: null,
        phase: phase,
        createdAt: 1,
        updatedAt: 1,
      );
      await NormalGatewayPendingStore().put(marker);
      store.loaded.complete();
      expect(await first, isNull);
      expect(chat.turnId, 'uncertain');
      expect(chat.snapshot.hasActiveTurn, true);
      expect(chat.reserve(), isNull);
      expect(await chat.reserveWhenReady(mayReserve: () => true), isNull);
      // Restored WAL is conservatively possibly-emitted in both phases.
      expect(chat.wireEmitted, true);
      expect(
        (await NormalGatewayPendingStore().load('intent')).single.toJson(),
        marker.toJson(),
      );
    });
  }

  for (final revoke in [
    'route',
    'account',
    'close',
    'binding',
    'alias',
    'binding-aba',
  ]) {
    test(
      '$revoke replacement while restoring cannot borrow captured intent',
      () async {
        final store = _Restoration();
        final app = session(store);
        addTearDown(app.close);
        final chat = app.chatFor('draft', title: 'draft');
        if (revoke == 'binding-aba') chat.bindStoredSession('stored-a');
        var current = true;
        final first = chat.reserveWhenReady(mayReserve: () => current);
        expect(chat.hasPendingPreparation, true);
        switch (revoke) {
          case 'route':
            current = false;
          case 'account':
            ConnectionMutationBarrier.begin([app.connection.id]).release();
          case 'close':
            await app.close();
          case 'binding':
            chat.bindStoredSession('stored');
          case 'binding-aba':
            chat.bindStoredSession('stored-b');
            chat.bindStoredSession('stored-a');
          case 'alias':
            final canonical = app.chatFor(
              'stored',
              storedSessionId: 'stored',
              title: 'canonical',
            );
            chat.bindStoredSession('stored');
            expect(canonical.storedSessionId, 'stored');
        }
        store.loaded.complete();
        expect(await first, isNull);
        expect(chat.hasPendingPreparation, false);
        expect(chat.wireEmitted, false);
        if (revoke == 'route') {
          current = true;
          final retry = await chat.reserveWhenReady(mayReserve: () => current);
          expect(retry, isNotNull);
          chat.cancelPreparation(retry!);
        }
      },
    );
  }

  test(
    'unchanged canonical alias during readiness retains initial intent',
    () async {
      final store = _Restoration();
      final app = session(store);
      addTearDown(app.close);
      final chat = app.chatFor(
        'draft',
        storedSessionId: 'stored',
        title: 'draft',
      );
      final first = chat.reserveWhenReady(mayReserve: () => true);
      final alias = app.chatFor(
        'stored',
        storedSessionId: 'stored',
        title: 'canonical',
      );
      expect(identical(alias, chat), true);
      expect(alias.hasPendingPreparation, true);
      expect(await alias.reserveWhenReady(mayReserve: () => true), isNull);
      store.loaded.complete();
      final token = await first;
      expect(token, isNotNull);
      alias.cancelPreparation(token!);
      expect(chat.hasPendingPreparation, false);
    },
  );

  test(
    'failed restoration releases intent without granting reservation',
    () async {
      final store = _Restoration();
      final app = session(store);
      addTearDown(app.close);
      final chat = app.chatFor('draft', title: 'draft');
      final first = chat.reserveWhenReady(mayReserve: () => true);
      final rejected = expectLater(first, throwsStateError);
      store.loaded.completeError(StateError('unreadable receipt store'));
      await rejected;
      expect(chat.hasPendingPreparation, false);
      expect(chat.reserve(), isNull);
      expect(chat.turnId, isNull);
    },
  );
}
