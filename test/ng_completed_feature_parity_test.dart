import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/l10n/l10n.dart';
import 'package:hermes_android/core/presentation/presentation_scope.dart';
import 'package:hermes_android/core/presentation/reading_controls.dart';
import 'package:hermes_android/core/services/ai_search_query_rewriter.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/widgets/markdown_code_block.dart';
import 'support/ng_completed_embed_network.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/session_search_preferences.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/sessions_sidebar.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

SavedConnection _connection({String? profile, String signInMethod = 'none'}) =>
    SavedConnection(
      id: 'completed',
      label: 'Completed',
      host: '127.0.0.1',
      port: 8642,
      apiKey: 'fixture-key',
      singleLogin: true,
      signInMethod: signInMethod,
      desktopGatewayUrl: 'http://127.0.0.1:9119',
      gatewayProfile: profile,
    );

class _Gateway extends NextGenGateway {
  _Gateway(super.connection, {super.dashboard, super.restHttpClient});
  final rpc = <String>[];
  Completer<Map<String, dynamic>>? treePending;
  bool treeFails = false;
  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => WsClient('http://127.0.0.1:9119');
  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    rpc.add(method);
    if (method == 'projects.tree') {
      if (treeFails) throw StateError('membership unavailable');
      if (treePending != null) return treePending!.future;
      return {
        'projects': [
          {
            'id': 'work',
            'label': 'Work',
            'sessionIds': ['filed'],
          },
          {
            'id': '__no_project__',
            'label': 'Home',
            'isNoProject': true,
            'sessionIds': ['home'],
          },
        ],
        'scoped_session_ids': ['filed'],
      };
    }
    return <String, dynamic>{};
  }
}

Map<String, dynamic> _row(
  String id, {
  String source = 'cli',
  bool archived = false,
}) => {
  'id': id,
  'title': 'Chat $id',
  'source': source,
  'message_count': 2,
  'started_at': 1700000000,
  'last_active': 1700000100,
  'archived': archived,
};

Future<NgScope> _scope(
  SharedPreferences prefs,
  NextGenGateway gateway,
  Widget child,
) async => NgScope(
  connManager: ConnectionManager(prefs),
  gateway: gateway,
  connections: [gateway.connection],
  switchTo: (_) async {},
  addGateway: () async {},
  signOut: (_) async {},
  reload: () async {},
  signInAgain: () async {},
  child: child,
);

