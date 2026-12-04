import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_c_chat.dart';

class _Socket extends Fake implements WsClient {}

class _ProjectGateway extends NextGenGateway {
  _ProjectGateway(this.trace, this.bind, {this.fail = false})
    : super(
        SavedConnection(
          id: 'project-binding',
          label: 'Fixture',
          host: 'fixture.invalid',
          port: 9,
          apiKey: '',
          singleLogin: true,
          signInMethod: 'none',
          desktopGatewayUrl: 'http://fixture.invalid:9',
        ),
      );
  final List<String> trace;
  final Completer<void> bind;
  final bool fail;
  final calls = <(String, Map<String, dynamic>)>[];
  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 30),
  }) async => _Socket();
  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((method, Map.of(params)));
    if (method == 'session.create') {
      if (params['cwd'] case final String cwd) trace.add('bind:$cwd');
      await bind.future;
      if (fail) throw StateError('binding failed');
      return {'session_id': 'runtime', 'stored_session_id': 'draft-project'};
    }
    if (method == 'prompt.submit') {
      expect(params['session_id'], 'runtime');
      trace.add('submit:${params['text']}');
    }
    return {};
  }
}

Future<void> _open(
  WidgetTester tester,
  _ProjectGateway gateway, {
  String? cwd,
}) async {
  final fixture = NgMigrationCChat.withGateway(gateway);
  if (cwd != null) expect(fixture.chat.startIn(cwd), isTrue);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    fixture.dispose();
  });
  await fixture.pump(tester);
  await tester.pump();
}

Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const ValueKey('ng-composer-field')), text);
  await tester.pump();
  await tester.tap(
    find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Send'),
  );
  for (var i = 0; i < 8; i++) {
    await tester.pump();
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'project draft binds cwd before its first legacy prompt',
    (tester) async {
      final events = <String>[];
      final bind = Completer<void>();
      final gateway = _ProjectGateway(events, bind);
      await _open(tester, gateway, cwd: ' /srv/projects/work ');
      await _send(tester, 'Start work');
      expect(events, ['bind:/srv/projects/work']);
      expect(gateway.calls.where((c) => c.$1 == 'prompt.submit'), isEmpty);
      bind.complete();
      for (var i = 0; i < 8; i++) {
        await tester.pump();
      }
      expect(events, ['bind:/srv/projects/work', 'submit:Start work']);
      expect(
        gateway.calls.where((c) => c.$1 == 'session.create'),
        hasLength(1),
      );
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'quick draft does not inherit a project binding',
    (tester) async {
      final events = <String>[];
      final gateway = _ProjectGateway(events, Completer<void>()..complete());
      await _open(tester, gateway);
      await _send(tester, 'Quick question');
      expect(events, ['submit:Quick question']);
      expect(
        gateway.calls.firstWhere((c) => c.$1 == 'session.create').$2,
        isNot(contains('cwd')),
      );
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
  testWidgets(
    'failed project binding does not submit an unfiled chat',
    (tester) async {
      final events = <String>[];
      final gateway = _ProjectGateway(
        events,
        Completer<void>()..complete(),
        fail: true,
      );
      await _open(tester, gateway, cwd: '/srv/projects/work');
      await _send(tester, 'Do not lose this');
      expect(gateway.calls.where((c) => c.$1 == 'prompt.submit'), isEmpty);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('ng-composer-field')))
            .controller!
            .text,
        'Do not lose this',
      );
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
