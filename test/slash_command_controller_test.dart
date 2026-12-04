import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/controllers/slash_command_controller.dart';
import 'package:hermes_android/core/models/slash_command.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/widgets/slash_command_dropdown.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The real `commands.catalog` shape (`CommandsCatalogResult`): ordered
/// `pairs`, a DICT of per-command metadata, display `categories`, skills and
/// plugin commands. A realistic slice of a stock gateway profile.
Map<String, Object?> _wireCatalog({Set<String>? executable}) => {
  'pairs': [
    ['/help', 'Show help'],
    ['/status', 'Show the session status'],
    ['/plan', 'Draft a plan before acting'],
    ['/model', 'Choose a model'],
    ['/title', 'Set the chat title'],
    ['/yolo', 'Toggle YOLO mode'],
    ['/cron', 'Manage cron jobs'],
    ['/review', 'Review the working tree'],
    ['/nostalgia', 'Recall an old session'],
    ['/skill:review', 'Review the working tree'],
    ['/logs', 'Show recent gateway log lines'],
  ],
  'sub': {
    'cron': ['list', 'run', 'add'],
  },
  'canon': {'/h': '/help', '/yolo': '/yolo'},
  'commands': {
    '/help': {'argument_mode': 'text', 'desktop': null},
    '/title': {'argument_mode': 'text'},
    '/model': {'argument_mode': 'options', 'desktop': 'model-picker'},
    '/cron': {
      'argument_mode': 'mixed',
      'desktop': null,
      'desktop_subcommands': ['list', 'run'],
    },
  },
  'categories': [
    {
      'name': 'Session',
      'pairs': [
        ['/status', 'Show the session status'],
        ['/title', 'Set the chat title'],
      ],
    },
    {
      'name': 'Config',
      'pairs': [
        ['/yolo', 'Toggle YOLO mode'],
        ['/model', 'Choose a model'],
      ],
    },
    {
      'name': 'TUI',
      'pairs': [
        ['/logs', 'Show recent gateway log lines'],
      ],
    },
  ],
  'skills': {
    '/skill:review': {'usage': 3, 'origin': 'local'},
    // Collides with nothing in `pairs`: no `/<name>` row, no description.
    '/skill:orphan': {'usage': 0, 'origin': 'bundled'},
  },
  'skill_count': 2,
  'warning': '',
  'plugin_commands': {'deploy': 'Deploy the current build'},
  'executable': ?executable?.toList(),
};

/// The real `SlashExecResult` worker/plugin form: `output` (+ `warning`), no
/// `type`. `type` is only set when slash.exec rerouted to command.dispatch.
Map<String, Object?> _workerOutput(String output, {String? warning}) => {
  'output': output,
  'warning': ?warning,
};

SlashCommandCatalog _catalog({Set<String>? executable}) =>
    SlashCommandCatalog.fromResult(_wireCatalog(executable: executable));

class _NgCall {
  const _NgCall(this.method, this.params);
  final String method;
  final Map<String, dynamic> params;
}

typedef _NgHandler =
    FutureOr<Map<String, dynamic>> Function(Map<String, dynamic> params);

class _NgSlashGateway extends NextGenGateway {
  _NgSlashGateway({DashboardClient? dashboard})
    : super(
        SavedConnection(
          id: 'ng-migrated-slash',
          label: 'Slash fixture',
          host: 'slash.fixture',
          port: 9119,
          apiKey: 'slash-key',
          desktopGatewayUrl: 'http://slash.fixture:9119',
          singleLogin: true,
          signInMethod: 'none',
          dashboardProxied: true,
        ),
        dashboard:
            dashboard ??
            DashboardClient(
              host: 'slash.fixture',
              proxied: true,
              httpClient: MockClient((_) async {
                return http.Response(
                  '{"messages":[]}',
                  200,
                  headers: {'content-type': 'application/json'},
                );
              }),
            ),
      );

  final calls = <_NgCall>[];
  final handlers = <String, _NgHandler>{};
  Completer<void>? catalogGate;
  final reconnects = StreamController<void>.broadcast();

  @override
  Stream<void> get reconnected => reconnects.stream;

  void debugReconnect() => reconnects.add(null);

  @override
  void dispose() {
    unawaited(reconnects.close());
    super.dispose();
  }

  @override
  NgConnectionState get state =>
      const NgConnectionState(NgConnectionPhase.connected);

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add(_NgCall(method, Map<String, dynamic>.of(params)));
    final handler = handlers[method];
    if (handler != null) return await handler(params);
    if (method == 'commands.catalog') {
      final gate = catalogGate;
      if (gate != null) await gate.future;
      return Map<String, dynamic>.from(_wireCatalog());
    }
    if (method == 'prompt.submit') {
      return {'submission_id': params['submission_id'], 'status': 'started'};
    }
    return const {};
  }

  List<_NgCall> of(String method) =>
      calls.where((call) => call.method == method).toList();
}

class _NgSlashRig {
  _NgSlashRig(this.gateway);
  final _NgSlashGateway gateway;
}

