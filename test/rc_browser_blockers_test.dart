// Browser/Quick durability and Activity safety through actual NextGen pages.
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/gateway_turn_application_controller.dart';
import 'package:hermes_android/core/services/operational_activity_store.dart';
import 'package:hermes_android/core/services/quick_chat_store.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/unassigned_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
// This platform interface is already used by the original durability fixture.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'support/ng_migration_d1_browser.dart';
import 'support/ng_migration_d1_browser_flow.dart';

class _Server {
  String title = 'Initial', id = 'chat';
  String? root;
  bool archived = false, fail = false;
  int activeReads = 0, archiveReads = 0, patches = 0;
  Completer<http.Response>? held;
  Map<String, Object?> row() => {
    'id': id,
    'lineage_root_id': ?root,
    'title': title,
    'source': 'cli',
    'model': 'model',
    'message_count': 4,
    'preview': 'Retained preview',
    'started_at': 1,
    'last_active': 2,
    'archived': archived,
    'pinned': true,
  };
  late final client = MockClient((r) async {
    if (r.url.path == '/') {
      return http.Response(
        'window.__HERMES_SESSION_TOKEN__="fixture-token";',
        200,
      );
    }
    if (r.method == 'PATCH') {
      patches++;
      final body = jsonDecode(r.body) as Map;
      if (body.containsKey('title')) title = body['title'] as String;
      if (body.containsKey('archived')) archived = body['archived'] as bool;
      return http.Response(jsonEncode({'session': row()}), 200);
    }
    if (r.url.queryParameters['archived'] == 'only') {
      archiveReads++;
      return http.Response(
        jsonEncode({
          'sessions': archived ? [row()] : [],
          'total': archived ? 1 : 0,
        }),
        200,
      );
    }
    if (r.url.path.endsWith('/messages')) {
      return http.Response('{"data":[]}', 200);
    }
    if (r.url.path.endsWith('/chat')) {
      return http.Response(jsonEncode({'session': row()}), 200);
    }
    activeReads++;
    final wait = held;
    held = null;
    if (wait != null) return wait.future;
    return fail
        ? http.Response('{"error":"active offline"}', 503)
        : http.Response(
            jsonEncode({
              'sessions': archived ? [] : [row()],
              'has_more': false,
            }),
            200,
          );
  });
  Future<NgD1Browser> mount(
    WidgetTester tester, {
    String id = 'blockers',
  }) async {
    final b = await NgD1Browser.create(
      client,
      id: id,
      rpc: (m, p) => {'projects': []},
    );
    addTearDown(b.dispose);
    await b.mount(tester);
    await ngD1Frames(tester);
    return b;
  }
}

Future<void> _archived(WidgetTester t, NgD1Browser b) async {
  await t.pumpWidget(const SizedBox.shrink());
  await b.mount(t, page: NgArchivedPage(onOpenSession: b.opened.add));
  await ngD1Frames(t);
}

