import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/projects_root_screen.dart';
import 'package:hermes_android/core/utils/android_prompt_context.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/services/remote_files_client.dart';
import 'package:hermes_android/core/widgets/project_detail_screen.dart';
import 'package:hermes_android/core/widgets/projects_pane.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/markdown_file_fixture.dart';
import 'support/mtls_fixture.dart';
import 'support/project_wire_peer.dart';
import 'support/strict_authority_gateway.dart';

SavedConnection _connection({String id = 'c1', String profile = 'work'}) =>
    SavedConnection(
      id: id,
      label: profile,
      host: 'gateway.example',
      port: 443,
      apiKey: '',
      useHttps: true,
      desktopGatewayUrl: 'https://gateway.example/hermes',
      dashboardPrefix: '/hermes',
      dashboardProxied: true,
      gatewayProfile: profile,
      singleLogin: true,
      signInMethod: 'none',
    );

final _openGateways = <_Gateway>[];

void _projectWidgets(
  String name,
  WidgetTesterCallback body, {
  TestVariant<Object?> variant = const DefaultTestVariant(),
}) {
  testWidgets(name, (tester) async {
    try {
      await body(tester);
    } catch (_) {
      for (final gateway in _openGateways) {
        debugPrint(
          'Project peer: ${gateway.state.reason}; '
          '${gateway.peer.requests}; ${gateway.peer.frames}',
        );
      }
      rethrow;
    } finally {
      await _close(tester, _openGateways.toList());
    }
  }, variant: variant);
}

class _Gateway extends NextGenGateway {
  _Gateway._(this.peer) : super(peer.connection) {
    _openGateways.add(this);
    start(); // Create the real HTTP/WS attempt in runAsync's root zone.
  }
  final ProjectWirePeer peer;
  static Future<_Gateway> launch(
    SavedConnection connection, {
    MarkdownDashboardFixture? markdown,
    bool authority = true,
  }) async => (await TestWidgetsFlutterBinding.instance.runAsync(
    () async => _Gateway._(
      await ProjectWirePeer.start(
        connection,
        markdown: markdown,
        authority: authority,
      ),
    ),
  ))!;
  List<({String method, Map<String, dynamic> params})> get wireCalls =>
      peer.wireCalls;
  int reads(String method) => peer.reads(method);
  Future<void> close() async {
    dispose();
    await peer.close();
    _openGateways.remove(this);
  }

  Completer<void> get created => peer.created;
  Completer<void>? get listGate => peer.listGate;
  set listGate(Completer<void>? value) => peer.listGate = value;
  Completer<void>? get treeGate => peer.treeGate;
  set treeGate(Completer<void>? value) => peer.treeGate = value;
  Completer<void>? get detailGate => peer.detailGate;
  set detailGate(Completer<void>? value) => peer.detailGate = value;
  Completer<void>? get createGate => peer.createGate;
  set createGate(Completer<void>? value) => peer.createGate = value;
  Completer<void>? get connectionGate => peer.connectionGate;
  set connectionGate(Completer<void>? value) => peer.connectionGate = value;
  Object? get createError => peer.createError;
  set createError(Object? value) => peer.createError = value;
  String? get actualCwd => peer.actualCwd;
  set actualCwd(String? value) => peer.actualCwd = value;
  bool get folderless => peer.folderless;
  set folderless(bool value) => peer.folderless = value;
  bool get empty => peer.empty;
  set empty(bool value) => peer.empty = value;
  bool get includeFolderless => peer.includeFolderless;
  set includeFolderless(bool value) => peer.includeFolderless = value;
  bool get unsupported => peer.unsupported;
  set unsupported(bool value) => peer.unsupported = value;
  int get count => peer.count;
  set count(int value) => peer.count = value;
  @override
  RemoteFilesClient createFilesClient({
    String? sessionId,
    int? maxDownloadBytes,
  }) => RemoteFilesClient.fromConnection(
    connection,
    sessionId: sessionId,
    maxDownloadBytes: maxDownloadBytes,
    httpClient: MockClient(peer.markdown!.respond),
  );
}

Future<void> _until(bool Function() predicate) async {
  final limit = DateTime.now().add(const Duration(seconds: 5));
  while (!predicate() && DateTime.now().isBefore(limit)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(predicate(), true, reason: 'physical protocol condition');
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _app(
  WidgetTester tester,
  ValueNotifier<NextGenGateway> selected, {
  bool main = false,
  Locale locale = const Locale('en'),
  double textScale = 1,
}) async {
  await tester.runAsync(selected.value.connected);
  final prefs = await SharedPreferences.getInstance();
  final manager = ConnectionManager(prefs);
  await tester.pumpWidget(
    ValueListenableBuilder<NextGenGateway>(
      valueListenable: selected,
      builder: (_, gateway, _) => MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: NgLocalizationScope(
            child: NgScope(
              connManager: manager,
              gateway: gateway,
              connections: [gateway.connection],
              switchTo: (_) async {},
              addGateway: () async {},
              signOut: (_) async {},
              reload: () async {},
              signInAgain: () async {},
              child: child!,
            ),
          ),
        ),
        home: main ? const NgMainPage() : NgMorePage(onOpenSession: (_) {}),
      ),
    ),
  );
  await _frames(tester);
  if (main &&
      find.byKey(const Key('ng-brand-new-chat')).evaluate().isNotEmpty) {
    expect(find.byKey(const Key('ng-brand-new-chat')), findsOneWidget);
    await tester.tap(find.byKey(const Key('ng-brand-new-chat')));
    await _frames(tester);
  }
}

Future<void> _openMore(WidgetTester tester) async {
  final more = find.text('More');
  // The desktop sidebar is already docked; phones need to open the drawer.
  if (more.hitTestable().evaluate().isEmpty) {
    await tester.tap(find.byKey(const Key('ng-sidebar-button')));
    await _frames(tester);
  }
  await tester.tap(more.hitTestable());
  await _frames(tester);
}

Future<void> _browse(WidgetTester tester, {bool main = false}) async {
  if (main) await _openMore(tester);
  await tester.tap(find.text('Projects'));
  await _frames(tester);
  expect(find.byType(ProjectsPane), findsOneWidget);
  expect(find.byType(ProjectsRootScreen), findsNothing);
}