Future<_NgSlashRig> _pumpNg(
  WidgetTester tester, {
  _NgSlashGateway? useGateway,
  bool ownGateway = true,
  String sessionId = 'stored',
  Future<List<Session>> Function()? loadSessions,
  void Function(String id, String title)? onResume,
}) async {
  final gateway = useGateway ?? _NgSlashGateway();
  final chat = NgChatController(gateway, sessionId: sessionId)
    ..runtimeId = 'runtime';
  final prefs = await SharedPreferences.getInstance();
  addTearDown(() {
    chat.dispose();
    if (ownGateway) gateway.dispose();
  });
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: nextGenTheme(Brightness.dark, NextGenLook.instance),
      home: NgScope(
        connManager: ConnectionManager(prefs),
        gateway: gateway,
        connections: [gateway.connection],
        switchTo: (_) async {},
        addGateway: () async {},
        signOut: (_) async {},
        reload: () async {},
        signInAgain: () async {},
        child: NgChatView(
          chat: chat,
          loadSessions: loadSessions,
          onResume: onResume,
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
  return _NgSlashRig(gateway);
}

const _ngField = ValueKey('ng-composer-field');

Future<void> _ngSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(_ngField), text);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(find.byTooltip('Send'));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

String _ngComposer(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(_ngField)).controller!.text;

Future<void> _ngPump(WidgetTester tester, [int frames = 8]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 25));
  }
}

