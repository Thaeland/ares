// Former Classic contracts exercised through the actual NextGen dock and RPC boundary.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/kanban_board_screen.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hermes_android/core/services/remote_workspace.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'support/ng_migration_d2_chat_chat.dart';
import 'support/fake_kanban_source.dart';
import 'support/kanban_board_fixture.dart';

final _connection = ngD2ChatConnection('ng-kanban');

final _en = lookupAppLocalizations(const Locale('en'));

Map<String, dynamic> _task(
  String id, {
  String title = 'Ship the dock',
  String status = 'ready',
  String? session = 'chat-a',
}) => {
  'id': id,
  'title': title,
  'status': status,
  'assignee': 'builder',
  'session_id': session,
};

/// The agent's side of one turn: it creates [cards] and answers.
class _Remote {
  _Remote({this.cards = const []});
  final List<Map<String, dynamic>> cards;
  List<Map<String, dynamic>> history = [];
  int submissions = 0;

  late NgD2ChatGateway gateway;
}

Future<void> _open(
  WidgetTester tester, {
  required String session,
  required _Remote remote,
  FakeKanbanSource? source,
  RemoteWorkspaceOwner? owner,
  double textScale = 1,
  bool live = true,
}) async {
  final history = NgD2HistoryClient()..rows = remote.history;
  final gateway = NgD2ChatGateway(
    connection: _connection,
    historyClient: history,
  );
  remote.gateway = gateway;
  gateway.rpc = (method, params) async {
    if (method == 'session.resume') {
      return {'session_id': 'rt-$session', 'running': false};
    }
    if (method == 'prompt.submit') {
      expectSync(params['session_id'], 'rt-$session');
      expectSync(params['text'], 'Put that on the board.');
      remote.submissions++;
      gateway.event('message.start', 'rt-$session');
      for (final card in remote.cards) {
        gateway.event('tool.start', 'rt-$session', {
          'tool_id': card['tool_id'],
          'name': 'kanban_create',
          'args': card['args'],
        });
        gateway.event('tool.complete', 'rt-$session', card);
      }
      gateway.event('message.complete', 'rt-$session', {'text': 'Done.'});
      return {'status': 'started'};
    }
    return {};
  };
  final chat = NgChatController(gateway, sessionId: session, title: 'Kanban');
  if (source != null) chat.debugKanbanSource = () => source;
  if (owner != null) chat.debugKanbanOwner = owner;
  if (live) {
    addTearDown(() {
      chat.dispose();
      gateway.dispose();
    });
    await chat.open();
  } else {
    // Real REST-only owner has no dashboard capability. Saved rows still
    // project into the dock without fabricating a live board transport.
    chat.dispose();
    gateway.dispose();
    final rest = NextGenGateway(
      SavedConnection(
        id: _connection.id,
        label: 'REST',
        host: 'fixture.invalid',
        port: 8642,
        apiKey: 'fixture-key',
      ),
      restHttpClient: history,
    );
    final restChat = NgChatController(rest, sessionId: session);
    addTearDown(() {
      restChat.dispose();
      rest.dispose();
    });
    await restChat.open();
    await mountD2Chat(tester, restChat, scale: textScale);
    return;
  }
  await mountD2Chat(tester, chat, scale: textScale);
}

Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const ValueKey('ng-composer-field')), text);
  await tester.pump();
  await tester.tap(find.byTooltip('Send'));
  await tester.pumpAndSettle();
}

/// Waits for work that leaves the fake clock (the board's HTTP fixture).
Future<void> _shown(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(finder, findsWidgets);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
}

