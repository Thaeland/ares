// The child viewer and the converged parent must retain independent ownership.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/core/widgets/delegated_task_timeline.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d2_wire_transport.dart';
import 'support/ng_migration_d2_chat.dart';
import 'support/live_transcript_wire_peer.dart'
    show liveTranscriptTestWidgets, liveTranscriptFinalizers;
import 'support/fake_voice_composer_adapter.dart';
import 'support/fake_voice_recorder.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

void main() {
  for (final width in [400.0, 1000.0]) {
    // Keep the convergence probe independently runnable if the missing child
    // viewer entrypoint fails first. Both exercise actual NextGen owners.
    for (final openViewer in [false, true]) {
      liveTranscriptTestWidgets(
        'already-open real task viewer survives idle alias convergence and parent hydration ($width) viewer=$openViewer',
        (tester) async {
          SharedPreferences.setMockInitialValues({'verbose_mode': true});
          mockChatImageRecovery();
          final previous = HttpOverrides.current;
          HttpOverrides.global = null;
          addTearDown(() => HttpOverrides.global = previous);
          await tester.binding.setSurfaceSize(Size(width, 1000));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final server = (await tester.runAsync(_ViewerServer.start))!;
          final h = WireChat(tester, server);
          final local = NgChatController(
            h.gateway,
            title: 'Original allocation',
          );
          liveTranscriptFinalizers.add(() async {
            local.dispose();
            await h.close();
            await tester.runAsync(server.close);
          });
          // Real create RPC held while another pane attaches to its stored alias.
          var sent = false;
          final sending = local
              .send('One parent prompt')
              .then((ok) => sent = ok);
          unawaited(sending);
          await widgetUntil(tester, () => server.createEntered.isCompleted);
          server.rows.addAll([
            for (var id = 1; id <= 40; id++)
              {
                'id': id,
                'role': id.isOdd ? 'user' : 'assistant',
                'content':
                    'Parent history $id. ${List.filled(6, 'Retained context.').join(' ')}',
              },
          ]);
          // Opening shares in-flight fake-zone allocation work. Drive both
          // zones instead of awaiting that fake-zone owner inside runAsync.
          var opened = false;
          unawaited(h.chat.open().then((_) => opened = true));
          await widgetUntil(tester, () => opened);
          await tester.pumpWidget(
            await ngMigrationD2App(
              h.gateway,
              NgChatView(
                chat: h.chat,
                voiceComposerAdapter: FakeVoiceComposerAdapter(),
                voiceRecorder: FakeRecorder(),
              ),
            ),
          );
          await wirePump(tester);
          expect(h.chat.runtimeId, 'runtime');
          expect(h.chat.items.whereType<NgUserItem>(), hasLength(20));
          server.event('subagent.progress', {
            'subagent_id': 'agent-root',
            'child_session_id': 'child-root',
            'goal': 'Retain original child goal',
            'model': 'fixture',
            'status': 'running',
          });
          await widgetUntil(tester, () => h.chat.subagents.length == 1);
          await wirePump(tester);
          await tester.enterText(wireComposer(), 'Keep parent draft');
          final scroll = tester
              .widget<ListView>(
                find
                    .descendant(
                      of: find.byType(NgChatView),
                      matching: find.byType(ListView),
                    )
                    .first,
              )
              .controller!;
          scroll.jumpTo(scroll.position.maxScrollExtent / 2);
          await tester.pump();
          final offset = scroll.offset;
          DelegatedTaskTimeline? viewer;
          if (openViewer) {
            await tester.tap(find.byKey(const ValueKey('ng-dock-subagents')));
            await wirePump(tester);
            await tester.tap(find.text('Retain original child goal').last);
            await wirePump(tester);
            expect(
              find.byType(DelegatedTaskTimeline),
              findsOneWidget,
              reason:
                  'NextGen must open the real read-only child transcript, not just show a goal label',
            );
            viewer = tester.widget<DelegatedTaskTimeline>(
              find.byType(DelegatedTaskTimeline),
            );
            final openedViewer = viewer;
            await widgetUntil(tester, () => openedViewer.controller.hasRead);
            expect(server.childReads, greaterThan(0));
            expect(viewer.controller.error, isNull);
            expect(viewer.controller.task.childSessionId, 'child-root');
            expect(
              viewer.controller.rows.single['content'],
              'Recorded child progress',
            );
            expect(
              find.descendant(
                of: find.byType(DelegatedTaskTimeline),
                matching: find.byType(TextField),
              ),
              findsNothing,
            );
          }
          server.releaseCreate();
          await widgetUntil(tester, () => sent);
          expect(local.storedId, h.chat.storedId);
          expect(local.runtimeId, h.chat.runtimeId);
          expect(server.prompts, hasLength(1));
          expect(server.prompts.single['session_id'], 'runtime');
          expect(
            server.prompts.single['text'],
            AndroidPromptContext.forModel('One parent prompt'),
          );
          expect(h.chat.subagents.single.goal, 'Retain original child goal');
          expect(scroll.offset, offset);
          server.event('message.delta', {
            'text': 'Current parent text',
          }, turnId: 'wire-1');
          server.event('reasoning.delta', {
            'text': 'Exposed current reasoning',
          }, turnId: 'wire-1');
          server.event('tool.start', {
            'name': 'read_file',
            'tool_id': 'current-tool',
          }, turnId: 'wire-1');
          await widgetUntil(
            tester,
            () => local.items.whereType<NgAssistantItem>().any(
              (i) => i.tools.isNotEmpty,
            ),
          );
          expect(
            local.items
                .whereType<NgAssistantItem>()
                .singleWhere((i) => i.reasoning.isNotEmpty)
                .reasoning,
            'Exposed current reasoning',
          );
          expect(scroll.offset, offset);
          server.finish('Current parent final');
          await widgetUntil(tester, () => !local.running && !h.chat.running);
          // Repeat genuine physical history reads, rather than injecting rows.
          await tester.runAsync(h.chat.reloadTranscript);
          await tester.runAsync(h.chat.reloadTranscript);
          server.childFinal = true;
          server.event('subagent.progress', {
            'subagent_id': 'new-runtime-alias',
            'child_session_id': 'child-root',
            'status': 'completed',
          });
          await wirePump(tester);
          expect(
            h.chat.subagents,
            hasLength(1),
            reason: 'a new runtime alias must retain the same child anchor',
          );
          expect(h.chat.subagents.single.goal, 'Retain original child goal');
          expect(local.subagents, hasLength(1));
          expect(local.subagents.single.goal, 'Retain original child goal');
          if (viewer != null) {
            final activeViewer = viewer;
            await widgetUntil(
              tester,
              () =>
                  activeViewer.controller.task.isComplete &&
                  activeViewer.controller.rows.any(
                    (r) => r['content'] == 'Recorded child final',
                  ),
            );
            expect(viewer.controller.task.childSessionId, 'child-root');
            expect(viewer.controller.task.goal, 'Retain original child goal');
            expect(viewer.controller.task.succeeded, isTrue);
            expect(
              server.childRequests.every((r) => r.method == 'GET'),
              isTrue,
            );
            expect(
              server.childRequests
                  .where((r) => r.uri.path.endsWith('/messages'))
                  .every(
                    (r) => r.uri.queryParameters['include_compacted'] == 'true',
                  ),
              isTrue,
            );
            await tester.tap(find.widgetWithText(TextButton, 'Close'));
            await wirePump(tester);
            expect(find.byType(DelegatedTaskTimeline), findsNothing);
          }
          expect(scroll.offset, offset);
          expect(
            tester
                .widget<TextField>(
                  find.byKey(
                    const ValueKey('ng-composer-field'),
                    skipOffstage: false,
                  ),
                )
                .controller!
                .text,
            'Keep parent draft',
          );
          expect(wireTexts(h.chat), contains('Current parent final'));
          expect(server.prompts, hasLength(1));
          expect(tester.takeException(), isNull);
        },
        timeout: const Timeout(Duration(seconds: 45)),
      );
    }
  }
}

class _ViewerServer extends BindingServer {
  _ViewerServer(super.server);
  bool childFinal = false;
  int childReads = 0;
  final childRequests = <HttpRequest>[];
  static Future<_ViewerServer> start() async {
    final fixture = _ViewerServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    fixture.server.listen(fixture.handle);
    return fixture;
  }

  @override
  Future<void> handle(HttpRequest request) async {
    if (!request.uri.path.startsWith('/api/sessions/child-root')) {
      return super.handle(request);
    }
    childRequests.add(request);
    request.response.headers.contentType = ContentType.json;
    if (request.uri.path.endsWith('/messages')) {
      childReads++;
      request.response.write(
        jsonEncode({
          'session_id': 'child-root',
          'messages': [
            {
              'id': 1,
              'role': 'assistant',
              'content': childFinal
                  ? 'Recorded child final'
                  : 'Recorded child progress',
            },
          ],
          'pagination': {
            'limit': 50,
            'offset': 0,
            'order': 'latest',
            'returned': 1,
          },
        }),
      );
    } else {
      request.response.write(
        jsonEncode({'id': 'child-root', 'source': 'subagent'}),
      );
    }
    await request.response.close();
  }
}
