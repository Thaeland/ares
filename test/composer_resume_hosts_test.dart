// `/resume` host authority on the production NextGen chat surface. These
// cases exercise NgChatView/NgParallelChatPane and the shared replacement
// route; there is no Classic adapter in this fixture.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/widgets/resumable_chat_route.dart';
import 'package:hermes_android/core/workspace/popout_bootstrap.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/parallel_chat_pane.dart';
import 'package:hermes_android/nextgen/ui/parallel_workspace_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/parallel_workspace_fixture.dart';

const _composer = ValueKey('ng-composer-field');

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _resume(WidgetTester tester) async {
  await tester.enterText(find.byKey(_composer).last, '/resume');
  await tester.pump();
  await tester.tap(find.byTooltip('Send').last);
  await _settle(tester);
}

Widget _app(
  ConnectionManager manager,
  ParallelFixture fixture,
  ParallelFixtureGateway gateway,
  Widget child,
) => MaterialApp(
  theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: NgScope(
    connManager: manager,
    gateway: gateway,
    connections: [fixture.connection],
    switchTo: (_) async {},
    addGateway: () async {},
    signOut: (_) async {},
    reload: () async {},
    signInAgain: () async {},
    child: child,
  ),
);

Iterable<String?> _visibleChatIds(WidgetTester tester) => tester
    .widgetList<NgChatView>(find.byType(NgChatView))
    .map((view) => view.chat.storedId);

Iterable<String?> _mountedChatIds(WidgetTester tester) => tester
    .widgetList<NgChatView>(find.byType(NgChatView, skipOffstage: false))
    .map((view) => view.chat.storedId);

