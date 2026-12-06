import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/attachment_draft.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/core/services/attachment_draft_service.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
import 'package:hermes_android/core/widgets/voice_composer_controls.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_voice_composer_adapter.dart';
import 'support/fake_voice_recorder.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;
import 'support/ng_migration_d2_chat_chat.dart';

const _composer = ValueKey('ng-composer-field');
final _longText = 'pasted line\r\n' * 251;

class _PasteFiles extends AttachmentDraftService {
  Completer<void>? gate;
  Completer<void>? removeGate;
  bool fail = false;
  final texts = <String, String>{};
  final drafts = <String, AttachmentDraft>{};
  final removed = <String>[];
  int calls = 0;

  @override
  Future<AttachmentDraft> preparePastedText({
    required String text,
    required Iterable<AttachmentDraft> existingDrafts,
  }) async {
    calls++;
    await gate?.future;
    if (fail) throw StateError('test write failed');
    final id = 'paste-$calls';
    texts[id] = text;
    final draft = AttachmentDraft(
      id: id,
      cachedPath: '/fixture/$id.txt',
      name: existingDrafts.isEmpty
          ? 'paste.txt'
          : 'paste-${existingDrafts.length + 1}.txt',
      byteLength: utf8.encode(text).length,
      mediaType: 'text/plain',
      kind: AttachmentDraftKind.genericFile,
    );
    drafts[draft.name] = draft;
    validateRemoteDrafts([...existingDrafts, draft]);
    return draft;
  }

  @override
  Future<String> readDataUrl(AttachmentDraft draft) async =>
      'data:text/plain;base64,${base64Encode(utf8.encode(texts[draft.id]!))}';

  @override
  Future<void> removeCachedFile(AttachmentDraft draft) async {
    removed.add(draft.id);
    await removeGate?.future;
  }
}

typedef _Upload =
    Future<AttachmentUploadReceipt> Function({
      required AttachmentDraft draft,
      required String dataUrl,
    });
typedef _Submit = Future<void> Function(String text);

class _RestGateway extends NextGenGateway {
  _RestGateway(super.connection, {super.restHttpClient});

  @override
  bool get isRestOnly => true;
}

NgD2ChatGateway _owner() =>
    NgD2ChatGateway(connection: ngD2ChatConnection('paste-test'));

Future<void> _pumpChat(
  WidgetTester tester,
  _PasteFiles files, {
  bool remote = true,
  String? initialText,
  _Upload? upload,
  _Submit? submit,
  NgD2ChatGateway? controller,
  FakeVoiceComposerAdapter? voice,
}) async {
  final gateway = remote
      ? (controller ?? _owner())
      : _RestGateway(
          ngD2ChatConnection('paste-test'),
          restHttpClient: MockClient(
            (_) async => http.Response('{"data":[]}', 200),
          ),
        );
  if (gateway is NgD2ChatGateway) {
    gateway.rpc = (method, params) async {
      if (method == 'session.resume') {
        return {'session_id': 'rt-paste-session', 'running': false};
      }
      if (method == 'file.attach') {
        expect(params['session_id'], 'rt-paste-session');
        final draft = files.drafts[params['name']]!;
        final receipt = upload == null
            ? AttachmentUploadReceipt(
                refText: '@file:/attachments/${draft.name}',
              )
            : await upload(draft: draft, dataUrl: params['data_url'] as String);
        return {'attached': true, 'ref_text': receipt.refText};
      }
      if (method == 'prompt.submit') {
        expect(params['session_id'], 'rt-paste-session');
        if (submit != null) {
          await submit(AndroidPromptContext.userText(params['text'] as String));
        }
        gateway.event('message.start', 'rt-paste-session');
        gateway.event('message.complete', 'rt-paste-session', {
          'text': 'Done.',
        });
        return {'status': 'started'};
      }
      return {};
    };
  }
  final chat = NgChatController(
    gateway,
    sessionId: 'paste-session',
    title: 'Paste chat',
    attachmentService: files,
    initialText: initialText,
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    chat.dispose();
    if (controller == null) gateway.dispose();
  });
  await chat.open();
  await mountD2Chat(tester, chat, voice: voice);
}

