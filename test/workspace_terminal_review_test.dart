import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/device_terminal.dart';
import 'package:hermes_android/core/workspace/terminal_chat_link.dart';
import 'package:hermes_android/core/workspace/terminal_page.dart';
import 'package:hermes_android/core/workspace/workspace_registry.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:hermes_android/nextgen/ui/parallel_workspace_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xterm/xterm.dart';

import 'support/parallel_workspace_fixture.dart';
import 'support/host_terminal_fixture.dart';

Future<Set<int>> _ptyPids() async {
  final result = await Process.run('pgrep', ['-x', 'ares-pty']);
  return {
    for (final line in (result.stdout as String).split('\n'))
      if (int.tryParse(line) != null) int.parse(line),
  };
}

Future<Set<int>> _livePids(WidgetTester tester) async =>
    (await tester.runAsync(_ptyPids))!;

Future<void> _frames(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump(const Duration(milliseconds: 350));
}

Future<Directory> _home(WidgetTester tester, String prefix) async {
  final home = await tester.runAsync(() async {
    final root = Directory('build/pty-homes');
    await root.create(recursive: true);
    return root.createTemp(prefix);
  });
  addTearDown(() => tester.runAsync(() => home!.delete(recursive: true)));
  return home!;
}

Future<bool> _exists(WidgetTester tester, File file) async =>
    (await tester.runAsync(file.exists))!;

Future<Set<int>> _startLocal(WidgetTester tester, Set<int> before) async {
  await tester.tap(find.byTooltip('New terminal'));
  await _frames(tester);
  await tester.tap(find.text('This device (local shell)'));
  await _frames(tester);
  await tester.tap(find.text('Confirm'));
  Set<int> started = {};
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    started = (await _livePids(tester)).difference(before);
    if (started.isNotEmpty) break;
  }
  expect(started, isNotEmpty);
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  }
  return started;
}

void _useHelper(Directory home, String helper) {
  LocalTerminal.helperOverride = File(helper);
  LocalTerminal.directoryOverride = home;
  addTearDown(() {
    LocalTerminal.helperOverride = null;
    LocalTerminal.directoryOverride = null;
  });
}

class _GatewayTerminalHarness {
  _GatewayTerminalHarness(this.server, this.gateway);

  final HostTerminalFixture server;
  final NextGenGateway gateway;
  bool chatCurrent = true;
  bool _closed = false;

