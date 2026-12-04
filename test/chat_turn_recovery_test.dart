// Recovery-v2, stock fallback, binding, draft and attachment contracts on NextGen.
// The companion capability is validated by the production contract decoder;
// there is deliberately no fake turn-session/controller between it and NextGen.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hermes_android/core/models/attachment_draft.dart';
import 'package:hermes_android/core/composer/composer_drag.dart';
import 'package:hermes_android/core/widgets/composer_drop_surface.dart';
import 'package:hermes_android/core/models/gateway_turn_contract.dart';
import 'package:hermes_android/core/services/attachment_draft_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d1_chat.dart';
import 'support/ng_migration_d1_recovery.dart';
import 'support/ng_migration_d1_browser_flow.dart';

const _clientTurnId = '123e4567-e89b-42d3-a456-426614174000';

class _Drafts extends AttachmentDraftService {
  _Drafts() : super(cacheDirectoryProvider: () async => Directory.systemTemp);
  @override
  Future<String> readDataUrl(AttachmentDraft draft) async =>
      'data:${draft.mediaType};base64,AA==';
  @override
  Future<void> removeAll(Iterable<AttachmentDraft> drafts) async {}
  @override
  Future<void> removeCachedFile(AttachmentDraft draft) async {}
}

class _Gateway extends NgD1Gateway {
  _Gateway(super.dashboard);
  final changes = StreamController<void>.broadcast();
  Object? connectionError;
  @override
  Stream<void> get reconnected => changes.stream;
  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (connectionError != null) throw connectionError!;
    return current;
  }

  @override
  void dispose() {
    unawaited(changes.close());
    current.close();
    super.dispose();
  }
}

class _Probe {
  _Probe({bool companion = true, bool draft = true, String? cwd}) {
    gateway = _Gateway(
      DashboardClient(
        host: 'fixture.invalid',
        proxied: true,
        httpClient: MockClient((r) async {
          if (r.url.path.endsWith('/messages')) {
            reads.add(r.url);
            final gate = historyGate;
            historyGate = null;
            if (gate != null) return gate.future;
            return http.Response(jsonEncode({'data': history}), 200);
          }
          return http.Response('{}', 200);
        }),
      ),
    );
    gateway.readyFrame = companion
        ? ngD1RecoveryReady(attachments: true)
        : {
            'params': {'type': 'gateway.ready', 'payload': {}},
          };
    if (companion) {
      expect(
        GatewayTurnRecoveryCapability.fromGatewayReadyFrame(
          gateway.readyFrame!,
        ).supported,
        isTrue,
      );
    }
    gateway.handlers['session.resume'] = (_) => {
      'session_id': 'runtime',
      'stored_session_id': 'stored-session',
      'running': running,
      'open_requests': [],
    };
    gateway.handlers['session.create'] = (p) => {
      'session_id': 'runtime',
      'stored_session_id': 'stored-session',
      'info': {'cwd': p['cwd']},
    };
    gateway.handlers['session.open'] = (p) async {
      await recoveryGate?.future;
      if (recoveryError != null) throw recoveryError!;
      return {
        'runtime_session_id': 'runtime',
        'stored_session_id': 'stored-session',
        'mobile_session_id': p['mobile_session_id'],
        'binding_version': 1,
        'turn_recovery': true,
        'automatic_resubmit': false,
        'capabilities':
            ((gateway.readyFrame!['params'] as Map)['payload']
                as Map)['capabilities'],
      };
    };
    gateway.handlers['turn.reconcile'] = (p) async {
      await recoveryGate?.future;
      if (recoveryError != null) throw recoveryError!;
      return {
        'mode': 'snapshot',
        'earliest_seq': 1,
        'last_seq': 4,
        'next_after_seq': 4,
        'has_more': false,
        'automatic_resubmit': false,
        'snapshot': {
          'turn_id': 'server-turn',
          'client_turn_id': _clientTurnId,
          'status': running ? 'accepted' : 'completed',
          'last_seq': 4,
          'assistant': {
            'message_id': 'server-assistant-message',
            'text': 'Recovered exactly once',
            'complete': !running,
          },
          'attachment_manifest_digest':
              'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
          'final_message_ref': 8,
        },
      };
    };
    gateway.handlers['prompt.submit'] = (p) async {
      await submitGate?.future;
      if (submitError != null) throw submitError!;
      running = true;
      return {
        'client_turn_id': p['client_turn_id'],
        'turn_id': 'server-turn',
        'status': 'accepted',
        'last_seq': 0,
        'created': true,
      };
    };
    gateway.handlers['file.attach'] = (p) async {
      await uploadGate?.future;
      if (uploadError != null) throw uploadError!;
      return {'attached': true, 'ref_text': '@file:${p['name']}'};
    };
    gateway.handlers['image.attach_bytes'] = (p) => {
      'attached': true,
      'path': '/image/photo.png',
      'mime': 'image/png',
      'ref_text': '@file:photo.png',
    };
    gateway.handlers['projects.tree'] = (_) async =>
        await tree?.call() ?? {'projects': []};
    chat = NgChatController(
      gateway,
      sessionId: draft ? null : 'stored-session',
      title: 'Recovery chat',
      workingDirectory: cwd,
      attachmentService: _Drafts(),
    );
    h = NgD1Chat(gateway, chat, reads);
  }
  late final _Gateway gateway;
  late final NgChatController chat;
  late final NgD1Chat h;
  final reads = <Uri>[];
  List<Map<String, dynamic>> history = [];
  Completer<http.Response>? historyGate;
  Completer<void>? recoveryGate, submitGate, uploadGate;
  Object? recoveryError, submitError, uploadError;
  bool running = false;
  Future<Map<String, dynamic>> Function()? tree;
  Future<void> mount(WidgetTester t, {bool open = true}) async {
    addTearDown(() => t.pumpWidget(const SizedBox.shrink()));
    await t.pumpWidget(
      ngD1App(h, ConnectionManager(await SharedPreferences.getInstance())),
    );
    if (open) unawaited(chat.open());
    await ngD1Frames(t);
  }

