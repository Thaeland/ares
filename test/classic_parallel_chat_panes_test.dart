import 'dart:async';
import 'dart:convert';
import 'package:hermes_android/core/services/verbose_mode_preference.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/parallel_chat_pane.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'support/ng_migration_d3_app.dart';
import 'support/ng_migration_a_chat.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/parallel_workspace_fixture.dart';

void main() {
  testWidgets(
    'two native NextGen panes send concurrent turns with distinct session headers',
    (tester) async {
      // Classic deliberately withholds partial prose in quiet mode.
      SharedPreferences.setMockInitialValues({'verbose_mode': true});
      final priorVerbose = verboseModeEnabled.value;
      verboseModeEnabled.value = true;
      addTearDown(() => verboseModeEnabled.value = priorVerbose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 940);
      addTearDown(tester.view.reset);
      final f = ParallelFixture();
      final roster = f.api();
      addTearDown(roster.close);
      final rows = (await roster.getSessionsPage()).sessions;
      final streams = <String, StreamController<List<int>>>{};
      final gateway = NextGenGateway(
        f.connection,
        restHttpClient: MockClient.streaming((req, body) async {
          if (req.method == 'POST' && req.url.path == '/v1/chat/completions') {
            final id = req.headers['X-Hermes-Session-Id']!;
            final payload =
                jsonDecode(utf8.decode(await body.toBytes())) as Map;
            expect(
              payload['messages'].last['content'],
              'Prompt $id${AndroidPromptContext.suffix}',
            );
            final stream = StreamController<List<int>>();
            streams[id] = stream;
            return http.StreamedResponse(
              stream.stream,
              200,
              headers: {'content-type': 'text/event-stream'},
            );
          }
          return http.StreamedResponse(
            Stream.value(utf8.encode('{"data":[]}')),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(gateway.dispose);
      await tester.pumpWidget(
        ngD3App(
          preferences: await SharedPreferences.getInstance(),
          gateway: gateway,
          child: Row(
            children: [
              for (final row in rows)
                Expanded(
                  child: NgParallelChatPane(
                    gateway: gateway,
                    session: row,
                    close: () {},
                  ),
                ),
            ],
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      Finder within(String id, Finder what) => find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is NgParallelChatPane && w.session.id == id,
        ),
        matching: what,
      );
      for (final id in ['alpha', 'beta']) {
        await tester.enterText(
          within(id, find.byKey(const Key('ng-composer-field'))),
          'Prompt $id',
        );
        await tester.pump();
        await tester.tap(within(id, find.byTooltip('Send')));
        await pumpNgMigrationA(tester);
      }
      expect(streams.keys, unorderedEquals(['alpha', 'beta']));
      for (final id in ['beta', 'alpha']) {
        streams[id]!.add(
          utf8.encode(
            'data: {"choices":[{"delta":{"content":"Stream $id"}}]}\n\n',
          ),
        );
      }
      await pumpNgMigrationA(tester);
      await tester.pump(const Duration(milliseconds: 100));
      for (final id in ['alpha', 'beta']) {
        expect(
          within(id, find.text('Stream $id', findRichText: true)),
          findsOneWidget,
        );
        expect(find.text('Stream $id', findRichText: true), findsOneWidget);
        streams[id]!
          ..add(utf8.encode('data: [DONE]\n\n'))
          ..close();
      }
      bool active() => tester
          .widgetList<NgChatView>(find.byType(NgChatView))
          .any((view) => view.chat.running);
      for (var i = 0; active() && i < 12; i++) {
        await tester.pump();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      }
      expect(active(), isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
}
