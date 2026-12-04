// Retained owner, immutable alias, received chronology and route safety on NextGen.
// Detailed mapping (including the task-observation parity REDs) is in the shard report.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/widgets/gateway_insight_card.dart';
import 'package:hermes_android/core/widgets/delegated_task_timeline.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_c_chat.dart';
import 'support/ng_migration_d1_chat.dart';
import 'support/ng_migration_d1_browser_flow.dart';

class _Route {
  _Route() {
    gateway = NgD1Gateway(
      DashboardClient(
        host: 'fixture.invalid',
        proxied: true,
        httpClient: MockClient((r) async {
          if (r.url.path.contains('child-')) {
            childReads.add(r.url);
            final wait = childGate;
            childGate = null;
            if (wait != null) return wait.future;
            return http.Response(
              jsonEncode({
                'data': childFinal
                    ? [
                        {
                          'id': 1,
                          'role': 'assistant',
                          'content': 'Recorded child final',
                        },
                      ]
                    : [],
              }),
              200,
            );
          }
          reads.add(r.url);
          final wait = historyGate;
          historyGate = null;
          if (wait != null) return wait.future;
          return http.Response(jsonEncode({'data': history}), 200);
        }),
      ),
    );
    gateway.handlers['session.create'] = (p) async {
      await createGate?.future;
      return {'session_id': 'runtime', 'stored_session_id': 'stored-chat'};
    };
    gateway.handlers['session.resume'] = (_) => {
      'session_id': 'runtime',
      'running': fixture.chat.running,
      'open_requests': [],
    };
    gateway.handlers['prompt.submit'] = (p) async {
      await submitGate?.future;
      if (submitError != null) throw submitError!;
      return {'status': 'started'};
    };
    fixture = NgMigrationCChat.withGateway(gateway, title: 'Owner chat');
  }
  late final NgD1Gateway gateway;
  late final NgMigrationCChat fixture;
  List<Map<String, dynamic>> history = [];
  final reads = <Uri>[], childReads = <Uri>[];
  Completer<http.Response>? historyGate, childGate;
  Completer<void>? createGate, submitGate;
  Object? submitError;
  bool childFinal = false;
  NgChatController get chat => fixture.chat;
  int get submissions => gateway.of('prompt.submit').length;
  void event(String type, Map<String, dynamic> data) => gateway.debugEmit(
    StreamEvent(type: type, data: data, sessionId: 'runtime'),
  );
  Future<void> mount(WidgetTester t, {bool reload = false}) async {
    if (reload) unawaited(chat.open());
    addTearDown(() => t.pumpWidget(const SizedBox.shrink()));
    await fixture.pump(t);
    await ngD1Frames(t);
  }

  Future<void> push(WidgetTester t) async {
    final scope = t.widget<NgChatView>(find.byType(NgChatView));
    // A real pushed route with the same cached controller, as NextGen owns it.
    final manager = ConnectionManager(await SharedPreferences.getInstance());
    final page = ngD1App(NgD1Chat(gateway, scope.chat, reads), manager);
    unawaited(
      t
          .state<NavigatorState>(find.byType(Navigator).first)
          .push<void>(
            MaterialPageRoute(builder: (_) => (page as MaterialApp).home!),
          ),
    );
    await ngD1Frames(t);
  }

  void dispose() {
    fixture.dispose();
    gateway.current.close();
  }
}

Finder get _field => find.byKey(const ValueKey('ng-composer-field'));
String _draft(WidgetTester t) => t.widget<TextField>(_field).controller!.text;
Future<_Route> _mount(WidgetTester t) async {
  final r = _Route();
  addTearDown(r.dispose);
  await r.mount(t);
  return r;
}

Future<void> _send(WidgetTester t, String prompt) async {
  await t.enterText(_field, prompt);
  await t.pump();
  await t.tap(
    find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Send'),
  );
  await ngD1Frames(t);
}

