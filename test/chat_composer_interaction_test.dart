import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/attachment_draft.dart';
import 'package:hermes_android/core/composer/os_intake.dart';
import 'package:hermes_android/core/services/attachment_draft_service.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d5_chat.dart';
import 'support/ng_migration_d5_pump.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

class _Attachments extends AttachmentDraftService {
  _Attachments(this.draft, {this.read});
  final AttachmentDraft draft;
  final Future<String>? read;
  @override
  Future<AttachmentDraft> prepareGenericFile({
    required String sourcePath,
    required String displayName,
    required Iterable<AttachmentDraft> existingDrafts,
    String mediaType = 'application/octet-stream',
    int maxFileBytes = maxGenericAttachmentBytes,
    int maxTotalBytes = maxRemoteAttachmentDraftBytes,
  }) async => draft;
  @override
  Future<AttachmentDraft> prepareImage({
    required String sourcePath,
    required String displayName,
    required Iterable<AttachmentDraft> existingDrafts,
    required AttachmentDraftMode mode,
    int maxTotalBytes = maxRemoteAttachmentDraftBytes,
  }) async => draft;
  @override
  Future<String> readDataUrl(AttachmentDraft draft) =>
      read ?? Future.value('data:text/plain;base64,Zml4dHVyZQ==');
  @override
  Future<void> removeCachedFile(AttachmentDraft draft) async {}
}

AttachmentDraft _file({bool image = false, bool audio = false}) =>
    AttachmentDraft(
      id: 'file',
      cachedPath: image
          ? '/fixture/image.png'
          : audio
          ? '/fixture/clip.wav'
          : '/fixture/file.txt',
      name: image
          ? 'image.png'
          : audio
          ? 'clip.wav'
          : 'file.txt',
      byteLength: 7,
      mediaType: image
          ? 'image/png'
          : audio
          ? 'audio/wav'
          : 'text/plain',
      kind: image ? AttachmentDraftKind.image : AttachmentDraftKind.genericFile,
      sanitized: image,
    );
Future<void> _stage(WidgetTester tester, AttachmentDraft draft) async {
  tester.widget<OsFileDropTarget>(find.byType(OsFileDropTarget)).onFiles([
    OsIntakeFile(draft.cachedPath),
  ]);
  await pumpNgD5(tester);
  expect(find.text(draft.name), findsOneWidget);
}

Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(ngD5Composer), text);
  await tester.pump();
  await tester.tap(find.byTooltip('Send'));
  await pumpNgD5(tester);
}