  Future<void> close(WidgetTester tester) async {
    if (_closed) return;
    _closed = true;
    if (server.opens.length > server.closes.length &&
        find.byTooltip('Close shell').evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('Close shell'));
      await _frames(tester);
      if (find.text('Confirm').evaluate().isNotEmpty) {
        await tester.tap(find.text('Confirm').last);
        await _waitFor(
          tester,
          () => server.closes.length >= server.opens.length,
          reason: 'gateway shell cleanup before owner disposal',
        );
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    gateway.dispose();
    for (var round = 0; round < 20; round++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    // Drain the owner's bounded release timeout if the already-confirmed
    // close raced its retained-release bookkeeping during disposal.
    await tester.pump(const Duration(seconds: 21));
    await tester.runAsync(server.close);
  }
}

Future<_GatewayTerminalHarness> _mountGatewayTerminal(
  WidgetTester tester,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1400, 900);
  addTearDown(tester.view.reset);
  final savedHttpOverrides = HttpOverrides.current;
  HttpOverrides.global = null;
  addTearDown(() => HttpOverrides.global = savedHttpOverrides);
  final server = (await tester.runAsync(HostTerminalFixture.start))!;
  final gateway = NextGenGateway(server.connection);
  gateway.start();
  final link = TerminalChatLink(server.connection, 'stored');
  final harness = _GatewayTerminalHarness(server, gateway);
  link.attachment = TerminalChatAttachment(
    gateway.workspace,
    (_) {},
    () => harness.chatCurrent,
  );
  const row = Session(
    id: 'stored',
    title: 'Terminal owner',
    model: 'fixture-model',
    source: 'fixture',
    messageCount: 1,
    isActive: false,
    preview: '',
    startedAt: 1,
  );
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: TerminalPage(
          target: WorkspaceTarget(
            server.connection,
            row,
            true,
            () => true,
            link,
          ),
        ),
      ),
    ),
  );
  await _frames(tester);
  addTearDown(() => harness.close(tester));
  return harness;
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() ready, {
  String reason = 'condition',
}) async {
  for (var i = 0; i < 100; i++) {
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  fail('Timed out waiting for $reason');
}

Future<void> _startGateway(
  WidgetTester tester,
  _GatewayTerminalHarness harness,
) async {
  await tester.tap(find.byTooltip('New terminal'));
  await _frames(tester);
  await tester.tap(find.text('Gateway host terminal'));
  await _frames(tester);
  await tester.tap(find.text('Confirm'));
  await _waitFor(
    tester,
    () =>
        find.byType(TerminalView).evaluate().isNotEmpty &&
        harness.server.opens.isNotEmpty,
    reason: 'the real live gateway terminal view',
  );
  await _frames(tester);
}

Future<List<int>> _matchingPids(String pattern) async {
  final result = await Process.run('pgrep', ['-f', pattern]);
  return [
    for (final line in (result.stdout as String).split('\n'))
      if (int.tryParse(line) != null) int.parse(line),
  ];
}

void main() {
  final helper = Platform.environment['ARES_TERMINAL_FIXTURE_HELPER'];
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'keyboard paste is reviewed before it reaches the gateway shell',
    (tester) async {
      final h = await _mountGatewayTerminal(tester);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? <String, Object?>{'text': 'pasted_unreviewed\r'}
            : null,
      );
      addTearDown(() async {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });
      await _startGateway(tester, h);
      expect(find.byType(TerminalView), findsOneWidget);
      await tester.tap(find.byType(TerminalView));
      await _frames(tester);
      final beforePaste = h.server.terminalInput.length;
      final view = tester.widget<TerminalView>(find.byType(TerminalView));
      final shortcuts = view.shortcuts;
      expect(shortcuts, isNotNull);
      final reviewedPaste = shortcuts!.entries.singleWhere((entry) {
        final key = entry.key;
        return entry.value.runtimeType.toString() == '_ReviewPasteIntent' &&
            key is SingleActivator &&
            key.trigger == LogicalKeyboardKey.keyV &&
            (defaultTargetPlatform == TargetPlatform.macOS
                ? key.meta
                : key.control);
      });
      Actions.invoke(
        tester.element(find.byType(TerminalView)),
        reviewedPaste.value,
      );
      await _frames(tester);
      expect(
        h.server.terminalInput.length,
        beforePaste,
        reason: 'clipboard text reached the shell with no review dialog',
      );
      expect(find.textContaining('Paste into'), findsOneWidget);
      expect(
        shortcuts.values.whereType<PasteTextIntent>(),
        isEmpty,
        reason: 'xterm paste shortcut bypasses review',
      );
      await tester.tap(find.text('Cancel'));
      await _frames(tester);
      expect(h.server.terminalInput.length, beforePaste);

      final target = tester.widget<DragTarget<String>>(
        find.byType(DragTarget<String>),
      );
      target.onAcceptWithDetails!.call(
        DragTargetDetails<String>(
          data: 'dropped_unreviewed\r',
          offset: Offset.zero,
        ),
      );
      await _frames(tester);
      expect(h.server.terminalInput.length, beforePaste);
      expect(find.textContaining('Paste into'), findsOneWidget);
      expect(find.textContaining('dropped_unreviewed'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await _frames(tester);
      expect(h.server.terminalInput.length, beforePaste);
      await h.close(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );

  testWidgets('context-menu paste uses the same review dialog', (tester) async {
    final h = await _mountGatewayTerminal(tester);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? <String, Object?>{'text': 'menu_unreviewed\r'}
          : null,
    );
    addTearDown(() async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });
    await _startGateway(tester, h);
    final beforePaste = h.server.terminalInput.length;
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(TerminalView)),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.up();
    await _frames(tester);
    expect(find.text('Paste'), findsOneWidget);
    await tester.tap(find.text('Paste'));
    await _frames(tester);
    expect(h.server.terminalInput.length, beforePaste);
    expect(find.textContaining('Paste into'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await _frames(tester);
    expect(h.server.terminalInput.length, beforePaste);
    await h.close(tester);
  });

  testWidgets(
    'a stale chat cannot receive gateway input and Close shell ends it',
    (tester) async {
      final h = await _mountGatewayTerminal(tester);
      await _startGateway(tester, h);
      final beforeInput = h.server.terminalInput.length;
      h.chatCurrent = false;
      tester
          .widget<TerminalView>(find.byType(TerminalView))
          .terminal
          .textInput('stale_input\r');
      await _frames(tester);
      expect(find.textContaining('Input refused'), findsOneWidget);
      expect(h.server.terminalInput.length, beforeInput);

      await tester.tap(find.byTooltip('Close shell'));
      await _frames(tester);
      await tester.tap(find.text('Confirm'));
      await _waitFor(
        tester,
        () => h.server.closes.isNotEmpty,
        reason: 'the explicit gateway shell close',
      );
      expect(h.server.closes.single.queryParameters, {
        'profile': 'work',
        'attach': HostTerminalFixture.terminalId,
        'action': 'close',
      });
      await h.close(tester);
    },
  );

  testWidgets(
    'Close shell ends a local PTY after the originating chat closes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 920);
      addTearDown(tester.view.reset);
      final home = await _home(tester, 'close-');
      if (helper == null || helper.isEmpty) {
        fail(
          'PREREQUISITE: ARES_TERMINAL_FIXTURE_HELPER is required to verify '
          'the packaged local PTY close contract; no native helper/build is '
          'available in this shard.',
        );
      }
      _useHelper(home, helper);
      final fixture = ParallelFixture(dashboard: true, profile: 'terminal');
      final gateway = ParallelFixtureGateway(fixture);
      addTearDown(gateway.dispose);
      final before = await _livePids(tester);
      addTearDown(() async {
        for (final pid in (await _livePids(tester)).difference(before)) {
          Process.killPid(pid);
        }
      });
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        MaterialApp(
          theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: NgScope(
            connManager: ConnectionManager(prefs),
            gateway: gateway,
            connections: [fixture.connection],
            switchTo: (_) async {},
            addGateway: () async {},
            signOut: (_) async {},
            reload: () async {},
            signInAgain: () async {},
            child: NgParallelWorkspacePage(gateway: gateway),
          ),
        ),
      );
      await _frames(tester);
      await tester.tap(find.byTooltip('Add chat'));
      await _frames(tester);
      await tester.tap(find.text('Chat alpha').last);
      await _frames(tester);
      await tester.tap(find.byTooltip('Workspace tools'));
      await _frames(tester);
      await tester.tap(find.text('Terminals').last);
      await _frames(tester);
      final started = await _startLocal(tester, before);

      await tester.tap(find.byTooltip('Close Chat alpha'));
      await _frames(tester);
      expect(find.byType(TerminalPage), findsOneWidget);
      tester
          .widget<TerminalView>(find.byType(TerminalView))
          .terminal
          .textInput('touch stale_input\r');
      await _frames(tester);
      expect(find.textContaining('Input refused'), findsOneWidget);
      expect(await _exists(tester, File('${home.path}/stale_input')), isFalse);

      await tester.tap(find.byTooltip('Close shell'));
      await _frames(tester);
      await tester.tap(find.text('Confirm'));
      await _frames(tester);
      for (var i = 0; i < 20; i++) {
        if ((await _livePids(tester)).intersection(started).isEmpty) break;
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        (await _livePids(tester)).intersection(started),
        isEmpty,
        reason: 'Close shell did not end the local PTY',
      );
    },
  );

  test('background jobs die when the local shell helper closes', () async {
    if (helper == null || helper.isEmpty) {
      fail(
        'PREREQUISITE: ARES_TERMINAL_FIXTURE_HELPER is required to verify '
        'native PTY process-tree cleanup; no native helper/build is available '
        'in this shard.',
      );
    }
    final home = await Directory.systemTemp.createTemp('pty-bg-');
    addTearDown(() => home.delete(recursive: true));
    final tag = (DateTime.now().millisecondsSinceEpoch % 20000) + 40;
    final background = '^/bin/sleep $tag\$';
    final foreground = '^/bin/sleep ${tag + 1}\$';
    addTearDown(() async {
      for (final pattern in [background, foreground]) {
        for (final pid in await _matchingPids(pattern)) {
          Process.killPid(pid, ProcessSignal.sigkill);
        }
      }
    });
    final term = await LocalTerminal.startHelper(
      File(helper),
      home,
      check: () {},
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    term.write('/bin/sleep $tag &\r');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    term.write('/bin/sleep ${tag + 1}\r');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(
      await _matchingPids(background),
      isNotEmpty,
      reason: 'background sleep did not start',
    );
    await term.close();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(await _matchingPids(background), isEmpty);
    expect(await _matchingPids(foreground), isEmpty);
  });

  test('Windows cmd.exe receives a minimal system PATH', () {
    final env = LocalTerminal.shellEnvironment(
      home: r'C:\Users\app',
      windows: true,
      systemRoot: r'C:\Windows\',
    );
    expect(env['HOME'], r'C:\Users\app');
    expect(env['SystemRoot'], r'C:\Windows');
    expect(env['PATH'], r'C:\Windows\System32;C:\Windows');
    final posix = LocalTerminal.shellEnvironment(
      home: '/tmp/home',
      windows: false,
    );
    expect(posix['PATH'], '/usr/bin:/bin:/usr/sbin:/sbin');
    expect(posix.containsKey('SystemRoot'), isFalse);
  });
}
