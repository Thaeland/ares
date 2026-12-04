// The bubble's "Regenerate response" in a Classic chat whose transport
// cannot truncate: REST, and a stock owner with no Desktop client. Main
// (a7b2bd83) offered it on every assistant reply and asked again; 8819dc5c
// took the action away wherever the truncating regenerate does not run.
// It is offered there again (message sheet and quick action) and sends the
// reply's prompt as exactly one new turn. A newer draft stays in the
// composer. The failure card's Retry is not this action: on these
// transports it still sends nothing (probe C1,
// composer_review_regression_classic_test.dart).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/ng_migration_a_chat.dart';
import 'support/ng_migration_b_chat.dart';
import 'support/ng_migration_d5_rpc.dart';
import 'support/ng_migration_d5_pump.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/pump_chat_updates.dart';

const _composerKey = Key('ng-composer-field');
const _question = 'Earlier question';
const _reply = 'Earlier answer';
const _draft = 'my newer unsent draft';

SavedConnection _conn(String id) => SavedConnection(
  id: id,
  label: id,
  host: 'regenerate.fixture',
  port: 8642,
  apiKey: 'fixture-key',
);

String _composer(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(_composerKey)).controller!.text;

/// The saved chat: one prompt and its reply. A regenerate that reaches the
/// REST transport is recorded in [posts] and answered with a short stream.
class _Rest {
  final posts = <http.Request>[];
  final rows = <Map<String, dynamic>>[
    {'id': 1, 'role': 'user', 'content': _question},
    {'id': 2, 'role': 'assistant', 'content': _reply, 'finish_reason': 'stop'},
  ];

  Future<http.Response> respond(http.Request request) async {
    if (request.method == 'POST') {
      posts.add(request);
      if (request.url.path != '/v1/chat/completions') {
        return http.Response('{}', 404);
      }
      rows.addAll([
        {'id': 3, 'role': 'user', 'content': _question},
        {
          'id': 4,
          'role': 'assistant',
          'content': 'Second answer',
          'finish_reason': 'stop',
        },
      ]);
      String frame(Map<String, dynamic> choice) =>
          'data: ${jsonEncode({
            'choices': [choice],
          })}\n\n';
      return http.Response(
        '${frame({
          'delta': {'content': 'Second answer'},
        })}'
        '${frame({'delta': <String, dynamic>{}, 'finish_reason': 'stop'})}'
        'data: [DONE]\n\n',
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    if (request.url.path.endsWith('/messages')) {
      return http.Response(
        jsonEncode({'data': rows}),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.Response('{}', 404);
  }
}

Future<void> _askAgain(WidgetTester tester) async {
  // NextGen exposes the saved reply action as Retry, not a Classic sheet.
  // Both presentations must retain the same non-truncating ask-again action.
  final action = find.byTooltip('Retry').last;
  await tester.ensureVisible(action);
  await tester.pump();
  expect(action.hitTestable(), findsOneWidget);
  await tester.tap(action);
  await pumpNgD5(tester);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mockChatImageRecovery();
  });

  for (final rpc in [false, true]) {
    testWidgets(
      'NextGen ${rpc ? "stock RPC without truncation" : "REST"}: '
      'saved-reply ask-again appends exactly one turn and keeps the newer draft',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final rest = _Rest();
        final submitted = <String>[];
        if (rpc) {
          final connection = SavedConnection(
            id: 'regenerate-owner',
            label: 'Stock',
            host: 'fixture.invalid',
            port: 9119,
            apiKey: 'fixture-key',
            singleLogin: true,
            signInMethod: 'none',
            dashboardProxied: true,
            desktopGatewayUrl: 'http://fixture.invalid:9119',
          );
          final gateway = NgD5RpcGateway(
            connection,
            dashboard: DashboardClient.fromConnection(
              connection,
              httpClient: MockClient(rest.respond),
            ),
            respond: (method, params) async {
              if (method == 'prompt.submit') {
                submitted.add(params['text'] as String);
              }
              // This old gateway does not supply durable truncation targets.
              return {};
            },
          );
          final fixture = await NgMigrationBChat.create(
            gateway: gateway,
            sessionId: 'regenerate-stored',
            history: rest.rows,
          );
          await fixture.pump(tester);
        } else {
          await NgMigrationAChat.mount(
            tester,
            connection: _conn('regenerate-rest'),
            client: MockClient(rest.respond),
            sessionId: 'regenerate-stored',
          );
        }
        expect(find.text(_reply), findsOneWidget);
        await tester.enterText(find.byKey(_composerKey), _draft);
        await tester.pump();
        await _askAgain(tester);
        expect(
          _composer(tester),
          _draft,
          reason: 'newer draft is never the replay',
        );
        if (rpc) {
          expect(rest.posts, isEmpty, reason: 'not a second REST write');
          expect(submitted, hasLength(1));
          expect(submitted.single, startsWith(_question));
          expect(submitted.single, isNot(contains(_draft)));
        } else {
          expect(rest.posts, hasLength(1), reason: 'exactly one appended turn');
          expect(rest.posts.single.url.path, '/v1/chat/completions');
          final sent =
              (jsonDecode(rest.posts.single.body) as Map)['messages'] as List;
          expect(sent, hasLength(3));
          expect(sent[0], {'role': 'user', 'content': _question});
          expect(sent[1], {'role': 'assistant', 'content': _reply});
          expect((sent[2] as Map)['role'], 'user');
          expect((sent[2] as Map)['content'], startsWith(_question));
          expect((sent[2] as Map)['content'], isNot(contains(_draft)));
        }
        expect(
          find.textContaining('Retry cannot replace a turn'),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