Session _resumeRow(String id, String title, {String source = 'cli'}) => Session(
  id: id,
  title: title,
  model: 'fixture-model',
  source: source,
  messageCount: 1,
  isActive: false,
  preview: 'preview $id',
  startedAt: 1,
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NextGenLook.instance
      ..themeMode = ThemeMode.dark
      ..accent = NgAccent.blue
      ..pureBlack = false
      ..glow = true;
  });

  group('trigger detection', () {
    test('lone slash opens an empty query', () {
      expect(slashCommandQuery('/'), '');
    });

    test('leading token is the query', () {
      expect(slashCommandQuery('/mod'), 'mod');
      expect(slashCommandQuery('/status'), 'status');
    });

    test('slash inside prose does not trigger', () {
      expect(slashCommandQuery('please run /status for me'), isNull);
    });

    test('a URL does not trigger', () {
      expect(slashCommandQuery('https://x'), isNull);
      expect(slashCommandQuery('see https://x/y'), isNull);
    });

    test('an argument ends the dropdown token', () {
      expect(slashCommandQuery('/model gpt'), isNull);
      expect(slashCommandQuery('/status '), isNull);
    });

    test('a newline ends the dropdown token', () {
      expect(slashCommandQuery('/status\nmore'), isNull);
    });

    test('text without a leading slash does not trigger', () {
      expect(slashCommandQuery(''), isNull);
      expect(slashCommandQuery('status'), isNull);
    });

    test('the send gate keeps the full invocation', () {
      expect(slashCommandName('/status'), 'status');
      expect(slashCommandName('/yolo on'), 'yolo');
      expect(slashCommandName('/title A B'), 'title');
      expect(slashCommandName('/cron list'), 'cron');
      expect(slashCommandName('/status\nmore'), 'status');
    });

    test('a lone slash is not a command', () {
      expect(slashCommandName('/'), isNull);
      expect(slashCommandName('/ '), isNull);
    });

    test('prose and URLs are not commands', () {
      expect(slashCommandName(''), isNull);
      expect(slashCommandName('status'), isNull);
      expect(slashCommandName('please /status'), isNull);
      expect(slashCommandName('https://x/y'), isNull);
    });
  });

  group('local filtering', () {
    late SlashCommandController controller;

    setUp(() {
      controller = SlashCommandController(
        loadCatalog: () async => _catalog(),
        limit: 20,
      );
    });

    tearDown(() => controller.dispose());

    test('the whole catalogue is offered in gateway order', () async {
      controller.updateText('/');
      await controller.ensureCatalog();
      expect(controller.isOpen, isTrue);
      expect(controller.matches.map((command) => command.name), [
        'help',
        'status',
        'plan',
        'model',
        'title',
        'yolo',
        'cron',
        'review',
        'nostalgia',
        'skill:review',
        'logs',
        'deploy',
        'skill:orphan',
      ]);
    });

    test('prefix matches rank before substring matches', () async {
      controller.updateText('/st');
      await controller.ensureCatalog();
      expect(controller.matches.map((command) => command.name), [
        'status',
        'nostalgia',
      ]);
    });

    test('filtering narrows on every keystroke', () async {
      controller.updateText('/m');
      await controller.ensureCatalog();
      expect(controller.matches.map((command) => command.name), ['model']);

      controller.updateText('/mo');
      expect(controller.matches.map((command) => command.name), ['model']);

      controller.updateText('/moz');
      expect(controller.matches, isEmpty);
      expect(controller.isOpen, isTrue);
    });

    test('closing keeps the draft untouched', () async {
      controller.updateText('/sta');
      await controller.ensureCatalog();
      controller.close();
      expect(controller.isOpen, isFalse);
      expect(controller.query, isEmpty);
    });

    test('leaving the trigger closes the dropdown', () async {
      controller.updateText('/sta');
      await controller.ensureCatalog();
      expect(controller.updateText('/status now'), isFalse);
      expect(controller.isOpen, isFalse);
    });

    test('the visible list is capped', () async {
      final capped = SlashCommandController(
        loadCatalog: () async => SlashCommandCatalog.fromResult({
          'pairs': [
            for (var i = 0; i < 12; i++) ['/command$i', 'Command $i'],
          ],
        }),
        limit: 5,
      );
      addTearDown(capped.dispose);
      capped.updateText('/');
      await capped.ensureCatalog();
      expect(capped.matches, hasLength(5));
    });
  });

  group('catalogue cache', () {
    test('fetches once and reuses the cached catalogue', () async {
      var loads = 0;
      final controller = SlashCommandController(
        loadCatalog: () async {
          loads += 1;
          return _catalog();
        },
      );
      addTearDown(controller.dispose);

      controller.updateText('/');
      await controller.ensureCatalog();
      controller.updateText('/s');
      await controller.ensureCatalog();
      controller.updateText('/st');
      expect(await controller.ensureCatalog(), isTrue);
      expect(loads, 1);
    });

    test('concurrent ensureCatalog calls share one request', () async {
      var loads = 0;
      final controller = SlashCommandController(
        loadCatalog: () async {
          loads += 1;
          return _catalog();
        },
      );
      addTearDown(controller.dispose);

      await Future.wait([
        controller.ensureCatalog(),
        controller.ensureCatalog(),
        controller.ensureCatalog(),
      ]);
      expect(loads, 1);
    });

    test('invalidate refetches on the next request', () async {
      var loads = 0;
      final controller = SlashCommandController(
        loadCatalog: () async {
          loads += 1;
          return _catalog();
        },
      );
      addTearDown(controller.dispose);

      await controller.ensureCatalog();
      expect(loads, 1);
      controller.invalidate();
      expect(controller.catalogLoaded, isFalse);
      await controller.ensureCatalog();
      expect(loads, 2);
    });

    test('a scope change invalidates the cache', () async {
      var loads = 0;
      final controller = SlashCommandController(
        cacheScope: 'connection-a',
        loadCatalog: () async {
          loads += 1;
          return _catalog();
        },
      );
      addTearDown(controller.dispose);

      await controller.ensureCatalog();
      controller.updateScope('connection-a');
      await controller.ensureCatalog();
      expect(loads, 1);

      controller.updateScope('connection-b');
      await controller.ensureCatalog();
      expect(loads, 2);
    });
  });

  group('gateway failure', () {
    test('a failed catalogue disables the dropdown without throwing', () async {
      var loads = 0;
      final controller = SlashCommandController(
        loadCatalog: () async {
          loads += 1;
          throw StateError('gateway offline');
        },
      );
      addTearDown(controller.dispose);

      controller.updateText('/status');
      expect(await controller.ensureCatalog(), isFalse);
      expect(controller.isOpen, isFalse);
      expect(controller.catalogUnavailable, isTrue);
      expect(controller.matches, isEmpty);

      // No retry per keystroke: the composer keeps working, the feature stays
      // off until an explicit invalidation.
      controller.updateText('/sta');
      await controller.ensureCatalog();
      expect(loads, 1);

      controller.invalidate();
      expect(controller.catalogUnavailable, isFalse);
      expect(await controller.ensureCatalog(), isFalse);
      expect(loads, 2);
    });

    test('without a catalogue only the reviewed set is a hint', () {
      final controller = SlashCommandController(
        loadCatalog: () async => _catalog(),
      );
      addTearDown(controller.dispose);
      expect(controller.catalogLoaded, isFalse);
      // Last resort while the catalogue has not answered...
      expect(controller.isExecutable('status'), isTrue);
      // ...and never a claim about a name the reviewed set does not know.
      expect(controller.isExecutable('model'), isFalse);
    });
  });

  group('catalogue execution set', () {
    test('a loaded catalogue is the authority', () async {
      final controller = SlashCommandController(
        loadCatalog: () async => _catalog(),
      );
      addTearDown(controller.dispose);
      await controller.ensureCatalog();

      expect(controller.isExecutable('status'), isTrue);
      expect(controller.isExecutable('cron'), isTrue);
      expect(controller.isExecutable('model'), isTrue);
      expect(controller.isExecutable('deploy'), isTrue);
      expect(controller.isExecutable('/title'), isTrue);
      // In the reviewed fallback but absent from this profile: not executable.
      expect(controller.isExecutable('skills'), isFalse);
      expect(controller.isExecutable('steer'), isFalse);
    });

    test('a legacy explicit set still wins when advertised', () async {
      final controller = SlashCommandController(
        loadCatalog: () async => _catalog(executable: {'model'}),
      );
      addTearDown(controller.dispose);
      await controller.ensureCatalog();

      expect(controller.isExecutable('model'), isTrue);
      expect(controller.isExecutable('status'), isFalse);
    });
  });

  group('learned refusals', () {
    test('a refused command disappears from the dropdown matches', () async {
      final controller = SlashCommandController(
        loadCatalog: () async => _catalog(),
        limit: 20,
      );
      addTearDown(controller.dispose);
      controller.updateText('/');
      await controller.ensureCatalog();
      expect(controller.matches.map((c) => c.name), contains('status'));

      controller.markRefused('/status');
      expect(controller.matches.map((c) => c.name), isNot(contains('status')));
      controller.updateText('/st');
      expect(controller.matches.map((c) => c.name), isNot(contains('status')));
    });

    test(
      'reconnect drops the learned refusals even with a reused catalog',
      () async {
        final memory = SlashCommandRefusals();
        final catalog = _catalog();
        final controller = SlashCommandController(
          loadCatalog: () async => catalog,
          refusals: memory,
          limit: 20,
        );
        addTearDown(controller.dispose);
        await controller.ensureCatalog();
        controller.markRefused('status');
        memory.reset();
        controller.invalidate();
        await controller.ensureCatalog();
        expect(controller.matches.map((c) => c.name), contains('status'));
      },
    );
  });

  group('dropdown', () {
    testWidgets('lists the filtered commands and reports a choice', (
      tester,
    ) async {
      final controller = SlashCommandController(
        loadCatalog: () async => _catalog(),
      );
      addTearDown(controller.dispose);
      controller.updateText('/st');
      await controller.ensureCatalog();

      SlashCommand? selected;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SlashCommandDropdown(
              controller: controller,
              onSelected: (command) => selected = command,
            ),
          ),
        ),
      );

      expect(find.text('/status'), findsOneWidget);
      expect(find.text('/nostalgia'), findsOneWidget);
      expect(find.text('/model'), findsNothing);

      await tester.tap(find.text('/status'));
      expect(selected?.name, 'status');
    });

    testWidgets('explains an empty result instead of collapsing', (
      tester,
    ) async {
      final controller = SlashCommandController(
        loadCatalog: () async => _catalog(),
      );
      addTearDown(controller.dispose);
      controller.updateText('/zzz');
      await controller.ensureCatalog();

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SlashCommandDropdown(
              controller: controller,
              onSelected: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('No matching commands'), findsOneWidget);
      expect(find.text('/status'), findsNothing);
    });
  });

  group('catalogue wire shape', () {
    test('pairs, categories, plugin commands and skills build the list', () {
      final catalog = _catalog();

      expect(catalog.commands.map((command) => command.name), [
        'help',
        'status',
        'plan',
        'model',
        'title',
        'yolo',
        'cron',
        'review',
        'nostalgia',
        'skill:review',
        'logs',
        'deploy',
        'skill:orphan',
      ]);
      expect(catalog.canExecute('title'), isTrue);
      expect(catalog.canExecute('/TITLE'), isTrue);
      expect(catalog.canExecute('not-a-command'), isFalse);
    });

    test('categories label the rows they group', () {
      final byName = {
        for (final command in _catalog().commands) command.name: command,
      };
      expect(byName['status']!.category, 'Session');
      expect(byName['title']!.category, 'Session');
      expect(byName['model']!.category, 'Config');
      expect(byName['logs']!.category, 'TUI');
      expect(byName['help']!.category, isEmpty);
      expect(byName['deploy']!.category, 'Plugin commands');
      expect(byName['skill:orphan']!.category, 'Skills');
    });

    test('plugin commands carry a slash and their description', () {
      final deploy = _catalog().commands.firstWhere(
        (command) => command.name == 'deploy',
      );
      expect(deploy.invocation, '/deploy');
      expect(deploy.description, 'Deploy the current build');
    });

    test('a skill without a pairs row keeps an empty description', () {
      final orphan = _catalog().commands.firstWhere(
        (command) => command.name == 'skill:orphan',
      );
      expect(orphan.description, isEmpty);
      expect(orphan.invocation, '/skill:orphan');
    });

    test('duplicate names dedupe on their canonical key', () {
      final catalog = SlashCommandCatalog.fromResult({
        'pairs': [
          ['/logs', 'Show recent gateway log lines'],
        ],
        'categories': [
          {
            'name': 'TUI',
            'pairs': [
              ['/logs', 'Show recent gateway log lines'],
            ],
          },
        ],
        // A display row hides this one, but it is still a plugin command.
        'plugin_commands': {'logs': 'Plugin copy'},
      });
      expect(catalog.commands.map((command) => command.name), ['logs']);
      expect(
        catalog.commands.single.description,
        'Show recent gateway log lines',
      );
      expect(catalog.commands.single.category, 'TUI');
    });

    test('aliases resolve to their canonical command', () {
      final catalog = SlashCommandCatalog.fromResult({
        'pairs': [
          ['/help', 'Show help'],
          ['/h', 'alias row'],
        ],
        'canon': {'/h': '/help'},
      });
      expect(catalog.commands.map((command) => command.name), ['help']);
      expect(catalog.canExecute('/h'), isTrue);
      expect(catalog.canExecute('h'), isTrue);
    });

    test('argument_mode attaches from the commands dict', () {
      final byName = {
        for (final command in _catalog().commands) command.name: command,
      };
      expect(byName['help']!.argumentMode, 'text');
      expect(byName['title']!.argumentMode, 'text');
      expect(byName['model']!.argumentMode, 'options');
      expect(byName['cron']!.argumentMode, 'mixed');
      expect(byName['status']!.argumentMode, isNull);
      expect(byName['deploy']!.argumentMode, isNull);
    });

    test('an unknown argument_mode is ignored', () {
      final catalog = SlashCommandCatalog.fromResult({
        'pairs': [
          ['/odd', 'Odd mode'],
        ],
        'commands': {
          '/odd': {'argument_mode': 'freetext'},
        },
      });
      expect(catalog.commands.single.argumentMode, isNull);
    });

    test('a bare list of names still parses', () {
      final catalog = SlashCommandCatalog.fromResult(['/status', 'help']);
      expect(catalog.commands.map((command) => command.name), [
        'status',
        'help',
      ]);
    });

    test('legacy command maps in an entries envelope still parse', () {
      final catalog = SlashCommandCatalog.fromResult({
        'entries': [
          {'name': '/status', 'summary': 'Show status', 'group': 'reads'},
        ],
      });
      final command = catalog.commands.single;
      expect(command.name, 'status');
      expect(command.invocation, '/status');
      expect(command.description, 'Show status');
      expect(command.category, 'reads');
    });

    test('invalid entries are dropped', () {
      final catalog = SlashCommandCatalog.fromResult({
        'pairs': [
          ['', 'empty'],
          ['with space', 'not a command'],
          [42, 'number'],
          [null, 'null'],
        ],
        'plugin_commands': {'': 'empty', ' ok ': 'trimmed'},
      });
      expect(catalog.commands.map((command) => command.name), ['ok']);
    });
  });

  group('slash.exec result shape', () {
    test('typeless output is an exec notice', () {
      final result = SlashCommandResult.fromResult(
        _workerOutput('/status\nok'),
      );
      expect(result.kind, SlashCommandResultKind.exec);
      expect(result.isExecuted, isTrue);
      expect(result.text, '/status\nok');
    });

    test('a warning is appended to the output', () {
      final result = SlashCommandResult.fromResult(
        _workerOutput('/status\nok', warning: 'Session mirror failed'),
      );
      expect(result.kind, SlashCommandResultKind.exec);
      expect(result.text, '/status\nok\n\nSession mirror failed');
      expect(result.text, contains('Session mirror failed'));
    });

    test('a warning alone is still shown', () {
      final result = SlashCommandResult.fromResult({
        'output': '',
        'warning': 'Side effects not mirrored',
      });
      expect(result.kind, SlashCommandResultKind.exec);
      expect(result.text, 'Side effects not mirrored');
    });

    test('output wins over a missing or unknown type', () {
      for (final type in [null, 'exec', 'plugin', 'mystery']) {
        final result = SlashCommandResult.fromResult({
          'type': ?type,
          'output': 'done',
        });
        expect(result.kind, SlashCommandResultKind.exec, reason: '$type');
        expect(result.text, 'done');
      }
    });

    test('skill and send directives become prompts', () {
      for (final type in ['skill', 'send']) {
        final result = SlashCommandResult.fromResult({
          'type': type,
          'message': 'Summarize the repo',
        });
        expect(result.kind, SlashCommandResultKind.prompt);
        expect(result.isPrompt, isTrue);
        expect(result.text, 'Summarize the repo');
      }
    });

    test('a prefill directive fills the composer instead of sending', () {
      final result = SlashCommandResult.fromResult({
        'type': 'prefill',
        'message': 'Explain the diff',
        'display': 'Prefilled',
      });
      expect(result.kind, SlashCommandResultKind.prefill);
      expect(result.isPrefill, isTrue);
      expect(result.text, 'Explain the diff');
    });

    test('an alias directive never re-sends and shows what it named', () {
      expect(
        SlashCommandResult.fromResult({
          'type': 'alias',
          'target': '/status',
          'display': 'Alias for /status',
        }).text,
        'Alias for /status',
      );
      expect(
        SlashCommandResult.fromResult({
          'type': 'alias',
          'target': 'status',
        }).text,
        '/status',
      );
    });

    test('a directive without its payload is a no-output notice', () {
      for (final result in [
        SlashCommandResult.fromResult({'type': 'skill', 'message': '  '}),
        SlashCommandResult.fromResult({'type': 'prefill'}),
        SlashCommandResult.fromResult({'type': 'exec'}),
        SlashCommandResult.fromResult(null),
        SlashCommandResult.fromResult(const <String, Object?>{}),
      ]) {
        expect(result.kind, SlashCommandResultKind.exec);
        expect(result.text, isEmpty);
      }
    });
  });

  group('NextGen screen dispatch', () {
    testWidgets(
      'arguments cross slash.exec exactly and output is a local card',
      (tester) async {
        final rig = await _pumpNg(tester);
        rig.gateway.handlers['slash.exec'] = (_) => {
          'output': 'YOLO mode enabled',
        };
        await _ngSend(tester, '/yolo on');

        expect(rig.gateway.of('slash.exec').single.params, {
          'session_id': 'runtime',
          'command': 'yolo on',
        });
        expect(rig.gateway.of('prompt.submit'), isEmpty);
        expect(find.text('YOLO mode enabled'), findsOneWidget);
        expect(_ngComposer(tester), isEmpty);
      },
    );

    testWidgets('timeout preserves the command and never submits it as prose', (
      tester,
    ) async {
      final rig = await _pumpNg(tester);
      rig.gateway.handlers['slash.exec'] = (_) =>
          throw JsonRpcError('slash.exec', 'Timeout');
      await _ngSend(tester, '/review');

      expect(rig.gateway.of('slash.exec'), hasLength(1));
      expect(rig.gateway.of('command.dispatch'), isEmpty);
      expect(rig.gateway.of('prompt.submit'), isEmpty);
      expect(_ngComposer(tester), '/review');
      expect(find.textContaining('may still be running'), findsOneWidget);
    });

    testWidgets('refusal detail remains local and cannot become a prompt', (
      tester,
    ) async {
      final rig = await _pumpNg(tester);
      rig.gateway.handlers['slash.exec'] = (_) => throw JsonRpcError(
        'slash.exec',
        'unsupported_command',
        code: 4001,
        reason: 'unsupported_command',
        data: {
          'reason': 'unsupported_command',
          'detail': 'Use the terminal for this command.',
        },
      );
      rig.gateway.handlers['command.dispatch'] = (_) =>
          throw JsonRpcError('command.dispatch', 'not available', code: 4018);
      await _ngSend(tester, '/status');

      expect(rig.gateway.of('prompt.submit'), isEmpty);
      expect(_ngComposer(tester), '/status');
      expect(find.text('Use the terminal for this command.'), findsOneWidget);
    });

    testWidgets('send directive submits expanded private text exactly once', (
      tester,
    ) async {
      final rig = await _pumpNg(tester);
      rig.gateway.handlers['slash.exec'] = (_) => {
        'type': 'send',
        'message': 'expanded body',
        'notice': 'Plan mode is on.',
      };
      await _ngSend(tester, '/plan');

      expect(rig.gateway.of('slash.exec'), hasLength(1));
      expect(rig.gateway.of('prompt.submit'), hasLength(1));
      expect(
        rig.gateway.of('prompt.submit').single.params['text'],
        'expanded body',
      );
      expect(find.text('Plan mode is on.'), findsOneWidget);
      expect(find.text('expanded body'), findsNothing);
    });

    testWidgets('new typing wins over a delayed prefill response', (
      tester,
    ) async {
      final rig = await _pumpNg(tester);
      final held = Completer<Map<String, dynamic>>();
      rig.gateway.handlers['slash.exec'] = (_) => held.future;
      await tester.enterText(find.byKey(_ngField), '/plan');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      await tester.enterText(find.byKey(_ngField), 'newer draft');
      held.complete({'type': 'prefill', 'message': 'obsolete prefill'});
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }

      expect(_ngComposer(tester), 'newer draft');
      expect(rig.gateway.of('prompt.submit'), isEmpty);
    });

    testWidgets('/model stays local, while arguments are never discarded', (
      tester,
    ) async {
      final rig = await _pumpNg(tester);
      await _ngSend(tester, '/model');
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const ValueKey('ng-model-sheet-management')),
        findsOneWidget,
      );
      expect(rig.gateway.of('slash.exec'), isEmpty);
      expect(rig.gateway.of('prompt.submit'), isEmpty);
      Navigator.of(tester.element(find.byKey(_ngField))).pop();
      await tester.pump();

      await _ngSend(tester, '/model gpt-5');
      expect(_ngComposer(tester), '/model gpt-5');
      expect(rig.gateway.of('slash.exec'), isEmpty);
      expect(rig.gateway.of('prompt.submit'), isEmpty);
    });

    testWidgets(
      'catalog failure plus gateway refusal stays local and never becomes prose',
      (tester) async {
        final rig = await _pumpNg(tester);
        rig.gateway.handlers['commands.catalog'] = (_) =>
            throw StateError('catalog offline');
        rig.gateway.handlers['slash.exec'] = (_) => throw JsonRpcError(
          'slash.exec',
          'unsupported_command',
          code: 4001,
          reason: 'unsupported_command',
          data: {
            'reason': 'unsupported_command',
            'detail': 'Use a terminal while the catalogue is offline.',
          },
        );
        rig.gateway.handlers['command.dispatch'] = (_) => throw JsonRpcError(
          'command.dispatch',
          'not a quick/plugin/bundle/skill command: /logs',
          code: 4018,
        );

        await _ngSend(tester, '/logs');

        expect(rig.gateway.of('commands.catalog'), hasLength(1));
        expect(rig.gateway.of('slash.exec'), hasLength(1));
        expect(rig.gateway.of('command.dispatch'), hasLength(1));
        expect(rig.gateway.of('prompt.submit'), isEmpty);
        expect(_ngComposer(tester), '/logs');
        expect(
          find.text('Use a terminal while the catalogue is offline.'),
          findsOneWidget,
        );
      },
    );

    testWidgets('editing while a catalogue query is held runs neither draft', (
      tester,
    ) async {
      final rig = await _pumpNg(tester);
      rig.gateway.catalogGate = Completer<void>();
      await tester.enterText(find.byKey(_ngField), '/status');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      await tester.enterText(find.byKey(_ngField), 'new owner draft');
      rig.gateway.catalogGate!.complete();
      await _ngPump(tester);

      expect(_ngComposer(tester), 'new owner draft');
      expect(rig.gateway.of('slash.exec'), isEmpty);
      expect(rig.gateway.of('prompt.submit'), isEmpty);
    });

    testWidgets('a reconnect invalidates the scoped NextGen catalogue', (
      tester,
    ) async {
      final rig = await _pumpNg(tester);
      await tester.enterText(find.byKey(_ngField), '/stat');
      await _ngPump(tester);
      expect(
        find.byKey(const ValueKey('ng-slash-suggestion-/status')),
        findsOneWidget,
      );
      expect(rig.gateway.of('commands.catalog'), hasLength(1));

      rig.gateway.handlers['commands.catalog'] = (_) => {
        'pairs': [
          ['/help', 'Help'],
        ],
        'executable': ['help'],
      };
      rig.gateway.debugReconnect();
      await tester.enterText(find.byKey(_ngField), '/sta');
      await _ngPump(tester);

      expect(rig.gateway.of('commands.catalog'), hasLength(2));
      expect(
        find.byKey(const ValueKey('ng-slash-suggestion-/status')),
        findsNothing,
      );
      expect(rig.gateway.of('prompt.submit'), isEmpty);
    });

    testWidgets(
      'an argument refusal does not hide its bare catalogued command',
      (tester) async {
        final rig = await _pumpNg(tester);
        rig.gateway.handlers['slash.exec'] = (_) => throw JsonRpcError(
          'slash.exec',
          'unsupported_command',
          code: 4001,
          reason: 'unsupported_command',
        );
        rig.gateway.handlers['command.dispatch'] = (_) => throw JsonRpcError(
          'command.dispatch',
          'not a quick/plugin/bundle/skill command: /cron',
          code: 4018,
        );
        await _ngSend(tester, '/cron add');
        expect(rig.gateway.of('prompt.submit'), isEmpty);
        expect(_ngComposer(tester), '/cron add');

        await tester.enterText(find.byKey(_ngField), '/cro');
        await _ngPump(tester);
        expect(
          find.byKey(const ValueKey('ng-slash-suggestion-/cron')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'a command execution failure does not poison its catalogue row',
      (tester) async {
        final rig = await _pumpNg(tester);
        rig.gateway.handlers['slash.exec'] = (_) => throw JsonRpcError(
          'slash.exec',
          'quick command failed with exit code 1',
          code: 4018,
        );
        await _ngSend(tester, '/status');
        expect(rig.gateway.of('prompt.submit'), isEmpty);
        expect(_ngComposer(tester), '/status');

        await tester.enterText(find.byKey(_ngField), '/stat');
        await _ngPump(tester);
        expect(
          find.byKey(const ValueKey('ng-slash-suggestion-/status')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'a delayed send directive cannot submit after a newer draft takes ownership',
      (tester) async {
        final rig = await _pumpNg(tester);
        final held = Completer<Map<String, dynamic>>();
        rig.gateway.handlers['slash.exec'] = (_) => held.future;
        await tester.enterText(find.byKey(_ngField), '/plan');
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await tester.pump();
        await tester.enterText(find.byKey(_ngField), 'new owner draft');
        held.complete({
          'type': 'send',
          'message': 'obsolete expanded prompt',
          'display': '/plan',
        });
        await _ngPump(tester, 12);

        expect(_ngComposer(tester), 'new owner draft');
        expect(
          rig.gateway.of('prompt.submit'),
          isEmpty,
          reason: 'the completed RPC no longer owns the composer revision',
        );
        expect(
          find.text('obsolete expanded prompt'),
          findsNothing,
          reason: 'model-facing expansion stays private',
        );
      },
    );

    testWidgets(
      'model inventory failure preserves the local shortcut for retry',
      (tester) async {
        final dashboard = DashboardClient(
          host: 'slash.fixture',
          proxied: true,
          httpClient: MockClient(
            (_) async => http.Response('model inventory unavailable', 503),
          ),
        );
        final rig = await _pumpNg(
          tester,
          useGateway: _NgSlashGateway(dashboard: dashboard),
        );
        await _ngSend(tester, '/model');
        await tester.pump(const Duration(milliseconds: 300));

        expect(rig.gateway.of('slash.exec'), isEmpty);
        expect(rig.gateway.of('prompt.submit'), isEmpty);
        expect(_ngComposer(tester), '/model');
        expect(find.textContaining("Couldn't load models"), findsOneWidget);
      },
    );

    testWidgets('resume lists only human chats and opens through its owner', (
      tester,
    ) async {
      final opened = <(String, String)>[];
      final rig = await _pumpNg(
        tester,
        loadSessions: () async => [
          _resumeRow('human', 'Chat human'),
          _resumeRow('nightly', 'Chat nightly', source: 'cron'),
          _resumeRow('batch', 'Chat batch', source: 'kanban'),
        ],
        onResume: (id, title) => opened.add((id, title)),
      );
      await _ngSend(tester, '/sessions');
      await _ngPump(tester);

      expect(rig.gateway.of('slash.exec'), isEmpty);
      expect(rig.gateway.of('prompt.submit'), isEmpty);
      expect(find.text('Resume a chat'), findsOneWidget);
      expect(find.text('Chat human'), findsOneWidget);
      expect(find.text('Chat nightly'), findsNothing, reason: 'cron owner');
      expect(find.text('Chat batch'), findsNothing, reason: 'kanban owner');
      await tester.tap(find.text('Chat human'));
      await _ngPump(tester);
      expect(opened, [('human', 'Chat human')]);
    });

    testWidgets(
      'cancelling resume restores its exact query and sends nothing',
      (tester) async {
        final rig = await _pumpNg(
          tester,
          loadSessions: () async => [_resumeRow('old-chat', 'Old chat')],
          onResume: (_, _) {},
        );
        await _ngSend(tester, '/resume old');
        await _ngPump(tester);
        expect(find.text('Resume a chat'), findsOneWidget);
        Navigator.of(tester.element(find.text('Resume a chat'))).pop();
        await _ngPump(tester);

        expect(_ngComposer(tester), '/resume old');
        expect(rig.gateway.of('slash.exec'), isEmpty);
        expect(rig.gateway.of('prompt.submit'), isEmpty);
      },
    );

    testWidgets(
      'embedded resume cannot pop its owning route and returns the command',
      (tester) async {
        final rig = await _pumpNg(tester);
        await _ngSend(tester, '/sessions');
        await _ngPump(tester);

        expect(find.text('Resume a chat'), findsOneWidget);
        expect(find.textContaining('no chat list'), findsOneWidget);
        Navigator.of(tester.element(find.text('Resume a chat'))).pop();
        await _ngPump(tester);
        expect(find.byKey(_ngField), findsOneWidget);
        expect(_ngComposer(tester), '/sessions');
        expect(rig.gateway.of('slash.exec'), isEmpty);
        expect(rig.gateway.of('prompt.submit'), isEmpty);
      },
    );

    testWidgets('disposing during catalogue load never dispatches or prompts', (
      tester,
    ) async {
      final rig = await _pumpNg(tester);
      rig.gateway.catalogGate = Completer<void>();
      await tester.enterText(find.byKey(_ngField), '/status');
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      rig.gateway.catalogGate!.complete();
      await _ngPump(tester);

      expect(rig.gateway.of('slash.exec'), isEmpty);
      expect(rig.gateway.of('prompt.submit'), isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a refused command draft survives route disposal and reopen', (
      tester,
    ) async {
      final gateway = _NgSlashGateway();
      addTearDown(gateway.dispose);
      gateway.handlers['slash.exec'] = (_) => throw JsonRpcError(
        'slash.exec',
        'unsupported_command',
        code: 4001,
        reason: 'unsupported_command',
      );
      gateway.handlers['command.dispatch'] = (_) => throw JsonRpcError(
        'command.dispatch',
        'not a quick/plugin/bundle/skill command: /status',
        code: 4018,
      );
      final first = await _pumpNg(
        tester,
        useGateway: gateway,
        ownGateway: false,
        sessionId: 'refused-draft-reopen',
      );
      await _ngSend(tester, '/status');
      expect(first.gateway.of('prompt.submit'), isEmpty);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(const SizedBox.shrink());
      await _ngPump(tester);

      final reopened = await _pumpNg(
        tester,
        useGateway: gateway,
        ownGateway: false,
        sessionId: 'refused-draft-reopen',
      );
      expect(_ngComposer(tester), '/status');
      expect(reopened.gateway.of('slash.exec'), hasLength(1));
      expect(reopened.gateway.of('prompt.submit'), isEmpty);
    });

    testWidgets('a picked NextGen command is persisted as the draft', (
      tester,
    ) async {
      final gateway = _NgSlashGateway();
      addTearDown(gateway.dispose);
      await _pumpNg(
        tester,
        useGateway: gateway,
        ownGateway: false,
        sessionId: 'picked-draft-reopen',
      );
      await tester.enterText(find.byKey(_ngField), '/stat');
      await _ngPump(tester);
      await tester.tap(
        find.byKey(const ValueKey('ng-slash-suggestion-/status')),
      );
      await _ngPump(tester);
      expect(_ngComposer(tester), '/status ');
      await tester.pumpWidget(const SizedBox.shrink());
      await _ngPump(tester);

      final reopened = await _pumpNg(
        tester,
        useGateway: gateway,
        ownGateway: false,
        sessionId: 'picked-draft-reopen',
      );
      expect(_ngComposer(tester), '/status ');
      expect(reopened.gateway.of('slash.exec'), isEmpty);
      expect(reopened.gateway.of('prompt.submit'), isEmpty);
    });
  });

  group('connection refusal authority', () {
    test(
      'aliases absent from pairs still execute and share refusals',
      () async {
        final catalog = SlashCommandCatalog.fromResult({
          'pairs': [
            ['/help', 'Help'],
          ],
          'canon': {'/h': '/help'},
        });
        final memory = SlashCommandRefusals();
        final first = SlashCommandController(
          loadCatalog: () async => catalog,
          refusals: memory,
        );
        final second = SlashCommandController(
          loadCatalog: () async => catalog,
          refusals: memory,
        );
        addTearDown(second.dispose);
        await first.ensureCatalog();
        await second.ensureCatalog();
        expect(first.isExecutable('h'), isTrue);
        var changes = 0;
        second.addListener(() => changes++);
        first.markRefused('/H');
        expect(second.matches, isEmpty);
        expect(changes, greaterThan(0));
        first.dispose();
        // Disposed retained routes have detached from shared memory.
        memory.reset();
        await second.ensureCatalog();
        expect(second.matches.single.name, 'help');
      },
    );

    test('explicit empty execution set is authoritative in dropdown', () async {
      final controller = SlashCommandController(
        loadCatalog: () async => _catalog(executable: {}),
      );
      addTearDown(controller.dispose);
      await controller.ensureCatalog();
      expect(controller.matches, isEmpty);
      expect(controller.isExecutable('status'), isFalse);
    });

    test('a held old catalog cannot return after a memory reset', () async {
      final memory = SlashCommandRefusals();
      final old = Completer<SlashCommandCatalog>();
      var loads = 0;
      final controller = SlashCommandController(
        refusals: memory,
        loadCatalog: () {
          loads++;
          return loads == 1
              ? old.future
              : Future.value(_catalog(executable: {'help'}));
        },
      );
      addTearDown(controller.dispose);
      final held = controller.ensureCatalog();
      memory.reset();
      expect(await controller.ensureCatalog(), isTrue);
      old.complete(_catalog());
      expect(await held, isFalse);
      expect(controller.matches.single.name, 'help');
    });
  });
}
