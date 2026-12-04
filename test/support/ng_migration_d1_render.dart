// Actual NextGen transcript fixture. Only the remote file _transport is replaced.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/remote_files_client.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/nextgen_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_voice_composer_adapter.dart';

class _Files extends Fake implements RemoteFilesClient {
  _Files(this.source);
  RemoteFilesDataSource? source;
  @override
  Future<RemoteFileDownload> download(String path) {
    final files = source;
    if (files == null) throw StateError('No remote files _transport');
    return files.download(path);
  }

  @override
  void close() {}
}

class NgMigrationD1FilesGateway extends NextGenGateway {
  NgMigrationD1FilesGateway(String owner, RemoteFilesDataSource? files)
    : _transport = _Files(files),
      super(
        SavedConnection(
          id: owner,
          label: owner,
          host: 'fixture.invalid',
          port: 9,
          apiKey: '',
          singleLogin: true,
          signInMethod: 'none',
          desktopGatewayUrl: 'http://fixture.invalid:9',
        ),
      );
  final _Files _transport;
  String? requestedSession;
  @override
  RemoteFilesClient createFilesClient({
    String? sessionId,
    int? maxDownloadBytes,
  }) {
    requestedSession = sessionId;
    return _transport;
  }

  @override
  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 30),
  }) async => {};
}

/// Keeps a real controller and item identity across ordinary parent rebuilds.
/// Owner changes replace the gateway/controller; reference changes mutate the
/// same assistant item, exercising production preview revocation rather than
/// causing an artificial whole-transcript remount.
class NgMigrationD1Transcript extends StatefulWidget {
  const NgMigrationD1Transcript({
    super.key,
    required this.owner,
    required this.text,
    this.files,
    this.isUser = false,
    this.finalized = true,
    this.metadata = const {},
    this.history,
  });
  final String owner;
  final String text;
  final RemoteFilesDataSource? files;
  final bool isUser;
  final bool finalized;
  final Map<String, dynamic> metadata;
  final List<Map<String, dynamic>>? history;
  @override
  State<NgMigrationD1Transcript> createState() => _TranscriptState();
}

class _TranscriptState extends State<NgMigrationD1Transcript> {
  late NgMigrationD1FilesGateway gateway;
  late NgChatController chat;
  SharedPreferences? prefs;
  void create() {
    gateway = NgMigrationD1FilesGateway(widget.owner, widget.files);
    chat = NgChatController(gateway, sessionId: 'stored')
      ..runtimeId = 'runtime';
    chat.debugApplyHistory(
      widget.history ??
          [
            {
              ...widget.metadata,
              'id': 1,
              'role': widget.isUser ? 'user' : 'assistant',
              'content': widget.text,
            },
          ],
    );
    if (!widget.isUser) {
      chat.items.whereType<NgAssistantItem>().single.open = !widget.finalized;
    }
  }

  @override
  void initState() {
    super.initState();
    create();
    SharedPreferences.getInstance().then((value) {
      if (mounted) setState(() => prefs = value);
    });
  }

  @override
  void didUpdateWidget(covariant NgMigrationD1Transcript oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.owner != widget.owner || oldWidget.isUser != widget.isUser) {
      chat.dispose();
      gateway.dispose();
      create();
    } else {
      gateway._transport.source = widget.files;
      final item = chat.items.whereType<NgAssistantItem>().firstOrNull;
      if (item != null) {
        item.text = widget.text;
        item.open = !widget.finalized;
      }
    }
  }

  @override
  void dispose() {
    chat.dispose();
    gateway.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preferences = prefs;
    if (preferences == null) return const SizedBox.shrink();
    return NgScope(
      connManager: ConnectionManager(preferences),
      gateway: gateway,
      connections: [gateway.connection],
      switchTo: (_) async {},
      addGateway: () async {},
      signOut: (_) async {},
      reload: () async {},
      signInAgain: () async {},
      child: NgChatView(
        key: ObjectKey(chat),
        chat: chat,
        voiceComposerAdapter: FakeVoiceComposerAdapter(),
      ),
    );
  }
}
