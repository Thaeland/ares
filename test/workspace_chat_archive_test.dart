import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/quick_chat_store.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;

import 'support/ng_migration_d2_workspace_browser.dart';

class _ArchiveHost {
  bool archived = false;
  bool pinned = true;
  final writes = <Map<String, dynamic>>[];
  int readBacks = 0;
  Future<http.Response>? heldWrite;
  bool failWrite = false;
  Map<String, dynamic> row() => {
    ...workspaceRow(
      'stored-chat',
      'A conversation worth keeping',
      archived: archived,
      pinned: pinned,
    ),
    'source': 'cli',
    'model': 'test-model',
    'message_count': 23,
    'preview': 'The original preview',
    '_lineage_root_id': 'root-chat',
  };
  Future<http.Response> handle(http.Request request) async {
    expectSync(request.url.host, 'desktop.invalid');
    expectSync(request.url.path, startsWith('/hermes/api/'));
    expectSync(request.headers['x-hermes-session-token'], 'workspace-token');
    expectSync(request.headers['authorization'], isNull);
    if (request.url.path.endsWith('/config')) return workspaceJson({});
    if (request.url.path.endsWith('/mutation-snapshot')) {
      return workspaceJson({'detail': 'Not Found'}, 404);
    }
    if (request.method == 'PATCH') {
      expectSync(request.url.path, '/hermes/api/sessions/stored-chat');
      writes.add(Map<String, dynamic>.from(jsonDecode(request.body) as Map));
      if (failWrite) return workspaceJson({'error': 'Gateway offline'}, 503);
      if (writes.last['archived'] case final bool value) archived = value;
      if (writes.last['pinned'] case final bool value) pinned = value;
      if (heldWrite != null) return heldWrite!;
      return workspaceJson({'session': row()});
    }
    if (request.url.path.endsWith('/sessions/stored-chat')) {
      readBacks++;
      return workspaceJson({'session': row()});
    }
    final offset = request.url.queryParameters['offset'] ?? '0';
    final archiveRead = request.url.queryParameters['archived'] == 'only';
    return workspacePage(
      offset == '0' && (!archiveRead || archived) ? [row()] : [],
    );
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'NextGen archive and restore fence old rows and preserve content identity',
    (tester) async {
      final host = _ArchiveHost();
      final old = workspaceHeld();
      var holdRead = false;
      final fixture = await WorkspaceFixture.create(
        tester,
        handle: (r) {
          if (holdRead &&
              r.method == 'GET' &&
              r.url.path.endsWith('/api/sessions') &&
              r.url.queryParameters['archived'] != 'only') {
            holdRead = false;
            return old.future;
          }
          return host.handle(r);
        },
      );
      await fixture.sidebar(tester);
      final stale = Map<String, dynamic>.of(host.row());
      holdRead = true;
      final pending = fixture.model.refresh();
      await workspaceFrames(tester);
      await workspaceMenu(tester, 'A conversation worth keeping', 'Archive');
      expect(host.writes, [
        {'archived': true, 'pinned': false},
      ]);
      expect(host.readBacks, 1);
      expect(find.text('A conversation worth keeping'), findsNothing);
      expect(fixture.model.unreadCount, 0);
      old.complete(workspacePage([stale]));
      await workspaceFrames(tester);
      await pending;
      expect(fixture.model.sessions, isEmpty);
      await fixture.mount(
        tester,
        NgArchivedPage(onOpenSession: fixture.opened.add),
      );
      expect(find.text('A conversation worth keeping'), findsOneWidget);
      await tester.tap(find.text('A conversation worth keeping'));
      final opened = fixture.opened.single;
      expect(opened.archived, isTrue);
      expect(opened.pinned, isFalse);
      expect(opened.messageCount, 23);
      expect(opened.preview, 'The original preview');
      expect(opened.model, 'test-model');
      expect(opened.lineageRootId, 'root-chat');
      await tester.tap(find.text('Restore'));
      await workspaceFrames(tester);
      expect(host.writes, [
        {'archived': true, 'pinned': false},
        {'archived': false},
      ]);
      expect(host.readBacks, 2);
      expect(find.text('A conversation worth keeping'), findsNothing);
      await fixture.sidebar(tester);
      expect(find.text('A conversation worth keeping'), findsOneWidget);
      expect(fixture.model.sessions.single.preview, 'The original preview');
      expect(fixture.model.sessions.single.pinned, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NextGen archive deduplicates another dispatch while confirmation is held',
    (tester) async {
      final host = _ArchiveHost();
      final held = workspaceHeld();
      host.heldWrite = held.future;
      final fixture = await WorkspaceFixture.create(
        tester,
        handle: host.handle,
      );
      await fixture.sidebar(tester);
      await workspaceMenu(tester, 'A conversation worth keeping', 'Archive');
      expect(host.writes, hasLength(1));
      expect(find.text('A conversation worth keeping'), findsOneWidget);
      await workspaceMenu(tester, 'A conversation worth keeping', 'Archive');
      expect(
        host.writes,
        hasLength(1),
        reason: 'a held intent owns the row until its verified acknowledgement',
      );
      held.complete(workspaceJson({'session': host.row()}));
      await workspaceFrames(tester);
      expect(find.text('A conversation worth keeping'), findsNothing);
    },
  );

  testWidgets(
    'NextGen failed archive preserves row content and Retry repeats the same intent',
    (tester) async {
      final host = _ArchiveHost()..failWrite = true;
      final fixture = await WorkspaceFixture.create(
        tester,
        handle: host.handle,
      );
      await fixture.sidebar(tester);
      await workspaceMenu(tester, 'A conversation worth keeping', 'Archive');
      expect(find.text('A conversation worth keeping'), findsOneWidget);
      expect(fixture.model.sessions.single.preview, 'The original preview');
      expect(find.textContaining('Gateway offline'), findsOneWidget);
      expect(host.writes, [
        {'archived': true, 'pinned': false},
      ]);
      host.failWrite = false;
      await tester.tap(find.text('Retry'));
      await workspaceFrames(tester);
      expect(host.writes, [
        {'archived': true, 'pinned': false},
        {'archived': true, 'pinned': false},
      ]);
      expect(find.text('A conversation worth keeping'), findsNothing);
    },
  );

  testWidgets(
    'NextGen disposal during an archive cannot publish into the departed list',
    (tester) async {
      final host = _ArchiveHost();
      final held = workspaceHeld();
      host.heldWrite = held.future;
      final fixture = await WorkspaceFixture.create(
        tester,
        handle: host.handle,
      );
      await fixture.sidebar(tester);
      await workspaceMenu(tester, 'A conversation worth keeping', 'Archive');
      expect(host.writes, hasLength(1));
      var publications = 0;
      fixture.model.addListener(() => publications++);
      await tester.pumpWidget(const SizedBox());
      held.complete(workspaceJson({'session': host.row()}));
      await workspaceFrames(tester);
      expect(publications, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'NextGen shared Home/sidebar attention rejects the pre-archive scan',
    (tester) async {
      final host = _ArchiveHost();
      final held = workspaceHeld();
      var hold = false;
      final fixture = await WorkspaceFixture.create(
        tester,
        handle: (r) {
          if (hold && r.url.path.endsWith('/api/sessions')) {
            hold = false;
            return held.future;
          }
          return host.handle(r);
        },
      );
      await fixture.sidebar(tester);
      final before = Map<String, dynamic>.of(host.row());
      hold = true;
      final pending = fixture.model.refresh();
      await workspaceFrames(tester);
      await workspaceMenu(tester, 'A conversation worth keeping', 'Archive');
      final published = <List<String>>[];
      fixture.model.addListener(
        () => published.add(fixture.model.sessions.map((s) => s.id).toList()),
      );
      held.complete(workspacePage([before]));
      await workspaceFrames(tester);
      await pending;
      expect(published, everyElement(isEmpty));
      expect(fixture.model.unreadCount, 0);
      expect(find.text('A conversation worth keeping'), findsNothing);
      // A later genuine external restore must not be masked permanently.
      host.archived = false;
      await fixture.model.refresh();
      await workspaceFrames(tester);
      expect(find.text('A conversation worth keeping'), findsOneWidget);
      expect(fixture.model.sessions.single.archived, isFalse);
    },
  );

  testWidgets(
    'NextGen Archived restores an expired Quick Chat and clears its local archive',
    (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final store = QuickChatStore(prefs, connectionId: 'quick-restore');
      await store.record('stored-chat', expiresAt: DateTime(2000));
      final host = _ArchiveHost()..pinned = false;
      final fixture = await WorkspaceFixture.create(
        tester,
        connection: workspaceConnection(id: 'quick-restore'),
        handle: host.handle,
      );
      await fixture.sidebar(tester);
      await fixture.mount(
        tester,
        NgArchivedPage(onOpenSession: fixture.opened.add),
      );
      expect(find.text('A conversation worth keeping'), findsOneWidget);
      await tester.tap(find.text('Restore'));
      await workspaceFrames(tester);
      expect(host.writes, [
        {'archived': false},
      ]);
      expect(
        (await QuickChatStore(
          prefs,
          connectionId: 'quick-restore',
        ).load()).statusFor('stored-chat', DateTime.now()),
        QuickChatStatus.promoted,
      );
      await fixture.sidebar(tester);
      expect(find.text('A conversation worth keeping'), findsOneWidget);
    },
  );

  testWidgets(
    'NextGen later reads respect external archives even when the server repeats pinned rows',
    (tester) async {
      final host = _ArchiveHost();
      final fixture = await WorkspaceFixture.create(
        tester,
        handle: host.handle,
      );
      await fixture.sidebar(tester);
      host.archived = true;
      await fixture.model.refresh();
      await workspaceFrames(tester);
      expect(
        find.text('A conversation worth keeping'),
        findsNothing,
        reason:
            'the server can backfill archived pins in an otherwise active page',
      );
      await fixture.mount(
        tester,
        NgArchivedPage(onOpenSession: fixture.opened.add),
      );
      expect(find.text('A conversation worth keeping'), findsOneWidget);
      expect(host.writes, isEmpty);
      await tester.tap(find.text('Restore'));
      await workspaceFrames(tester);
      expect(host.writes, [
        {'archived': false},
      ]);
    },
  );
}