class RejectingPreferences extends InMemorySharedPreferencesStore {
  RejectingPreferences() : super.empty();
  bool reject = false;
  bool rejectReload = false;
  int attempts = 0;
  @override
  Future<Map<String, Object>> getAll() {
    if (rejectReload) throw StateError('preference reload unavailable');
    return super.getAll();
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key.startsWith('flutter.quick_chats_v1_')) {
      attempts++;
      if (reject) return false;
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test(
    'Quick promotion rejects false durability and repairs phantom cache before retry',
    () async {
      final platform = RejectingPreferences();
      SharedPreferencesStorePlatform.instance = platform;
      final prefs = await SharedPreferences.getInstance();
      final store = QuickChatStore(prefs, connectionId: 'reject');
      final expired = DateTime.now().subtract(const Duration(days: 1));
      await store.record('chat', expiresAt: expired);
      platform.reject = true;
      await expectLater(store.promote('chat'), throwsStateError);
      expect(
        (await store.load()).statusFor('chat', DateTime.now()),
        QuickChatStatus.archived,
      );
      platform.reject = false;
      await store.promote('chat');
      await prefs.reload();
      expect(
        (await QuickChatStore(
          prefs,
          connectionId: 'reject',
        ).load()).statusFor('chat', DateTime.now()),
        QuickChatStatus.promoted,
      );
      expect(platform.attempts, 3);
    },
  );

  test(
    'failed cache repair cannot turn a rejected promotion into later success',
    () async {
      final platform = RejectingPreferences();
      SharedPreferencesStorePlatform.instance = platform;
      final prefs = await SharedPreferences.getInstance();
      final original = QuickChatStore(prefs, connectionId: 'repair-retry');
      await original.record(
        'chat',
        expiresAt: DateTime.now().subtract(const Duration(days: 1)),
      );
      platform.reject = true;
      platform.rejectReload = true;
      await expectLater(original.promote('chat'), throwsStateError);
      final replacement = QuickChatStore(prefs, connectionId: 'repair-retry');
      await expectLater(replacement.promote('chat'), throwsStateError);
      expect(
        platform.attempts,
        2,
        reason: 'the phantom cache cannot bypass failed repair',
      );
      platform.reject = false;
      platform.rejectReload = false;
      await replacement.promote('chat');
      await prefs.reload();
      expect(
        (await replacement.load()).statusFor('chat', DateTime.now()),
        QuickChatStatus.promoted,
      );
      expect(platform.attempts, 3);
    },
  );

  testWidgets(
    'NextGen unarchive keeps retryable expired row after rejected local persistence',
    (tester) async {
      final platform = RejectingPreferences();
      SharedPreferencesStorePlatform.instance = platform;
      final prefs = await SharedPreferences.getInstance();
      final store = QuickChatStore(prefs, connectionId: 'restore-reject');
      await store.record(
        'chat',
        expiresAt: DateTime.now().subtract(const Duration(days: 1)),
      );
      final server = _Server()
        ..archived = true
        ..title = 'Expired conversation';
      final browser = await server.mount(tester, id: 'restore-reject');
      await _archived(tester, browser);
      platform.reject = true;
      await tester.tap(find.text('Restore'));
      await ngD1Frames(tester);
      expect(server.patches, 1);
      expect(find.text('Restored'), findsNothing);
      expect(find.text('Expired conversation'), findsOneWidget);
      expect(find.textContaining('Could not'), findsOneWidget);
      expect(
        (await store.load()).statusFor('chat', DateTime.now()),
        QuickChatStatus.archived,
      );
      platform.reject = false;
      await tester.tap(find.text('Retry'));
      await ngD1Frames(tester);
      expect(server.patches, 2);
      await prefs.reload();
      expect(
        (await store.load()).statusFor('chat', DateTime.now()),
        QuickChatStatus.promoted,
      );
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'complete empty archive replaces removed rows while active scan stays held',
    (tester) async {
      final server = _Server()
        ..archived = true
        ..title = 'Removed archive';
      final browser = await server.mount(tester);
      await _archived(tester, browser);
      expect(find.text('Removed archive'), findsOneWidget);
      final gate = Completer<http.Response>();
      server.held = gate;
      final active = browser.model.refresh();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete(http.Response('{"data":[]}', 200));
      });
      server.archived = false;
      await _archived(tester, browser);
      expect(find.text('Removed archive'), findsNothing);
      expect(find.text('Nothing archived'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      gate.complete(http.Response('{"data":[]}', 200));
      await active;
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  for (final failed in [false, true]) {
    testWidgets(
      'unresolved expired Quick ID cannot claim empty NextGen archive: failed=$failed',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        final store = QuickChatStore(prefs, connectionId: 'unknown');
        await store.record(
          'missing-expired',
          expiresAt: DateTime.now().subtract(const Duration(days: 1)),
        );
        final server = _Server()..fail = failed;
        final browser = await server.mount(tester, id: 'unknown');
        final gate = Completer<http.Response>();
        server.held = failed ? null : gate;
        addTearDown(() {
          if (!gate.isCompleted) {
            gate.complete(http.Response('{"data":[]}', 200));
          }
        });
        final read = browser.model.refresh();
        unawaited(read);
        await _archived(tester, browser);
        expect(
          find.text('Nothing archived'),
          findsNothing,
          reason:
              'an unresolved local expired ID is not an authoritative empty verdict',
        );
        expect(
          failed ? find.text('Retry') : find.byType(LinearProgressIndicator),
          findsOneWidget,
        );
        if (!gate.isCompleted) gate.complete(http.Response('{"data":[]}', 200));
        await read;
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  testWidgets(
    'NextGen Archived Retry resolves unknown Quick history through active authority',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      await QuickChatStore(
        prefs,
        connectionId: 'retry',
      ).record('chat', expiresAt: DateTime(2020));
      final server = _Server()..fail = true;
      final browser = await server.mount(tester, id: 'retry');
      await _archived(tester, browser);
      expect(find.text('Nothing archived'), findsNothing);
      final before = server.activeReads;
      final archiveBefore = server.archiveReads;
      server.fail = false;
      server.title = 'Recovered expired chat';
      await tester.tap(find.text('Retry'));
      await ngD1Frames(tester);
      expect(server.activeReads, before + 1);
      expect(server.archiveReads, archiveBefore);
      expect(find.text('Recovered expired chat'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  for (final archived in [false, true]) {
    testWidgets(
      'old NextGen aggregate preserves fresh ${archived ? 'archive' : 'active'} title epoch after local rename',
      (tester) async {
        final server = _Server()..archived = archived;
        final browser = await server.mount(tester);
        if (archived) await _archived(tester, browser);
        final row = Session.fromJson(server.row());
        await ngD1OpenChat(tester, browser, row);
        await tester.tap(find.text('Initial').last);
        await ngD1Frames(tester);
        await tester.enterText(
          find.byType(TextField).last,
          'Confirmed local rename',
        );
        await tester.tap(find.text('Save'));
        await ngD1Frames(tester);
        expect(server.title, 'Confirmed local rename');
        await ngD1Pop(tester);
        await ngD1Frames(tester);
        final gate = Completer<http.Response>();
        server.held = gate;
        final oldRead = browser.model.refresh();
        await ngD1Frames(tester);
        addTearDown(() {
          if (!gate.isCompleted) {
            gate.complete(http.Response('{"data":[]}', 200));
          }
        });
        server.title = 'New external title';
        final fresh = browser.model.refresh();
        await ngD1Frames(tester);
        gate.complete(
          http.Response(
            jsonEncode({
              'sessions': [
                {...server.row(), 'title': 'Initial'},
              ],
              'has_more': false,
            }),
            200,
          ),
        );
        await oldRead;
        await fresh;
        await ngD1Frames(tester);
        if (archived) await _archived(tester, browser);
        expect(find.text('New external title'), findsOneWidget);
        expect(find.text('Confirmed local rename'), findsNothing);
        expect(find.text('Initial'), findsNothing);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  testWidgets(
    'server pins in initial NextGen rows lead before held history completes',
    (tester) async {
      final server = _Server()..title = 'Pinned conversation';
      final browser = await server.mount(tester);
      final gate = Completer<http.Response>();
      server.held = gate;
      final read = browser.model.refresh();
      await ngD1Frames(tester);
      addTearDown(() {
        if (!gate.isCompleted) gate.complete(http.Response('{"data":[]}', 200));
      });
      expect(find.text('PINNED'), findsOneWidget);
      expect(browser.model.sessions.single.pinned, isTrue);
      gate.complete(
        http.Response(
          jsonEncode({
            'sessions': [server.row()],
            'has_more': false,
          }),
          200,
        ),
      );
      await read;
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  for (final unassigned in [false, true]) {
    testWidgets(
      'NextGen ${unassigned ? 'unassigned' : 'search'} rename reconciles retained browser',
      (tester) async {
        final server = _Server()..title = 'Initial title';
        final browser = await server.mount(tester);
        if (unassigned) {
          await browser.mount(
            tester,
            page: NgUnassignedPage(onOpenSession: browser.opened.add),
          );
          await ngD1Frames(tester);
        } else {
          browser.model.search('title');
          await ngD1Frames(tester);
        }
        await tester.tap(find.text('Initial title'));
        await ngD1OpenChat(tester, browser, browser.opened.last);
        await tester.tap(find.text('Initial title').last);
        await ngD1Frames(tester);
        await tester.enterText(
          find.byType(TextField).last,
          'Standalone saved title',
        );
        await tester.tap(find.text('Save'));
        await ngD1Frames(tester);
        expect(server.patches, 1);
        await ngD1Pop(tester);
        await ngD1Frames(tester);
        await browser.mount(tester);
        await ngD1Frames(tester);
        expect(find.text('Standalone saved title'), findsOneWidget);
        expect(find.text('Initial title'), findsNothing);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
  testWidgets(
    'persisted historical Activity tip retains root across NextGen and preference restart',
    (tester) async {
      final server = _Server()
        ..id = 'tip-1'
        ..root = 'root'
        ..title = 'Conversation';
      final browser = await server.mount(tester, id: 'lineage-restart');
      final store = OperationalActivityStore();
      final controller = GatewayTurnApplicationController(activityStore: store);
      final scope = controller
          .normalSessionFor(browser.gateway.connection)
          .scope;
      await store.put(
        OperationalActivityRecord(
          scope: scope,
          localSessionId: 'local',
          storedSessionId: 'tip-1',
          turnId: 'actual-turn',
          state: OperationalActivityState.completed,
          updatedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await controller.close();
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final durable = {for (final key in prefs.getKeys()) key: prefs.get(key)!};
      SharedPreferences.setMockInitialValues(durable);
      server.id = 'tip-2';
      final restarted = await NgD1Browser.create(
        server.client,
        id: 'lineage-restart',
      );
      addTearDown(restarted.dispose);
      await restarted.mount(
        tester,
        page: NgMorePage(onOpenSession: restarted.opened.add),
      );
      await ngD1Frames(tester);
      await tester.tap(find.text('Activity'));
      await ngD1Frames(tester);
      expect(find.text('Conversation'), findsOneWidget);
      await tester.tap(find.text('Conversation'));
      await ngD1Frames(tester);
      expect(restarted.opened.map((s) => s.id), ['tip-2']);
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'uncached NextGen Activity root lookup navigates to canonical returned tip',
    (tester) async {
      var lookups = 0;
      final browser = await NgD1Browser.create(
        MockClient((r) async {
          if (r.url.path.endsWith('/root')) {
            lookups++;
            return http.Response(
              '{"session":{"id":"canonical-tip","title":"Canonical title"}}',
              200,
            );
          }
          return http.Response('{"data":[]}', 200);
        }),
        id: 'activity-lookup',
      );
      addTearDown(browser.dispose);
      final activity = OperationalActivityStore();
      final owner = GatewayTurnApplicationController(activityStore: activity);
      addTearDown(owner.close);
      await activity.put(
        OperationalActivityRecord(
          scope: owner.normalSessionFor(browser.gateway.connection).scope,
          localSessionId: 'local',
          storedSessionId: 'root',
          turnId: 'actual-turn',
          state: OperationalActivityState.completed,
          updatedAtEpochMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await browser.mount(
        tester,
        page: NgMorePage(onOpenSession: browser.opened.add),
      );
      await ngD1Frames(tester);
      await tester.tap(find.text('Activity'));
      await ngD1Frames(tester);
      await tester.tap(find.textContaining('root'));
      await ngD1Frames(tester);
      expect(lookups, 1);
      expect(browser.opened.map((s) => s.id), ['canonical-tip']);
      expect(browser.opened.single.title, 'Canonical title');
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
