import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/core/models/attachment_draft.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/services/normal_gateway_pending_store.dart';
import 'package:hermes_android/core/services/prepared_image_store.dart';

import 'package:hermes_android/core/widgets/prepared_image_recovery.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/strict_authority_gateway.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final Directory root;
  @override
  Future<String?> getApplicationSupportPath() async => root.path;
  @override
  Future<String?> getTemporaryPath() async => root.path;
}

final fixture = SavedConnection(
  id: 'fixture',
  label: 'fixture',
  host: '127.0.0.1',
  port: 1,
  apiKey: 'synthetic-secret',
  gatewayProfile: 'fixture',
);

/// Real loopback HTTP/WS peer exercising actual `NextGenGateway` and
/// `WsClient.submitPrompt` (with ticket subprotocol auth and strict authority
/// contract checks on canonical sockets).
class _LoopbackGateway {
  _LoopbackGateway._(this._server, this.canonical);
  final HttpServer _server;
  final bool canonical;
  final _sockets = <WebSocket>[];
  final calls = <Map<String, dynamic>>[];
  bool ack = false;
  bool serverRunning = false;
  int uploads = 0;
  String? upgradeQuery;
  String? upgradeProtocols;
  bool _closed = false;
  late final NextGenGateway gateway;

  SavedConnection get connection => SavedConnection(
    id: 'fixture',
    label: 'fixture',
    host: '127.0.0.1',
    port: _server.port,
    apiKey: 'synthetic-secret',
    dashboardPortOverride: _server.port,
    dashboardProxied: true,
    gatewayProfile: 'fixture',
  );

  static Future<_LoopbackGateway> start({required bool canonical}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final peer = _LoopbackGateway._(server, canonical);
    server.listen(peer._handle);
    peer.gateway = NextGenGateway(peer.connection)..start();
    await peer.gateway.connected();
    return peer;
  }

  Future<void> _handle(HttpRequest request) async {
    if (request.uri.path == '/api/auth/ws-ticket') {
      request.response.headers.contentType = ContentType.json;
      request.response.write('{"ticket":"fixture"}');
      await request.response.close();
      return;
    }
    if (request.uri.path.endsWith('/messages')) {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'data': <Object>[]}));
      await request.response.close();
      return;
    }
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = 404;
      await request.response.close();
      return;
    }
    upgradeQuery = request.uri.query;
    upgradeProtocols = request.headers.value('sec-websocket-protocol');
    final socket = await WebSocketTransformer.upgrade(request);
    _sockets.add(socket);
    socket.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          'type': 'gateway.ready',
          'payload': {
            'replay_epoch': 'fixture-epoch',
            if (canonical) 'session_authority': true,
          },
        },
      }),
    );
    socket.listen((raw) async {
      if (_closed) return;
      final frame = jsonDecode(raw as String) as Map;
      final method = frame['method'];
      if (method is! String) return;
      if (canonical) {
        final refused = strictAuthorityFrame(frame);
        if (refused != null) {
          if (socket.readyState == WebSocket.open) socket.add(refused);
          return;
        }
      }
      final params = Map<String, dynamic>.from(frame['params'] as Map? ?? {});
      final Map<String, dynamic> result;
      if (method == 'gateway.ping') {
        result = {'pong': true};
      } else if (method == 'client.capabilities') {
        result = {'client_activity': false};
      } else if (method == 'session.resume') {
        result = {
          'session_id': 'rt',
          'stored_session_id': params['session_id'] ?? 'stored',
          'running': serverRunning,
          'status': serverRunning ? 'running' : 'idle',
        };
      } else if (method == 'image.attach_bytes') {
        result = {
          'attached': true,
          'path': '/fixture/${++uploads}',
          'mime': 'image/png',
        };
      } else if (method == 'prompt.submit') {
        calls.add(Map<String, dynamic>.from(params));
        result = {
          'submission_id': ack ? params['submission_id'] : 'wrong',
          'session_id': params['session_id'],
          'status': 'queued',
        };
      } else {
        if (socket.readyState == WebSocket.open) {
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': frame['id'],
              'error': {'code': -32601, 'message': 'unexpected method $method'},
            }),
          );
        }
        return;
      }
      if (socket.readyState == WebSocket.open) {
        socket.add(
          jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
        );
      }
    });
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    gateway.dispose();
    for (final socket in _sockets) {
      await socket.close();
    }
    await _server.close(force: true);
  }

  /// NextGen's visible turn ends on the gateway event, independently of the
  /// retained owner's admission recovery and WAL settlement.
  void endTurn() {
    for (final socket in _sockets) {
      if (socket.readyState != WebSocket.open) continue;
      socket.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'event',
          'params': {
            'type': 'turn.end',
            'session_id': 'rt',
            'payload': const <String, dynamic>{},
          },
        }),
      );
    }
  }
}