Future<void> _pump(
  WidgetTester tester,
  SharedPreferences prefs,
  NextGenGateway gateway,
  Widget child, {
  Brightness brightness = Brightness.dark,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: preferredSupportedLocales(),
      theme: nextGenTheme(brightness, NextGenLook.instance),
      builder: (_, inner) => NgLocalizationScope(
        child: PresentationRoot(
          preferences: prefs,
          child: NgScope(
            connManager: ConnectionManager(prefs),
            gateway: gateway,
            connections: [gateway.connection],
            switchTo: (_) async {},
            addGateway: () async {},
            signOut: (_) async {},
            reload: () async {},
            signInAgain: () async {},
            child: inner!,
          ),
        ),
      ),
      home: child,
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

CompletedEmbedNet _record() {
  final net = CompletedEmbedNet();
  final previous = HttpOverrides.current;
  HttpOverrides.global = net;
  addTearDown(() => HttpOverrides.global = previous);
  return net;
}

Future<void> _userChat(
  WidgetTester tester,
  String text, {
  InlineEmbedMode mode = InlineEmbedMode.ask,
  Set<String> allowed = const {},
  Brightness brightness = Brightness.dark,
}) async {
  tester.view.physicalSize = const Size(1100, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(
    ReadingControls.preferenceKey,
    jsonEncode({
      'chatFont': 'platform',
      'terminalFont': 'geistMono',
      'direction': 'automatic',
      'bubbleOpacity': 1,
      'emojiReactions': false,
      'celebrationHearts': false,
      'embedMode': mode.name,
      'allowedEmbeds': allowed.toList(),
    }),
  );
  final gateway = _Gateway(_connection());
  final chat = NgChatController(gateway, sessionId: 's')
    ..runtimeId = 'runtime'
    ..debugApplyHistory([
      {'role': 'user', 'content': text},
    ]);
  addTearDown(() {
    chat.dispose();
    gateway.dispose();
  });
  await _pump(
    tester,
    prefs,
    gateway,
    Scaffold(
      body: NgChatView(chat: chat, onOpenSidebar: () {}, onNewChat: () {}),
    ),
    brightness: brightness,
  );
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _aiConsent(SharedPreferences prefs, SavedConnection conn) async {
  final preferences = SessionSearchPreferences(prefs);
  await preferences.saveAiModel(
    connectionIdentity: sessionSearchIdentity(conn),
    selection: const AiSearchModel(provider: 'openai', model: 'gpt-oss-20b'),
  );
  await preferences.saveMode(
    connectionIdentity: sessionSearchIdentity(conn),
    mode: SessionSearchMode.ai,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('AI rewrite refuses redirects and caps the response body', () async {
    bool? follows;
    final redirect = AiSearchQueryRewriter(
      baseUrl: 'https://owner.example',
      apiKey: 'key',
      httpClient: MockClient((req) async {
        follows = req.followRedirects;
        return http.Response(
          '',
          302,
          headers: {'location': 'https://tracker.example'},
        );
      }),
    );
    await expectLater(
      redirect.rewrite(query: 'private', provider: 'p', model: 'm'),
      throwsA(isA<AiSearchRewriteException>()),
    );
    expect(follows, isFalse);
    final huge = AiSearchQueryRewriter(
      baseUrl: 'https://owner.example',
      apiKey: 'key',
      httpClient: MockClient(
        (_) async => http.Response(jsonEncode({'query': 'x' * 100000}), 200),
      ),
    );
    await expectLater(
      huge.rewrite(query: 'private', provider: 'p', model: 'm'),
      throwsA(isA<AiSearchRewriteException>()),
    );
  });

  testWidgets(
    'AI and literal search never send in local mode or without model selection',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final requests = <Uri>[];
      final conn = _connection();
      final client = MockClient((req) async {
        requests.add(req.url);
        return http.Response('{}', 200);
      });
      final gateway = _Gateway(
        conn,
        dashboard: DashboardClient.fromConnection(conn, httpClient: client),
        restHttpClient: client,
      );
      addTearDown(gateway.dispose);
      final model = NgSessionsModel(
        await _scope(prefs, gateway, const SizedBox()),
      );
      addTearDown(model.dispose);
      model.search('natural language query');
      await tester.pump(const Duration(seconds: 1));
      expect(requests, isEmpty);
      await SessionSearchPreferences(prefs).saveMode(
        connectionIdentity: sessionSearchIdentity(conn),
        mode: SessionSearchMode.ai,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(requests, isEmpty);
      expect(model.error, contains('Choose'));
    },
  );

  testWidgets(
    'actual NG AI picker cancel grants nothing; selection rewrites and shows effective query',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final conn = _connection();
      final rewrites = <http.Request>[];
      final searches = <Uri>[];
      final dashboard = DashboardClient.fromConnection(
        conn,
        httpClient: MockClient((req) async {
          if (req.url.path == '/') {
            return http.Response(
              '<script>window.__HERMES_SESSION_TOKEN__="fixture-token";</script>',
              200,
            );
          }
          if (req.url.path.endsWith('model/options')) {
            return http.Response(
              jsonEncode({
                'providers': [
                  {
                    'slug': 'openai',
                    'authenticated': true,
                    'models': ['gpt-oss-20b'],
                  },
                  {
                    'slug': 'unconfigured',
                    'authenticated': false,
                    'models': ['never-offer'],
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.path.endsWith('sessions/search')) {
            searches.add(req.url);
            return http.Response(
              jsonEncode({
                'q': 'needle',
                'results': [_row('hit')],
              }),
              200,
            );
          }
          return http.Response('{"sessions":[],"total":0}', 200);
        }),
      );
      final gateway = _Gateway(
        conn,
        dashboard: dashboard,
        restHttpClient: MockClient((req) async {
          rewrites.add(req);
          return http.Response('{"query":"needle"}', 200);
        }),
      );
      addTearDown(gateway.dispose);
      final model = NgSessionsModel(
        await _scope(prefs, gateway, const SizedBox()),
      );
      addTearDown(model.dispose);
      await _pump(
        tester,
        prefs,
        gateway,
        Scaffold(
          body: SizedBox(
            width: 360,
            child: NgSessionsSidebar(
              model: model,
              currentSessionId: null,
              onOpen: (_) {},
              onNewChat: () {},
              onDestination: (_) {},
              docked: true,
            ),
          ),
        ),
      );
      await tester.enterText(
        find.byKey(const Key('ng-session-search')),
        'where is the needle',
      );
      await tester.tap(find.byIcon(Icons.phone_android));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (w) =>
              w is CheckedPopupMenuItem<SessionSearchMode> &&
              w.value == SessionSearchMode.ai,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('gpt-oss-20b'), findsOneWidget);
      expect(find.text('never-offer'), findsNothing);
      expect(rewrites, isEmpty);
      Navigator.of(tester.element(find.text('gpt-oss-20b'))).pop();
      await tester.pumpAndSettle();
      expect(model.searchAccess.mode, SessionSearchMode.local);
      expect(rewrites, isEmpty);
      await tester.tap(find.byIcon(Icons.phone_android));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (w) =>
              w is CheckedPopupMenuItem<SessionSearchMode> &&
              w.value == SessionSearchMode.ai,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('gpt-oss-20b'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(rewrites, hasLength(1));
      expect(searches.single.queryParameters['q'], 'needle');
      expect(find.byKey(const Key('ng-ai-searched-for')), findsOneWidget);
      expect(model.searchAccess.mode, SessionSearchMode.ai);
      expect(
        SessionSearchPreferences(
          prefs,
        ).readMode(connectionIdentity: sessionSearchIdentity(conn)),
        SessionSearchMode.ai,
      );
    },
  );

  testWidgets(
    'native local_device provenance disables AI with no model/options or rewrite fetch',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final conn = _connection(signInMethod: 'local_device');
      await _aiConsent(prefs, conn);
      final requests = <Uri>[];
      final client = MockClient((req) async {
        requests.add(req.url);
        return http.Response('{}', 200);
      });
      final gateway = _Gateway(
        conn,
        dashboard: DashboardClient.fromConnection(conn, httpClient: client),
        restHttpClient: client,
      );
      addTearDown(gateway.dispose);
      final model = NgSessionsModel(
        await _scope(prefs, gateway, const SizedBox()),
      );
      addTearDown(model.dispose);
      await _pump(
        tester,
        prefs,
        gateway,
        Scaffold(
          body: SizedBox(
            width: 360,
            child: NgSessionsSidebar(
              model: model,
              currentSessionId: null,
              onOpen: (_) {},
              onNewChat: () {},
              onDestination: (_) {},
              docked: true,
            ),
          ),
        ),
      );
      model.search('private local query');
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byIcon(Icons.auto_awesome));
      await tester.pumpAndSettle();
      expect(find.textContaining('AI search unavailable'), findsOneWidget);
      final option = tester.widget<CheckedPopupMenuItem<SessionSearchMode>>(
        find.byWidgetPredicate(
          (w) =>
              w is CheckedPopupMenuItem<SessionSearchMode> &&
              w.value == SessionSearchMode.ai,
        ),
      );
      expect(option.enabled, isFalse);
      expect(requests, isEmpty);
      expect(model.error, isNotNull);
    },
  );

  for (final status in [401, 404, 500]) {
    testWidgets(
      'actual NG rewrite HTTP $status has honest failure or literal outage fallback',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final conn = _connection();
        await _aiConsent(prefs, conn);
        final searches = <Uri>[];
        final gateway = _Gateway(
          conn,
          restHttpClient: MockClient((_) async => http.Response('{}', status)),
          dashboard: DashboardClient.fromConnection(
            conn,
            httpClient: MockClient((req) async {
              if (req.url.path == '/') {
                return http.Response(
                  '<script>window.__HERMES_SESSION_TOKEN__="fixture-token";</script>',
                  200,
                );
              }
              searches.add(req.url);
              return http.Response('{"results":[]}', 200);
            }),
          ),
        );
        addTearDown(gateway.dispose);
        final model = NgSessionsModel(
          await _scope(prefs, gateway, const SizedBox()),
        );
        addTearDown(model.dispose);
        model.search('original query');
        await tester.pump(const Duration(seconds: 1));
        if (status == 500) {
          expect(searches.single.queryParameters['q'], 'original query');
          expect(model.rewrittenQuery, 'original query');
        } else {
          expect(searches, isEmpty);
          expect(model.error, isNotNull);
          if (status == 404) {
            expect(
              model.error,
              contains('does not support AI search rewriting'),
            );
          }
        }
      },
    );
  }

  for (final revoke in ['mode', 'profile', 'account']) {
    testWidgets(
      'pending AI rewrite cannot dispatch search after $revoke revocation',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final conn = _connection();
        await _aiConsent(prefs, conn);
        final pending = Completer<http.Response>();
        final requests = <Uri>[];
        final gateway = _Gateway(
          conn,
          dashboard: DashboardClient.fromConnection(
            conn,
            httpClient: MockClient((req) async {
              requests.add(req.url);
              return http.Response('{}', 200);
            }),
          ),
          restHttpClient: MockClient((_) => pending.future),
        );
        addTearDown(gateway.dispose);
        final model = NgSessionsModel(
          await _scope(prefs, gateway, const SizedBox()),
        );
        addTearDown(model.dispose);
        model.search('original query');
        await tester.pump(const Duration(seconds: 1));
        if (revoke == 'mode') {
          await model.searchAccess.setServer(false);
        } else if (revoke == 'profile') {
          final other = _Gateway(_connection(profile: 'other'));
          addTearDown(other.dispose);
          model.scope = await _scope(prefs, other, const SizedBox());
        } else {
          ConnectionMutationBarrier.begin([conn.id]).release();
        }
        pending.complete(http.Response('{"query":"rewritten"}', 200));
        await tester.pump(const Duration(seconds: 1));
        expect(requests, isEmpty);
        expect(model.sessions, isEmpty);
      },
    );
  }

  testWidgets(
    'named-profile AI is explicitly unsupported, never uses default model credentials',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final conn = _connection(profile: 'restricted-local');
      await _aiConsent(prefs, conn);
      final requests = <Uri>[];
      final client = MockClient((req) async {
        requests.add(req.url);
        return http.Response('{}', 200);
      });
      final gateway = _Gateway(
        conn,
        dashboard: DashboardClient.fromConnection(conn, httpClient: client),
        restHttpClient: client,
      );
      addTearDown(gateway.dispose);
      final model = NgSessionsModel(
        await _scope(prefs, gateway, const SizedBox()),
      );
      addTearDown(model.dispose);
      model.search('private local query');
      await tester.pump(const Duration(seconds: 1));
      expect(requests, isEmpty);
      expect(model.error, contains('no verified profile selector'));
    },
  );

  testWidgets(
    'unassigned metadata failure does not label every chat unassigned; retry works',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final conn = _connection();
      final requests = <Uri>[];
      final gateway = _Gateway(
        conn,
        dashboard: DashboardClient.fromConnection(
          conn,
          httpClient: MockClient((req) async {
            requests.add(req.url);
            if (req.url.path == '/') {
              return http.Response(
                '<script>window.__HERMES_SESSION_TOKEN__="fixture-token";</script>',
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'sessions': [_row('home')],
                'total': 1,
              }),
              200,
            );
          }),
        ),
      )..treeFails = true;
      addTearDown(gateway.dispose);
      await _pump(tester, prefs, gateway, NgMorePage(onOpenSession: (_) {}));
      await tester.tap(find.byKey(const Key('ng-more-unassigned')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ng-unassigned-error')), findsOneWidget);
      expect(find.text('Chat home'), findsNothing);
      expect(requests, isEmpty);
      gateway.treeFails = false;
      await tester.tap(find.byKey(const Key('ng-unassigned-refresh')));
      await tester.pumpAndSettle();
      expect(find.text('Chat home'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('ng-unassigned-search')),
        'absent',
      );
      await tester.pump();
      expect(find.text('Chat home'), findsNothing);
    },
  );

  testWidgets(
    'unassigned pending tree loses authority after account replacement',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final conn = _connection();
      final requests = <Uri>[];
      final gateway = _Gateway(
        conn,
        dashboard: DashboardClient.fromConnection(
          conn,
          httpClient: MockClient((req) async {
            requests.add(req.url);
            return http.Response('{}', 200);
          }),
        ),
      )..treePending = Completer<Map<String, dynamic>>();
      addTearDown(gateway.dispose);
      await _pump(
        tester,
        prefs,
        gateway,
        NgMorePage(onOpenSession: (_) => fail('stale route opened')),
      );
      await tester.tap(find.byKey(const Key('ng-more-unassigned')));
      await tester.pump(const Duration(milliseconds: 300));
      ConnectionMutationBarrier.begin([conn.id]).release();
      gateway.treePending!.complete({'projects': [], 'scoped_session_ids': []});
      await tester.pump(const Duration(milliseconds: 100));
      expect(requests, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('user Ask loads one image only after consent, Off never loads', (
    tester,
  ) async {
    final net = _record();
    await _userChat(
      tester,
      '![first](https://a.example/a.png)\n\n![second](https://b.example/b.png)',
    );
    expect(net.requests, isEmpty);
    await tester.tap(find.byKey(const ValueKey('embed-load-image:a.example')));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(net.hosts, {'a.example'});
    expect(
      find.byKey(const ValueKey('embed-load-image:b.example')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    net.requests.clear();
    await _userChat(
      tester,
      '![off](https://c.example/c.png)',
      mode: InlineEmbedMode.off,
    );
    expect(net.requests, isEmpty);
    expect(
      find.byKey(const ValueKey('embed-link-https://c.example/c.png')),
      findsOneWidget,
    );
  });

  testWidgets(
    'user allowlist does not authorize cross-host redirect or plain HTTP',
    (tester) async {
      final net = _record();
      net.redirects['https://a.example/a.png'] =
          'https://tracker.example/b.png';
      await _userChat(
        tester,
        '![redirect](https://a.example/a.png)\n\n![http](http://a.example/b.png)',
        allowed: {'image:a.example'},
      );
      expect(net.requests.map((u) => '$u').toList(), [
        'https://a.example/a.png',
      ]);
      expect(
        find.byKey(const ValueKey('embed-link-http://a.example/b.png')),
        findsOneWidget,
      );
      expect(
        net.headerWrites.where(
          (h) =>
              h.toLowerCase().contains('authorization') ||
              h.toLowerCase().contains('cookie'),
        ),
        isEmpty,
      );
      expect(net.log, isEmpty);
    },
  );

  for (final cap in ['bytes', 'decoded']) {
    testWidgets('actual user image rejects $cap cap', (tester) async {
      final net = _record();
      const uri = 'https://a.example/large.png';
      net.bodies[uri] = cap == 'decoded'
          ? completedHugePng
          : List<int>.filled(9 * 1024 * 1024, 0);
      if (cap == 'bytes') net.streamed.add(uri);
      await _userChat(tester, '![$cap]($uri)', mode: InlineEmbedMode.always);
      await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      expect(net.requests.map((u) => '$u'), [uri]);
      expect(find.textContaining("Couldn't load the image"), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('user Markdown retains Classic web-only explicit link handling', (
    tester,
  ) async {
    _record();
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final opened = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'launch') {
        opened.add((call.arguments as Map)['url'] as String);
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await _userChat(
      tester,
      '[unsafe](file:///etc/passwd) [safe](https://example.org/docs)',
    );
    final markdown = tester.widget<MarkdownBody>(
      find.byType(MarkdownBody).first,
    );
    for (final href in [
      'file:///etc/passwd',
      'javascript:alert(1)',
      'intent://private',
      '/etc/passwd',
      'https://user:secret@example.org/private',
    ]) {
      markdown.onTapLink!('unsafe', href, '');
      await tester.pump();
    }
    expect(opened, isEmpty);
    markdown.onTapLink!('safe', 'https://example.org/docs', '');
    await tester.pump();
    expect(opened, ['https://example.org/docs']);
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'user Markdown and Off embed links retain bubble contrast in ${brightness.name}',
      (tester) async {
        final net = _record();
        await _userChat(
          tester,
          '# Heading\n\n**Strong** *em* [docs](https://example.org) `code`\n\n![chart](https://a.example/a.png)\n\n```dart\nfinal x = 1;\n```',
          mode: InlineEmbedMode.off,
          brightness: brightness,
        );
        final markdown = tester.widget<MarkdownBody>(
          find.byType(MarkdownBody).first,
        );
        final context = tester.element(find.byType(MarkdownBody).first);
        final ink = NgColors.of(context).onUserBubble;
        expect(markdown.styleSheet!.a!.color, ink);
        expect(markdown.styleSheet!.strong!.fontWeight, FontWeight.bold);
        expect(markdown.styleSheet!.code!.color, ink);
        final bubble = find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('ng-user-bubble-'),
        );
        final fill =
            (tester.widget<Container>(bubble).decoration! as BoxDecoration)
                .color!;
        final a = ink.computeLuminance() + 0.05;
        final b = fill.computeLuminance() + 0.05;
        expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5));
        final link = tester.widget<Text>(
          find.descendant(
            of: find.byKey(
              const ValueKey('embed-link-https://a.example/a.png'),
            ),
            matching: find.byType(Text),
          ),
        );
        expect(link.style!.color, ink);
        expect(find.byType(MarkdownCodeBlock), findsOneWidget);
        expect(net.requests, isEmpty);
      },
    );
  }

  testWidgets(
    'More opens real unassigned browser, excludes filed archived and machine rows',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final requests = <Uri>[];
      final conn = _connection(profile: 'research');
      final dashboard = DashboardClient.fromConnection(
        conn,
        httpClient: MockClient((request) async {
          if (request.url.path == '/') {
            return http.Response(
              '<script>window.__HERMES_SESSION_TOKEN__="fixture-token";</script>',
              200,
            );
          }
          requests.add(request.url);
          if (request.url.path.endsWith('/sessions')) {
            final offset =
                int.tryParse(request.url.queryParameters['offset'] ?? '') ?? 0;
            return http.Response(
              jsonEncode({
                'sessions': offset == 0
                    ? [
                        _row('filed'),
                        _row('home'),
                        _row('cron', source: 'cron'),
                        _row('kanban', source: 'kanban'),
                        _row('archived', archived: true),
                      ]
                    : [_row('older')],
                'total': 6,
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );
      final gateway = _Gateway(conn, dashboard: dashboard);
      addTearDown(gateway.dispose);
      Session? opened;
      await _pump(
        tester,
        prefs,
        gateway,
        NgMorePage(onOpenSession: (s) => opened = s),
      );
      expect(find.byTooltip('Unassigned chats'), findsOneWidget);
      await tester.tap(find.byKey(const Key('ng-more-unassigned')));
      await tester.pumpAndSettle();
      expect(
        find.text('Chat home'),
        findsOneWidget,
        reason:
            '${requests.toList()} ${find.byType(Text).evaluate().map((e) => (e.widget as Text).data)}',
      );
      expect(find.text('Chat older'), findsOneWidget);
      for (final id in ['filed', 'cron', 'kanban', 'archived']) {
        expect(find.text('Chat $id'), findsNothing);
      }
      expect(gateway.rpc, contains('projects.tree'));
      expect(
        requests
            .where((u) => u.path.endsWith('/sessions'))
            .every((u) => u.queryParameters['profile'] == 'research'),
        isTrue,
      );
      await tester.tap(find.text('Chat older'));
      await tester.pumpAndSettle();
      expect(opened?.id, 'older');
    },
  );

  testWidgets('persisted AI mode rewrites before actual NG HTTP search', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final conn = _connection();
    final preferences = SessionSearchPreferences(prefs);
    await preferences.saveAiModel(
      connectionIdentity: sessionSearchIdentity(conn),
      selection: const AiSearchModel(provider: 'openai', model: 'gpt-oss-20b'),
    );
    await preferences.saveMode(
      connectionIdentity: sessionSearchIdentity(conn),
      mode: SessionSearchMode.ai,
    );
    final rewrites = <http.Request>[];
    final searches = <Uri>[];
    final dashboard = DashboardClient.fromConnection(
      conn,
      httpClient: MockClient((req) async {
        if (req.url.path == '/') {
          return http.Response(
            '<script>window.__HERMES_SESSION_TOKEN__="fixture-token";</script>',
            200,
          );
        }
        if (req.url.path.endsWith('/sessions/search')) {
          searches.add(req.url);
          return http.Response(
            jsonEncode({
              'results': [
                {'session_id': 'hit', ..._row('hit'), 'snippet': 'needle'},
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );
    final gateway = _Gateway(
      conn,
      dashboard: dashboard,
      restHttpClient: MockClient((req) async {
        rewrites.add(req);
        return http.Response('{"query":"needle"}', 200);
      }),
    );
    addTearDown(gateway.dispose);
    final scope = await _scope(prefs, gateway, const SizedBox());
    final model = NgSessionsModel(scope);
    addTearDown(model.dispose);
    model.search('where did we discuss needles');
    await tester.pump(const Duration(seconds: 1));
    expect(rewrites, hasLength(1));
    expect(rewrites.single.url.path, '/v1/search/rewrite');
    expect(jsonDecode(rewrites.single.body), {
      'query': 'where did we discuss needles',
      'provider': 'openai',
      'model': 'gpt-oss-20b',
    });
    expect(searches, isNotEmpty, reason: model.error);
    expect(searches.single.queryParameters['q'], 'needle');
    expect(model.sessions.map((s) => s.id), contains('hit'));
  });

  testWidgets(
    'user Markdown renders styles and consent-gated remote images on actual NG transcript',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final gateway = _Gateway(_connection());
      final chat = NgChatController(gateway, sessionId: 's')
        ..runtimeId = 'runtime'
        ..debugApplyHistory([
          {
            'role': 'user',
            'content':
                '**Strong** [link](https://example.org)\n\n![remote](https://images.example.org/a.png)',
          },
        ]);
      addTearDown(() {
        chat.dispose();
        gateway.dispose();
      });
      await _pump(
        tester,
        prefs,
        gateway,
        Scaffold(
          body: NgChatView(chat: chat, onOpenSidebar: () {}, onNewChat: () {}),
        ),
      );
      final bubble = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('ng-user-bubble-'),
      );
      expect(
        find.descendant(of: bubble, matching: find.byType(MarkdownBody)),
        findsOneWidget,
      );
      expect(find.text('Load'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
