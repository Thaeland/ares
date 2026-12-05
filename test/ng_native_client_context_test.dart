import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/attachment_draft.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/services/prepared_image_store.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late PathProviderPlatform oldPaths;
  late HttpOverrides? oldHttp;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    oldHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    root = await Directory.systemTemp.createTemp('native-context-');
    oldPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root);
  });
  tearDown(() async {
    HttpOverrides.global = oldHttp;
    PathProviderPlatform.instance = oldPaths;
    await root.delete(recursive: true);
  });

  for (final canonical in [false, true]) {
    final protocol = canonical ? 'canonical' : 'legacy';
    for (final literal in [false, true]) {
      test(
        'native $protocol raw prompt frames once and preserves local/history intent literal=$literal',
        () async {
          final peer = await _Peer.start(canonical);
          addTearDown(peer.close);
          final plain = literal
              ? 'Literal example${AndroidPromptContext.suffix}'
              : 'Create a PDF — café 🦘';
          expect(await peer.chat.send(plain), isTrue);
          expect(
            peer.prompts.single['text'],
            AndroidPromptContext.forModel(plain),
          );
          expect(
            peer.rawPromptTexts.single,
            AndroidPromptContext.forModel(plain),
          );
          expect(peer.chat.items.whereType<NgUserItem>().single.text, plain);
          final received = peer.chat.stockExportSections!
              .expand((s) => s.items)
              .whereType<Map<String, dynamic>>()
              .where((r) => r['role'] == 'user');
          expect(received.single['content'], plain);
          expect(peer.refusals, isEmpty);
          // Echo the physical wire value into durable source history unchanged.
          peer.rows.add({
            'id': 1,
            'role': 'user',
            'content': peer.rawPromptTexts.single,
          });
          peer.finish();
          for (var i = 0; i < 200 && peer.chat.running; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          expect(peer.chat.running, isFalse);
          await peer.chat.reloadTranscript();
          expect(
            peer.rows.first['content'],
            AndroidPromptContext.forModel(plain),
          );
          final saved = peer.chat.items.whereType<NgUserItem>().where(
            (r) => r.key.startsWith('stock:canonical:'),
          );
          expect(saved.single.text, plain);
          expect(
            peer.chat.stockExportSections!
                .expand((s) => s.items)
                .whereType<Map<String, dynamic>>()
                .where((r) => r['role'] == 'user')
                .map((r) => r['_display_content'] ?? r['content']),
            everyElement(plain),
          );
          expect(
            peer.prompts,
            hasLength(1),
            reason: 'history cannot replay intent',
          );
        },
      );
    }
    for (final control in [
      'stop talking',
      '/model exact-provider/model',
      'bonne nuit',
    ]) {
      test(
        'native $protocol control remains exact at raw wire: $control',
        () async {
          final peer = await _Peer.start(canonical);
          addTearDown(peer.close);
          expect(await peer.chat.send(control), isTrue);
          expect(peer.rawPromptTexts, [control]);
          expect(peer.chat.items.whereType<NgUserItem>().single.text, control);
          expect(peer.refusals, isEmpty);
        },
      );
    }
    test(
      'native $protocol config preparation remains account-owned before WAL',
      () async {
        final peer = await _Peer.start(canonical);
        addTearDown(peer.close);
        peer.beforeConfig = () async {
          ConnectionMutationBarrier.begin([
            peer.gateway.connection.id,
          ]).release();
        };
        expect(await peer.chat.send('Revoked native prompt'), isFalse);
        expect(peer.rawPromptTexts, isEmpty);
        expect(
          peer.chat.items.whereType<NgUserItem>().single.text,
          'Revoked native prompt',
        );
      },
    );
    test(
      'native $protocol blank prepared image journals exact wire text before physical send',
      () async {
        final peer = await _Peer.start(canonical);
        addTearDown(peer.close);
        final file = await File(
          '${root.path}/image.png',
        ).writeAsBytes([1, 2, 3]);
        final draft = AttachmentDraft(
          id: 'image',
          cachedPath: file.path,
          name: 'image.png',
          byteLength: 3,
          mediaType: 'image/png',
          kind: AttachmentDraftKind.image,
          sanitized: true,
        );
        PreparedImageEntry? beforeAck;
        peer.beforeAck = () async {
          final entries = await PreparedImageStore.shared.list(
            peer.chat.imageTarget!,
          );
          expect(entries, hasLength(1));
          beforeAck = entries.single;
        };
        expect(
          await peer.chat.send('', attachments: [draft], composerImageText: ''),
          isTrue,
        );
        expect(
          peer.rawPromptTexts.single,
          AndroidPromptContext.forAttachment(''),
        );
        expect(beforeAck, isNotNull);
        expect(
          beforeAck!.prompt,
          peer.rawPromptTexts.single,
          reason:
              'the actual wire bytes must already be in the immutable image WAL',
        );
        expect(beforeAck!.text, '');
        expect(
          peer.chat.items.whereType<NgUserItem>().map((u) => u.text),
          everyElement(''),
          reason: 'an attachment-only turn invents no local words',
        );
        expect(peer.prompts.single['submission_id'], beforeAck!.id);
        expect(peer.uploads, 1);
        if (canonical) {
          expect(peer.prompts.single['attachments'], [
            {'path': '/fixture/image', 'mime': 'image/png'},
          ]);
        } else {
          expect(peer.prompts.single.containsKey('attachments'), isFalse);
        }
        expect(peer.refusals, isEmpty);
      },
    );
  }
  for (final oldBare in [false, true]) {
    test(
      'native canonical adopted image keeps exact persisted request oldBare=$oldBare',
      () async {
        final peer = await _Peer.start(true);
        addTearDown(peer.close);
        final file = await File(
          '${root.path}/persisted.png',
        ).writeAsBytes([4, 5, 6]);
        final draft = AttachmentDraft(
          id: 'persisted',
          cachedPath: file.path,
          name: 'persisted.png',
          byteLength: 3,
          mediaType: 'image/png',
          kind: AttachmentDraftKind.image,
          sanitized: true,
        );
        final capture = await PreparedImageStore.shared.capture([draft]);
        final persisted = oldBare
            ? 'caption'
            : AndroidPromptContext.forAttachment('caption');
        final attempt = await PreparedImageStore.shared.prepare(
          peer.chat.imageTarget!,
          'caption',
          capture,
          prompt: persisted,
          wireImages: [
            {'path': '/persisted/image', 'mime': 'image/png'},
          ],
        );
        await capture.close();
        final restored = (await PreparedImageStore.shared.restore(
          attempt.entry,
          () => true,
        ))!;
        expect(
          peer.rawPromptTexts,
          isEmpty,
          reason: 'restoration is copy-only until explicit intent',
        );
        expect(
          await peer.chat.send(
            'caption',
            composerImageText: 'caption',
            attachments: restored,
          ),
          isTrue,
        );
        expect(peer.rawPromptTexts, [persisted]);
        expect(peer.prompts.single['submission_id'], attempt.id);
        expect(peer.prompts.single['attachments'], [
          {'path': '/persisted/image', 'mime': 'image/png'},
        ]);
        expect(peer.uploads, 0);
        expect(peer.chat.items.whereType<NgUserItem>().single.text, 'caption');
      },
    );
  }
}