const _dock = ValueKey('ng-dock');
const _toggle = ValueKey('ng-dock-kanban');
Finder _row(String id) => find.byKey(ValueKey('kanban-dock-card-$id'));
String _meta(WidgetTester tester, String id) =>
    tester.widget<Text>(find.byKey(ValueKey('kanban-dock-meta-$id'))).data!;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': false}));

  testWidgets('kanban_create in a turn makes a row appear with its status, '
      'and a board event updates it', (tester) async {
    tester.view.physicalSize = const Size(412, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final source = FakeKanbanSource();
    final remote = _Remote(
      cards: [
        kanbanCreateEvent(toolId: 'call-1', taskId: 't_1', status: 'todo'),
      ],
    );
    await _open(tester, session: 'chat-a', remote: remote, source: source);
    expect(find.byKey(_toggle), findsNothing);
    expect(source.watching, isEmpty);

    source.put('default', _task('t_1', status: 'todo'));
    await _send(tester, 'Put that on the board.');
    expect(remote.submissions, 1);
    expect(find.byKey(_dock), findsOneWidget);
    expect(find.text(_en.ng_dock_kanban(1)), findsOneWidget);
    // NextGen places this same live status strip above its composer.
    expect(
      tester.getRect(find.byKey(_dock)).bottom,
      lessThanOrEqualTo(
        tester.getRect(find.byKey(const ValueKey('ng-composer-field'))).top,
      ),
    );

    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    expect(_row('t_1'), findsOneWidget);
    expect(_meta(tester, 't_1'), 'To do · @builder');
    expect(source.watching, {'default'});

    source.put('default', _task('t_1', status: 'running'));
    source.emit('default', [
      {'id': 11, 'task_id': 't_1', 'kind': 'claimed'},
    ]);
    await tester.pumpAndSettle();
    expect(_meta(tester, 't_1'), 'Running · @builder');

    // Folds like the other status rows.
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    expect(_row('t_1'), findsNothing);
    expect(find.byKey(_dock), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _close(tester);
    expect(source.watching, isEmpty);
    expect(source.closed, isTrue);
  });

  testWidgets('a tap opens the board on that card through the chat\'s own '
      'owner (narrow: the board\'s pushed route)', (tester) async {
    tester.view.physicalSize = const Size(412, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final source = FakeKanbanSource()
      ..put('default', _task('t_1', status: 'running'));
    final board = KanbanBoardFixture(tasks: [_task('t_1', status: 'running')]);
    final owner = makeKanbanOwner(board.client, connectionId: _connection.id);
    final remote = _Remote()
      ..history = [
        {'id': 1, 'role': 'user', 'content': 'make a card'},
        ...kanbanCreateRows(toolId: 'c1', taskId: 't_1', id: 2),
        {'id': 4, 'role': 'assistant', 'content': 'Done.'},
      ];
    await _open(
      tester,
      session: 'chat-a',
      remote: remote,
      source: source,
      owner: owner,
    );
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    await tester.tap(_row('t_1'));
    await _shown(tester, find.byType(KanbanBoardScreen));

    final screen = tester.widget<KanbanBoardScreen>(
      find.byType(KanbanBoardScreen),
    );
    expect(screen.initialBoard, 'default');
    expect(screen.initialCardId, 't_1');
    expect(identical(screen.owner, owner), isTrue);
    expect(screen.route.connectionId, _connection.id);
    expect(screen.onClose, isNull, reason: 'a route, not a pane');
    expect(find.byKey(const ValueKey('kanban-pane')), findsNothing);
    await _shown(tester, find.textContaining('t_1 · Running'));
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('wide: the board opens as a pane beside the chat', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final source = FakeKanbanSource()
      ..put('default', _task('t_1', status: 'running'));
    final board = KanbanBoardFixture(tasks: [_task('t_1', status: 'running')]);
    final owner = makeKanbanOwner(board.client, connectionId: _connection.id);
    final remote = _Remote();
    await _open(
      tester,
      session: 'chat-a',
      remote: remote,
      source: source,
      owner: owner,
    );
    // Found by provenance alone: no tool call of this chat is on screen.
    expect(find.text(_en.ng_dock_kanban(1)), findsOneWidget);
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    await tester.tap(_row('t_1'));
    await _shown(tester, find.byKey(const ValueKey('kanban-pane')));
    final screen = tester.widget<KanbanBoardScreen>(
      find.byType(KanbanBoardScreen),
    );
    expect(screen.initialCardId, 't_1');
    expect(screen.onClose, isNotNull);
    final composer = find.byKey(const ValueKey('ng-composer-field'));
    expect(composer.hitTestable(), findsOneWidget);
    final pane = tester.getRect(find.byKey(const ValueKey('kanban-pane')));
    expect(pane.right, 1280);
    expect(tester.getRect(composer).right, lessThanOrEqualTo(pane.left));
    await _shown(tester, find.textContaining('t_1 · Running'));

    // The sheet belongs to the pane; closing the pane leaves the chat.
    Navigator.of(tester.element(find.textContaining('t_1 · Running'))).pop();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const Key('kanban-close')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('kanban-pane')), findsNothing);
    expect(find.byType(KanbanBoardScreen), findsNothing);
    expect(composer.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('a card from another chat never shows, and a late answer for '
      'the chat that was left is dropped', (tester) async {
    tester.view.physicalSize = const Size(412, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final hold = Completer<void>();
    final sourceA = FakeKanbanSource()
      ..put('default', _task('t_a', title: 'Card of chat A'));
    final sourceB = FakeKanbanSource()
      ..put('default', _task('t_a', title: 'Card of chat A'));
    final remote = _Remote();
    await _open(tester, session: 'chat-a', remote: remote, source: sourceA);
    expect(find.text(_en.ng_dock_kanban(1)), findsOneWidget);
    expect(sourceA.watching, {'default'});

    // A board read of chat A is in flight when chat B replaces it.
    sourceA
      ..hold = hold
      ..put('default', _task('t_a2', title: 'Second of chat A'));
    sourceA.emit('default', [
      {'id': 11, 'task_id': 't_a2', 'kind': 'created'},
    ]);
    await tester.pump();
    await _open(tester, session: 'chat-b', remote: remote, source: sourceB);
    expect(sourceA.closed, isTrue);
    expect(sourceA.watching, isEmpty);
    expect(find.byKey(_toggle), findsNothing);

    hold.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(_toggle), findsNothing);
    expect(find.text('Card of chat A'), findsNothing);
    expect(sourceB.requests, contains('board:default'));
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('reopening a chat restores its rows from history; finished '
      'cards are dimmed until dismissed', (tester) async {
    tester.view.physicalSize = const Size(412, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final source = FakeKanbanSource()
      ..put(
        'default',
        _task('t_1', title: 'Still going', status: 'running', session: null),
      )
      ..put(
        'ops-board',
        _task('t_2', title: 'All finished', status: 'done', session: null),
      );
    final remote = _Remote()
      ..history = [
        {'id': 1, 'role': 'user', 'content': 'make two cards'},
        ...kanbanCreateRows(toolId: 'c1', taskId: 't_1', id: 2),
        ...kanbanCreateRows(
          toolId: 'c2',
          taskId: 't_2',
          board: 'ops-board',
          id: 4,
        ),
        {'id': 6, 'role': 'assistant', 'content': 'Both are on the board.'},
      ];
    await _open(tester, session: 'chat-a', remote: remote, source: source);
    expect(remote.submissions, 0);
    expect(
      find.text('${_en.ng_dock_kanban(2)} · ${_en.ng_dock_kanban_done(1)}'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    expect(_meta(tester, 't_1'), 'Running · @builder');
    expect(_meta(tester, 't_2'), 'Done · @builder');

    final tokens = NgColors.of(tester.element(find.byKey(_dock)));
    Color? ink(String id) => tester
        .widget<Text>(find.byKey(ValueKey('kanban-dock-title-$id')))
        .style
        ?.color;
    expect(ink('t_1'), tokens.text);
    expect(ink('t_2'), tokens.text3, reason: 'a finished card is dimmed');
    expect(find.byKey(const ValueKey('kanban-dock-dismiss-t_1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('kanban-dock-dismiss-t_2')));
    await tester.pumpAndSettle();
    expect(_row('t_2'), findsNothing);
    expect(_row('t_1'), findsOneWidget);
    expect(find.text(_en.ng_dock_kanban(1)), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('a connection with no dashboard shows the rows and the reason; '
      'a tap explains instead of doing nothing', (tester) async {
    tester.view.physicalSize = const Size(412, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final remote = _Remote()
      ..history = [
        {'id': 1, 'role': 'user', 'content': 'make a card'},
        ...kanbanCreateRows(toolId: 'c1', taskId: 't_1', id: 2),
        {'id': 4, 'role': 'assistant', 'content': 'Done.'},
      ];
    // An API-server connection: no dashboard, so no board transport at all.
    await _open(tester, session: 'chat-a', remote: remote, live: false);
    expect(find.text(_en.ng_dock_kanban(1)), findsOneWidget);
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    expect(_meta(tester, 't_1'), 'Ready · @builder');
    expect(
      find.byKey(const ValueKey('kanban-dock-reason')),
      findsOneWidget,
      reason: 'a REST-only card must explain why its board cannot open',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('kanban-dock-reason')))
          .data,
      _en.ng_kanban_block_no_dashboard,
    );

    await tester.tap(_row('t_1'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(KanbanBoardScreen), findsNothing);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text(_en.ng_kanban_block_no_dashboard),
      ),
      findsOneWidget,
    );
    expect(_row('t_1'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  for (final keyboard in [260.0, 340.0]) {
    testWidgets('320x640 at 2.0x text with a ${keyboard.round()} px '
        'keyboard: the open Kanban strip leaves the composer above it', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final source = FakeKanbanSource();
      for (var i = 1; i <= 6; i++) {
        source.put(
          'default',
          _task(
            't_$i',
            title: 'Verify platform $i of the release checklist end to end',
            status: i.isEven ? 'done' : 'running',
          ),
        );
      }
      final remote = _Remote();
      await _open(
        tester,
        session: 'chat-a',
        remote: remote,
        source: source,
        textScale: 2,
      );
      await tester.ensureVisible(find.byKey(_toggle));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_toggle));
      await tester.pumpAndSettle();
      expect(_row('t_1'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final field = find.byKey(const ValueKey('ng-composer-field'));
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      await tester.enterText(field, 'typed with the cards open');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final keyboardTop = 640 - keyboard;
      expect(
        tester.getRect(find.byTooltip('Send')).bottom,
        lessThanOrEqualTo(keyboardTop),
      );
      expect(tester.getRect(field).bottom, lessThanOrEqualTo(keyboardTop));
      expect(field.hitTestable(), findsOneWidget);
      expect(find.text('typed with the cards open'), findsOneWidget);
      // The rows keep to their share and scroll; the composer keeps its own.
      final rows = tester.getRect(
        find
            .descendant(
              of: find.byKey(_dock),
              matching: find.byType(SingleChildScrollView),
            )
            .first,
      );
      expect(rows.height, lessThanOrEqualTo(keyboardTop * 0.25 + 1));

      tester.view.viewInsets = const FakeViewPadding();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }
}