class _GatedPending extends NormalGatewayPendingStore {
  final entered = Completer<void>();
  final release = Completer<void>();
  @override
  Future<void> put(NormalGatewayPendingMarker marker) async {
    if (marker.phase == 'write_ahead') {
      if (!entered.isCompleted) entered.complete();
      await release.future;
    }
    await super.put(marker);
  }
}

class _SlowStore extends PreparedImageStore {
  final checks = <({String key, Completer<bool> result})>[];
  @override
  Future<bool> hasRecoverable(PreparedImageTarget target) {
    final result = Completer<bool>();
    checks.add((key: target.key, result: result));
    return result.future;
  }
}

void main() {
  final connection = fixture;
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late PathProviderPlatform oldPaths;
  final store = PreparedImageStore.shared;
  late PreparedImageTarget target;
  Future<AttachmentDraft> image(String name, List<int> bytes) async {
    final f = await File('${dir.path}/$name').writeAsBytes(bytes);
    return AttachmentDraft(
      id: name,
      cachedPath: f.path,
      name: 'photo.png',
      byteLength: bytes.length,
      mediaType: 'image/png',
      kind: AttachmentDraftKind.image,
      sanitized: true,
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('prepared-fixture-');
    oldPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(dir);
    target = PreparedImageTarget(
      connection,
      'stored',
      PreparedImageTransport.classicRefs,
    );
  });
  tearDown(() async {
    PathProviderPlatform.instance = oldPaths;
    await dir.delete(recursive: true);
  });
  Future<void> flush(WidgetTester t) async {
    for (var i = 0; i < 30; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
      await t.pump();
    }
  }

  Widget recovery({
    PreparedImageTarget? chat,
    PreparedImageStore? reader,
    Object? Function()? revision,
  }) => MaterialApp(
    home: Scaffold(
      body: PreparedImageRecovery(
        target: chat ?? target,
        store: reader ?? store,
        revision: revision ?? () => 0,
        install: (_, _) {},
      ),
    ),
  );

  for (final discard in [false, true]) {
    testWidgets(
      'journal signal shows published entry and hides after ${discard ? 'discard' : 'retire'}',
      (t) async {
        await t.pumpWidget(recovery());
        await flush(t);
        expect(find.text('Recover image draft…'), findsNothing);
        expect(t.getSize(find.byType(PreparedImageRecovery)).height, 0);
        final entry = (await t.runAsync(() async {
          final cap = await store.capture([
            await image('signal', [1, 2]),
          ]);
          return (await store.prepare(
            target,
            'signal caption',
            cap,
            prompt: 'caption',
          )).entry;
        }))!;
        await flush(t);
        expect(find.text('Recover image draft…'), findsOneWidget);
        if (discard) {
          await t.tap(find.text('Recover image draft…'));
          await flush(t);
          await t.pumpAndSettle();
          await t.tap(find.byTooltip('Discard local copy'));
          await t.pumpAndSettle();
          await t.tap(find.text('Discard'));
          await t.pumpAndSettle();
          await flush(t);
        } else {
          await t.runAsync(() => PreparedImageStore.retire(entry));
          await flush(t);
        }
        expect(find.text('Recover image draft…'), findsNothing);
        expect(t.getSize(find.byType(PreparedImageRecovery)).height, 0);
      },
    );
  }

  testWidgets('closing copy-only capture signals availability', (t) async {
    final cap = (await t.runAsync(
      () async => store.capture(
        [
          await image('copy', [3]),
        ],
        beforeUpload: (target: target, text: 'copy'),
      ),
    ))!;
    await t.pumpWidget(recovery());
    await flush(t);
    expect(find.byType(TextButton), findsNothing);
    await t.runAsync(cap.close);
    await flush(t);
    expect(find.byType(TextButton), findsOneWidget);
  });

  testWidgets(
    'target switch hides an existing draft and ignores old slow result',
    (t) async {
      final slow = _SlowStore();
      final other = PreparedImageTarget(connection, 'empty', target.transport);
      await t.pumpWidget(recovery(reader: slow));
      slow.checks.last.result.complete(true);
      await t.pump();
      expect(find.byType(TextButton), findsOneWidget);
      PreparedImageStore.changes.value++;
      final old = slow.checks.last.result;
      await t.pumpWidget(recovery(chat: other, reader: slow));
      expect(find.byType(TextButton), findsNothing);
      slow.checks.last.result.complete(false);
      await t.pump();
      old.complete(true);
      await t.pump();
      expect(find.byType(TextButton), findsNothing);
    },
  );

  testWidgets('checks revision values and store replacement, not rebuilds', (
    t,
  ) async {
    final slow = _SlowStore();
    var revision = 0;
    await t.pumpWidget(recovery(reader: slow, revision: () => revision));
    slow.checks.last.result.complete(false);
    await t.pump();
    await t.pumpWidget(recovery(reader: slow, revision: () => revision));
    expect(slow.checks, hasLength(1));
    revision++;
    await t.pumpWidget(recovery(reader: slow, revision: () => revision));
    expect(slow.checks, hasLength(2));
    final replacement = _SlowStore();
    await t.pumpWidget(recovery(reader: replacement, revision: () => revision));
    replacement.checks.single.result.complete(false);
    slow.checks.last.result.complete(true);
    await t.pump();
    expect(find.byType(TextButton), findsNothing);
  });

  testWidgets('corrupt manifest or unreadable scope offers no recovery', (
    t,
  ) async {
    await t.runAsync(() async {
      final cap = await store.capture([
        await image('corrupt', [1]),
      ]);
      await store.prepare(target, 'caption', cap, prompt: 'caption');
      final manifest =
          await dir
                  .list(recursive: true)
                  .where((f) => f.path.endsWith('entry.json'))
                  .single
              as File;
      await manifest.writeAsString('{broken');
    });
    await t.pumpWidget(recovery());
    await flush(t);
    expect(find.byType(TextButton), findsNothing);
    await t.pumpWidget(
      recovery(
        reader: PreparedImageStore(
          support: () async => throw const FileSystemException('unreadable'),
        ),
      ),
    );
    await flush(t);
    expect(find.byType(TextButton), findsNothing);
  });

  test(
    'only explicitly restored, unchanged occurrences can adopt frozen refs',
    () async {
      final a = await image('a', [1, 2]), b = await image('b', [3, 4]);
      final snap = await store.capture([a, b]);
      await File(a.cachedPath).writeAsBytes([9, 9]);
      const prompt = 'caption\n\n@file:/one\n@file:/two';
      final prepared = await store.prepare(
        target,
        ' caption ',
        snap,
        prompt: prompt,
      );
      await snap.close();
      await File(b.cachedPath).delete();
      final fresh = PreparedImageStore();
      final entry = (await fresh.list(target)).single;
      expect(entry.id, prepared.id);
      expect(entry.prompt, prompt);
      final drafts = (await fresh.restore(entry, () => true))!;
      expect(await File(drafts.first.cachedPath).readAsBytes(), [1, 2]);
      expect(await File(drafts.last.cachedPath).readAsBytes(), [3, 4]);
      expect((await fresh.adopt(target, ' caption ', drafts))!.id, entry.id);
      expect(await fresh.adopt(target, 'caption', drafts), isNull);
      expect(
        await fresh.adopt(target, entry.text, drafts.reversed.toList()),
        isNull,
      );
      expect(
        await fresh.adopt(target, entry.text, [drafts[0], drafts[0]]),
        isNull,
      );
      expect(await fresh.adopt(target, entry.text, [a, b]), isNull);
      await File(drafts[0].cachedPath).writeAsBytes([2, 1]);
      expect(await fresh.adopt(target, entry.text, drafts), isNull);
      for (final other in [
        PreparedImageTarget(
          connection.copyWith(apiKey: 'another-secret'),
          'stored',
          target.transport,
        ),
        PreparedImageTarget(
          connection.copyWith(gatewayProfile: 'other'),
          'stored',
          target.transport,
        ),
        PreparedImageTarget(connection, 'other', target.transport),
        PreparedImageTarget(
          connection,
          'stored',
          PreparedImageTransport.nextgenCanonical,
        ),
      ]) {
        expect(await fresh.list(other), isEmpty);
        await expectLater(
          fresh.adopt(other, entry.text, drafts),
          throwsA(isA<PreparedImageException>()),
        );
      }
      final manifest =
          await dir
                  .list(recursive: true)
                  .where((f) => f.path.endsWith('entry.json'))
                  .single
              as File;
      expect(
        await manifest.readAsString(),
        isNot(contains('synthetic-secret')),
      );
      expect(manifest.path, isNot(contains('synthetic-secret')));
      await expectLater(
        prepared.receipt({
          'submission_id': entry.id,
          'session_id': 'other',
          'status': 'queued',
        }, 'rt'),
        throwsA(isA<PreparedImageException>()),
      );
      expect(await fresh.list(target), hasLength(1));
      final receipt = {
        // The canonical server mints this independently of submission_id.
        'admission_id': 'host-generated-not-the-request-uuid',
        'ref': {'session_id': 'rt', 'profile_id': '/fixture/work'},
        'sequence': 11, 'authority_epoch': 7, 'execution_generation': null,
        'status': 'queued', 'outcome': null,
      };
      await expectLater(
        prepared.receipt(receipt, 'another'),
        throwsA(isA<PreparedImageException>()),
      );
      expect(await fresh.list(target), hasLength(1));
      await prepared.receipt(receipt, 'rt');
      expect(await fresh.list(target), isEmpty);
    },
  );
  test(
    'upload interrupted before submit retains caption and original bytes as a copy, not a replay',
    () async {
      final draft = await image('interrupted', [3, 2, 1]);
      final capture = await store.capture(
        [draft],
        beforeUpload: (target: target, text: 'caption before upload'),
      );
      expect(
        await store.list(target),
        isEmpty,
      ); // Producer still owns the upload.
      await File(draft.cachedPath).delete();
      await capture.close();
      final reopened = PreparedImageStore();
      final entry = (await reopened.list(target)).single;
      expect(entry.copyOnly, isTrue);
      expect(entry.text, 'caption before upload');
      final recovered = (await reopened.restore(entry, () => true))!;
      expect(await File(recovered.single.cachedPath).readAsBytes(), [3, 2, 1]);
      expect(await reopened.adopt(target, entry.text, recovered), isNull);
    },
  );
  test('identityless fallback is durably copy-only before its write', () async {
    final snap = await store.capture([
      await image('a', [1]),
    ]);
    final attempt = await store.prepare(
      target,
      'one',
      snap,
      prompt: 'one\n@file',
    );
    final drafts = (await store.restore(attempt.entry, () => true))!;
    final adopted = (await store.adopt(target, 'one', drafts))!;
    await expectLater(
      adopted.beforeLegacy(),
      throwsA(isA<PreparedImageException>()),
    );
    await attempt.beforeLegacy();
    final entry = (await PreparedImageStore().list(target)).single;
    expect(entry.copyOnly, isTrue);
    expect(
      await store.adopt(
        target,
        'one',
        (await store.restore(entry, () => true))!,
      ),
      isNull,
    );
    await expectLater(
      store.adopt(target, 'one', drafts),
      throwsA(isA<PreparedImageException>()),
    );
  });
  for (final canonical in [true, false]) {
    test(
      'NextGen sends retained identity and correct image transport (canonical=$canonical)',
      () async {
        final oldHttp = HttpOverrides.current;
        HttpOverrides.global = null;
        final g = await _LoopbackGateway.start(canonical: canonical);
        final chat = NgChatController(g.gateway, sessionId: 'stored');
        addTearDown(() async {
          chat.dispose();
          await g.close();
          HttpOverrides.global = oldHttp;
        });
        expect(g.upgradeQuery, isEmpty);
        expect(g.upgradeProtocols, contains('hermes-gateway-ticket.fixture'));
        final original = await image('a', [1, 2, 3]);
        final sent = await chat.send(
          'caption',
          composerImageText: ' caption ',
          attachments: [original],
        );
        expect(sent, isFalse);
        expect(g.uploads, 1);
        expect(g.calls, hasLength(1));
        final entry = (await store.list(chat.imageTarget!)).single;
        expect(entry.id, g.calls.single['submission_id']);
        expect(entry.prompt, AndroidPromptContext.forAttachment('caption'));
        expect(g.calls.single['text'], entry.prompt);
        expect(entry.copyOnly, !canonical);
        expect(await File(original.cachedPath).exists(), isFalse);
        final removed = await store.restore(entry, () => false);
        expect(removed, isNull);
        final copies = (await store.restore(entry, () => true))!;
        expect(g.calls, hasLength(1));
        g.endTurn();
        for (var i = 0; i < 200 && chat.running; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(chat.running, isFalse);
        await chat.retryLast();
        expect(g.calls, hasLength(1));
        g.ack = true;
        expect(
          await chat.send(
            'caption',
            composerImageText: entry.text,
            attachments: copies,
          ),
          isTrue,
        );
        expect(g.calls, hasLength(2));
        expect(
          g.calls.map((p) => p['text']),
          everyElement(AndroidPromptContext.forAttachment('caption')),
        );
        if (canonical) {
          expect(g.uploads, 1);
          expect(g.calls[1], g.calls[0]);
          expect(g.calls[0]['attachments'], [
            {'path': '/fixture/1', 'mime': 'image/png'},
          ]);
          expect(await store.list(chat.imageTarget!), isEmpty);
        } else {
          expect(g.uploads, 2);
          expect(g.calls[1]['submission_id'], isNot(entry.id));
          expect(g.calls[1].containsKey('attachments'), isFalse);
          expect((await store.list(chat.imageTarget!)).single.id, entry.id);
        }
      },
    );
  }
  test(
    'NextGen fences prepared image send on mutation during WAL and blocks replay while emitted turn is active',
    () async {
      final oldHttp = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = oldHttp);

      // Part 1: account mutation during WAL-before-emission prevents wire write.
      final gated = _GatedPending();
      final fenced = await _LoopbackGateway.start(canonical: true);
      fenced.gateway.stockOwner(pendingStore: gated);
      final fencedChat = NgChatController(fenced.gateway, sessionId: 'stored');
      addTearDown(() async {
        if (!gated.release.isCompleted) gated.release.complete();
        fencedChat.dispose();
        await fenced.close();
      });
      final firstImg = await image('fenced', [7, 8, 9]);
      final sending = fencedChat.send(
        'caption',
        composerImageText: ' caption ',
        attachments: [firstImg],
      );
      await gated.entered.future;
      expect(fenced.calls, isEmpty);
      final lease = ConnectionMutationBarrier.begin([fenced.connection.id]);
      lease.release();
      gated.release.complete();
      expect(await sending, isFalse);
      expect(fenced.calls, isEmpty);

      // Part 2: unverified receipt after wire write retains WAL and blocks
      // automatic or manual replay while the server still reports running.
      final live = await _LoopbackGateway.start(canonical: true);
      final liveChat = NgChatController(live.gateway, sessionId: 'stored');
      addTearDown(() async {
        liveChat.dispose();
        await live.close();
      });
      final secondImg = await image('uncertain', [4, 5, 6]);
      live.serverRunning = true;
      expect(
        await liveChat.send(
          'caption',
          composerImageText: ' caption ',
          attachments: [secondImg],
        ),
        isFalse,
      );
      expect(live.calls, hasLength(1));
      expect(liveChat.running, isTrue);
      final pending = await live.gateway.stockOwner().session.pendingStore.load(
        live.gateway.stockOwner().session.scope,
      );
      expect(pending, hasLength(1));
      expect(pending.single.phase, 'emitted');
      final entry = (await store.list(liveChat.imageTarget!)).single;
      final copies = (await store.restore(entry, () => true))!;
      expect(
        await liveChat.send(
          'caption',
          composerImageText: entry.text,
          attachments: copies,
        ),
        isFalse,
      );
      expect(live.calls, hasLength(1));
      live.serverRunning = false;
      live.gateway.stockOwner().session.findChat('stored')!.requestRecovery();
      live.endTurn();
      for (var i = 0; i < 200 && liveChat.running; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(liveChat.running, isFalse);
      expect(live.calls, hasLength(1));
      live.ack = true;
      expect(
        await liveChat.send(
          'caption',
          composerImageText: entry.text,
          attachments: copies,
        ),
        isTrue,
      );
      expect(live.uploads, 1);
      expect(live.calls, hasLength(2));
      expect(live.calls[1], live.calls[0]);
      expect(await store.list(liveChat.imageTarget!), isEmpty);
    },
  );
  testWidgets(
    'gesture restore refuses edit-then-clear while disk read is held',
    (tester) async {
      final gate = Completer<Directory>();
      final reader = PreparedImageStore(cache: () => gate.future);
      final entry = (await tester.runAsync(() async {
        final snap = await store.capture([
          await image('a', [1, 2, 3]),
        ]);
        return (await store.prepare(
          target,
          'caption',
          snap,
          prompt: 'caption',
        )).entry;
      }))!;
      int revision = 0, installed = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PreparedImageRecovery(
              target: target,
              store: reader,
              revision: () => revision,
              install: (text, drafts) {
                installed++;
              },
            ),
          ),
        ),
      );
      Future<void> waitFor(Finder finder) async {
        for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
        }
        expect(finder, findsOneWidget);
      }

      expect(installed, 0);
      await waitFor(find.byType(TextButton));
      await tester.tap(find.byType(TextButton));
      await waitFor(find.text('caption'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('caption'));
      await tester.pumpAndSettle();
      revision += 2;
      gate.complete(dir);
      await tester.pumpAndSettle();
      expect(installed, 0);
      expect(
        await tester.runAsync(
          () => store.list(target).then((v) => v.single.id),
        ),
        entry.id,
      );
    },
  );
}