List<String> _constructorCalls(String source, String name) {
  final calls = <String>[];
  final pattern = '$name(';
  for (
    var at = source.indexOf(pattern);
    at >= 0;
    at = source.indexOf(pattern, at + 1)
  ) {
    var depth = 0;
    final open = source.indexOf('(', at);
    for (var i = open; i < source.length; i++) {
      if (source[i] == '(') depth++;
      if (source[i] == ')' && --depth == 0) {
        calls.add(source.substring(at, i + 1));
        break;
      }
    }
  }
  return calls;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.textInput, (_) async => null);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.textInput, null);
  });

  test(
    'every production NextGen chat construction has a /resume authority',
    () {
      const intentionallyRosterless = <String, String>{
        'lib/core/screens/bots_screen.dart':
            'the bot preview/editor chat is not a stored-session host',
      };
      final checked = <String>[];
      final exempted = <String>[];
      for (final file
          in Directory('lib')
              .listSync(recursive: true)
              .whereType<File>()
              .where((entry) => entry.path.endsWith('.dart'))) {
        final path = file.path.replaceAll(r'\', '/');
        final source = file
            .readAsLinesSync()
            .where((line) => !line.trimLeft().startsWith('//'))
            .join('\n');
        for (final call in _constructorCalls(source, 'NgChatView')) {
          if (call.startsWith('NgChatView({')) continue;
          checked.add(path);
          if (intentionallyRosterless.containsKey(path)) {
            exempted.add(path);
            continue;
          }
          expect(call, contains('onResume:'), reason: '$path: $call');
        }
      }
      expect(
        checked.toSet(),
        containsAll([
          'lib/nextgen/ui/main_page.dart',
          'lib/nextgen/ui/parallel_chat_pane.dart',
          'lib/core/screens/bots_screen.dart',
        ]),
      );
      expect(exempted, hasLength(2));
    },
  );

  testWidgets(
    'NextGen parallel pane opens a /resume pick as another workspace pane',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 1000);
      addTearDown(tester.view.reset);
      final fixture = ParallelFixture(dashboard: true, profile: 'resume-host');
      final gateway = ParallelFixtureGateway(fixture);
      addTearDown(gateway.dispose);
      final manager = ConnectionManager(await SharedPreferences.getInstance());
      await tester.pumpWidget(
        _app(
          manager,
          fixture,
          gateway,
          NgParallelWorkspacePage(gateway: gateway),
        ),
      );
      await _settle(tester);
      await tester.tap(find.byTooltip('Add chat'));
      await _settle(tester);
      await tester.tap(find.text('Chat alpha').last);
      await _settle(tester);

      await _resume(tester);
      expect(find.text('Resume a chat'), findsOneWidget);
      expect(find.text('This pane has no chat list to search.'), findsNothing);
      await tester.tap(find.text('Chat beta').last);
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('Parallel workspace'), findsOneWidget);
      expect(_visibleChatIds(tester), ['beta']);
      expect(
        _mountedChatIds(tester),
        containsAll(<String?>['alpha', 'beta']),
        reason: 'the first workspace tab stays mounted when /resume adds beta',
      );
      final labels = tester
          .widgetList<InputChip>(find.byType(InputChip))
          .map((chip) => ((chip.label as ConstrainedBox).child as Text).data);
      expect(labels, containsAll(['Chat alpha', 'Chat beta']));
      expect(gateway.resumes, containsAll(['alpha', 'beta']));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('pushed NextGen chat replaces only its route after /resume', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1400);
    addTearDown(tester.view.reset);
    final fixture = ParallelFixture(dashboard: true, profile: 'resume-route');
    final gateway = ParallelFixtureGateway(fixture);
    addTearDown(gateway.dispose);
    final manager = ConnectionManager(await SharedPreferences.getInstance());
    final rows = (await gateway.api.getSessionsPage()).sessions;
    final navigator = GlobalKey<NavigatorState>();
    final replaced = <String>[];
    var closeCalls = 0;
    MaterialPageRoute<void>? activeRoute;
    Widget build(Session session, Future<void> Function(Session) open) =>
        NgScope(
          connManager: manager,
          gateway: gateway,
          connections: [fixture.connection],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: NgParallelChatPane(
            gateway: gateway,
            session: session,
            close: () {
              closeCalls++;
              final route = activeRoute;
              if (route != null) navigator.currentState?.removeRoute(route);
            },
            onOpenSession: open,
          ),
        );
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NgScope(
          connManager: manager,
          gateway: gateway,
          connections: [fixture.connection],
          switchTo: (_) async {},
          addGateway: () async {},
          signOut: (_) async {},
          reload: () async {},
          signInAgain: () async {},
          child: const Scaffold(body: Text('HOST-SHELL')),
        ),
      ),
    );
    final initialRoute = resumableChatRoute(
      rows.first,
      build,
      onReplaced: (route, session, _) {
        activeRoute = route;
        replaced.add(session.id);
      },
    );
    activeRoute = initialRoute;
    unawaited(navigator.currentState!.push(initialRoute));
    await _settle(tester);
    expect(_visibleChatIds(tester), ['alpha']);

    await _resume(tester);
    await tester.tap(find.text('Chat beta').last);
    await _settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(_visibleChatIds(tester), ['beta']);
    expect(replaced, ['beta']);

    tester.widget<CloseButton>(find.byType(CloseButton)).onPressed!();
    await _settle(tester);
    expect(closeCalls, 1);
    expect(find.byType(NgChatView), findsNothing);
    expect(find.text('HOST-SHELL'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'NextGen pop-out /resume keeps the window chat under the picked chat',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 1400);
      addTearDown(tester.view.reset);
      final fixture = ParallelFixture(
        dashboard: true,
        profile: 'resume-popout',
      );
      final gateway = ParallelFixtureGateway(fixture);
      final manager = ConnectionManager(await SharedPreferences.getInstance());
      final rows = (await gateway.api.getSessionsPage()).sessions;
      await tester.pumpWidget(
        PopoutChatApp(
          manager: manager,
          connection: fixture.connection,
          session: rows.first,
          gateway: gateway,
        ),
      );
      await _settle(tester);

      await _resume(tester);
      expect(find.text('This pane has no chat list to search.'), findsNothing);
      await tester.tap(find.text('Chat beta').last);
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(_visibleChatIds(tester), ['beta']);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is NgChatView && widget.chat.storedId == 'alpha',
          skipOffstage: false,
        ),
        findsOneWidget,
      );

      await tester.tap(find.byType(CloseButton));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(_visibleChatIds(tester), ['alpha']);
      expect(tester.takeException(), isNull);
    },
  );
}