void _editable(WidgetTester tester) {
  final field = tester.widget<TextField>(find.byKey(ngD5Composer));
  expect(field.enabled, isNot(false));
  expect(field.readOnly, isFalse);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    mockChatImageRecovery();
  });
  testWidgets(
    'sent audio keeps its gateway playback reference before history hydration',
    (tester) async {
      final submitted = <String>[];
      final draft = _file(audio: true);
      await NgD5ChatFixture.mount(
        tester,
        attachments: _Attachments(draft),
        rpc: (m, p) async {
          if (m == 'prompt.submit') submitted.add(p['text'] as String);
          return ngD5RpcReply(m, p);
        },
      );
      await _stage(tester, draft);
      await _send(tester, 'Listen');
      expect(submitted, hasLength(1));
      expect(submitted.single, contains('Listen'));
      expect(
        RegExp('@file:/gateway/clip.wav').allMatches(submitted.single),
        hasLength(1),
      );
      expect(
        find.byKey(const Key('media-card-/gateway/clip.wav')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('attachment-audio-play-pause')),
        findsOneWidget,
      );
    },
  );
  testWidgets('Enter inserts a newline; only the send button submits', (
    tester,
  ) async {
    final submitted = <String>[];
    await NgD5ChatFixture.mount(
      tester,
      rpc: (m, p) async {
        if (m == 'prompt.submit') submitted.add(p['text'] as String);
        return ngD5RpcReply(m, p);
      },
    );
    await tester.enterText(find.byKey(ngD5Composer), 'First paragraph');
    expect(
      tester.widget<TextField>(find.byKey(ngD5Composer)).keyboardType,
      TextInputType.multiline,
    );
    expect(
      tester.testTextInput.setClientArgs!['inputAction'],
      'TextInputAction.newline',
    );
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'First paragraph\n',
        selection: TextSelection.collapsed(offset: 16),
      ),
    );
    await tester.pump();
    expect(ngD5Draft(tester), 'First paragraph\n');
    await tester.enterText(
      find.byKey(ngD5Composer),
      'First paragraph\nSecond paragraph',
    );
    await tester.testTextInput.receiveAction(TextInputAction.newline);
    await tester.pump();
    expect(submitted, isEmpty);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.byTooltip('Send'));
    await pumpNgD5(tester);
    expect(submitted, ['First paragraph\nSecond paragraph']);
    expect(ngD5Draft(tester), isEmpty);
  });
  for (final rejects in [false, true]) {
    testWidgets(
      '${rejects ? 'failed' : 'held'} project setup preserves newer typing and duplicate-send authority',
      (tester) async {
        final bind = Completer<Map<String, dynamic>>();
        final submitted = <String>[];
        var creates = 0;
        addTearDown(() {
          if (!bind.isCompleted) {
            bind.complete(ngD5RpcReply('session.create', {}));
          }
        });
        final f = await NgD5ChatFixture.mount(
          tester,
          sessionId: null,
          cwd: '/project',
          rpc: (m, p) async {
            if (m == 'session.create') {
              creates++;
              return bind.future;
            }
            if (m == 'prompt.submit') submitted.add(p['text'] as String);
            return ngD5RpcReply(m, p);
          },
        );
        await tester.enterText(find.byKey(ngD5Composer), 'Original prompt');
        await tester.pump();
        final send = tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded).first,
            )
            .onPressed!;
        send();
        send();
        await pumpNgD5(tester);
        expect(creates, 1);
        expect(ngD5Draft(tester), isEmpty);
        _editable(tester);
        await tester.enterText(
          find.byKey(ngD5Composer),
          'Follow-up\nkeep this draft',
        );
        if (rejects) {
          bind.completeError(StateError('binding failed'));
        } else {
          bind.complete(ngD5RpcReply('session.create', {}));
        }
        await pumpNgD5(tester);
        expect(submitted, rejects ? isEmpty : ['Original prompt']);
        expect(ngD5Draft(tester), 'Follow-up\nkeep this draft');
        _editable(tester);
        if (!rejects) {
          expect(find.byTooltip('Stop'), findsOneWidget);
          await tester.enterText(find.byKey(ngD5Composer), 'Updated follow-up');
          f.gateway.debugEmit(
            StreamEvent(type: 'turn.end', sessionId: 'runtime', data: {}),
          );
          await pumpNgD5(tester);
          expect(ngD5Draft(tester), 'Updated follow-up');
        }
        final expected = ngD5Draft(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpNgD5(tester);
        expect(
          await ComposerDraftStore.read(
            connectionId: f.gateway.connection.id,
            sessionId: f.chat.storedId ?? f.chat.draftKey,
          ),
          expected,
        );
      },
    );
  }
  for (final newer in <String?>[null, 'New draft', '']) {
    testWidgets('leaving during setup preserves draft "$newer"', (
      tester,
    ) async {
      final bind = Completer<Map<String, dynamic>>();
      var submits = 0;
      final f = await NgD5ChatFixture.mount(
        tester,
        sessionId: null,
        rpc: (m, p) async {
          if (m == 'session.create') return bind.future;
          if (m == 'prompt.submit') submits++;
          return ngD5RpcReply(m, p);
        },
      );
      await _send(tester, 'Unsent prompt');
      expect(ngD5Draft(tester), isEmpty);
      if (newer != null) {
        await tester.enterText(find.byKey(ngD5Composer), 'Intermediate');
        await tester.enterText(find.byKey(ngD5Composer), newer);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      f.disposeChat();
      bind.complete(ngD5RpcReply('session.create', {}));
      await pumpNgD5(tester);
      expect(submits, 0);
      expect(
        await ComposerDraftStore.read(
          connectionId: f.gateway.connection.id,
          sessionId: f.chat.draftKey,
        ),
        newer == '' ? anyOf('', isNull) : newer ?? 'Unsent prompt',
      );
    });
  }
  for (final newer in ['New draft', '', 'Rejected prompt']) {
    for (final accepted in [false, true]) {
      testWidgets(
        'late ${accepted ? 'accepted-wire' : 'pre-wire'} failure respects intervening edits "$newer"',
        (tester) async {
          final ack = Completer<Map<String, dynamic>>();
          var submits = 0;
          final f = await NgD5ChatFixture.mount(
            tester,
            rpc: (m, p) async {
              if (m == 'prompt.submit') {
                submits++;
                return ack.future;
              }
              return ngD5RpcReply(m, p);
            },
          );
          await _send(tester, 'Rejected prompt');
          _editable(tester);
          if (accepted) {
            ack.complete({'ok': true});
            await pumpNgD5(tester);
          }
          await tester.enterText(find.byKey(ngD5Composer), 'Intermediate edit');
          await tester.enterText(find.byKey(ngD5Composer), newer);
          if (!accepted) {
            ack.completeError(StateError('not sent'));
          } else {
            f.gateway.debugEmit(
              StreamEvent(
                type: 'error',
                sessionId: 'runtime',
                data: {'message': 'socket closed'},
              ),
            );
          }
          await pumpNgD5(tester);
          expect(submits, 1);
          expect(ngD5Draft(tester), newer);
          await tester.pumpWidget(const SizedBox.shrink());
          await pumpNgD5(tester);
          expect(
            await ComposerDraftStore.read(
              connectionId: f.gateway.connection.id,
              sessionId: 'stored',
            ),
            newer.isEmpty ? anyOf('', isNull) : newer,
          );
        },
      );
    }
  }
  for (final rejected in [false, true]) {
    for (final image in [false, true]) {
      testWidgets(
        'typing during ${image ? 'REST image preparation' : 'file upload'} survives result rejected=$rejected',
        (tester) async {
          final read = Completer<String>();
          final upload = Completer<Map<String, dynamic>>();
          final submitted = <String>[];
          var posts = 0;
          final draft = _file(image: image);
          final f = await NgD5ChatFixture.mount(
            tester,
            attachments: _Attachments(draft, read: image ? read.future : null),
            rest: image
                ? MockClient((r) async {
                    if (r.method == 'POST') {
                      posts++;
                      return http.Response(
                        'data: {"choices":[{"delta":{"content":"Image reply"}}]}\n\ndata: [DONE]\n\n',
                        200,
                      );
                    }
                    return http.Response('{"data":[]}', 200);
                  })
                : null,
            rpc: (m, p) async {
              if (m == 'file.attach') return upload.future;
              if (m == 'prompt.submit') submitted.add(p['text'] as String);
              return ngD5RpcReply(m, p);
            },
          );
          await _stage(tester, draft);
          await _send(tester, image ? 'Image prompt' : 'File prompt');
          expect(ngD5Draft(tester), isEmpty);
          _editable(tester);
          await tester.enterText(
            find.byKey(ngD5Composer),
            'New attachment draft',
          );
          if (image) {
            if (rejected) {
              read.completeError(StateError('read failed'));
            } else {
              read.complete('data:image/png;base64,Zml4dHVyZQ==');
            }
          } else {
            if (rejected) {
              upload.completeError(StateError('upload failed'));
            } else {
              upload.complete(
                ngD5RpcReply('file.attach', {'name': 'file.txt'}),
              );
            }
          }
          await pumpNgD5(tester);
          expect(image ? posts : submitted.length, rejected ? 0 : 1);
          if (!image && !rejected) {
            expect(submitted.single, contains('File prompt'));
            expect(
              RegExp('@file:/gateway/file.txt').allMatches(submitted.single),
              hasLength(1),
            );
          }
          expect(ngD5Draft(tester), 'New attachment draft');
          if (rejected) {
            expect(
              draft.status,
              image
                  ? AttachmentDraftStatus.ready
                  : AttachmentDraftStatus.failed,
            );
            expect(
              f.chat.items.whereType<NgUserItem>().single.attachments,
              contains(same(draft)),
            );
          }
        },
      );
    }
    testWidgets(
      'REST composer stays editable while request waits rejected=$rejected',
      (tester) async {
        final response = Completer<http.Response>();
        var submits = 0;
        await NgD5ChatFixture.mount(
          tester,
          rest: MockClient((r) async {
            if (r.method == 'POST') {
              submits++;
              return response.future;
            }
            return http.Response('{"data":[]}', 200);
          }),
        );
        await _send(tester, 'REST prompt');
        _editable(tester);
        expect(ngD5Draft(tester), isEmpty);
        await tester.enterText(find.byKey(ngD5Composer), 'REST follow-up');
        response.complete(
          rejected
              ? http.Response('unavailable', 503)
              : http.Response(
                  'data: ${jsonEncode({
                    'choices': [
                      {
                        'delta': {'content': 'Reply'},
                      },
                    ],
                  })}\n\ndata: [DONE]\n\n',
                  200,
                ),
        );
        await pumpNgD5(tester);
        expect(submits, 1);
        expect(ngD5Draft(tester), 'REST follow-up');
      },
    );
  }
  testWidgets('leaving during REST image preparation keeps the unsent prompt', (
    tester,
  ) async {
    final read = Completer<String>();
    var posts = 0;
    final draft = _file(image: true);
    final f = await NgD5ChatFixture.mount(
      tester,
      attachments: _Attachments(draft, read: read.future),
      rest: MockClient((r) async {
        if (r.method == 'POST') posts++;
        return http.Response('{"data":[]}', 200);
      }),
    );
    await _stage(tester, draft);
    await _send(tester, 'Unsent image prompt');
    await tester.pumpWidget(const SizedBox.shrink());
    f.disposeChat();
    read.complete('data:image/png;base64,Zml4dHVyZQ==');
    await pumpNgD5(tester);
    expect(posts, 0);
    expect(
      await ComposerDraftStore.read(
        connectionId: f.gateway.connection.id,
        sessionId: 'stored',
      ),
      'Unsent image prompt',
    );
  });
}