Future<void> _detail(WidgetTester tester, NextGenGateway gateway) async {
  await tester.tap(find.text('${gateway.profile} project'));
  await _frames(tester);
  expect(find.byType(ProjectDetailScreen), findsOneWidget);
}

Future<void> _close(WidgetTester tester, List<_Gateway> gateways) async {
  await tester.pumpWidget(const SizedBox());
  for (final gateway in gateways) {
    await tester.runAsync(gateway.close);
  }
  await _frames(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? previousHttp;
  setUp(() {
    previousHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    nextGenOpenRequest.value = null;
    nextGenNotificationAnswer.value = null;
  });

  tearDown(() {
    HttpOverrides.global = previousHttp;
  });

  _projectWidgets(
    'new chat greeting offers a project picker without replacing its draft',
    (tester) async {
      final gateway = await _Gateway.launch(_connection());
      await _app(tester, ValueNotifier(gateway), main: true);
      expect(find.byKey(const Key('nextgen-project-picker')), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'Keep this draft');
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      await tester.tap(find.byKey(const Key('nextgen-project-picker')));
      await _frames(tester);
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<String>, 'work project'),
      );
      await _frames(tester);
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat,
        same(chat),
      );
      expect(chat.workingDirectory, '/srv/work/project');
      expect(find.text('Keep this draft'), findsOneWidget);
      expect(gateway.reads('session.create'), 0);
      await _close(tester, [gateway]);
    },
  );

  _projectWidgets(
    'picker send is explicit, hides after create and excludes folderless projects',
    (tester) async {
      final gateway = (await _Gateway.launch(_connection()))
        ..includeFolderless = true;
      await _app(tester, ValueNotifier(gateway), main: true);
      await tester.tap(find.byKey(const Key('nextgen-project-picker')));
      await _frames(tester);
      expect(find.text('No folder'), findsNothing);
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<String>, 'work project'),
      );
      await _frames(tester);
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(await tester.runAsync(() => chat.send('Run pwd')), isTrue);
      await _frames(tester);
      expect(find.byKey(const Key('nextgen-project-picker')), findsNothing);
      expect(chat.startIn('/wrong'), isFalse);
      final params = gateway.wireCalls
          .singleWhere((c) => c.method == 'session.create')
          .params;
      expect(params['cwd'], '/srv/work/project');
      expect(params['cwd_explicit'], true);
      await _close(tester, [gateway]);
    },
  );

  _projectWidgets('Home clears a pending cwd and sends neither cwd field', (
    tester,
  ) async {
    final gateway = await _Gateway.launch(_connection());
    await _app(tester, ValueNotifier(gateway), main: true);
    final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
    expect(chat.startIn('/srv/work/project/'), true);
    await _frames(tester);
    expect(
      find.text('work project'),
      findsOneWidget,
      reason: 'trailing slash matches project',
    );
    await tester.tap(find.byKey(const Key('nextgen-project-picker')));
    await _frames(tester);
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'Home'));
    await _frames(tester);
    expect(chat.workingDirectory, isNull);
    await tester.runAsync(() => chat.send('Home prompt'));
    final params = gateway.wireCalls
        .singleWhere((c) => c.method == 'session.create')
        .params;
    expect(params.containsKey('cwd'), false);
    expect(params.containsKey('cwd_explicit'), false);
    await _close(tester, [gateway]);
  });

  _projectWidgets(
    'held Projects never blocks typing and chosen cwd stays visible',
    (tester) async {
      final gateway = (await _Gateway.launch(_connection()))
        ..listGate = Completer<void>();
      await _app(tester, ValueNotifier(gateway), main: true);
      expect(find.byKey(const Key('nextgen-project-picker')), findsNothing);
      await tester.enterText(
        find.byType(TextField).last,
        'Typing while projects load',
      );
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(chat.startIn('/srv/chosen'), true);
      await _frames(tester);
      expect(find.byKey(const Key('nextgen-project-picker')), findsOneWidget);
      expect(find.text('chosen'), findsOneWidget);
      expect(find.text('Typing while projects load'), findsOneWidget);
      gateway.listGate!.complete();
      await _frames(tester);
      await _close(tester, [gateway]);
    },
  );

  for (final empty in [false, true]) {
    _projectWidgets(
      'picker hidden with ${empty ? 'no projects' : 'only folderless projects'}',
      (tester) async {
        final gateway = (await _Gateway.launch(_connection()))
          ..empty = empty
          ..folderless = !empty;
        await _app(tester, ValueNotifier(gateway), main: true);
        expect(find.byKey(const Key('nextgen-project-picker')), findsNothing);
        await _close(tester, [gateway]);
      },
    );
  }

  for (final newConnection in [false, true]) {
    _projectWidgets(
      'pending pick resets on ${newConnection ? 'connection' : 'profile'} replacement',
      (tester) async {
        final old = await _Gateway.launch(_connection(profile: 'old'));
        final next = await _Gateway.launch(
          _connection(id: newConnection ? 'c2' : 'c1', profile: 'next'),
        );
        final selected = ValueNotifier<NextGenGateway>(old);
        await _app(tester, selected, main: true);
        final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
        expect(chat.startIn('/srv/old/project'), true);
        await _frames(tester);
        // Hold an open popup across the authority switch too.
        await tester.tap(find.byKey(const Key('nextgen-project-picker')));
        await _frames(tester);
        final stalePick = tester
            .widget<PopupMenuButton<String>>(
              find.byKey(const Key('nextgen-project-picker')),
            )
            .onSelected!;
        selected.value = next;
        await _frames(tester);
        stalePick('/srv/old/project');
        final current = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
        expect(current, isNot(same(chat)));
        expect(current.gateway, same(next));
        expect(current.workingDirectory, isNull);
        expect(next.reads('session.create'), 0);
        final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
        nav.popUntil((route) => route.isFirst);
        await _frames(tester);
        await tester.tap(find.byKey(const Key('nextgen-project-picker')));
        await _frames(tester);
        expect(find.text('old project'), findsNothing);
        expect(find.text('next project'), findsOneWidget);
        await _close(tester, [old, next]);
      },
    );
  }

  for (final authority in [false, true]) {
    test(
      'explicit cwd survives first create (${authority ? 'canonical' : 'legacy'})',
      () async {
        final gateway = await _Gateway.launch(
          _connection(),
          authority: authority,
        );
        final chat = NgChatController(
          gateway,
          workingDirectory: '/srv/work/project',
        );
        addTearDown(() async {
          chat.dispose();
          await gateway.close();
        });
        expect(await chat.send('pwd'), true);
        final params = gateway.wireCalls
            .singleWhere((c) => c.method == 'session.create')
            .params;
        expect(params['cwd'], '/srv/work/project');
        expect(params['cwd_explicit'], true);
      },
    );
  }

  test(
    'creation locks picks before connection wait and throughout held create',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..connectionGate = Completer<void>()
        ..createGate = Completer<void>();
      final chat = NgChatController(gateway);
      addTearDown(() async {
        chat.dispose();
        await gateway.close();
      });
      expect(chat.startIn('/srv/work/project'), true);
      final send = chat.send('pwd');
      send.ignore(); // Cleanup may revoke the owner after the first-tick RED.
      expect(chat.startIn('/wrong'), false);
      gateway.connectionGate!.complete();
      await gateway.created.future;
      expect(chat.startIn(null), false);
      gateway.createGate!.complete();
      expect(await send, true);
      expect(chat.startIn(null), false);
      expect(gateway.reads('session.create'), 1);
    },
  );

  test(
    'first-tick double send admits only the unchanged initial allocation',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..connectionGate = Completer<void>()
        ..createGate = Completer<void>();
      final chat = NgChatController(gateway, workingDirectory: '/srv/initial/');
      addTearDown(() async {
        chat.dispose();
        await gateway.close();
      });
      final first = chat.send('first');
      final second = chat.send('second');
      first.ignore();
      second.ignore();
      final picked = chat.startIn('/stolen'); // No yield before this assertion.
      gateway.connectionGate!.complete();
      await gateway.created.future.timeout(const Duration(seconds: 5));
      gateway.createGate!.complete();
      expect(await first, true);
      expect(await second, false);
      expect(picked, false);
      expect(gateway.reads('session.create'), 1);
      expect(gateway.reads('prompt.submit'), 1);
      expect(
        gateway.wireCalls
            .singleWhere((c) => c.method == 'session.create')
            .params['cwd'],
        '/srv/initial/',
      );
    },
  );

  test(
    'first-tick disposal before owner readiness emits no allocation',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..connectionGate = Completer<void>();
      final chat = NgChatController(gateway, workingDirectory: '/srv/disposed');
      final send = chat.send('never dispatch');
      chat.dispose();
      gateway.connectionGate!.complete();
      expect(await send, false);
      await gateway.connected();
      expect(gateway.reads('session.create'), 0);
      expect(gateway.reads('prompt.submit'), 0);
      await gateway.close();
    },
  );

  test(
    'account epoch revocation during held ready emits no create or prompt',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..connectionGate = Completer<void>();
      final chat = NgChatController(gateway, workingDirectory: '/old-account');
      addTearDown(() async {
        chat.dispose();
        await gateway.close();
      });
      final send = chat.send('old authority');
      ConnectionMutationBarrier.begin([gateway.connection.id]).release();
      gateway.connectionGate!.complete();
      expect(await send, false);
      expect(gateway.reads('session.create'), 0);
      expect(gateway.reads('prompt.submit'), 0);
    },
  );

  test('allocation preserves raw cwd whitespace and slash bytes', () async {
    final gateway = await _Gateway.launch(_connection());
    final chat = NgChatController(gateway, workingDirectory: ' /srv/exact// ');
    addTearDown(() async {
      chat.dispose();
      await gateway.close();
    });
    expect(await chat.send('pwd'), true);
    expect(
      gateway.wireCalls
          .singleWhere((c) => c.method == 'session.create')
          .params['cwd'],
      ' /srv/exact// ',
    );
    expect(gateway.reads('prompt.submit'), 1);
  });

  test(
    'fallback warning survives accepted owner projection and stays route scoped',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..actualCwd = '/fallback';
      final chat = NgChatController(gateway, workingDirectory: '/requested');
      final other = NgChatController(gateway);
      addTearDown(() async {
        chat.dispose();
        other.dispose();
        await gateway.close();
      });
      expect(await chat.send('pwd'), true);
      expect(chat.error, contains('/fallback'));
      expect(await other.send('home'), true);
      expect(other.error, isNull);
      expect(chat.error, contains('/fallback'));
      chat.error = 'real independent failure';
      expect(chat.error, 'real independent failure');
      chat.error = null;
      expect(chat.error, contains('/fallback'));
      ConnectionMutationBarrier.begin([gateway.connection.id]).release();
      expect(chat.error, isNull, reason: 'warning cannot cross account epoch');
      expect(gateway.reads('session.create'), 2);
      expect(gateway.reads('prompt.submit'), 2);
    },
  );

  test(
    'older closed contract refuses explicit cwd without an unsafe create retry',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..createError = JsonRpcError(
          'session.create',
          'invalid params for session.create: cwd_explicit: Extra inputs are not permitted — run hermes update',
          code: 4000,
        );
      final chat = NgChatController(
        gateway,
        workingDirectory: '/srv/work/project',
      );
      addTearDown(() async {
        chat.dispose();
        await gateway.close();
      });
      expect(await chat.send('pwd'), false);
      expect(gateway.reads('session.create'), 1);
      expect(gateway.reads('prompt.submit'), 0);
      expect(
        chat.items.whereType<NgUserItem>().single.failure,
        contains('cwd_explicit'),
      );
      expect(chat.workingDirectory, '/srv/work/project');
    },
  );

  test(
    'ambiguous create never retries or unlocks the pending cwd',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..createError = TimeoutException('lost create acknowledgement');
      final chat = NgChatController(
        gateway,
        workingDirectory: '/srv/work/project',
      );
      addTearDown(() async {
        chat.dispose();
        await gateway.close();
      });
      expect(await chat.send('pwd'), false);
      expect(chat.startIn(null), false);
      expect(await chat.send('try again'), false);
      await chat.retryLast();
      expect(gateway.reads('session.create'), 1);
      expect(gateway.reads('prompt.submit'), 0);
    },
    timeout: const Timeout(Duration(seconds: 65)),
  );

  test(
    'gateway cwd mismatch is visible but equivalent trailing slash is not',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..actualCwd = '/fallback';
      final chat = NgChatController(gateway, workingDirectory: '/missing');
      addTearDown(() async {
        chat.dispose();
        await gateway.close();
      });
      expect(await chat.send('pwd'), true);
      expect(chat.error, contains('/fallback'));
      final same = NgChatController(gateway, workingDirectory: '/fallback/');
      expect(await same.send('pwd'), true);
      expect(same.error, isNull);
      same.dispose();
    },
  );

  test(
    'internal create error is also ambiguous and cannot mint another session',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..createError = JsonRpcError(
          'session.create',
          'handler error after mint',
          code: -32000,
        );
      final chat = NgChatController(
        gateway,
        workingDirectory: '/srv/work/project',
      );
      addTearDown(() async {
        chat.dispose();
        await gateway.close();
      });
      expect(await chat.send('pwd'), false);
      await chat.retryLast();
      expect(gateway.reads('session.create'), 1);
      expect(gateway.reads('prompt.submit'), 0);
    },
  );

  _projectWidgets('greeting stays hidden on an existing empty stored chat', (
    tester,
  ) async {
    final gateway = await _Gateway.launch(_connection());
    await _app(tester, ValueNotifier(gateway), main: true);
    await _browse(tester, main: true);
    await _detail(tester, gateway);
    await tester.tap(find.text('Existing project conversation'));
    await _frames(tester);
    expect(find.byKey(const Key('nextgen-project-picker')), findsNothing);
    expect(
      tester.widget<NgChatView>(find.byType(NgChatView)).chat.startIn('/wrong'),
      false,
    );
    await _close(tester, [gateway]);
  });

  _projectWidgets(
    'browser and greeting reuse the exact same Projects repository',
    (tester) async {
      final gateway = await _Gateway.launch(_connection());
      final prefs = await SharedPreferences.getInstance();
      await _app(tester, ValueNotifier(gateway), main: true);
      final projects = gateway.projects(prefs);
      await _browse(tester, main: true);
      expect(
        tester.widget<ProjectsPane>(find.byType(ProjectsPane)).repository,
        same(projects.repository),
      );
      await _close(tester, [gateway]);
    },
  );

  test(
    'disposing an owner during held create cannot publish or submit',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..createGate = Completer<void>();
      var published = 0;
      final chat = NgChatController(
        gateway,
        workingDirectory: '/srv/old/project',
        onCreated: (_) => published++,
      );
      final send = chat.send('Do not run after scope switch');
      await gateway.created.future;
      chat.dispose();
      gateway.createGate!.complete();
      expect(await send, false);
      expect(published, 0);
      expect(gateway.reads('session.create'), 1);
      expect(gateway.reads('prompt.submit'), 0);
      await gateway.close();
    },
  );

  _projectWidgets(
    'late greeting list cannot restore an old scope cwd or choices',
    (tester) async {
      final old = (await _Gateway.launch(_connection(profile: 'old')))
        ..listGate = Completer<void>();
      final next = await _Gateway.launch(_connection(profile: 'next'));
      final selected = ValueNotifier<NextGenGateway>(old);
      await _app(tester, selected, main: true);
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      chat.startIn('/srv/old/project');
      selected.value = next;
      await _frames(tester);
      old.listGate!.complete();
      await _frames(tester);
      final current = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(current.workingDirectory, isNull);
      await tester.tap(find.byKey(const Key('nextgen-project-picker')));
      await _frames(tester);
      expect(find.text('old project'), findsNothing);
      expect(find.text('next project'), findsOneWidget);
      expect(next.reads('session.create'), 0);
      await _close(tester, [old, next]);
    },
  );

  _projectWidgets(
    'root cwd keeps a nonempty greeting label while projects load',
    (tester) async {
      final gateway = (await _Gateway.launch(_connection()))
        ..listGate = Completer<void>();
      await _app(tester, ValueNotifier(gateway), main: true);
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      chat.startIn('/');
      await _frames(tester);
      expect(find.text('/'), findsOneWidget);
      gateway.listGate!.complete();
      await _frames(tester);
      await _close(tester, [gateway]);
    },
  );

  for (final locale in [
    const Locale('en'),
    const Locale('de'),
    const Locale('ja'),
    const Locale('ru'),
  ]) {
    _projectWidgets(
      'project picker fits narrow phone at large text in $locale',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final gateway = await _Gateway.launch(
          _connection(profile: 'A very long project name for testing ellipsis'),
        );
        final selected = ValueNotifier<NextGenGateway>(gateway);
        await _app(tester, selected, main: true, locale: locale, textScale: 2);
        expect(find.byKey(const Key('nextgen-project-picker')), findsOneWidget);
        final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
        chat.startIn(
          '/srv/A very long project name for testing ellipsis/project',
        );
        await _frames(tester);
        await tester.tap(find.byKey(const Key('nextgen-project-picker')));
        await _frames(tester);
        final home = lookupAppLocalizations(locale).ng_project_home;
        expect(
          find.widgetWithText(CheckedPopupMenuItem<String>, home),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.tap(
          find.widgetWithText(CheckedPopupMenuItem<String>, home),
        );
        await _frames(tester);
        expect(chat.workingDirectory, isNull);
        expect(tester.takeException(), isNull);
        // Reset the process-wide NextGen strings for following tests.
        await _app(tester, selected, main: true);
        await _close(tester, [gateway]);
      },
    );
  }

  for (final entry in [
    'Files',
    'Assets',
    'project folder',
    'chat attachment',
  ]) {
    _projectWidgets(
      'NextGen $entry opens the same rich Markdown fixture',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = markdownViewport;
        addTearDown(tester.view.reset);
        final backend = MarkdownDashboardFixture();
        final gateway = await _Gateway.launch(_connection(), markdown: backend);
        final chat = entry == 'chat attachment';
        final folder = entry == 'project folder';
        await _app(tester, ValueNotifier(gateway), main: true);
        await _openMore(tester);
        if (folder || chat) {
          await _browse(tester);
          await _detail(tester, gateway);
          if (folder) {
            await tester.tap(find.text('Files'));
            await _frames(tester);
            await tester.tap(find.text(MarkdownDashboardFixture.directory));
          } else {
            await tester.tap(find.text('Existing project conversation'));
          }
        } else {
          await tester.tap(find.text(entry));
        }
        await _frames(tester);
        final file = find.text(MarkdownDashboardFixture.filename);
        await tester.ensureVisible(file);
        expect(
          backend.requests.where((uri) => uri.path.contains('/fs/download')),
          isEmpty,
        );
        await tester.tap(file);
        await _frames(tester);
        if (chat || entry == 'Assets') await waitForMarkdownDownload(tester);
        await verifyMarkdownPreview(tester);
        final fs = backend.requests
            .where((uri) => uri.path.contains('/fs/'))
            .toList();
        expect(
          fs.every((uri) => uri.queryParameters['profile'] == 'work'),
          isTrue,
        );
        if (chat || entry == 'Assets') {
          expect(
            fs.single.queryParameters['session_id'],
            MarkdownDashboardFixture.session,
          );
          expect(fs.single.path, endsWith('/fs/download'));
        } else {
          expect(fs.last.path, endsWith('/fs/read-text'));
          expect(
            fs.any((uri) => uri.path.endsWith('/fs/default-cwd')),
            !folder,
          );
        }
        await _close(tester, [gateway]);
      },
      variant: markdownPlatforms,
    );
  }

  _projectWidgets(
    'More browses Classic projects and refreshes counts on return',
    (tester) async {
      final gateway = await _Gateway.launch(_connection());
      await _app(tester, ValueNotifier(gateway));
      await _browse(tester);
      expect(find.text('work project'), findsOneWidget);
      expect(find.text('2 chats'), findsOneWidget);
      expect(gateway.reads('session.create'), 0);
      expect(gateway.reads('session.resume'), 0);
      await _detail(tester, gateway);
      gateway.count = 7;
      await tester.pageBack();
      await _frames(tester);
      expect(find.text('7 chats'), findsOneWidget);
      expect(gateway.reads('projects.tree'), 2);
      await tester.pageBack();
      await _frames(tester);
      await tester.tap(find.text('Projects folder on the server'));
      await _frames(tester);
      expect(find.byType(ProjectsRootScreen), findsOneWidget);
      await _close(tester, [gateway]);
    },
  );

  _projectWidgets(
    'existing project chat uses the normal NextGen owner and route',
    (tester) async {
      final gateway = await _Gateway.launch(_connection());
      await _app(tester, ValueNotifier(gateway), main: true);
      await _browse(tester, main: true);
      await _detail(tester, gateway);
      await tester.tap(find.text('Existing project conversation'));
      await _frames(tester);
      expect(find.byType(ProjectDetailScreen), findsNothing);
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(chat.storedId, 'stored-project-chat');
      expect(chat.gateway, same(gateway));
      expect(gateway.reads('session.create'), 0);
      final resume = gateway.wireCalls.singleWhere(
        (c) => c.method == 'session.resume',
      );
      expect(resume.params['session_id'], 'stored-project-chat');
      expect(
        NextGenPreferences.lastSession(
          await SharedPreferences.getInstance(),
          'c1',
        ),
        'stored-project-chat',
      );
      await _close(tester, [gateway]);
    },
  );

  _projectWidgets('new project chat binds cwd on its first actual create', (
    tester,
  ) async {
    final gateway = await _Gateway.launch(_connection());
    await _app(tester, ValueNotifier(gateway), main: true);
    await _browse(tester, main: true);
    await _detail(tester, gateway);
    await tester.tap(find.byKey(kProjectNewChatButtonKey));
    await _frames(tester);
    final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
    expect(chat.isNew, isTrue);
    expect(chat.gateway, same(gateway));
    expect(chat.workingDirectory, '/srv/work/project');
    expect(gateway.reads('session.create'), 0);
    await tester.runAsync(() => chat.send('Project prompt'));
    await _frames(tester);
    final create = gateway.wireCalls.singleWhere(
      (c) => c.method == 'session.create',
    );
    expect(create.params['cwd'], '/srv/work/project');
    expect(create.params['cwd_explicit'], isTrue);
    expect(gateway.reads('projects.assign_session'), 0);
    expect(gateway.reads('config.set'), 0);
    await _close(tester, [gateway]);
  });

  _projectWidgets('folderless project cannot replace the open draft', (
    tester,
  ) async {
    final gateway = (await _Gateway.launch(_connection()))..folderless = true;
    await _app(tester, ValueNotifier(gateway), main: true);
    final original = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
    await tester.enterText(find.byType(TextField).last, 'Unsent draft');
    await _browse(tester, main: true);
    await _detail(tester, gateway);
    await tester.tap(find.byKey(kProjectNewChatButtonKey));
    await _frames(tester);
    expect(find.textContaining('This Project needs a folder'), findsOneWidget);
    expect(find.byType(ProjectDetailScreen), findsOneWidget);
    expect(gateway.reads('session.create'), 0);
    final navigator = tester.state<NavigatorState>(
      find.byType(Navigator).first,
    );
    navigator.popUntil((route) => route.isFirst);
    await _frames(tester);
    expect(
      tester.widget<NgChatView>(find.byType(NgChatView)).chat,
      same(original),
    );
    expect(find.text('Unsent draft'), findsOneWidget);
    await _close(tester, [gateway]);
  });

  _projectWidgets(
    'normal New chat clears Project cwd without creating a session',
    (tester) async {
      final gateway = await _Gateway.launch(_connection());
      await _app(tester, ValueNotifier(gateway), main: true);
      await _browse(tester, main: true);
      await _detail(tester, gateway);
      await tester.tap(find.byKey(kProjectNewChatButtonKey));
      await _frames(tester);
      var view = tester.widget<NgChatView>(find.byType(NgChatView));
      expect(view.chat.workingDirectory, '/srv/work/project');
      view.onNewChat!();
      await _frames(tester);
      view = tester.widget<NgChatView>(find.byType(NgChatView));
      expect(view.chat.workingDirectory, isNull);
      expect(gateway.reads('session.create'), 0);
      await _close(tester, [gateway]);
    },
  );

  _projectWidgets(
    'leaving Projects during a held read cannot publish after disposal',
    (tester) async {
      final gateway = (await _Gateway.launch(_connection()))
        ..detailGate = Completer<void>();
      await _app(tester, ValueNotifier(gateway));
      await _browse(tester);
      await _detail(tester, gateway);
      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      navigator.popUntil((route) => route.isFirst);
      await _frames(tester);
      gateway.detailGate!.complete();
      await _frames(tester);
      expect(find.byType(ProjectDetailScreen), findsNothing);
      expect(gateway.reads('session.resume'), 0);
      expect(tester.takeException(), isNull);
      await _close(tester, [gateway]);
    },
  );

  _projectWidgets('profile cache is hidden while the replacement list waits', (
    tester,
  ) async {
    final old = await _Gateway.launch(_connection(profile: 'old'));
    final next = (await _Gateway.launch(_connection(profile: 'next')))
      ..listGate = Completer<void>();
    final selected = ValueNotifier<NextGenGateway>(old);
    await _app(tester, selected);
    await _browse(tester);
    expect(find.text('old project'), findsOneWidget);
    selected.value = next;
    await _frames(tester);
    expect(find.text('old project'), findsNothing);
    expect(find.text('next project'), findsNothing);
    next.listGate!.complete();
    await _frames(tester);
    expect(find.text('next project'), findsOneWidget);
    await _close(tester, [old, next]);
  });

  for (final held in [
    'projects.list',
    'projects.tree',
    'projects.project_sessions',
  ]) {
    for (final differentConnection in [false, true]) {
      _projectWidgets(
        'scope switch fences held $held (${differentConnection ? 'connection' : 'profile'})',
        (tester) async {
          final gate = Completer<void>();
          final old = await _Gateway.launch(_connection(profile: 'old'));
          final next = await _Gateway.launch(
            _connection(id: differentConnection ? 'c2' : 'c1', profile: 'next'),
          );
          if (held == 'projects.list') old.listGate = gate;
          if (held == 'projects.tree') old.treeGate = gate;
          if (held == 'projects.project_sessions') old.detailGate = gate;
          final selected = ValueNotifier<NextGenGateway>(old);
          await _app(tester, selected);
          await _browse(tester);
          if (held == 'projects.project_sessions') await _detail(tester, old);
          expect(old.reads(held), 1);
          selected.value = next;
          await _frames(tester);
          expect(find.text('old project'), findsNothing);
          expect(find.text('next project'), findsOneWidget);
          gate.complete();
          await _frames(tester);
          expect(find.text('old project'), findsNothing);
          expect(find.text('next project'), findsOneWidget);
          expect(tester.takeException(), isNull);
          // Reopen: no profile-A disk cache can masquerade as profile B content.
          await tester.pageBack();
          await _frames(tester);
          next.listGate = Completer<void>();
          await _browse(tester);
          expect(find.text('old project'), findsNothing);
          expect(find.text('next project'), findsOneWidget);
          next.listGate!.complete();
          await _frames(tester);
          await _close(tester, [old, next]);
        },
      );
    }
  }

  _projectWidgets(
    'Projects reuses selected authenticated prefix/profile/mTLS socket',
    (tester) async {
      final fixture = MutualTlsFixture();
      var logins = 0;
      var tickets = 0;
      var ticketUnused = false;
      await tester.runAsync(() async {
        await fixture.start((request) async {
          final path = request.uri.path;
          if (path == '/hermes/auth/password-login') {
            logins++;
            request.response.headers.add(
              'set-cookie',
              'hermes_session_at=fixture-cookie; Path=/',
            );
            fixture.json(request, {'ok': true});
          } else if (path == '/hermes/api/ws') {
            // The ticket, not a cookie or API-server key, authenticates this hop.
            expect(
              request.headers.value('sec-websocket-protocol'),
              contains('fixture-ticket'),
            );
            expect(request.uri.hasQuery, false);
            expect(ticketUnused, true, reason: 'single-use mTLS ticket');
            ticketUnused = false;
            final socket = await WebSocketTransformer.upgrade(request);
            fixture.sockets.add(socket);
            socket.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'method': 'event',
                'params': {'type': 'gateway.ready', 'payload': {}},
              }),
            );
            socket.listen((raw) {
              final frame = jsonDecode(raw as String) as Map<String, dynamic>;
              fixture.rpcRequests.add(frame);
              final refusal = strictAuthorityFrame(frame);
              if (refusal != null) {
                socket.add(refusal);
                return;
              }
              final result = switch (frame['method']) {
                'projects.list' => {
                  'projects': [
                    {
                      'id': 'p1',
                      'slug': 'project',
                      'name': 'work project',
                      'primary_path': '/srv/work/project',
                      'folders': [],
                    },
                  ],
                },
                'projects.tree' => {
                  'projects': [
                    {'id': 'p1', 'label': 'work project', 'sessionCount': 5},
                  ],
                },
                'projects.project_sessions' => {
                  'project': {
                    'id': 'p1',
                    'label': 'work project',
                    'sessionCount': 5,
                    'repos': [],
                  },
                },
                'gateway.ping' => {'pong': true},
                'client.capabilities' => {'client_activity': false},
                _ => throw StateError(
                  'Unexpected project mTLS RPC ${frame['method']}',
                ),
              };
              socket.add(
                jsonEncode({
                  'jsonrpc': '2.0',
                  'id': frame['id'],
                  'result': result,
                }),
              );
            });
            return;
          } else if (request.method == 'GET' &&
              path == '/hermes/api/model/options') {
            fixture.json(request, {'models': [], 'providers': []});
          } else {
            expect(path, '/hermes/api/auth/ws-ticket');
            expect(
              request.headers.value('cookie'),
              contains('hermes_session_at=fixture-cookie'),
            );
            tickets++;
            ticketUnused = true;
            expect(request.method, 'POST');
            fixture.json(request, {'ticket': 'fixture-ticket'});
          }
          await request.response.close();
        });
      });
      final connection = _connection().copyWith(
        host: '127.0.0.1',
        port: fixture.server.port,
        dashboardPortOverride: fixture.server.port,
        desktopGatewayUrl: '${fixture.origin}/hermes',
        dashboardProxied: false,
        dashboardUsername: 'fixture-user',
        dashboardPassword: 'fixture-password',
        clientCertificate: loopbackIdentity,
      );
      late NextGenGateway gateway;
      var closed = false;
      Future<void> close() async {
        if (closed) return;
        closed = true;
        gateway.dispose();
        await fixture.close();
      }

      addTearDown(close);
      await tester.runAsync(
        () => withLoopbackTrust(() async {
          gateway = NextGenGateway(connection);
          await gateway.connected();
        }),
      );
      await _app(tester, ValueNotifier(gateway));
      await _browse(tester);
      Future<void> waitFor(String method) async {
        for (var i = 0; i < 100; i++) {
          await _frames(tester);
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          if (fixture.rpcRequests.any((r) => r['method'] == method)) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await _frames(tester);
            return;
          }
        }
        fail('No $method request');
      }

      await waitFor('projects.tree');
      expect(find.text('work project'), findsOneWidget);
      expect(find.text('5 chats'), findsOneWidget);
      await _detail(tester, gateway);
      await waitFor('projects.project_sessions');
      expect(logins, 1);
      expect(tickets, 1, reason: 'Projects must reuse the main gateway socket');
      expect(fixture.anonymousRequests, 0);
      final methods = fixture.rpcRequests
          .where((r) => (r['method'] as String).startsWith('projects.'))
          .toList();
      expect(
        methods.map((r) => r['method']),
        containsAll([
          'projects.list',
          'projects.tree',
          'projects.project_sessions',
        ]),
      );
      for (final call in methods) {
        expect((call['params'] as Map)['profile'], 'work');
      }
      expect(
        fixture.rpcRequests.where(
          (r) => (r['method'] as String).startsWith('session.'),
        ),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(close);
      await _frames(tester);
    },
  );

  _projectWidgets(
    'unsupported Projects stays separate from server folder settings',
    (tester) async {
      final gateway = (await _Gateway.launch(_connection()))
        ..unsupported = true;
      await _app(tester, ValueNotifier(gateway));
      await _browse(tester);
      expect(
        find.textContaining('Update Hermes', findRichText: true),
        findsWidgets,
      );
      expect(find.byType(ProjectsRootScreen), findsNothing);
      await _close(tester, [gateway]);
    },
  );
  test(
    'physical connection/create holds preserve initial cwd and route once',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..connectionGate = Completer<void>()
        ..createGate = Completer<void>();
      final chat = NgChatController(
        gateway,
        workingDirectory: '/srv/work/project',
      );
      addTearDown(() async {
        chat.dispose();
        await gateway.close();
      });
      final send = chat.send('held allocation');
      send.ignore();
      await _until(() => gateway.peer.sockets.isNotEmpty);
      expect(
        gateway.reads('session.create'),
        0,
        reason: 'ready ACK is physically held',
      );
      expect(chat.workingDirectory, '/srv/work/project');
      expect(chat.startIn('/different'), false);
      gateway.connectionGate!.complete();
      await gateway.created.future.timeout(const Duration(seconds: 5));
      final create = gateway.wireCalls.singleWhere(
        (c) => c.method == 'session.create',
      );
      expect(create.params['cwd'], '/srv/work/project');
      expect(create.params['cwd_explicit'], true);
      expect(create.params['profile'], 'work');
      expect(chat.startIn(null), false);
      expect(gateway.reads('prompt.submit'), 0);
      gateway.createGate!.complete();
      expect(await send, true);
      final prompt = gateway.wireCalls.singleWhere(
        (c) => c.method == 'prompt.submit',
      );
      expect(prompt.params['session_id'], 'runtime-new-0');
      expect(prompt.params['submission_id'], isNotEmpty);
      expect(prompt.params['profile'], 'work');
      expect(chat.storedId, 'stored-new-0');
      expect(chat.runtimeId, 'runtime-new-0');
      expect(gateway.reads('session.create'), 1);
      expect(gateway.peer.refusals, isEmpty);
      expect(chat.workingDirectory, '/srv/work/project');
    },
  );

  test(
    'equivalent actual cwd trailing slash has no warning after real allocation',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..actualCwd = '/srv/work/project';
      final chat = NgChatController(
        gateway,
        workingDirectory: '/srv/work/project/',
      );
      addTearDown(() async {
        chat.dispose();
        await gateway.close();
      });
      expect(await chat.send('pwd'), true);
      expect(chat.error, isNull);
      expect(
        gateway.wireCalls
            .singleWhere((c) => c.method == 'session.create')
            .params['cwd'],
        '/srv/work/project/',
      );
      expect(gateway.reads('prompt.submit'), 1);
    },
  );

  test(
    'only a proven pre-handler create refusal permits an explicit retry',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..createError = JsonRpcError(
          'session.create',
          'cwd_explicit is unsupported before handler',
          code: -32602,
        );
      final chat = NgChatController(
        gateway,
        workingDirectory: '/srv/work/project',
      );
      addTearDown(() async {
        chat.dispose();
        await gateway.close();
      });
      expect(await chat.send('pwd'), false);
      expect(gateway.reads('session.create'), 1);
      expect(gateway.reads('prompt.submit'), 0);
      gateway.createError = null;
      await chat.retryLast();
      await _until(() => gateway.reads('prompt.submit') == 1);
      expect(gateway.reads('session.create'), 2);
      for (final create in gateway.wireCalls.where(
        (c) => c.method == 'session.create',
      )) {
        expect(create.params['cwd'], '/srv/work/project');
        expect(create.params['cwd_explicit'], true);
      }
    },
  );

  test(
    'project raw prompt retains native guidance and local text remains plain',
    () async {
      final gateway = await _Gateway.launch(_connection());
      final chat = NgChatController(
        gateway,
        workingDirectory: '/srv/work/project',
      );
      addTearDown(() async {
        chat.dispose();
        await gateway.close();
      });
      expect(await chat.send('project delivery'), true);
      final raw = gateway.peer.frames.singleWhere(
        (f) => f['method'] == 'prompt.submit',
      );
      expect(
        (raw['params'] as Map)['text'],
        AndroidPromptContext.forModel('project delivery'),
      );
      expect(
        chat.items.whereType<NgUserItem>().single.text,
        'project delivery',
      );
    },
  );

  _projectWidgets(
    'retained project callbacks stay revoked through A to B to A',
    (tester) async {
      final old = await _Gateway.launch(_connection(profile: 'old'));
      final next = await _Gateway.launch(_connection(profile: 'next'));
      final selected = ValueNotifier<NextGenGateway>(old);
      await _app(tester, selected, main: true);
      await _browse(tester, main: true);
      await _detail(tester, old);
      final detail = tester.widget<ProjectDetailScreen>(
        find.byType(ProjectDetailScreen),
      );
      selected.value = next;
      await _frames(tester);
      selected.value = old;
      await _frames(tester);
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .popUntil((route) => route.isFirst);
      await _app(tester, selected, main: true);
      final current = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      await detail.onNewChat!();
      detail.onOpenSession!(
        Session.fromJson({'id': 'stored-project-chat', 'title': 'stale'}),
      );
      await _frames(tester);
      expect(
        tester.widget<NgChatView>(find.byType(NgChatView)).chat,
        same(current),
      );
      expect(current.workingDirectory, isNull);
      expect(old.reads('session.create'), 0);
      expect(old.reads('session.resume'), 0);
      expect(next.reads('session.create'), 0);
      expect(next.reads('session.resume'), 0);
    },
  );

  test(
    'project peer enforces single-use ticket subprotocol and closed canonical fields',
    () async {
      final peer = await ProjectWirePeer.start(_connection());
      addTearDown(peer.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final request = await client.postUrl(
        Uri.parse(
          'http://127.0.0.1:${peer.server.port}/hermes/api/auth/ws-ticket',
        ),
      );
      final response = await request.close();
      final ticket =
          (jsonDecode(await utf8.decoder.bind(response).join())
                  as Map)['ticket']
              as String;
      final url = 'ws://127.0.0.1:${peer.server.port}/hermes/api/ws';
      final protocols = ['hermes-gateway-v1', 'hermes-gateway-ticket.$ticket'];
      final socket = await WebSocket.connect(url, protocols: protocols);
      final messages = StreamIterator<dynamic>(socket);
      await messages
          .moveNext(); // Actual gateway.ready, not synthetic connectivity.
      expect(
        (jsonDecode(messages.current as String) as Map)['method'],
        'event',
      );
      await expectLater(
        WebSocket.connect(url, protocols: protocols),
        throwsA(isA<WebSocketException>()),
      );
      await expectLater(
        WebSocket.connect(url, protocols: ['hermes-gateway-v1']),
        throwsA(isA<WebSocketException>()),
      );
      socket.add(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': 90,
          'method': 'session.create',
          'params': {
            'source': 'gui',
            'cwd': '/srv/work/project',
            'cwd_explicit': true,
            'unexpected_field': true,
          },
        }),
      );
      await messages.moveNext();
      final refusal = jsonDecode(messages.current as String) as Map;
      expect(refusal['id'], 90);
      expect((refusal['error'] as Map)['code'], 4001);
      expect(peer.acknowledgedCreates, isEmpty);
      expect(peer.reads('prompt.submit'), 0);
      expect(peer.rejectedAuth, 2);
      expect(
        peer.requests.every((r) => !r.contains(ticket)),
        true,
        reason: 'ticket never occurs in URL',
      );
      await messages.cancel();
      await socket.close();
    },
  );
  test(
    'physical create records first-tick cwd theft while connection ACK is held',
    () async {
      final gateway = (await _Gateway.launch(_connection()))
        ..connectionGate = Completer<void>()
        ..createGate = Completer<void>();
      final chat = NgChatController(
        gateway,
        workingDirectory: '/srv/work/project',
      );
      addTearDown(() async {
        chat.dispose();
        await gateway.close();
      });
      final send = chat.send('first-tick project');
      send.ignore();
      // Measure synchronously, before yielding; no prelock, pump or fake busy bit.
      final changedInFirstTick = chat.startIn('/wrong');
      await _until(() => gateway.peer.sockets.isNotEmpty);
      expect(gateway.reads('session.create'), 0);
      gateway.connectionGate!.complete();
      await gateway.created.future.timeout(const Duration(seconds: 5));
      final rawCreate = gateway.wireCalls.singleWhere(
        (c) => c.method == 'session.create',
      );
      expect(chat.startIn(null), false);
      gateway.createGate!.complete();
      expect(await send, true);
      expect(gateway.reads('session.create'), 1);
      expect(gateway.reads('prompt.submit'), 1);
      expect(
        changedInFirstTick,
        false,
        reason:
            'first-tick capture; actual physical create cwd=${rawCreate.params['cwd']}',
      );
      expect(rawCreate.params['cwd'], '/srv/work/project');
    },
  );

  test(
    'named-profile create denial never retries on default or submits',
    () async {
      final gateway =
          (await _Gateway.launch(_connection(profile: 'restricted')))
            ..createError = JsonRpcError(
              'session.create',
              'profile restricted is not authorised',
              code: -32001,
            );
      final chat = NgChatController(
        gateway,
        workingDirectory: '/srv/restricted/project',
      );
      addTearDown(() async {
        chat.dispose();
        await gateway.close();
      });
      expect(await chat.send('pwd'), false);
      expect(
        chat.items.whereType<NgUserItem>().single.failure,
        contains('not authorised'),
      );
      await chat.retryLast();
      expect(await chat.send('do not reallocate'), false);
      expect(chat.startIn(null), false);
      expect(gateway.reads('session.create'), 1);
      expect(gateway.reads('prompt.submit'), 0);
      expect(
        gateway.wireCalls
            .singleWhere((c) => c.method == 'session.create')
            .params['profile'],
        'restricted',
      );
      expect(
        gateway.wireCalls
            .where(
              (c) =>
                  c.method.startsWith('session.') ||
                  c.method == 'prompt.submit',
            )
            .every((c) => c.params['profile'] == 'restricted'),
        true,
      );
    },
  );
}