  void done(String text) {
    running = false;
    gateway.debugEmit(
      StreamEvent(
        type: 'message.complete',
        sessionId: chat.runtimeId,
        data: {
          'text': text,
          'turn_id': 'server-turn',
          'client_turn_id': _clientTurnId,
        },
      ),
    );
  }

  void reconnect() => gateway.changes.add(null);
  void dispose() {
    chat.dispose();
    gateway.dispose();
  }
}

Finder get _field => find.byKey(const ValueKey('ng-composer-field'));
String _draft(WidgetTester t) => t.widget<TextField>(_field).controller!.text;
Future<void> _send(WidgetTester t, String text) async {
  await t.enterText(_field, text);
  await t.pump();
  await t.tap(
    find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Send'),
  );
  await ngD1Frames(t);
}

Future<_Probe> _mount(
  WidgetTester t, {
  bool companion = true,
  bool draft = true,
  String? cwd,
}) async {
  final p = _Probe(companion: companion, draft: draft, cwd: cwd);
  addTearDown(p.dispose);
  await p.mount(t);
  return p;
}

Future<AttachmentDraft> _file(WidgetTester tester, {bool image = false}) async {
  final root = Directory.systemTemp.createTempSync('ng-recovery');
  addTearDown(() => root.deleteSync(recursive: true));
  final file = File('${root.path}/${image ? 'photo.png' : 'notes.txt'}');
  file.writeAsBytesSync(
    image
        ? base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aRZkAAAAASUVORK5CYII=',
          )
        : [65],
  );
  return AttachmentDraft(
    id: image ? 'image' : 'file',
    cachedPath: file.path,
    name: image ? 'photo.png' : 'notes.txt',
    byteLength: file.lengthSync(),
    mediaType: image ? 'image/png' : 'text/plain',
    kind: image ? AttachmentDraftKind.image : AttachmentDraftKind.genericFile,
    sourceImageFormat: image ? AttachmentImageFormat.png : null,
    sanitized: image,
  );
}

