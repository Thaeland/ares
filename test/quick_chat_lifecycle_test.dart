/// The Quick chat lifecycle, end to end.
///
/// `buildNewChatDraft` computed a 72 h deadline and `QuickChatStore` can now
/// hold it, but a stored deadline that nothing enforces is a comment. These
/// tests pin the two halves that make Quick chat real:
///
/// 1. **Enforcement** — [buildHomeDigest] drops an expired Quick chat from the
///    resumable sections, which is what "auto-archives after 72 hours" means
///    on screen. Blocked work is exempt: hiding a chat that is waiting on the
///    user would be a silent deletion of their attention, which the roadmap
///    forbids.
/// 2. **Wiring** — starting a Quick chat from Home's New button actually
///    records it, and starting a Project chat records nothing.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/dashboard_api_client.dart';
import 'package:hermes_android/core/services/quick_chat_store.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/utils/home_digest.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_l10n.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/main_page.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

final _now = DateTime.utc(2026, 8, 29, 12);

double _secondsAgo(Duration ago) =>
    _now.subtract(ago).millisecondsSinceEpoch / 1000.0;

Session _session(
  String id, {
  Duration startedAgo = const Duration(hours: 1),
  Duration? endedAgo,
}) {
  return Session(
    id: id,
    title: 'Chat $id',
    model: 'claude-opus-5',
    source: 'mobile',
    messageCount: 2,
    isActive: endedAgo == null,
    preview: '',
    startedAt: _secondsAgo(startedAgo),
    endedAt: endedAgo == null ? null : _secondsAgo(endedAgo),
  );
}

List<String> _idsIn(HomeDigest digest, HomeSectionKind kind) {
  for (final section in digest.sections) {
    if (section.kind == kind) {
      return section.items.map((item) => item.session.id).toList();
    }
  }
  return const [];
}

SavedConnection _connection() => SavedConnection(
  id: 'conn-1',
  label: 'Miniserver',
  host: 'carlos-miniserver',
  port: 9119,
  apiKey: '',
  desktopGatewayUrl: 'http://carlos-miniserver:9119',
  singleLogin: true,
  signInMethod: 'none',
);

class _EmptySessionsApi extends DashboardApiClient {
  _EmptySessionsApi(super.dashboard) : super.withDashboard();

  @override
  Future<bool?> showSubagentSessions({String? profile}) async => false;

  @override
  Future<SessionListPage> getSessionsPage({
    int limit = 50,
    int offset = 0,
    String? title,
    String? excludeSources,
    bool Function()? maySendSearch,
    Duration timeout = ApiClient.requestTimeout,
  }) async => const SessionListPage(sessions: [], hasMore: false);
}

class _LifecycleGateway extends NextGenGateway {
  _LifecycleGateway() : super(_connection()) {
    api = _EmptySessionsApi(dashboard);
  }

  final calls = <(String, Map<String, dynamic>)>[];
  final socketStub = WsClient('http://carlos-miniserver:9119');

  @override
  void start() {}

  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => socketStub;

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((method, Map.of(params)));
    return switch (method) {
      'projects.list' => {
        'projects': [
          {
            'id': 'p1',
            'slug': 'hermes-android',
            'name': 'Hermes Android',
            'archived': false,
            'created_at': 1750000000,
            'primary_path': '/srv/projects/hermes-android',
            'folders': const <Object>[],
          },
        ],
      },
      'session.create' => {
        'session_id': 'runtime-${calls.length}',
        'stored_session_id': 'stored-${calls.length}',
        'info': const <String, dynamic>{},
      },
      'prompt.submit' => {'status': 'started'},
      _ => const <String, dynamic>{},
    };
  }
}

Future<_LifecycleGateway> _pumpNextGen(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final gateway = _LifecycleGateway();
  final prefs = await SharedPreferences.getInstance();
  final manager = ConnectionManager(prefs);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
      builder: (_, child) => NgLocalizationScope(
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
      home: const NgMainPage(),
    ),
  );
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    gateway.dispose();
  });
  return gateway;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('an expired quick chat leaves Home', () {
    test('it is dropped from Continue working', () {
      final digest = buildHomeDigest(
        sessions: [_session('quick'), _session('durable')],
        now: _now,
        archived: const {'quick'},
      );

      expect(_idsIn(digest, HomeSectionKind.continueWorking), ['durable']);
    });

    test('it is dropped from Recently completed too', () {
      final digest = buildHomeDigest(
        sessions: [
          _session('quick', endedAgo: const Duration(hours: 2)),
          _session('durable', endedAgo: const Duration(hours: 2)),
        ],
        now: _now,
        archived: const {'quick'},
      );

      expect(_idsIn(digest, HomeSectionKind.completedRecently), ['durable']);
    });

    test('but blocked work is never hidden by the archive', () {
      // Auto-archive is an organization rule. Applying it to a chat that is
      // waiting on the user would hide the one thing Home exists to show.
      final digest = buildHomeDigest(
        sessions: [_session('quick')],
        now: _now,
        attention: const {'quick': 'Approval requested'},
        archived: const {'quick'},
      );

      expect(_idsIn(digest, HomeSectionKind.needsYou), ['quick']);
      expect(digest.blockedCount, 1);
    });

    test('and running work is never hidden either', () {
      // A quick chat whose deadline passed mid-turn is still doing work.
      final digest = buildHomeDigest(
        sessions: [_session('quick')],
        now: _now,
        running: const {'quick'},
        archived: const {'quick'},
      );

      expect(_idsIn(digest, HomeSectionKind.running), ['quick']);
    });

    test('an archived id matching no session invents nothing', () {
      final digest = buildHomeDigest(
        sessions: [_session('durable')],
        now: _now,
        archived: const {'ghost'},
      );

      expect(_idsIn(digest, HomeSectionKind.continueWorking), ['durable']);
    });

    test('archiving every chat produces the calm empty digest', () {
      final digest = buildHomeDigest(
        sessions: [_session('quick')],
        now: _now,
        archived: const {'quick'},
      );

      expect(digest.isEmpty, isTrue);
      expect(digest.blockedCount, 0);
    });
  });

  group('the New button records the lifecycle', () {
    testWidgets('a quick chat is recorded with its 72 h deadline', (
      tester,
    ) async {
      await _pumpNextGen(tester);
      await tester.tap(find.byKey(const Key('ng-brand-new-chat')));
      await tester.pump();
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(await chat.send('One-off question'), isTrue);
      await tester.pump();

      final prefs = await SharedPreferences.getInstance();
      final state = await QuickChatStore(prefs, connectionId: 'conn-1').load();
      final id = chat.storedId!;

      expect(state.isQuick(id), isTrue);
      expect(
        state.expiresAtFor(id)!.difference(DateTime.now().toUtc()).inHours,
        inInclusiveRange(71, 72),
      );
    });

    testWidgets('a project chat is never put on an archive timer', (
      tester,
    ) async {
      await _pumpNextGen(tester);
      await tester.tap(find.byKey(const Key('ng-brand-new-chat')));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.tap(find.byKey(const Key('nextgen-project-picker')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(CheckedPopupMenuItem<String>, 'Hermes Android'),
      );
      await tester.pumpAndSettle();
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(chat.workingDirectory, '/srv/projects/hermes-android');
      expect(await chat.send('Project work'), isTrue);

      final prefs = await SharedPreferences.getInstance();
      final state = await QuickChatStore(prefs, connectionId: 'conn-1').load();

      expect(state.isQuick(chat.storedId!), isFalse);
    });
  });
}