TextEditingController _controller(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(_composer).last).controller!;

Future<void> _paste(WidgetTester tester, String text) async {
  await tester.showKeyboard(find.byKey(_composer).last);
  await Clipboard.setData(ClipboardData(text: text));
  await tester
      .state<EditableTextState>(find.byType(EditableText).last)
      .pasteText(SelectionChangedCause.toolbar);
  await tester.pump();
}

Future<String?> _savedDraft(WidgetTester tester) async {
  final observer =
      tester.state(find.byType(NgChatView)) as WidgetsBindingObserver;
  observer.didChangeAppLifecycleState(AppLifecycleState.paused);
  final saved = await ComposerDraftStore.read(
    connectionId: 'paste-test',
    sessionId: 'paste-session',
  );
  observer.didChangeAppLifecycleState(AppLifecycleState.resumed);
  return saved;
}

Future<NavigatorState> _pushSibling(
  WidgetTester tester,
  NgD2ChatGateway owner,
) async {
  final context = tester.element(find.byType(NgChatView));
  final navigator = Navigator.of(context);
  final scope = NgScope.of(context);
  final chat = NgChatController(
    owner,
    sessionId: 'paste-session',
    title: 'Paste chat',
    attachmentService: _PasteFiles(),
  )..runtimeId = 'rt-paste-session';
  addTearDown(chat.dispose);
  unawaited(
    navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => NgScope(
          connManager: scope.connManager,
          gateway: owner,
          connections: scope.connections,
          switchTo: scope.switchTo,
          addGateway: scope.addGateway,
          signOut: scope.signOut,
          reload: scope.reload,
          signInAgain: scope.signInAgain,
          child: NgChatView(
            chat: chat,
            voiceComposerAdapter: FakeVoiceComposerAdapter(),
            voiceRecorder: FakeRecorder(),
          ),
        ),
      ),
    ),
  );
  await pumpD2Chat(tester);
  return navigator;
}

