// Unique Classic composer regressions on the production NextGen implementation.
// Duplicate retirement mapping: docs/ng-final-test-migration-1.md.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/composer/composer_drag.dart';
import 'package:hermes_android/core/composer/os_intake.dart';
import 'package:hermes_android/core/services/attachment_draft_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/widgets/composer_drop_surface.dart';
import 'package:hermes_android/core/widgets/failure_recovery_card.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:image/image.dart' as image_lib;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d1_chat.dart';
import 'support/pump_chat_updates.dart';

const _composerKey = ValueKey('ng-composer-field');
String _composer(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(_composerKey)).controller!.text;

class _Paths extends PathProviderPlatform {
  _Paths(this.dir);
  final Directory dir;
  @override
  Future<String?> getTemporaryPath() async => dir.path;
}

/// Real files on this device for the intake tests, and a cache for drafts.
class _Files {
  _Files() {
    root = Directory.systemTemp.createTempSync('classic-intake');
    cache = Directory('${root.path}/cache')..createSync();
    notes = File('${root.path}/notes.txt')..writeAsStringSync('hello notes');
    png = image_lib.encodePng(image_lib.Image(width: 2, height: 2));
    shot = File('${root.path}/shot.png')..writeAsBytesSync(png);
    folder = Directory('${root.path}/folder')..createSync();
  }

  late final Directory root, cache, folder;
  late final File notes, shot;
  late final Uint8List png;

  List<FileSystemEntity> get staged {
    final dir = Directory('${root.path}/composer-paste');
    return dir.existsSync() ? dir.listSync() : const [];
  }
}

/// Lets real file I/O and image work (fake-async tests do not run it)
/// finish and render, without moving the clock: notices stay up. Stops once
/// [done] holds, after a few quiet rounds more.
Future<void> _drain(WidgetTester tester, {bool Function()? done}) async {
  var quiet = 0;
  for (var i = 0; i < 400 && quiet < 4; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    if (done == null ? i >= 12 : done()) quiet++;
  }
}

bool Function() _tiles(int count) =>
    () => find.byType(InputChip).evaluate().length >= count;

/// A text clipboard (the test binding has none).
void _mockTextClipboard() {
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
}

Future<void> _pasteShortcut(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
}

