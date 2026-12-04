import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/background_work_prefs.dart';
import 'package:hermes_android/core/services/notification_approval_authority.dart';
import 'package:hermes_android/core/services/notification_prefs.dart';
import 'package:hermes_android/core/services/turn_notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';

import 'support/ng_migration_d1_mutation_root.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? previous;
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'verbose_mode': true,
      BackgroundWorkPrefsStore.storageKey: true,
    });
    backgroundWorkEnabled.value = true;
    notificationPrefs.value = NotificationPrefs.defaults;
    pendingNotificationApprovals.value = const [];
    previous = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDown(() {
    HttpOverrides.global = previous;
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    'real NextGen root queues two native actions and acknowledges exact wire answers once',
    (tester) async {
      final f = NgD1MutationObserverRootFixture();
      await f.initialize(tester);
      await NgD1MutationObserverRootFixture.until(
        tester,
        () => f.server.sockets.isNotEmpty,
      );
      final replies = <Map>[];
      f.server.observeClientFrame = (_, frame) {
        if (frame['method'] == null &&
            (frame['id'] == 'queue-a' || frame['id'] == 'queue-b')) {
          replies.add(frame);
        }
      };
      void tap(String id, String session) => notificationResponseHandler!(
        NotificationResponse(
          actionId: 'approve',
          payload: jsonEncode({
            'connectionId': f.connection.id,
            'sessionId': session,
            'requestId': id,
            ...NotificationApprovalAuthority.origin(f.connection),
          }),
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
        ),
      );
      void request(String id, String session) => f.server.sockets.last.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': id,
          'method': 'approval',
          'params': {'session_id': session, 'command': 'echo fixture'},
        }),
      );
      try {
        tap('queue-a', 'stored');
        tap('queue-b', 'sibling');
        tap('queue-a', 'stored');
        expect(pendingNotificationApprovals.value.map((a) => a.requestId), [
          'queue-a',
          'queue-b',
        ]);
        final a = pendingNotificationApprovals.value.first;
        final b = pendingNotificationApprovals.value.last;
        await NgD1MutationObserverRootFixture.drain(tester);
        expect(pendingNotificationApprovals.value, [a, b]);
        expect(replies, isEmpty);
        // A reused request id in the wrong chat must remain unanswered.
        request('queue-b', 'wrong');
        await NgD1MutationObserverRootFixture.until(
          tester,
          () =>
              tester
                  .widget<NgChatView>(find.byType(NgChatView))
                  .chat
                  .gateway
                  .openRequests['queue-b']
                  ?.sessionId ==
              'wrong',
        );
        await NgD1MutationObserverRootFixture.drain(tester);
        expect(replies, isEmpty);
        expect(pendingNotificationApprovals.value, [a, b]);
        request('queue-b', 'sibling');
        await NgD1MutationObserverRootFixture.until(
          tester,
          () => replies.length == 1,
        );
        expect(replies.single['id'], 'queue-b');
        expect(replies.single['result'], {'choice': 'once'});
        expect(pendingNotificationApprovals.value.single, same(a));
        request('queue-a', 'stored');
        await NgD1MutationObserverRootFixture.until(
          tester,
          () => replies.length == 2,
        );
        expect(replies.last['id'], 'queue-a');
        expect(pendingNotificationApprovals.value, isEmpty);
        tap('queue-a', 'stored');
        await NgD1MutationObserverRootFixture.drain(tester);
        expect(pendingNotificationApprovals.value, isEmpty);
        expect(replies, hasLength(2));
        expect(tester.takeException(), isNull);
      } finally {
        await f.close(tester);
      }
    },
  );
}
