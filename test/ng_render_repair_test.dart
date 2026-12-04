import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/files_screen.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/connection_mutation_barrier.dart';
import 'package:hermes_android/core/services/remote_files_client.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_b_chat.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'server browser fences held responses and future reads on account mutation',
    (tester) async {
      final gateway = _BrowserGateway();
      final fixture = await NgMigrationBChat.create(gateway: gateway);
      await fixture.pump(tester);
      await tester.tap(find.byTooltip('Attach'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Browse server files'));
      await tester.pumpAndSettle();
      final source = tester.widget<FilesScreen>(find.byType(FilesScreen)).files;
      expect(gateway.requestedSession, isNull);
      final held = source.download('/host/old-profile.png');
      expect(gateway.files.downloads, 1);
      final lease = ConnectionMutationBarrier.begin([gateway.connection.id]);
      addTearDown(lease.release);
      final rejected = expectLater(held, throwsStateError);
      gateway.files.held.complete(
        RemoteFileDownload(filename: 'old.png', bytes: [1]),
      );
      await rejected;
      await expectLater(source.download('/host/new.png'), throwsStateError);
      expect(gateway.files.downloads, 1);
      lease.release();
      // A completed mutation must not revive an old owner's credential epoch.
      await expectLater(source.listDirectory('/host'), throwsStateError);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(gateway.files.closed, isTrue);
    },
  );

  test(
    'history delivery decoding precedes diagnostic output truncation and rejects private/conflicting results',
    () async {
      final fixture = await NgMigrationBChat.create();
      final payload = jsonEncode({
        'success': true,
        'padding': 'x' * (ngStoredToolChars + 100),
        'host_image': '/host/generated.png',
      });
      for (final (kind, name, expected) in [
        (null, null, ['/host/generated.png']),
        ('hidden', null, <String>[]),
        (null, 'terminal', <String>[]),
      ]) {
        fixture.chat.debugApplyHistory([
          {
            'role': 'assistant',
            'tool_calls': [
              {
                'id': 'image',
                'type': 'function',
                'function': {'name': 'image_generate', 'arguments': '{}'},
              },
            ],
          },
          {
            'role': 'tool',
            'tool_call_id': 'image',
            'content': payload,
            'display_kind': ?kind,
            'name': ?name,
          },
          {'role': 'assistant', 'content': 'Done.', 'completed': true},
        ]);
        final tool = fixture.chat.items
            .whereType<NgAssistantItem>()
            .single
            .tools
            .single;
        expect(tool.deliveredFiles.map((ref) => ref.path), expected);
        if (expected.isNotEmpty) {
          expect(tool.output!.length, lessThan(payload.length));
          expect(tool.output, isNot(contains('/host/generated.png')));
        }
      }
    },
  );
}

class _BrowserGateway extends NextGenGateway {
  _BrowserGateway()
    : super(
        SavedConnection(
          id: 'render-repair-browser',
          label: 'Browser',
          host: '127.0.0.1',
          port: 9,
          apiKey: 'fixture',
          desktopGatewayUrl: 'http://127.0.0.1:9',
          gatewayProfile: 'original',
          singleLogin: true,
          signInMethod: 'none',
        ),
      );
  final files = _BrowserFiles();
  String? requestedSession;
  @override
  RemoteFilesClient createFilesClient({
    String? sessionId,
    int? maxDownloadBytes,
  }) {
    requestedSession = sessionId;
    return files;
  }
}

class _BrowserFiles extends RemoteFilesClient {
  _BrowserFiles()
    : super(dashboard: DashboardClient(host: '127.0.0.1', port: 9));
  final held = Completer<RemoteFileDownload>();
  int downloads = 0;
  bool closed = false;
  @override
  Future<RemoteDirectory> defaultDirectory() async =>
      const RemoteDirectory(path: '/host');
  @override
  Future<List<RemoteFileEntry>> listDirectory(String path) async => [];
  @override
  Future<RemoteFileDownload> download(String path) {
    downloads++;
    return held.future;
  }

  @override
  void close() {
    closed = true;
    super.close();
  }
}