List<String> _labels(_Route r) => [
  for (final item in r.chat.items)
    ...switch (item) {
      NgUserItem() => [item.text],
      NgAssistantItem() => [
        if (item.reasoning.isNotEmpty) 'reasoning',
        for (final tool in item.tools) tool.id,
        if (item.text.isNotEmpty) item.text,
      ],
      _ => <String>[],
    },
];
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': true}));
  for (final (following, width) in [
    (true, 400.0),
    (false, 400.0),
    (true, 1000.0),
    (false, 1000.0),
  ]) {
    testWidgets(
      'owner task aliases and final child history preserve parent following=$following width=$width',
      (t) async {
        await t.binding.setSurfaceSize(Size(width, 800));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final r = await _mount(t);
        await _send(t, 'Delegate');
        r.event('subagent.start', {
          'subagent_id': 'runtime-root',
          'child_session_id': 'child-root',
          'goal': 'Inspect',
        });
        await ngD1Frames(t);
        await t.enterText(_field, 'Keep next draft');
        expect(
          find.byType(GatewaySubagentCard),
          findsOneWidget,
          reason: 'NextGen must expose the emitted child task before observation',
        );
        final card = t.widget<GatewaySubagentCard>(
          find.byType(GatewaySubagentCard),
        );
        r.event('message.delta', {
          'text': List.filled(80, 'Parent stream line.\n\n').join(),
        });
        await ngD1Frames(t);
        final scroll = t
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(NgChatView),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        scroll.jumpTo(
          following ? scroll.maxScrollExtent : scroll.maxScrollExtent / 2,
        );
        await t.pump();
        final offset = scroll.pixels;
        r.event('message.delta', {'text': 'Queued before modal.\n'});
        card.onOpenTask!(card.activities.single);
        await ngD1Frames(t);
        final overlay = t.widget<DelegatedTaskTimeline>(
          find.byType(DelegatedTaskTimeline),
        );
        expect(r.childReads.single.path, contains('child-root'));
        expect(scroll.pixels, offset);
        final gate = Completer<http.Response>();
        r.childGate = gate;
        unawaited(overlay.controller.refresh());
        await t.pump();
        r.event('subagent.text', {
          'subagent_id': 'runtime-root',
          'child_session_id': 'child-tip',
          'text': 'Child progressing',
        });
        r.event('subagent.text', {
          'subagent_id': 'new-runtime-alias',
          'child_session_id': 'child-tip',
          'text': 'Alias progressing',
        });
        r.event('message.delta', {
          'text': List.filled(20, 'More parent text.\n\n').join(),
        });
        await ngD1Frames(t);
        expect(overlay.controller.task.livePreview, 'Alias progressing');
        expect(scroll.pixels, offset);
        expect(overlay.controller.task.childSessionId, 'child-root');
        expect(overlay.controller.task.latestChildSessionId, 'child-tip');
        r.event('subagent.complete', {
          'subagent_id': 'new-runtime-alias',
          'child_session_id': 'child-tip',
          'status': 'failed',
        });
        await ngD1Frames(t);
        expect(find.text('Status: Failed'), findsOneWidget);
        r.childFinal = true;
        gate.complete(http.Response('{"data":[]}', 200));
        await ngD1Frames(t);
        expect(
          overlay.controller.rows.single['content'],
          'Recorded child final',
        );
        expect(scroll.pixels, offset);
        expect(
          t
              .widget<TextField>(find.byType(TextField, skipOffstage: false))
              .controller!
              .text,
          'Keep next draft',
        );
        if (following) {
          await t.tap(find.widgetWithText(TextButton, 'Close'));
        } else {
          await t.binding.handlePopRoute();
        }
        await ngD1Frames(t);
        expect(scroll.pixels, offset);
        expect(_draft(t), 'Keep next draft');
        expect(r.submissions, 1);
        await t.pumpWidget(const SizedBox.shrink());
        r.event('message.complete', {'text': 'Parent final'});
        r.event('turn.end', {'status': 'completed'});
        await ngD1Frames(t);
        expect(r.chat.running, isFalse);
        expect(r.chat.storedId, 'stored-chat');
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  testWidgets(
    'notification-style push keeps both actual NextGen visits mounted without build-time notifications',
    (t) async {
      final r = await _mount(t);
      await _send(t, 'One prompt');
      r.event('message.delta', {'text': 'Active B'});
      await ngD1Frames(t);
      final owner = r.chat;
      final stored = owner.storedId;
      await r.push(t);
      expect(t.takeException(), isNull);
      expect(find.byType(NgChatView, skipOffstage: false), findsNWidgets(2));
      expect(find.text('Active B'), findsOneWidget);
      expect(r.chat, same(owner));
      expect(r.chat.storedId, stored);
      expect(r.chat.running, isTrue);
      r.event('message.delta', {'text': ' continued'});
      await ngD1Frames(t);
      expect(find.text('Active B continued'), findsOneWidget);
      await ngD1Pop(t);
      await ngD1Frames(t);
      expect(find.text('Active B continued'), findsOneWidget);
      expect(r.submissions, 1);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'pop/reopen restores owner deltas and tools, terminal while absent settles',
    (t) async {
      final r = await _mount(t);
      await _send(t, 'One prompt');
      r.event('message.delta', {'text': 'Before pop. '});
      await ngD1Frames(t);
      await t.pumpWidget(const SizedBox.shrink());
      r.event('message.delta', {'text': 'Continued while absent.'});
      r.event('tool.start', {
        'tool': 'read_file',
        'name': 'read_file',
        'tool_id': 'call-1',
      });
      await r.mount(t);
      expect(find.textContaining('Continued while absent.'), findsOneWidget);
      expect(r.submissions, 1);
      expect(r.chat.running, isTrue);
      expect(
        r.chat.items
            .whereType<NgAssistantItem>()
            .expand((i) => i.tools)
            .single
            .id,
        'call-1',
      );
      await t.pumpWidget(const SizedBox.shrink());
      r.event('message.complete', {'text': 'Final while absent'});
      r.event('turn.end', {'status': 'completed'});
      await r.mount(t);
      expect(r.chat.running, isFalse);
      expect(find.text('Final while absent'), findsOneWidget);
      expect(r.submissions, 1);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  for (final reasoning in [true, false]) {
    for (final completesAway in [false, true]) {
      testWidgets(
        'canonical reopen resets ${reasoning ? 'reasoning' : 'tool'} disclosure completesAway=$completesAway',
        (t) async {
          await t.binding.setSurfaceSize(const Size(1000, 1600));
          addTearDown(() => t.binding.setSurfaceSize(null));
          final r = await _mount(t);
          await _send(t, 'One prompt');
          r.event('reasoning.delta', {'text': 'Exposed reasoning'});
          r.event('tool.start', {
            'tool': 'read_file',
            'name': 'read_file',
            'tool_id': 'call-1',
          });
          await ngD1Frames(t);
          Finder header() => find
              .ancestor(
                of: reasoning
                    ? find.byIcon(Icons.psychology_outlined)
                    : find.text('read_file').first,
                matching: find.byType(InkWell),
              )
              .first;
          bool expanded() => find
              .descendant(
                of: header(),
                matching: find.byIcon(Icons.expand_less),
              )
              .evaluate()
              .isNotEmpty;
          expect(expanded(), isFalse);
          await t.tap(header());
          await ngD1Frames(t);
          expect(expanded(), isTrue);
          final keys = r.chat.items.map((i) => i.key).toList();
          await t.pumpWidget(const SizedBox.shrink());
          if (completesAway) {
            r.event('tool.complete', {
              'tool': 'read_file',
              'tool_id': 'call-1',
              'status': 'completed',
            });
            r.event('message.complete', {'text': 'Final'});
          }
          await r.mount(t);
          expect(expanded(), isFalse);
          expect(r.chat.items.map((i) => i.key), keys);
          expect(r.submissions, 1);
        },
        timeout: const Timeout(Duration(seconds: 45)),
      );
    }
  }
  testWidgets(
    'covered canonical visit retains its own tool pin while another closes',
    (t) async {
      final r = await _mount(t);
      await _send(t, 'One prompt');
      r.event('tool.start', {
        'tool': 'read_file',
        'name': 'read_file',
        'tool_id': 'call-1',
      });
      await ngD1Frames(t);
      Finder header() => find
          .ancestor(
            of: find.text('read_file').first,
            matching: find.byType(InkWell),
          )
          .first;
      await t.tap(header());
      await ngD1Frames(t);
      expect(
        find.descendant(of: header(), matching: find.byIcon(Icons.expand_less)),
        findsOneWidget,
      );
      await r.push(t);
      await ngD1Pop(t);
      await ngD1Frames(t);
      expect(
        find.descendant(of: header(), matching: find.byIcon(Icons.expand_less)),
        findsOneWidget,
      );
      expect(r.submissions, 1);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'late latest history reconciles a settled optimistic timeline on route reopen',
    (t) async {
      final r = await _mount(t);
      await _send(t, 'One prompt');
      r.event('message.delta', {'text': 'Wire preview'});
      r.event('tool.start', {
        'tool': 'read_file',
        'name': 'read_file',
        'tool_id': 'optimistic-only',
      });
      r.event('message.complete', {'text': 'Wire final'});
      await ngD1Frames(t);
      final gate = Completer<http.Response>();
      r.historyGate = gate;
      await t.pumpWidget(const SizedBox.shrink());
      await r.mount(t, reload: true);
      gate.complete(
        http.Response(
          '{"data":[{"id":1,"role":"user","content":"One prompt"},{"id":2,"role":"assistant","content":"Canonical final"}]}',
          200,
        ),
      );
      await ngD1Frames(t);
      expect(
        _labels(r),
        [
          'One prompt',
          'Canonical final',
          'One prompt',
          'optimistic-only',
          'Wire final',
        ],
        reason:
            'saved content and independently received output are not falsely identified',
      );
      expect(r.submissions, 1);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'canonical reopen preserves independent completed wire output after delayed persistence',
    (t) async {
      final r = await _mount(t);
      await _send(t, 'One prompt');
      r.event('message.complete', {'text': 'Wire parent preview'});
      await ngD1Frames(t);
      r.history = [
        {'id': 1, 'role': 'user', 'content': 'One prompt'},
        {'id': 2, 'role': 'assistant', 'content': 'Canonical parent final'},
      ];
      await t.pumpWidget(const SizedBox.shrink());
      await r.mount(t, reload: true);
      expect(_labels(r), [
        'One prompt',
        'Canonical parent final',
        'One prompt',
        'Wire parent preview',
      ]);
      expect(r.submissions, 1);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'older-only paging preserves completed wire chronology',
    (t) async {
      final r = await _mount(t);
      r.chat.debugApplyHistory([
        for (var i = 61; i <= 120; i++)
          {
            'id': i,
            'role': i.isOdd ? 'user' : 'assistant',
            'content': 'Recent $i',
          },
      ], pageLimit: ngHistoryPage);
      await _send(t, 'One prompt');
      r.event('message.delta', {'text': 'Received A'});
      r.event('tool.start', {
        'tool': 'read_file',
        'name': 'read_file',
        'tool_id': 'wire-tool',
      });
      r.event('message.complete', {'text': 'Received final'});
      await ngD1Frames(t);
      final before = _labels(r);
      r.history = [
        for (var i = 0; i < ngHistoryPage; i++)
          {
            'id': i + 1,
            'role': i.isEven ? 'user' : 'assistant',
            'content': 'Old $i',
          },
      ];
      final beforeReads = r.reads.length;
      await r.chat.loadOlder();
      expect(r.reads.length, greaterThan(beforeReads));
      expect(
        r.reads.last.queryParameters,
        containsPair('offset', '$ngHistoryPage'),
      );
      await ngD1Frames(t);
      expect(_labels(r).skipWhile((s) => s != 'One prompt'), before);
      expect(r.submissions, 1);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  for (final width in [400.0, 1000.0]) {
    testWidgets(
      'canonical parent hydration preserves open child observation width=$width',
      (t) async {
        await t.binding.setSurfaceSize(Size(width, 800));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final r = await _mount(t);
        await _send(t, 'Delegate');
        r.event('subagent.start', {
          'subagent_id': 'runtime-root',
          'child_session_id': 'child-root',
          'goal': 'Inspect',
        });
        await ngD1Frames(t);
        await t.enterText(_field, 'Keep draft');
        expect(
          find.byType(GatewaySubagentCard),
          findsOneWidget,
          reason: 'NextGen must expose the emitted child task before observation',
        );
        final card = t.widget<GatewaySubagentCard>(
          find.byType(GatewaySubagentCard),
        );
        card.onOpenTask!(card.activities.single);
        await ngD1Frames(t);
        final overlay = t.widget<DelegatedTaskTimeline>(
          find.byType(DelegatedTaskTimeline),
        );
        r.history = [
          {'id': 1, 'role': 'user', 'content': 'Delegate'},
          {'id': 2, 'role': 'assistant', 'content': 'Canonical parent final'},
        ];
        r.event('message.complete', {'text': 'Wire parent preview'});
        await r.chat.reloadTranscript();
        await ngD1Frames(t);
        r.event('subagent.text', {
          'subagent_id': 'new-runtime-alias',
          'child_session_id': 'child-tip',
          'text': 'Alias progressing',
        });
        r.event('subagent.complete', {
          'subagent_id': 'new-runtime-alias',
          'child_session_id': 'child-tip',
          'status': 'failed',
        });
        await ngD1Frames(t);
        expect(overlay.controller.task.childSessionId, 'child-root');
        expect(overlay.controller.task.latestChildSessionId, 'child-tip');
        expect(overlay.controller.task.livePreview, 'Alias progressing');
        expect(find.text('Status: Failed'), findsOneWidget);
        expect(r.chat.running, isFalse);
        await t.tap(find.widgetWithText(TextButton, 'Close'));
        await ngD1Frames(t);
        expect(_draft(t), 'Keep draft');
        expect(
          _labels(r),
          containsAllInOrder(['Canonical parent final', 'Wire parent preview']),
        );
        expect(r.submissions, 1);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  testWidgets(
    'retained owner preserves timeline order across snapshots and route reattachment',
    (t) async {
      final r = await _mount(t);
      await _send(t, 'One prompt');
      r.event('message.delta', {'text': 'Commentary A'});
      r.event('message.interim', {
        'text': 'Commentary A',
        'already_streamed': true,
      });
      r.event('tool.start', {
        'tool': 'read_file',
        'name': 'read_file',
        'tool_id': 't1',
      });
      r.event('message.delta', {'text': 'Commentary B'});
      r.event('reasoning.delta', {'text': 'Exposed reasoning'});
      r.event('tool.start', {
        'tool': 'read_file',
        'name': 'read_file',
        'tool_id': 't2',
      });
      await ngD1Frames(t);
      expect(_labels(r), [
        'One prompt',
        'Commentary A',
        't1',
        'Commentary B',
        'reasoning',
        't2',
      ]);
      await t.pumpWidget(const SizedBox.shrink());
      r.event('tool.complete', {
        'tool': 'read_file',
        'tool_id': 't1',
        'status': 'completed',
      });
      r.event('message.delta', {'text': ' continued'});
      await r.mount(t);
      expect(_labels(r), [
        'One prompt',
        'Commentary A',
        't1',
        'Commentary B',
        'reasoning',
        't2',
        ' continued',
      ]);
      expect(r.submissions, 1);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'duplicate stored-alias route cannot send a second turn',
    (t) async {
      final r = await _mount(t);
      await t.enterText(_field, 'First turn');
      await t.pump();
      final oldSend = t
          .widget<IconButton>(
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == 'Send',
            ),
          )
          .onPressed!;
      oldSend();
      oldSend();
      await ngD1Frames(t);
      await r.push(t);
      await t.enterText(_field, 'Keep this newer draft');
      await t.pump();
      await t.tap(
        find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Send'),
      );
      await ngD1Frames(t);
      expect(r.chat.storedId, 'stored-chat');
      expect(r.submissions, 1);
      r.event('turn.end', {'status': 'completed'});
      await ngD1Frames(t);
      expect(_draft(t), 'Keep this newer draft');
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  for (final newer in <String?>[null, 'A newer draft', '']) {
    testWidgets(
      'pre-wire rejection after pop restores only owned draft: $newer',
      (t) async {
        final r = await _mount(t);
        r.submitGate = Completer<void>();
        r.submitError = StateError('Definite pre-wire rejection');
        await _send(t, 'Unsent after handoff');
        expect(r.submissions, 1);
        if (newer != null) {
          await t.enterText(_field, 'Intervening edit');
          await t.enterText(_field, newer);
        }
        await t.pumpWidget(const SizedBox.shrink());
        r.submitGate!.complete();
        await ngD1Frames(t);
        expect(r.chat.running, isFalse);
        await r.mount(t);
        expect(_draft(t), newer ?? 'Unsent after handoff');
        expect(r.submissions, 1);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
    testWidgets(
      'dispose before handoff cancels admission and preserves draft: $newer',
      (t) async {
        final r = await _mount(t);
        r.createGate = Completer<void>();
        await _send(t, 'Admitted unsent prompt');
        if (newer != null) {
          await t.enterText(_field, 'Intervening edit');
          await t.enterText(_field, newer);
        }
        final draftKey = r.chat.draftKey;
        await t.pumpWidget(const SizedBox.shrink());
        r.createGate!.complete();
        await ngD1Frames(t);
        expect(r.submissions, 0);
        expect(
          await ComposerDraftStore.read(
            connectionId: r.gateway.connection.id,
            profile: r.gateway.profile,
            sessionId: draftKey,
          ),
          (newer ?? 'Admitted unsent prompt').isEmpty
              ? isNull
              : newer ?? 'Admitted unsent prompt',
        );
        await r.mount(t);
        expect(_draft(t), newer ?? 'Admitted unsent prompt');
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
}
