import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/gateway_insight.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/delegated_task_history.dart';
import 'package:hermes_android/core/services/remote_files_client.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/data/read_aloud.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';

import 'fake_voice_composer_adapter.dart';
import 'ng_migration_d2_chat.dart';

/// Only the RPC/files boundary is substituted. History projection, selection,
/// links, retry and clipboard actions all run through the production view.
class RenderGateway extends NextGenGateway {
  RenderGateway({this.files, this.history = const []})
    : super(
        SavedConnection(
          id: 'render-owner',
          label: 'Render owner',
          host: 'fixture.invalid',
          port: 9119,
          apiKey: 'render-key',
          singleLogin: true,
          desktopGatewayUrl: 'http://fixture.invalid:9119',
          signInMethod: 'none',
        ),
      );

  final RemoteFilesClient? files;
  final List<Map<String, dynamic>> history;
  final calls = <(String, Map<String, dynamic>)>[];

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((method, Map<String, dynamic>.from(params)));
    return switch (method) {
      'session.history' => {'messages': history},
      'prompt.submit' => {'accepted': true},
      'session.info' => {'model': 'fixture-model'},
      _ => {},
    };
  }

  @override
  RemoteFilesClient createFilesClient({
    String? sessionId,
    int? maxDownloadBytes,
  }) =>
      files ??
      super.createFilesClient(
        sessionId: sessionId,
        maxDownloadBytes: maxDownloadBytes,
      );
}

class RenderChat {
  RenderChat({
    required List<Map<String, dynamic>> history,
    RemoteFilesClient? files,
  }) : gateway = RenderGateway(files: files, history: history) {
    chat = NgChatController(gateway, sessionId: 'render-session')
      ..runtimeId = 'render-runtime'
      ..debugApplyHistory(history);
    addTearDown(() {
      chat.dispose();
      gateway.dispose();
    });
  }

  final RenderGateway gateway;
  late final NgChatController chat;

  Widget view({NgReadAloud Function()? readAloudFactory}) => NgChatView(
    key: ObjectKey(chat),
    chat: chat,
    voiceComposerAdapter: FakeVoiceComposerAdapter(),
    readAloudFactory: readAloudFactory,
  );

  Future<Widget> app({
    Brightness brightness = Brightness.light,
    Widget? child,
  }) => ngMigrationD2App(gateway, child ?? view(), brightness: brightness);

  Future<void> pump(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
  }) async {
    addTearDown(() async => tester.pumpWidget(const SizedBox()));
    await tester.pumpWidget(await app(brightness: brightness));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Finder get userBubble => find.byKey(
    ValueKey('ng-user-bubble-${chat.items.whereType<NgUserItem>().first.key}'),
  );
}

/// Pure delegated-history boundary, independent of any other test suite.
const renderTask = GatewaySubagentActivity(
  id: 'runtime',
  goal: 'Inspect',
  phase: GatewaySubagentPhase.running,
  childSessionId: 'stored-child',
);

class RenderTaskHistory implements TaskHistorySource {
  List<Map<String, dynamic>> data = [];
  final offsets = <int>[];
  bool closed = false;

  @override
  Future<TaskHistoryPage> fetch(
    String childId,
    int offset, {
    String? latestChildId,
    String? currentSessionId,
  }) async {
    if (closed) throw StateError('History read after owner disposal');
    offsets.add(offset);
    return TaskHistoryPage(
      rows: data,
      sessionId: childId,
      offset: offset,
      lineage: [childId],
    );
  }

  @override
  void close() => closed = true;
}
