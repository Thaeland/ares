import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/attachment_draft.dart';
import 'package:hermes_android/core/services/android_share_intent_service.dart';
import 'package:hermes_android/core/services/attachment_draft_service.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d6_chat.dart';
import 'support/strict_authority_server.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
  });

  testWidgets(
    'NextGen refused submit retains the exact prompt and attachments for one explicit retry',
    (tester) async {
      final drafts = [
        _attachedDraft('first', '@file:first-ref'),
        _attachedDraft('second', '@file:second-ref'),
        _attachedDraft('third', '@file:third-ref'),
      ];
      var refuse = true;
      final gateway = D6Gateway(
        _connection,
        onCall: (method, params) async {
          if (method == 'prompt.submit' && refuse) {
            throw JsonRpcError(
              'prompt.submit',
              'Desktop gateway connection closed',
            );
          }
          return {'status': 'accepted', 'execution_generation': 1};
        },
      );
      final fixture = await D6ChatFixture.mount(tester, gateway: gateway);

      final sent = await fixture.chat.send(
        'Retry this prompt',
        attachments: drafts,
      );
      await pumpD6(tester);

      expect(sent, isFalse);
      final item = fixture.chat.items.whereType<NgUserItem>().single;
      expect(item.text, 'Retry this prompt');
      expect(item.failure, contains('Desktop gateway connection closed'));
      expect(item.attachments, drafts);
      expect(item.attachments.map((draft) => draft.name), [
        'first.txt',
        'second.txt',
        'third.txt',
      ]);
      expect(item.attachments.map((draft) => draft.refText), [
        '@file:first-ref',
        '@file:second-ref',
        '@file:third-ref',
      ]);
      expect(
        item.attachments.map((draft) => draft.status),
        everyElement(AttachmentDraftStatus.attached),
      );
      expect(find.text('first.txt'), findsOneWidget);
      expect(find.text('second.txt'), findsOneWidget);
      expect(find.text('third.txt'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('first.txt')).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.text('second.txt')).dy),
      );
      expect(
        tester.getTopLeft(find.text('second.txt')).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.text('third.txt')).dy),
      );
      expect(
        gateway.calls.where((call) => call.$1 == 'prompt.submit'),
        hasLength(1),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(
        gateway.calls.where((call) => call.$1 == 'prompt.submit'),
        hasLength(1),
        reason: 'a refused submit waits for an explicit user retry',
      );

      // Retain NextGen's separate failed-row Retry contract. Editable composer
      // restoration is exercised independently below, rather than assumed
      // equivalent to displaying the failed row.
      refuse = false;
      await tester.tap(find.text('Retry').hitTestable());
      for (var i = 0; i < 20; i++) {
        await pumpD6(tester);
        if (gateway.calls.where((call) => call.$1 == 'prompt.submit').length ==
            2) {
          break;
        }
      }
      final submits = gateway.calls
          .where((call) => call.$1 == 'prompt.submit')
          .map((call) => call.$2)
          .toList();
      expect(submits, hasLength(2));
      expect(
        submits[0]['text'],
        '@file:first-ref\n@file:second-ref\n@file:third-ref\n\n'
        'Retry this prompt',
      );
      expect(submits[1]['text'], submits[0]['text']);
      expect(submits[1]['submission_id'], submits[0]['submission_id']);
      expect(fixture.chat.items.whereType<NgUserItem>().single.failure, isNull);

      await tester.pump(const Duration(seconds: 10));
      expect(
        gateway.calls.where((call) => call.$1 == 'prompt.submit'),
        hasLength(2),
      );
    },
  );

  testWidgets(
    'a refused composer send retains an editable prompt and all prepared drafts',
    (tester) async {
      var refuse = true;
      final gateway = D6Gateway(
        _connection,
        onCall: (method, params) async {
          if (method == 'prompt.submit' && refuse) {
            throw JsonRpcError('prompt.submit', 'Pre-wire submit refused');
          }
          return {'status': 'accepted', 'execution_generation': 1};
        },
      );
      await D6ChatFixture.mount(
        tester,
        gateway: gateway,
        attachmentService: _PreparedDrafts(),
        initialSharedPayload: const AndroidSharePayload(
          files: [
            AndroidSharedFile(
              path: '/native/first.txt',
              name: 'first.txt',
              mediaType: 'text/plain',
              byteLength: 4,
            ),
            AndroidSharedFile(
              path: '/native/second.txt',
              name: 'second.txt',
              mediaType: 'text/plain',
              byteLength: 4,
            ),
            AndroidSharedFile(
              path: '/native/third.txt',
              name: 'third.txt',
              mediaType: 'text/plain',
              byteLength: 4,
            ),
          ],
        ),
      );
      final composer = find.byKey(const ValueKey('ng-composer-field'));
      expect(find.widgetWithText(InputChip, 'first.txt'), findsOneWidget);
      expect(find.widgetWithText(InputChip, 'second.txt'), findsOneWidget);
      expect(find.widgetWithText(InputChip, 'third.txt'), findsOneWidget);
      await tester.enterText(composer, 'Editable after refusal');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await pumpD6(tester);
      expect(
        gateway.calls.where((call) => call.$1 == 'prompt.submit'),
        hasLength(1),
      );
      expect(
        tester.widget<TextField>(composer).controller!.text,
        'Editable after refusal',
      );
      final chips = tester.widgetList<InputChip>(find.byType(InputChip));
      expect(chips.map((chip) => (chip.label as Text).data), [
        'first.txt',
        'second.txt',
        'third.txt',
      ]);
      await tester.pump(const Duration(seconds: 2));
      expect(
        gateway.calls.where((call) => call.$1 == 'prompt.submit'),
        hasLength(1),
        reason: 'refusal must not auto-retry',
      );
      await tester.enterText(composer, 'Edited explicit resend');
      await tester.pump();
      refuse = false;
      await tester.tap(find.byTooltip('Send'));
      await pumpD6(tester);
      final sends = gateway.calls
          .where((call) => call.$1 == 'prompt.submit')
          .toList();
      expect(sends, hasLength(2));
      expect(
        sends.last.$2['text'],
        '@file:first-ref\n@file:second-ref\n@file:third-ref\n\nEdited explicit resend',
      );
      expect(tester.widget<TextField>(composer).controller!.text, isEmpty);
      expect(find.byType(InputChip), findsNothing);
    },
  );

  testWidgets('post-accept socket loss leaves the NextGen prompt cleared', (
    tester,
  ) async {
    final gateway = D6Gateway(
      _connection,
      onCall: (method, params) async => {
        'status': 'accepted',
        'execution_generation': 2,
      },
    );
    await D6ChatFixture.mount(tester, gateway: gateway);
    final composer = find.byKey(const ValueKey('ng-composer-field'));

    await tester.enterText(composer, 'Accepted once');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await pumpD6(tester);
    gateway.event(
      'turn.error',
      const {'message': 'Desktop gateway connection closed'},
      sessionId: 'runtime-stored-chat',
      turnId: 'accepted-turn',
    );
    await pumpD6(tester);

    expect(tester.widget<TextField>(composer).controller!.text, isEmpty);
    expect(find.text('Accepted once'), findsOneWidget);
    expect(
      await ComposerDraftStore.read(
        connectionId: _connection.id,
        sessionId: 'stored-chat',
      ),
      isNull,
    );
    expect(
      gateway.calls.where((call) => call.$1 == 'prompt.submit'),
      hasLength(1),
    );
  });
  testWidgets(
    'physical WebSocket loss after admission does not restore or replay the composer',
    (tester) async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      final server = (await tester.runAsync(
        () => StrictAuthorityGateway.start(
          http: (request) => request.uri.path.endsWith('/messages')
              ? (200, {'data': <Object>[]})
              : null,
        ),
      ))!;
      final connection = server.connection(id: 'physical-accepted-owner');
      final gateway = NextGenGateway(connection);
      D6ChatFixture? fixture;
      var serverClosed = false;
      try {
        await tester.runAsync(() async {
          gateway.start();
          await gateway.connected();
        });
        fixture = await D6ChatFixture.mount(
          tester,
          gateway: gateway,
          runtimeId: null,
        );
        await tester.runAsync(fixture.chat.open);
        await pumpD6(tester);
        final composer = find.byKey(const ValueKey('ng-composer-field'));
        await tester.enterText(composer, 'Physically accepted once');
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        for (var i = 0; i < 100 && server.calls('prompt.submit').isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(server.calls('prompt.submit'), hasLength(1));
        expect(
          server.calls('prompt.submit').single['text'],
          'Physically accepted once',
        );
        expect(
          fixture.chat.items.whereType<NgUserItem>().single.failure,
          isNull,
        );
        expect(tester.widget<TextField>(composer).controller!.text, isEmpty);
        // This closes the actual TCP/WebSocket peer, without a turn.error frame.
        await tester.runAsync(server.close);
        serverClosed = true;
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(gateway.state.phase, isNot(NgConnectionPhase.connected));
        expect(tester.widget<TextField>(composer).controller!.text, isEmpty);
        expect(find.text('Physically accepted once'), findsOneWidget);
        expect(
          await ComposerDraftStore.read(
            connectionId: connection.id,
            sessionId: 'stored-chat',
          ),
          isNull,
        );
        expect(
          server.calls('prompt.submit'),
          hasLength(1),
          reason: 'uncertain physical loss cannot automatically replay',
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          if (fixture != null) {
            fixture.dispose();
          } else {
            gateway.dispose();
          }
          if (!serverClosed) await server.close();
        });
        await tester.pump();
      }
    },
  );
}

final _connection = SavedConnection(
  id: 'failure-fixture',
  label: 'Failure fixture',
  host: 'failure.fixture',
  port: 8642,
  apiKey: 'synthetic-key',
  desktopGatewayUrl: 'http://failure.fixture:8642',
  singleLogin: true,
  signInMethod: 'none',
);

class _PreparedDrafts extends AttachmentDraftService {
  @override
  Future<AttachmentDraft> prepareGenericFile({
    required String sourcePath,
    required String displayName,
    String mediaType = 'application/octet-stream',
    required Iterable<AttachmentDraft> existingDrafts,
    int maxFileBytes = maxGenericAttachmentBytes,
    int maxTotalBytes = maxRemoteAttachmentDraftBytes,
  }) async {
    final id = displayName.replaceAll('.txt', '');
    return _attachedDraft(id, '@file:$id-ref');
  }
}

AttachmentDraft _attachedDraft(String id, String refText) => AttachmentDraft(
  id: id,
  cachedPath: 'C:/synthetic/$id.txt',
  name: '$id.txt',
  byteLength: 4,
  mediaType: 'text/plain',
  kind: AttachmentDraftKind.genericFile,
  status: AttachmentDraftStatus.attached,
  refText: refText,
);
