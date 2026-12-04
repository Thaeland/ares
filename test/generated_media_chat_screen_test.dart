import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'support/ng_migration_b_chat.dart';
import 'support/presence_socket.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/remote_files_client.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/widgets/attachment_preview_dialog.dart';
import 'package:hermes_android/core/widgets/media_artifact_card.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _path = '/Users/sam/.hermes/image_cache/generated.png';
const _result = {
  'success': true,
  'image': _path,
  'host_image': _path,
  'agent_visible_image': '/sandbox/.hermes/image_cache/generated.png',
};
final _connection = SavedConnection(
  id: 'generated-image-card',
  label: 'Fixture',
  host: 'fixture.invalid',
  port: 8642,
  apiKey: 'fixture',
  desktopGatewayUrl: 'http://fixture.invalid:9119',
  singleLogin: true,
  dashboardProxied: true,
  signInMethod: 'none',
);
const _sessionId = 'stored-image-chat';

/// Producer fixture matches tool.complete's actual name/args/result contract.
/// The final answer deliberately has neither MEDIA nor any image/file link.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'verbose_mode': false}));

  testWidgets('image_generate plus Done renders and previews an image in quiet '
      'chat, then reopens from raw saved JSON without resubmitting', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final remote = _ImageRemote();

    final files = _ImageFiles();
    final live = await _open(tester, remote, files);
    await tester.enterText(
      find.byKey(const Key('ng-composer-field')),
      'Generate an image and send it to me.',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    await tester.pump();
    expect(
      remote.submissions,
      1,
      reason:
          'submit error: ${live.chat.error}; running=${live.chat.running}; queued=${live.chat.queued.length}',
    );
    remote.complete(live.gateway);
    await tester.pumpAndSettle();

    expect(remote.submissions, 1);
    final liveCard = find.byType(MediaArtifactCard);
    expect(liveCard.hitTestable(), findsOneWidget);
    expect(tester.widget<MediaArtifactCard>(liveCard).ref.path, _path);
    expect(tester.widget<MediaArtifactCard>(liveCard).ref.extension, 'png');
    expect(
      live.chat.items
          .whereType<NgAssistantItem>()
          .map((item) => item.text)
          .where((text) => text.isNotEmpty),
      ['Done.'],
    );
    expect(files.requests, isEmpty, reason: 'Rendering must not fetch bytes.');

    // Reach the actual image popup from the user-visible card, not just a
    // parser assertion. The same exact host path must reach the file source.
    await tester.tap(
      find.descendant(of: liveCard, matching: find.byType(ListTile)),
    );
    await tester.pumpAndSettle();
    expect(files.requests, [_path]);
    expect(find.byType(AttachmentPreviewDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AttachmentPreviewDialog),
        matching: find.byType(Image),
      ),
      findsWidgets,
    );
    expect(tester.takeException(), isNull);
    Navigator.of(tester.element(find.byType(AttachmentPreviewDialog))).pop();
    await tester.pumpAndSettle();

    // A fresh application owner is a cold history reopen, not in-memory
    // received output lending its attachment to canonical history.
    final readsBefore = remote.historyReads;
    remote.history = _savedHistory();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final reopened = await _open(tester, remote, files);
    expect(remote.historyReads, greaterThan(readsBefore));
    expect(
      remote.submissions,
      1,
      reason: 'History browsing must not invoke the agent.',
    );
    final savedCard = find.byType(MediaArtifactCard);
    expect(savedCard.hitTestable(), findsOneWidget);
    expect(tester.widget<MediaArtifactCard>(savedCard).ref.path, _path);
    expect(
      reopened.chat.items
          .whereType<NgAssistantItem>()
          .map((item) => item.text)
          .where((text) => text.isNotEmpty),
      ['Done.'],
    );
    expect(files.requests, [
      _path,
    ], reason: 'Reopening must not auto-download.');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'cold raw generated-image history retains producer preview without auto-download or resubmit',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final remote = _ImageRemote()..history = _savedHistory();
      final files = _ImageFiles();
      final reopened = await _open(tester, remote, files);
      expect(remote.historyReads, greaterThan(0));
      expect(remote.submissions, 0);
      expect(
        reopened.chat.items.whereType<NgAssistantItem>().any(
          (item) => item.tools.any(
            (tool) =>
                tool.name == 'image_generate' && tool.output!.contains(_path),
          ),
        ),
        isTrue,
      );
      expect(find.byType(MediaArtifactCard).hitTestable(), findsOneWidget);
      expect(files.requests, isEmpty);
      await tester.tap(
        find.descendant(
          of: find.byType(MediaArtifactCard),
          matching: find.byType(ListTile),
        ),
      );
      await tester.pumpAndSettle();
      expect(files.requests, [_path]);
      expect(find.byType(AttachmentPreviewDialog), findsOneWidget);
      expect(remote.submissions, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

List<Map<String, dynamic>> _savedHistory() => [
  {'id': 1, 'role': 'user', 'content': 'Generate an image and send it to me.'},
  {
    'id': 2,
    'role': 'assistant',
    'content': null,
    'tool_calls': [
      {
        'id': 'call-image',
        'type': 'function',
        'function': {
          'name': 'image_generate',
          'arguments': '{"prompt":"a red square"}',
        },
      },
    ],
  },
  {
    'id': 3, 'role': 'tool', 'tool_call_id': 'call-image',
    // Raw saved tool rows need not carry name. Only the real tool_calls
    // correlation above establishes the producer, never an output heuristic.
    'content': jsonEncode(_result), 'timestamp': 10,
  },
  {
    'id': 4,
    'role': 'assistant',
    'content': 'Done.',
    'timestamp': 11,
    'finish_reason': 'stop',
  },
];

Future<NgMigrationBChat> _open(
  WidgetTester tester,
  _ImageRemote remote,
  _ImageFiles files,
) async {
  final gateway = _ImageGateway(remote, files);
  final fixture = await NgMigrationBChat.create(
    gateway: gateway,
    sessionId: _sessionId,
  );
  await fixture.chat.open();
  await fixture.pump(tester);
  await tester.pumpAndSettle();
  return fixture;
}

class _ImageGateway extends NextGenGateway {
  _ImageGateway(this.remote, this.files)
    : super(
        _connection,
        dashboard: DashboardClient.fromConnection(
          _connection,
          httpClient: MockClient((request) async {
            if (request.url.path.endsWith('/messages')) remote.historyReads++;
            return http.Response(
              jsonEncode({'messages': remote.history}),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        ),
      );
  final _ImageRemote remote;
  final _ImageFiles files;

  @override
  Future<WsClient> connected({
    Duration timeout = const Duration(seconds: 20),
  }) async => PresenceSocket();
  @override
  RemoteFilesClient createFilesClient({
    String? sessionId,
    int? maxDownloadBytes,
  }) {
    expect(sessionId, _sessionId);
    return files;
  }

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (method == 'session.resume') {
      return {'session_id': 'runtime-image', 'running': false};
    }
    if (method == 'prompt.submit') {
      expect(params['session_id'], 'runtime-image');
      expect(params['text'], 'Generate an image and send it to me.');
      remote.submissions++;
      return {'status': 'queued'};
    }
    return {};
  }
}

class _ImageRemote {
  List<Map<String, dynamic>> history = [];
  int historyReads = 0;
  int submissions = 0;

  void complete(NextGenGateway gateway) {
    void onEvent(StreamEvent event) => gateway.debugEmit(
      StreamEvent(
        type: event.type,
        data: event.data,
        sessionId: 'runtime-image',
      ),
    );
    onEvent(StreamEvent(type: 'message.start', data: const {}));
    onEvent(
      StreamEvent(
        type: 'tool.start',
        data: const {
          'tool_id': 'call-image',
          'name': 'image_generate',
          'args': {'prompt': 'a red square'},
        },
      ),
    );
    onEvent(
      StreamEvent(
        type: 'tool.complete',
        data: const {
          'tool_id': 'call-image',
          'name': 'image_generate',
          'args': {'prompt': 'a red square'},
          'result': _result,
          'duration_s': 1.2,
        },
      ),
    );
    onEvent(
      StreamEvent(type: 'message.complete', data: const {'text': 'Done.'}),
    );
  }
}

class _ImageFiles extends RemoteFilesClient {
  _ImageFiles() : super(dashboard: DashboardClient(host: '127.0.0.1', port: 9));
  final requests = <String>[];

  @override
  Future<RemoteFileDownload> download(String path) async {
    requests.add(path);
    return RemoteFileDownload(
      filename: 'generated.png',
      bytes: base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
      ),
    );
  }

  @override
  Future<RemoteDirectory> defaultDirectory() => throw UnimplementedError();
  @override
  Future<List<RemoteFileEntry>> listDirectory(String path) =>
      throw UnimplementedError();
  @override
  Future<RemoteTextPreview> readText(String path) => throw UnimplementedError();
}