Widget _view(
  NgD1Chat h,
  SharedPreferences prefs, {
  NgChatController? chat,
  Future<List<Session>> Function()? loadSessions,
  void Function(String, String)? onResume,
}) => NgScope(
  connManager: ConnectionManager(prefs),
  gateway: h.gateway,
  connections: [h.gateway.connection],
  switchTo: (_) async {},
  addGateway: () async {},
  signOut: (_) async {},
  reload: () async {},
  signInAgain: () async {},
  child: NgChatView(
    chat: chat ?? h.chat,
    loadSessions: loadSessions,
    onResume: onResume,
  ),
);
Widget _app(Widget child) => MaterialApp(
  theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: child,
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': true});
    mockChatImageRecovery();
  });
  testWidgets(
    'PROBE C1 unsolicited async error Retry never resends answered history or overwrites a newer draft',
    (tester) async {
      final h = await mountNgD1Chat(
        tester,
        storedId: 'probe-parent',
        runtimeId: 'rt-1',
      );
      h.chat.debugApplyHistory([
        {'id': 1, 'role': 'user', 'content': 'Earlier question'},
        {'id': 2, 'role': 'assistant', 'content': 'Earlier answer'},
      ]);
      await tester.pumpWidget(
        ngD1App(h, ConnectionManager(await SharedPreferences.getInstance())),
      );
      await tester.pump();
      expect(find.textContaining('Earlier answer'), findsWidgets);
      h.gateway.debugEmit(
        StreamEvent(
          type: 'error',
          data: {'message': 'Upstream provider error'},
          sessionId: 'rt-1',
        ),
      );
      await pumpChatUpdates(tester);
      expect(find.byType(FailureRecoveryCard), findsOneWidget);
      await tester.enterText(find.byKey(_composerKey), 'my newer unsent draft');
      await tester.pump();
      final before = h.gateway.of('prompt.submit').length;
      await tester.tap(find.text('Retry'));
      await pumpChatUpdates(tester);
      expect(h.gateway.of('prompt.submit'), hasLength(before));
      expect(_composer(tester), 'my newer unsent draft');
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'PROBE C2 a btw.complete answer reaches the NextGen transcript once',
    (tester) async {
      final h = await mountNgD1Chat(
        tester,
        storedId: 'probe-parent',
        runtimeId: 'rt-1',
      );
      final answer = StreamEvent(
        type: 'btw.complete',
        sessionId: 'rt-1',
        data: {
          'task_id': 'btw_1',
          'question': 'q',
          'text': 'CLASSIC-SIDE-ANSWER',
        },
      );
      h.gateway.debugEmit(answer);
      h.gateway.debugEmit(answer);
      await pumpChatUpdates(tester);
      expect(find.textContaining('CLASSIC-SIDE-ANSWER'), findsOneWidget);
      expect(h.gateway.of('prompt.submit'), isEmpty);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'PROBE C4 reference completion inserts the reference and status remains reachable',
    (tester) async {
      final h = await mountNgD1Chat(
        tester,
        storedId: 'probe-parent',
        runtimeId: 'rt-1',
      );
      await tester.enterText(find.byKey(_composerKey), 'look at @fi');
      await pumpChatUpdates(tester);
      expect(find.text('@file:'), findsWidgets);
      expect(find.byType(ComposerDropSurface), findsOneWidget);
      await tester.tap(find.text('@file:').first);
      await pumpChatUpdates(tester);
      expect(_composer(tester), contains('@file:'));
      await tester.tap(find.byTooltip('Attach'));
      await pumpChatUpdates(tester);
      await tester.ensureVisible(
        find.byKey(const ValueKey('ng-composer-status')),
      );
      await tester.tap(find.byKey(const ValueKey('ng-composer-status')));
      await pumpChatUpdates(tester);
      expect(
        find.byKey(const ValueKey('composer-status-context-usage')),
        findsOneWidget,
      );
      expect(h.gateway.of('prompt.submit'), isEmpty);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'PROBE C3 embedded resume uses actual HTTP roster and never replaces its host shell',
    (tester) async {
      final old = HttpOverrides.current;
      HttpOverrides.global = null;
      final wire = (await tester.runAsync(
        () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      ))!;
      final requests = <Uri>[];
      wire.listen((request) async {
        requests.add(request.uri);
        expect(request.method, 'GET');
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'sessions': [
              {
                'id': 'other-chat',
                'title': 'Other chat',
                'model': 'm',
                'source': 'cli',
                'message_count': 1,
                'started_at': 1700000000,
              },
            ],
            'has_more': false,
          }),
        );
        await request.response.close();
      });
      final dashboard = DashboardClient(
        host: '127.0.0.1',
        port: wire.port,
        proxied: true,
      );
      final gateway = NgD1Gateway(dashboard);
      final original = NgChatController(gateway, sessionId: 'embedded-chat')
        ..runtimeId = 'rt-1';
      final h = NgD1Chat(gateway, original, []);
      final shown = ValueNotifier<NgChatController>(original);
      final controllers = [original];
      final prefs = await SharedPreferences.getInstance();
      try {
        await tester.pumpWidget(
          _app(
            Scaffold(
              body: Row(
                children: [
                  const SizedBox(width: 120, child: Text('WORKSPACE-SHELL')),
                  Expanded(
                    child: ValueListenableBuilder<NgChatController>(
                      valueListenable: shown,
                      builder: (_, chat, _) => _view(
                        h,
                        prefs,
                        chat: chat,
                        loadSessions: () => gateway.sessionApi.getSessions(),
                        onResume: (id, title) {
                          final next = NgChatController(
                            gateway,
                            sessionId: id,
                            title: title,
                          );
                          controllers.add(next);
                          shown.value = next;
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.enterText(find.byKey(_composerKey), '/resume');
        await tester.pump();
        await tester.tap(
          find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Send'),
        );
        for (
          var i = 0;
          i < 100 && find.text('Other chat').evaluate().isEmpty;
          i++
        ) {
          await tester.pump();
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        }
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Other chat'), findsOneWidget);
        await tester.tap(find.text('Other chat'));
        await pumpChatUpdates(tester);
        expect(find.text('WORKSPACE-SHELL'), findsOneWidget);
        expect(shown.value.storedId, 'other-chat');
        expect(
          tester.widget<NgChatView>(find.byType(NgChatView)).chat,
          same(shown.value),
        );
        expect(requests.any((uri) => uri.path == '/api/sessions'), isTrue);
        expect(gateway.of('prompt.submit'), isEmpty);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        for (final chat in controllers) {
          chat.dispose();
        }
        gateway.dispose();
        shown.dispose();
        await tester.runAsync(() => wire.close(force: true));
        HttpOverrides.global = old;
      }
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'resume without a host open path preserves the shell and the unsent line',
    (tester) async {
      final h = await mountNgD1Chat(
        tester,
        storedId: 'probe-parent',
        runtimeId: 'rt-1',
      );
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Row(
              children: [
                const SizedBox(width: 120, child: Text('WORKSPACE-SHELL')),
                Expanded(
                  child: _view(h, await SharedPreferences.getInstance()),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.enterText(find.byKey(_composerKey), '/resume');
      await tester.pump();
      await tester.tap(
        find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Send'),
      );
      await pumpChatUpdates(tester);
      expect(find.text('Resume a chat'), findsNothing);
      expect(find.text('WORKSPACE-SHELL'), findsOneWidget);
      expect(_composer(tester), '/resume');
      expect(find.textContaining('session list'), findsOneWidget);
      expect(h.gateway.of('prompt.submit'), isEmpty);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  group('unique intake contracts', () {
    late _Files files;
    late PathProviderPlatform paths;
    setUp(() {
      files = _Files();
      paths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(files.root);
      _mockTextClipboard();
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
      PathProviderPlatform.instance = paths;
      debugClipboardAttachmentReader = null;
      files.root.deleteSync(recursive: true);
    });
    Future<NgD1Chat> intake(WidgetTester tester) => mountNgD1Chat(
      tester,
      storedId: 'probe-parent',
      runtimeId: 'rt-1',
      attachmentService: AttachmentDraftService(
        cacheDirectoryProvider: () async => files.cache,
      ),
    );
    testWidgets(
      'a pasted device file becomes a draft without consuming other text; a directory remains literal',
      (tester) async {
        final h = await intake(tester);
        final editable = find.descendant(
          of: find.byKey(_composerKey),
          matching: find.byType(EditableText),
        );
        await tester.enterText(find.byKey(_composerKey), 'see ');
        await tester.pump();
        await Clipboard.setData(ClipboardData(text: files.notes.path));
        await tester
            .state<EditableTextState>(editable)
            .pasteText(SelectionChangedCause.toolbar);
        await _drain(
          tester,
          done: () => _tiles(1)() && _composer(tester) == 'see ',
        );
        expect(find.byType(InputChip), findsOneWidget);
        expect(_composer(tester), 'see ');
        await Clipboard.setData(ClipboardData(text: files.folder.path));
        await tester
            .state<EditableTextState>(editable)
            .pasteText(SelectionChangedCause.toolbar);
        await _drain(tester);
        expect(_composer(tester), 'see ${files.folder.path}');
        expect(_composer(tester), isNot(contains('@folder:')));
        expect(find.byType(InputChip), findsOneWidget);
        expect(h.gateway.of('prompt.submit'), isEmpty);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
    testWidgets(
      'while a reply runs text paste preserves editor identity and does not stage a clipboard bitmap',
      (tester) async {
        debugClipboardAttachmentReader = () async =>
            ClipboardAttachment(image: files.png);
        final h = await intake(tester);
        final editable = find.descendant(
          of: find.byKey(_composerKey),
          matching: find.byType(EditableText),
        );
        final state = tester.state<EditableTextState>(editable);
        await tester.enterText(find.byKey(_composerKey), 'first');
        await tester.pump();
        await tester.tap(
          find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Send'),
        );
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(h.gateway.of('prompt.submit').map((c) => c.params['text']), [
          'first',
        ]);
        expect(h.chat.running, isTrue);
        expect(tester.state<EditableTextState>(editable), same(state));
        await Clipboard.setData(const ClipboardData(text: 'typed while busy'));
        await _pasteShortcut(tester);
        await _drain(tester);
        expect(_composer(tester), 'typed while busy');
        expect(find.byType(InputChip), findsNothing);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
    testWidgets(
      'a gateway file dragged from Files inserts an exact reference, not a device attachment or send',
      (tester) async {
        final h = await intake(tester);
        tester
            .widget<ComposerDropSurface>(find.byType(ComposerDropSurface))
            .onDrop(
              const ComposerDrag(
                path: '/srv/app/main.py',
                directory: false,
                onGateway: true,
              ),
            );
        await _drain(tester);
        expect(_composer(tester), contains('@file:'));
        expect(_composer(tester), contains('/srv/app/main.py'));
        expect(
          find
              .byType(ListView)
              .evaluate()
              .where(
                (e) =>
                    (e.widget as ListView).scrollDirection == Axis.horizontal,
              ),
          isEmpty,
        );
        expect(h.gateway.of('prompt.submit'), isEmpty);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  });
}
