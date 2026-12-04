// /resume in a Classic chat opened by /new (or by the failure card's New
// chat, which opens the same fresh draft): the draft gets its host's open
// path, so /resume shows the picker, not a notice, and the pick opens the
// host's way in the draft's place (the draft's route leaves first).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/ng_migration_d5_rpc.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/core/services/hermes_deeplink.dart';
import 'support/ng_migration_c_chat.dart';
import 'support/ng_migration_d5_root.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/pump_chat_updates.dart';

const _composerKey = Key('ng-composer-field');

MockClient _api({void Function(http.Request)? onRequest}) =>
    MockClient((request) async {
      onRequest?.call(request);
      final path = request.url.path;
      Object body = {'data': const <Object>[]};
      if (path == '/api/sessions') {
        body = {
          'data': [
            for (final id in ['first', 'other'])
              {
                'id': id,
                'title': 'Chat $id',
                'source': 'desktop',
                'started_at': 1700000000,
                'message_count': 1,
              },
          ],
          'has_more': false,
        };
      }
      return http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _command(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(_composerKey).last, text);
  await tester.pump();
  await tester.tap(find.byTooltip('Send').last);
  await _settle(tester);
}

SavedConnection _connection() => SavedConnection(
  id: 'resume-fresh',
  label: 'resume-fresh',
  host: 'resume.fixture',
  port: 8642,
  apiKey: 'fixture-key',
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mockChatImageRecovery();
    HermesDeepLinkService.shared.resetForTesting();
  });
  tearDown(() => HermesDeepLinkService.shared.resetForTesting());

  testWidgets('/resume in a fresh NextGen chat opens the pick through the '
      'actual root without retaining the draft', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final writes = <String>[];
    final gateway = NgD5RestGateway(
      _connection(),
      client: _api(
        onRequest: (request) {
          if (request.method != 'GET') writes.add(request.url.path);
        },
      ),
    );
    HermesDeepLinkService.shared.handleRawLink('hermes://session/first');
    await mountNgD5Root(tester, gateway);
    await _settle(tester);
    final original = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
    expect(original.storedId, 'first');
    await _command(tester, '/new');
    final draft = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
    expect(draft.isNew, isTrue);
    expect(draft, isNot(same(original)));
    await _command(tester, '/resume');
    expect(find.text('Resume a chat'), findsOneWidget);
    expect(
      find.textContaining('Open the session list to choose a chat'),
      findsNothing,
    );
    await tester.tap(find.text('Chat other').last);
    await _settle(tester);
    final selected = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
    expect(selected.storedId, 'other');
    expect(selected, isNot(same(draft)));
    expect(
      find.byType(NgChatView),
      findsOneWidget,
      reason: 'root replaces the draft rather than stacking another chat',
    );
    expect(writes, isEmpty, reason: 'new/resume never dispatch a prompt');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a standalone NextGen host with no open path cannot invent one', (
    tester,
  ) async {
    final fixture = NgMigrationCChat(
      connection: _connection(),
      sessionId: 'first',
      restClient: _api(),
    );
    addTearDown(fixture.dispose);
    await fixture.chat.open();
    await fixture.pump(tester);
    await _command(tester, '/new');
    expect(
      tester.widget<NgChatView>(find.byType(NgChatView)).onNewChat,
      isNull,
    );
    expect(fixture.chat.storedId, 'first');
    await _command(tester, '/resume');
    expect(
      tester.widget<NgChatView>(find.byType(NgChatView)).onOpenSessionId,
      isNull,
    );
    expect(fixture.chat.storedId, 'first');
    expect(find.text('Resume a chat'), findsNothing);
    expect(
      fixture.chat.items,
      isEmpty,
      reason: 'commands are not sent as prose',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