Future<void> _intake(WidgetTester t, AttachmentDraft draft) async {
  t
      .widget<ComposerDropSurface>(find.byType(ComposerDropSurface))
      .onDrop(
        ComposerDrag(
          path: draft.cachedPath,
          directory: false,
          onGateway: false,
        ),
      );
  for (var i = 0; i < 40; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await t.pump();
  }
  expect(find.text(draft.name), findsOneWidget);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    FlutterSecureStorage.setMockInitialValues({});
  });
  for (final (name, draft, companion, cwd, method) in [
    ('stored session', false, true, null, 'session.resume'),
    ('local draft', true, true, null, 'session.open'),
    ('Project draft', true, true, '/srv/projects/work', 'session.create'),
    ('stock local draft', true, false, null, 'session.create'),
  ]) {
    testWidgets(
      'recovery v2 transport authority for $name',
      (t) async {
        final p = await _mount(t, draft: draft, companion: companion, cwd: cwd);
        await _send(t, 'Raw user prompt');
        expect(p.gateway.of(method), isNotEmpty);
        if (cwd != null) expect(p.gateway.of(method).single.params['cwd'], cwd);
        if (!draft || cwd != null) {
          expect(p.gateway.of('session.open'), isEmpty);
        }
        expect(
          p.gateway.of('prompt.submit').single.params['text'],
          'Raw user prompt',
        );
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  testWidgets(
    'stored binding wins over local draft when resolving Project header',
    (t) async {
      final p = _Probe();
      addTearDown(p.dispose);
      p.tree = () async => {
        'projects': [
          {
            'id': 'project-1',
            'label': 'Hermes Android',
            'sessionIds': ['stored-session'],
          },
          {
            'id': '__no_project__',
            'label': 'Home',
            'isNoProject': true,
            'sessionIds': [p.chat.draftKey],
          },
        ],
      };
      await p.mount(t);
      await _send(t, 'Persist this draft');
      expect(p.chat.storedId, 'stored-session');
      expect(find.text('Hermes Android'), findsOneWidget);
      expect(find.text('Home'), findsNothing);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  for (final kind in ['binding', 'dispose', 'fallback', 'retry', 'stale']) {
    testWidgets(
      'NextGen Project binding metadata $kind',
      (t) async {
        final p = _Probe(companion: kind != 'fallback');
        addTearDown(p.dispose);
        var loads = 0;
        final stale = Completer<Map<String, dynamic>>();
        addTearDown(() {
          if (!stale.isCompleted) stale.complete({'projects': []});
        });
        p.tree = () async {
          loads++;
          if (kind == 'retry' && loads == 1) {
            throw StateError('offline at startup');
          }
          if (kind == 'stale' && loads == 1) return stale.future;
          return {
            'projects': [
              {
                'id': 'project-1',
                'label': kind == 'retry'
                    ? 'Reconnected Project'
                    : 'Hermes Android',
                'sessionIds': ['stored-session'],
              },
            ],
          };
        };
        await p.mount(t);
        final initial = loads;
        if (kind == 'dispose') {
          await t.pumpWidget(const SizedBox.shrink());
          p.reconnect();
          await ngD1Frames(t);
          expect(loads, initial);
          return;
        }
        await _send(t, 'Persist this draft');
        p.reconnect();
        await ngD1Frames(t);
        if (kind == 'stale') {
          stale.complete({
            'projects': [
              {
                'id': 'stale',
                'label': 'Stale Project',
                'sessionIds': ['stored-session'],
              },
            ],
          });
          await ngD1Frames(t);
          expect(find.text('Stale Project'), findsNothing);
        }
        expect(loads, greaterThanOrEqualTo(kind == 'retry' ? 2 : 1));
        expect(
          find.text(kind == 'retry' ? 'Reconnected Project' : 'Hermes Android'),
          findsOneWidget,
        );
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  testWidgets(
    'reconnect reconciles and materializes one authoritative response',
    (t) async {
      final p = await _mount(t);
      await _send(t, 'Durable task');
      p.running = false;
      p.reconnect();
      await ngD1Frames(t);
      expect(p.gateway.of('turn.reconcile'), hasLength(1));
      expect(p.gateway.of('prompt.submit'), hasLength(1));
      expect(find.text('Recovered exactly once'), findsOneWidget);
      expect(find.byType(NgChatView), findsOneWidget);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'screen remount reuses recovery owner without duplicating snapshot',
    (t) async {
      final p = await _mount(t);
      await _send(t, 'Durable task');
      await t.pumpWidget(const SizedBox.shrink());
      p.running = false;
      p.reconnect();
      await ngD1Frames(t);
      await p.mount(t);
      expect(p.gateway.of('turn.reconcile'), isNotEmpty);
      expect(p.gateway.of('prompt.submit'), hasLength(1));
      expect(find.text('Recovered exactly once'), findsOneWidget);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'new v2 submit sends raw text exactly once',
    (t) async {
      final p = await _mount(t);
      await _send(t, 'Raw user prompt');
      final call = p.gateway.of('prompt.submit').single;
      expect(call.params['text'], 'Raw user prompt');
      expect(call.params['text'], isNot(contains('@file:')));
      expect(call.params['client_turn_id'], isNotNull);
      p.done('Done');
      await ngD1Frames(t);
      expect(find.text('Done'), findsOneWidget);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'v2 terminal refreshes history skipped during submit',
    (t) async {
      final p = await _mount(t, draft: false);
      final gate = Completer<http.Response>();
      p.historyGate = gate;
      final read = p.chat.reloadTranscript();
      await ngD1Frames(t);
      await _send(t, 'Durable turn');
      gate.complete(
        http.Response(
          '{"data":[{"role":"assistant","content":"Stale transcript row"}]}',
          200,
        ),
      );
      await read;
      p.history = [
        {'id': 1, 'role': 'assistant', 'content': 'Existing transcript row'},
        {'id': 2, 'role': 'user', 'content': 'Durable turn'},
        {'id': 3, 'role': 'assistant', 'content': 'Done'},
      ];
      final count = p.reads.length;
      p.done('Done');
      await ngD1Frames(t);
      expect(p.reads.length, greaterThan(count));
      expect(
        p.reads.last.queryParameters,
        containsPair('limit', '$ngHistoryPage'),
      );
      expect(
        find.text('Stale transcript row', skipOffstage: false),
        findsNothing,
      );
      expect(
        find.text('Existing transcript row', skipOffstage: false),
        findsOneWidget,
      );
      expect(find.text('Durable turn', skipOffstage: false), findsOneWidget);
      expect(find.text('Done', skipOffstage: false), findsOneWidget);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'recovery-v2 never arms legacy reattach polling',
    (t) async {
      final p = await _mount(t);
      await _send(t, 'Durable turn');
      final reads = p.reads.length;
      p.reconnect();
      await ngD1Frames(t);
      p.done('Done');
      await ngD1Frames(t);
      expect(p.gateway.of('turn.reconcile'), isNotEmpty);
      expect(p.gateway.of('session.resume'), isEmpty);
      expect(find.textContaining('will reattach automatically'), findsNothing);
      expect(p.reads.length, lessThanOrEqualTo(reads + 1));
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'recovery blocks send but leaves draft editing available',
    (t) async {
      final p = _Probe()..recoveryGate = Completer<void>();
      addTearDown(p.dispose);
      addTearDown(() {
        if (!p.recoveryGate!.isCompleted) p.recoveryGate!.complete();
      });
      await p.mount(t);
      await t.enterText(_field, 'Draft during recovery');
      await t.pump();
      expect(t.widget<TextField>(_field).enabled, isNot(false));
      expect(
        t
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == 'Send',
              ),
            )
            .onPressed,
        isNull,
      );
      expect(p.gateway.of('prompt.submit'), isEmpty);
      p.recoveryGate!.complete();
      await ngD1Frames(t);
      expect(_draft(t), 'Draft during recovery');
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'definitive v2 rejection restores editable prompt',
    (t) async {
      final p = await _mount(t);
      p.submitError = JsonRpcError(
        'prompt.submit',
        'Prompt rejected',
        reason: 'schema_violation',
      );
      await _send(t, 'Fix this prompt');
      expect(p.gateway.of('prompt.submit'), hasLength(1));
      expect(_draft(t), 'Fix this prompt');
      expect(find.textContaining('Prompt rejected'), findsWidgets);
      expect(
        t
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == 'Send',
              ),
            )
            .onPressed,
        isNotNull,
      );
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  for (final rejected in [false, true]) {
    testWidgets(
      'v2 submit preserves a newer draft rejected=$rejected',
      (t) async {
        final p = await _mount(t);
        p.submitGate = Completer<void>();
        if (rejected) {
          p.submitError = JsonRpcError(
            'prompt.submit',
            'Rejected',
            reason: 'schema_violation',
          );
        }
        await _send(t, 'Original v2 prompt');
        expect(
          p.gateway.of('prompt.submit').single.params['text'],
          'Original v2 prompt',
        );
        await t.enterText(_field, 'New v2 draft');
        p.submitGate!.complete();
        await ngD1Frames(t);
        expect(_draft(t), 'New v2 draft');
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  testWidgets(
    'attachment staging failure preserves newer draft and original file',
    (t) async {
      final p = await _mount(t);
      p.uploadGate = Completer<void>();
      p.uploadError = StateError('staging failed');
      await _intake(t, await _file(t));
      await ngD1Frames(t);
      await _send(t, 'Original staged prompt');
      expect(p.gateway.of('file.attach'), hasLength(1));
      expect(_draft(t), isEmpty);
      await t.enterText(_field, 'Draft during staging');
      p.uploadGate!.complete();
      await ngD1Frames(t);
      expect(p.gateway.of('prompt.submit'), isEmpty);
      expect(_draft(t), 'Draft during staging');
      expect(find.text('notes.txt'), findsOneWidget);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  for (final stock in [false, true]) {
    testWidgets(
      'unsupported recovery exposes honest ${stock ? 'stock capability' : 'unsupported'} fallback',
      (t) async {
        final p = _Probe(companion: false);
        addTearDown(p.dispose);
        if (!stock) p.gateway.readyFrame = ngD1RecoveryReady(shadowOnly: true);
        await p.mount(t);
        await _send(t, stock ? 'Stock send' : 'Legacy once');
        expect(p.gateway.of('prompt.submit'), hasLength(1));
        expect(p.gateway.of('turn.reconcile'), isEmpty);
        expect(
          find.text(
            stock
                ? "This server doesn't offer background recovery — chats run live"
                : 'Background recovery unavailable — legacy transport',
          ),
          findsOneWidget,
        );
        if (stock) {
          expect(
            find.text('Background recovery unavailable — legacy transport'),
            findsNothing,
          );
        }
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  testWidgets(
    'fallback resyncs backgrounded disconnected turn exactly once',
    (t) async {
      final p = await _mount(t, companion: false, draft: false);
      await _send(t, 'Finish in background');
      p.history = [
        {'id': 1, 'role': 'user', 'content': 'Finish in background'},
        {'id': 2, 'role': 'assistant', 'content': 'Server-side final response'},
      ];
      p.running = false;
      final before = p.reads.length;
      p.reconnect();
      await ngD1Frames(t);
      expect(find.text('Server-side final response'), findsOneWidget);
      expect(p.reads.length, before + 1);
      final after = p.reads.length;
      p.reconnect();
      await ngD1Frames(t);
      expect(p.reads.length, after);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  for (final failure in ['network', 'auth', 'malformed', 'unsafe journal']) {
    testWidgets(
      '$failure never enables unsafe legacy replay',
      (t) async {
        final p = _Probe();
        addTearDown(p.dispose);
        if (failure == 'network') {
          p.gateway.connectionError = StateError('offline');
        }
        if (failure == 'auth') {
          p.gateway.connectionError = JsonRpcError(
            'gateway.ready',
            'Unauthorized',
            reason: 'unauthorized',
          );
        }
        if (failure == 'malformed') {
          p.gateway.readyFrame = {
            'params': {
              'type': 'gateway.ready',
              'payload': {
                'capabilities': {
                  'turn_recovery': {'version': 2},
                },
              },
            },
          };
        }
        if (failure == 'unsafe journal') {
          FlutterSecureStorage.setMockInitialValues({
            'gateway_turn_journal_v2': 'not-json',
          });
        }
        await p.mount(t);
        await t.enterText(_field, 'Unsafe replay');
        await ngD1Frames(t);
        expect(
          t
              .widget<IconButton>(
                find.byWidgetPredicate(
                  (w) => w is IconButton && w.tooltip == 'Send',
                ),
              )
              .onPressed,
          isNull,
        );
        expect(p.gateway.of('prompt.submit'), isEmpty);
        expect(p.gateway.of('file.attach'), isEmpty);
        expect(
          find.text('Background recovery unavailable — legacy transport'),
          findsNothing,
        );
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  testWidgets(
    'fallback uploads mixed attachments and submits once',
    (t) async {
      final p = await _mount(t, companion: false);
      await _intake(t, await _file(t, image: true));
      await _intake(t, await _file(t));
      await ngD1Frames(t);
      await _send(t, 'Mixed legacy');
      for (var i = 0; i < 30 && p.gateway.of('prompt.submit').isEmpty; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await t.pump();
      }
      expect(p.gateway.of('image.attach_bytes'), hasLength(1));
      expect(p.gateway.of('file.attach'), hasLength(1));
      final prompt = p.gateway.of('prompt.submit').single.params['text'];
      expect(prompt, contains('Mixed legacy'));
      expect(prompt, contains('@file:notes.txt'));
      expect(p.gateway.of('attachment.stage'), isEmpty);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'disconnect during fallback attachment upload never arms prompt recovery',
    (t) async {
      final p = await _mount(t, companion: false, draft: false);
      p.uploadGate = Completer<void>();
      p.uploadError = StateError('upload connection closed');
      await _intake(t, await _file(t));
      await ngD1Frames(t);
      await _send(t, 'Upload first');
      final reads = p.reads.length;
      p.reconnect();
      await ngD1Frames(t);
      expect(find.textContaining('will reattach automatically'), findsNothing);
      p.uploadGate!.complete();
      await ngD1Frames(t);
      expect(p.gateway.of('prompt.submit'), isEmpty);
      expect(p.reads.length, reads);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