void main() {
  setUp(mockChatImageRecovery);
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    String? clipboard;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String;
          }
          if (call.method == 'Clipboard.getData') {
            return {'text': clipboard};
          }
          if (call.method == 'Clipboard.hasStrings') {
            return {'value': clipboard?.isNotEmpty == true};
          }
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  testWidgets(
    'toolbar paste stages exact text, keeps instructions and uploads before one submit',
    (tester) async {
      final files = _PasteFiles();
      final operations = <String>[];
      await _pumpChat(
        tester,
        files,
        initialText: 'Explain  please',
        upload: ({required draft, required dataUrl}) async {
          operations.add('upload:${draft.name}');
          expectSync(
            utf8.decode(base64Decode(dataUrl.split(',').last)),
            _longText,
          );
          expectSync(draft.mediaType, 'text/plain');
          return const AttachmentUploadReceipt(
            refText: '@file:/server/paste-7.txt',
          );
        },
        submit: (text) async {
          operations.add(text);
        },
      );
      _controller(tester).selection = const TextSelection.collapsed(offset: 8);
      await _paste(tester, _longText);
      await pumpD2Chat(tester);
      expect(files.texts.values.single, _longText);
      expect(find.text('paste.txt'), findsOneWidget);
      expect(_controller(tester).text, 'Explain  please');
      expect(operations, isEmpty);
      await tester.tap(find.byTooltip('Send'));
      await pumpD2Chat(tester);
      expect(operations, [
        'upload:paste.txt',
        '@file:/server/paste-7.txt\n\nExplain  please',
      ]);
      expect(await _savedDraft(tester), isNull);
    },
  );

  testWidgets('short and exactly 3000-character pastes remain inline', (
    tester,
  ) async {
    final files = _PasteFiles();
    await _pumpChat(tester, files);
    await _paste(tester, 'x' * 3000);
    await pumpD2Chat(tester);
    expect(files.calls, 0);
    expect(_controller(tester).text, 'x' * 3000);
    expect(find.byType(InputChip), findsNothing);
  });

  testWidgets('repeated large pastes become separate removable attachments', (
    tester,
  ) async {
    final files = _PasteFiles();
    await _pumpChat(tester, files);
    await _paste(tester, _longText);
    await pumpD2Chat(tester);
    await _paste(tester, 'other line\n' * 300);
    await pumpD2Chat(tester);
    expect(find.text('paste.txt'), findsOneWidget);
    expect(find.text('paste-2.txt'), findsOneWidget);
    expect(_controller(tester).text, isEmpty);
    tester.widget<InputChip>(find.byType(InputChip).first).onDeleted!();
    await pumpD2Chat(tester);
    expect(find.text('paste.txt'), findsNothing);
    final saved = await _savedDraft(tester);
    expect(
      saved,
      isNotNull,
      reason: 'the remaining unsent paste must survive restart',
    );
    expect(saved, isNot(contains(_longText)));
    expect(saved, contains('other line\n' * 300));
    expect(files.removed, contains('paste-1'));
  });

  testWidgets(
    'preparation failure keeps all pasted text inline and reports fallback',
    (tester) async {
      final files = _PasteFiles()..fail = true;
      await _pumpChat(tester, files, initialText: 'Notes: ');
      await _paste(tester, _longText);
      await pumpD2Chat(tester);
      expect(_controller(tester).text, 'Notes: $_longText');
      expect(find.byType(InputChip), findsNothing);
      expect(find.textContaining('test write failed'), findsOneWidget);
      expect(await _savedDraft(tester), 'Notes: $_longText');
    },
  );

  for (final newer in ['Newer draft', '']) {
    testWidgets('a newer edit wins while cache preparation waits: "$newer"', (
      tester,
    ) async {
      final files = _PasteFiles()..gate = Completer<void>();
      await _pumpChat(tester, files, initialText: 'Before paste');
      final oldSend = tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
          )
          .onPressed!;
      await _paste(tester, _longText);
      expect(_controller(tester).text, 'Before paste$_longText');
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded),
            )
            .onPressed,
        isNull,
      );
      oldSend();
      await tester.enterText(find.byKey(_composer).last, newer);
      files.gate!.complete();
      await pumpD2Chat(tester);
      expect(_controller(tester).text, newer);
      expect(find.byType(InputChip), findsNothing);
      expect(files.removed, ['paste-1']);
      expect(await _savedDraft(tester) ?? '', newer);
    });
  }

  testWidgets(
    'leaving during preparation retains inline text and cleans late file',
    (tester) async {
      final files = _PasteFiles()..gate = Completer<void>();
      await _pumpChat(tester, files);
      await _paste(tester, _longText);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      files.gate!.complete();
      await tester.pump();
      expect(files.removed, ['paste-1']);
      await _pumpChat(tester, _PasteFiles());
      expect(_controller(tester).text, _longText);
    },
  );

  testWidgets(
    'unsent attachment content is recoverable inline on chat reopen',
    (tester) async {
      final files = _PasteFiles();
      await _pumpChat(tester, files, initialText: 'Explain this');
      await _paste(tester, _longText);
      await pumpD2Chat(tester);
      await tester.enterText(
        find.byKey(_composer).last,
        'Keep this instruction',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await _pumpChat(tester, _PasteFiles());
      expect(_controller(tester).text, 'Keep this instruction\n\n$_longText');
      expect(find.byType(InputChip), findsNothing);
    },
  );

  testWidgets(
    'Android keyboard editing update replaces only the selected text',
    (tester) async {
      final files = _PasteFiles();
      await _pumpChat(tester, files, initialText: 'Before replace after');
      await tester.showKeyboard(find.byKey(_composer).last);
      _controller(tester).selection = const TextSelection(
        baseOffset: 14,
        extentOffset: 7,
      );
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: 'Before $_longText after',
          selection: TextSelection.collapsed(offset: 7 + _longText.length),
        ),
      );
      await pumpD2Chat(tester);
      expect(files.texts.values.single, _longText);
      expect(_controller(tester).text, 'Before  after');
      expect(find.text('paste.txt'), findsOneWidget);
    },
  );

  testWidgets('retyping identical text revokes an older conversion', (
    tester,
  ) async {
    final files = _PasteFiles()..gate = Completer<void>();
    await _pumpChat(tester, files);
    await _paste(tester, _longText);
    await tester.enterText(find.byKey(_composer).last, 'Intermediate edit');
    await tester.enterText(find.byKey(_composer).last, _longText);
    files.gate!.complete();
    await pumpD2Chat(tester);
    expect(_controller(tester).text, _longText);
    expect(find.byType(InputChip), findsNothing);
    expect(files.removed, ['paste-1']);
  });

  testWidgets('failed upload retains the paste and does not submit a prompt', (
    tester,
  ) async {
    final files = _PasteFiles();
    var submits = 0;
    await _pumpChat(
      tester,
      files,
      upload: ({required draft, required dataUrl}) async {
        throw StateError('test upload failed');
      },
      submit: (text) async {
        submits++;
      },
    );
    await _paste(tester, _longText);
    await pumpD2Chat(tester);
    await tester.tap(find.byTooltip('Send'));
    await pumpD2Chat(tester);
    expect(submits, 0);
    expect(files.removed, isEmpty);
    expect(find.text('paste.txt'), findsOneWidget);
    expect(await _savedDraft(tester), _longText);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await _pumpChat(tester, _PasteFiles());
    expect(_controller(tester).text, _longText);
  });

  testWidgets('leaving during upload preserves the unsent paste inline', (
    tester,
  ) async {
    final files = _PasteFiles();
    final upload = Completer<AttachmentUploadReceipt>();
    var submits = 0;
    await _pumpChat(
      tester,
      files,
      upload: ({required draft, required dataUrl}) => upload.future,
      submit: (text) async {
        submits++;
      },
    );
    await _paste(tester, _longText);
    await pumpD2Chat(tester);
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    upload.complete(
      const AttachmentUploadReceipt(refText: '@file:/server/paste.txt'),
    );
    await tester.pump();
    expect(submits, 0);
    await _pumpChat(tester, _PasteFiles());
    expect(_controller(tester).text, _longText);
  });

  for (final instruction in ['', 'Explain this']) {
    testWidgets(
      'detached explicit admission rejection recovers paste with instruction length ${instruction.length}',
      (tester) async {
        final owner = _owner();
        addTearDown(owner.dispose);
        final gate = Completer<void>();
        var attempts = 0;
        await _pumpChat(
          tester,
          _PasteFiles(),
          controller: owner,
          submit: (text) {
            attempts++;
            return gate.future;
          },
        );
        if (instruction.isNotEmpty) {
          await tester.enterText(find.byKey(_composer).last, instruction);
        }
        await _paste(tester, _longText);
        await pumpD2Chat(tester);
        await tester.tap(find.byTooltip('Send'));
        await pumpD2Chat(tester);
        expect(attempts, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        gate.completeError(
          JsonRpcError(
            'prompt.submit',
            'rejected before admission',
            reason: 'rejected',
          ),
        );
        await pumpD2Chat(tester);
        final expected = [
          instruction,
          _longText,
        ].where((part) => part.isNotEmpty).join('\n\n');
        expect(
          await ComposerDraftStore.read(
            connectionId: 'paste-test',
            sessionId: 'paste-session',
          ),
          expected,
        );
        await _pumpChat(tester, _PasteFiles(), controller: owner);
        expect(_controller(tester).text, expected);
        expect(find.byType(InputChip), findsNothing);
        expect(attempts, 1);
      },
    );
  }

  testWidgets(
    'mounted explicit admission rejection restores paste inline without a duplicate attachment',
    (tester) async {
      final gate = Completer<void>();
      await _pumpChat(tester, _PasteFiles(), submit: (text) => gate.future);
      await _paste(tester, _longText);
      await pumpD2Chat(tester);
      await tester.tap(find.byTooltip('Send'));
      await pumpD2Chat(tester);
      gate.completeError(
        JsonRpcError('prompt.submit', 'not admitted', reason: 'rejected'),
      );
      await pumpD2Chat(tester);
      expect(_controller(tester).text, _longText);
      expect(find.byType(InputChip), findsNothing);
      expect(await _savedDraft(tester), _longText);
    },
  );

  for (final newer in ['New sibling draft', '']) {
    testWidgets(
      'held removal cannot reclaim a sibling writer (clear=${newer.isEmpty})',
      (tester) async {
        final owner = _owner();
        addTearDown(owner.dispose);
        final files = _PasteFiles();
        await _pumpChat(
          tester,
          files,
          controller: owner,
          initialText: 'Old route instructions',
        );
        await _paste(tester, _longText);
        await pumpD2Chat(tester);
        files.removeGate = Completer<void>();
        tester.widget<InputChip>(find.byType(InputChip)).onDeleted!();
        await tester.pump();
        final navigator = await _pushSibling(tester, owner);
        expect(find.byType(NgChatView, skipOffstage: false), findsNWidgets(2));
        await tester.enterText(
          find.byKey(_composer).last,
          'Intermediate sibling edit',
        );
        await tester.enterText(find.byKey(_composer).last, newer);
        files.removeGate!.complete();
        await pumpD2Chat(tester);
        expect(_controller(tester).text, newer);
        navigator.pop();
        await pumpD2Chat(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(
          await ComposerDraftStore.read(
                connectionId: 'paste-test',
                sessionId: 'paste-session',
              ) ??
              '',
          newer,
        );
        await _pumpChat(tester, _PasteFiles(), controller: owner);
        expect(_controller(tester).text, newer);
      },
    );
  }

  testWidgets('voice start is unavailable throughout held paste preparation', (
    tester,
  ) async {
    final voice = FakeVoiceComposerAdapter();
    final files = _PasteFiles()..gate = Completer<void>();
    await _pumpChat(tester, files, voice: voice);
    final staleStart = tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.mic_none))
        .onPressed!;
    await _paste(tester, _longText);
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.mic_none))
          .onPressed,
      isNull,
    );
    staleStart();
    await tester.pump();
    expect(voice.listenCount, 0);
    files.gate!.complete();
    await pumpD2Chat(tester);
    expect(_controller(tester).text, '');
    expect(find.text('paste.txt'), findsOneWidget);
    await tester.tap(find.byTooltip('Dictate'));
    await tester.pump();
    await tester.tap(find.byKey(VoiceComposerIndicator.cancelKey));
    await pumpD2Chat(tester);
    expect(_controller(tester).text, '');
    expect(find.text('paste.txt'), findsOneWidget);
  });

  for (final newer in ['New draft after send', '']) {
    testWidgets(
      'detached rejection cannot resurrect paste over a newer draft (clear=${newer.isEmpty})',
      (tester) async {
        final owner = _owner();
        addTearDown(owner.dispose);
        final gate = Completer<void>();
        await _pumpChat(
          tester,
          _PasteFiles(),
          controller: owner,
          submit: (text) => gate.future,
        );
        await _paste(tester, _longText);
        await pumpD2Chat(tester);
        await tester.tap(find.byTooltip('Send'));
        await pumpD2Chat(tester);
        await tester.enterText(find.byKey(_composer).last, 'Intermediate edit');
        await tester.enterText(find.byKey(_composer).last, newer);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        gate.completeError(
          JsonRpcError('prompt.submit', 'not admitted', reason: 'rejected'),
        );
        await pumpD2Chat(tester);
        expect(
          await ComposerDraftStore.read(
                connectionId: 'paste-test',
                sessionId: 'paste-session',
              ) ??
              '',
          newer,
        );
        await _pumpChat(tester, _PasteFiles(), controller: owner);
        expect(_controller(tester).text, newer);
      },
    );

    testWidgets(
      'explicit admission rejection respects a still-mounted sibling writer (clear=${newer.isEmpty})',
      (tester) async {
        final owner = _owner();
        addTearDown(owner.dispose);
        final gate = Completer<void>();
        await _pumpChat(
          tester,
          _PasteFiles(),
          controller: owner,
          submit: (text) => gate.future,
        );
        await _paste(tester, _longText);
        await pumpD2Chat(tester);
        await tester.tap(find.byTooltip('Send'));
        await pumpD2Chat(tester);
        final navigator = await _pushSibling(tester, owner);
        expect(find.byType(NgChatView, skipOffstage: false), findsNWidgets(2));
        await tester.enterText(
          find.byKey(_composer).last,
          'Intermediate sibling edit',
        );
        await tester.enterText(find.byKey(_composer).last, newer);
        gate.completeError(
          JsonRpcError('prompt.submit', 'not admitted', reason: 'rejected'),
        );
        await pumpD2Chat(tester);
        expect(_controller(tester).text, newer);
        navigator.pop();
        await pumpD2Chat(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(
          await ComposerDraftStore.read(
                connectionId: 'paste-test',
                sessionId: 'paste-session',
              ) ??
              '',
          newer,
        );
      },
    );
  }

  testWidgets(
    'lost acknowledgement after dispatch never restores or automatically resubmits a paste',
    (tester) async {
      final gate = Completer<void>();
      var submits = 0;
      await _pumpChat(
        tester,
        _PasteFiles(),
        submit: (text) {
          submits++;
          return gate.future;
        },
      );
      await _paste(tester, _longText);
      await pumpD2Chat(tester);
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      gate.completeError(StateError('socket closed after send'));
      await pumpD2Chat(tester);
      expect(submits, 1);
      expect(_controller(tester).text, '');
      expect(find.byType(InputChip), findsNothing);
      expect(await _savedDraft(tester), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpD2Chat(tester);
      expect(submits, 1);
    },
  );

  for (final whitespace in [' ' * 3001, '\r\n' * 1501]) {
    testWidgets(
      'whitespace-only paste survives durable reopen (${whitespace.codeUnitAt(0)})',
      (tester) async {
        await _pumpChat(tester, _PasteFiles());
        await _paste(tester, whitespace);
        await pumpD2Chat(tester);
        expect(find.text('paste.txt'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(
          await ComposerDraftStore.read(
            connectionId: 'paste-test',
            sessionId: 'paste-session',
          ),
          whitespace,
        );
        await _pumpChat(tester, _PasteFiles());
        expect(_controller(tester).text, whitespace);
        await tester.enterText(find.byKey(_composer).last, '');
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(
          await ComposerDraftStore.read(
            connectionId: 'paste-test',
            sessionId: 'paste-session',
          ),
          isNull,
        );
      },
    );
  }

  testWidgets('REST and programmatic draft hydration never stage a paste', (
    tester,
  ) async {
    final rest = _PasteFiles();
    await _pumpChat(tester, rest, remote: false);
    await _paste(tester, _longText);
    await pumpD2Chat(tester);
    expect(rest.calls, 0);
    expect(_controller(tester).text, _longText);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final remote = _PasteFiles();
    await _pumpChat(tester, remote);
    expect(_controller(tester).text, _longText);
    expect(remote.calls, 0);
  });
}