class _Peer {
  _Peer(this.server, this.canonical);
  final HttpServer server;
  final bool canonical;
  late NextGenGateway gateway;
  late NgChatController chat;
  final sockets = <WebSocket>[];
  final frames = <Map<String, dynamic>>[];
  final prompts = <Map<String, dynamic>>[];
  final rawPromptTexts = <String>[];
  final refusals = <Map<String, dynamic>>[];
  final rows = <Map<String, dynamic>>[];
  Future<void> Function()? beforeAck;
  Future<void> Function()? beforeConfig;
  int uploads = 0;
  bool closed = false;
  bool running = false;

  static Future<_Peer> start(bool canonical) async {
    final p = _Peer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      canonical,
    );
    p.server.listen(p.http);
    p.gateway = NextGenGateway(
      SavedConnection(
        id: 'native-context',
        label: 'Native context',
        host: '127.0.0.1',
        port: p.server.port,
        apiKey: 'fixture',
        dashboardPortOverride: p.server.port,
        desktopGatewayUrl: 'http://127.0.0.1:${p.server.port}',
        singleLogin: true,
        signInMethod: 'none',
        dashboardProxied: true,
      ),
    )..start();
    p.chat = NgChatController(p.gateway, sessionId: 'stored');
    await p.chat.open();
    expect(p.chat.runtimeId, 'runtime');
    expect(p.gateway.sessionAuthority, canonical);
    return p;
  }

  Future<void> http(HttpRequest request) async {
    if (request.uri.path == '/api/auth/ws-ticket') {
      request.response.headers.contentType = ContentType.json;
      request.response.write('{"ticket":"fixture"}');
      await request.response.close();
    } else if (request.uri.path.endsWith('/messages')) {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'data': rows}));
      await request.response.close();
    } else if (request.uri.path == '/api/ws') {
      expect(request.uri.query, isEmpty);
      expect(
        request.headers.value('sec-websocket-protocol'),
        contains('hermes-gateway-ticket.fixture'),
      );
      final ws = await WebSocketTransformer.upgrade(request);
      sockets.add(ws);
      ws.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'event',
          'params': {
            'type': 'gateway.ready',
            'payload': {
              if (canonical) 'session_authority': true,
              'replay_epoch': 'native-context',
            },
          },
        }),
      );
      ws.listen((raw) => rpc(ws, raw as String));
    } else {
      request.response.statusCode = 404;
      await request.response.close();
    }
  }

  Future<void> rpc(WebSocket ws, String raw) async {
    if (closed) return;
    final frame = jsonDecode(raw) as Map<String, dynamic>;
    frames.add(frame);
    if (canonical) {
      final refusal = strictAuthorityFrame(frame);
      if (refusal != null) {
        refusals.add(frame);
        ws.add(refusal);
        return;
      }
    }
    final method = frame['method'];
    final params = Map<String, dynamic>.from(frame['params'] as Map? ?? {});
    Map<String, dynamic> result;
    switch (method) {
      case 'gateway.ping':
        result = {'pong': true};
      case 'client.capabilities':
        result = {'client_activity': false};
      case 'config.get':
        await beforeConfig?.call();
        result = {
          'config': {
            'voice': {
              'stop_phrases': ['bonne nuit'],
            },
          },
        };
      case 'session.resume':
        result = {
          'session_id': 'runtime',
          'stored_session_id': 'stored',
          'running': running,
          'status': running ? 'running' : 'idle',
        };
      case 'image.attach_bytes':
        uploads++;
        result = {
          'attached': true,
          'path': '/fixture/image',
          'mime': 'image/png',
        };
      case 'prompt.submit':
        // Capture unmodified frame.params, before any presentation decoding.
        rawPromptTexts.add((frame['params'] as Map)['text'] as String);
        prompts.add(params);
        running = true;
        await beforeAck?.call();
        result = {
          'submission_id': params['submission_id'],
          'session_id': 'runtime',
          'status': 'queued',
        };
      default:
        result = {'ok': true};
    }
    if (!closed && ws.readyState == WebSocket.open) {
      ws.add(
        jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
      );
    }
  }

  void finish() {
    running = false;
    rows.add({
      'id': 2,
      'role': 'assistant',
      'content': 'Saved answer',
      'status': 'completed',
    });
    for (final type in ['message.start', 'message.complete', 'turn.end']) {
      sockets.last.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'method': 'event',
          'params': {
            'type': type,
            'session_id': 'runtime',
            'turn_id': 'wire',
            'payload': type == 'message.complete'
                ? {'text': 'Saved answer', 'status': 'completed'}
                : {},
          },
        }),
      );
    }
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    chat.dispose();
    gateway.dispose();
    for (final ws in sockets) {
      await ws.close();
    }
    await server.close(force: true);
  }
}
