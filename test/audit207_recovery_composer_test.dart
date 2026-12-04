import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:file_picker/src/platform/file_picker_method_channel.dart';
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d4_wire_chat.dart';

void main() {
  late Directory root;
  late PathProviderPlatform oldPaths;

  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    root = Directory.systemTemp.createTempSync('ng-d4-audit207-');
    oldPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root);
    FilePickerPlatform.instance = _Picker(const []);
  });
  tearDown(() {
    PathProviderPlatform.instance = oldPaths;
    FilePickerPlatform.instance = MethodChannelFilePicker();
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  testWidgets(
    'H1 NextGen Stop ack retains the live owner until the real terminal',
    (tester) async {
      final remote = _Remote();
      final h = await _mount(tester, remote);
      await _start(tester, remote);
      await tester.enterText(find.byKey(ngD4Composer), 'Next draft');

      final stopping = h.chat.stop();
      await _until(tester, () => remote.interrupts.length == 1);
      expect(remote.interrupts.single, {'session_id': 'runtime'});
      remote.finishStop({'status': 'running'});
      await stopping;
      await pumpNgD4(tester);
      expect(h.chat.running, isTrue);
      expect(_draft(tester), 'Next draft');
      expect(remote.submits, ['Original task']);

      remote.event('message.delta', {'text': 'Final stopped output'});
      remote.event('message.complete', {
        'text': 'Final stopped output',
        'status': 'interrupted',
      });
      await pumpNgD4(tester);
      expect(h.chat.running, isFalse);
      expect(h.chat.lastTurnInterrupted, isTrue);
      expect(_draft(tester), 'Next draft');
      expect(ngD4StopButton(), findsNothing);
      expect(_send(tester).onPressed, isNotNull);
      // Retains the old quiet-mode safety contract: stopped partial prose is
      // not promoted as a successful answer.
      expect(find.text('Final stopped output'), findsNothing);
    },
  );

  testWidgets(
    'H1 Stop failure keeps observation until authoritative terminal',
    (tester) async {
      final remote = _Remote();
      final h = await _mount(tester, remote);
      await _start(tester, remote);
      final stopping = h.chat.stop();
      await _until(tester, () => remote.interrupts.length == 1);
      remote.failStop(StateError('Synthetic stop outage'));
      await stopping;
      await pumpNgD4(tester);
      expect(h.chat.running, isTrue);
      expect(h.chat.error, contains('Synthetic stop outage'));
      expect(remote.submits, ['Original task']);

      remote.event('message.complete', {
        'text': 'Actual final',
        'status': 'completed',
      });
      await pumpNgD4(tester);
      expect(h.chat.running, isFalse);
      expect(find.text('Actual final'), findsOneWidget);
      expect(remote.submits, ['Original task']);
    },
  );

  testWidgets(
    'M3 Stop before new-chat identity waits and interrupts that runtime once',
    (tester) async {
      final remote = _Remote(holdCreate: true, holdSubmit: true);
      final h = await _mountNew(tester, remote);
      await tester.enterText(find.byKey(ngD4Composer), 'Original task');
      await tester.pump();
      await tester.tap(ngD4SendButton());
      await _until(tester, () => remote.creates == 1);
      final stop = tester.widget<IconButton>(ngD4StopButton()).onPressed!;
      stop();
      stop();
      await pumpNgD4(tester);
      await tester.enterText(
        find.byKey(ngD4Composer),
        'Draft while Stop waits',
      );
      remote.finishCreate();
      await _until(tester, () => remote.submits.length == 1);
      if (remote.interrupts.isNotEmpty) {
        remote.finishStop({'status': 'interrupted'});
      }
      remote.finishSubmit(0, {'status': 'accepted'});
      remote.event('message.complete', {
        'text': 'Stopped',
        'status': 'interrupted',
      });
      await pumpNgD4(tester);
      expect(remote.submits, ['Original task']);
      expect(remote.interrupts, [
        {'session_id': 'runtime'},
      ]);
      expect(h.chat.running, isFalse);
      expect(_draft(tester), 'Draft while Stop waits');
    },
  );

  testWidgets(
    'M3 definite rejection while preidentity Stop waits does not interrupt or resend',
    (tester) async {
      final remote = _Remote(holdCreate: true, holdSubmit: true);
      await _mountNew(tester, remote);
      await tester.enterText(find.byKey(ngD4Composer), 'Original task');
      await tester.pump();
      await tester.tap(ngD4SendButton());
      await _until(tester, () => remote.creates == 1);
      await tester.tap(ngD4StopButton());
      await pumpNgD4(tester);

      remote.finishCreate();
      await _until(tester, () => remote.submits.length == 1);
      remote.failSubmit(
        0,
        JsonRpcError('prompt.submit', 'Rejected', reason: 'schema_violation'),
      );
      await pumpNgD4(tester);

      expect(remote.submits, ['Original task']);
      expect(remote.interrupts, isEmpty);
      expect(_draft(tester), 'Original task');
      expect(ngD4StopButton(), findsNothing);
      expect(_send(tester).onPressed, isNotNull);
    },
  );

  testWidgets(
    'M3 terminal-first held admission consumes queued Stop without interrupt or resend',
    (tester) async {
      final remote = _Remote(holdSubmit: true);
      final h = await _mount(tester, remote);
      await tester.enterText(find.byKey(ngD4Composer), 'Original task');
      await tester.pump();
      await tester.tap(ngD4SendButton());
      await _until(tester, () => remote.submits.length == 1);
      await tester.tap(ngD4StopButton());
      await pumpNgD4(tester);

      remote.event('message.complete', {
        'text': 'Finished before Stop',
        'status': 'completed',
      });
      remote.finishSubmit(0, {'status': 'accepted'});
      for (var i = 0; i < remote.stopResults.length; i++) {
        remote.finishStop({'status': 'running'}, index: i);
      }
      await pumpNgD4(tester);

      expect(remote.interrupts, isEmpty);
      expect(remote.submits, ['Original task']);
      expect(h.chat.running, isFalse);
      expect(find.text('Finished before Stop'), findsOneWidget);
      expect(_send(tester).onPressed, isNotNull);
    },
  );

  testWidgets('H1 late terminal from stopped A cannot settle newer turn B', (
    tester,
  ) async {
    final remote = _Remote();
    final h = await _mount(tester, remote);
    await _start(tester, remote);
    final stopping = h.chat.stop();
    await _until(tester, () => remote.interrupts.length == 1);
    remote.finishStop({'status': 'interrupted'});
    await stopping;
    remote.event('message.complete', {
      'text': 'A stopped',
      'status': 'interrupted',
    }, turnId: 'turn-a');
    await pumpNgD4(tester);

    await tester.enterText(find.byKey(ngD4Composer), 'New turn B');
    await tester.pump();
    await tester.tap(ngD4SendButton());
    await _until(tester, () => remote.submits.length == 2);
    remote.event('message.start', const {}, turnId: 'turn-b');
    remote.event('message.complete', {
      'text': 'Late A',
      'status': 'completed',
    }, turnId: 'turn-a');
    await pumpNgD4(tester);
    expect(h.chat.running, isTrue);
    expect(find.text('Late A'), findsNothing);

    remote.event('message.complete', {
      'text': 'Actual B',
      'status': 'completed',
    }, turnId: 'turn-b');
    await pumpNgD4(tester);
    expect(find.text('Actual B'), findsOneWidget);
    expect(remote.submits, ['Original task', 'New turn B']);
  });

  testWidgets('H1 Stop-and-send preserves B without uncertain auto-resend', (
    tester,
  ) async {
    final remote = _Remote();
    await _mount(tester, remote);
    await _start(tester, remote);
    await tester.enterText(find.byKey(ngD4Composer), 'Explicit next prompt');
    await tester.pump();
    await tester.tap(ngD4SendButton());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Stop and send'));
    await _until(tester, () => remote.interrupts.length == 1);
    remote.finishStop({'status': 'running'});
    await pumpNgD4(tester);
    final windingSubmits = List<String>.of(remote.submits);
    final windingDraft = _draft(tester);

    remote.event('message.complete', {
      'text': 'Stopped',
      'status': 'interrupted',
    });
    await pumpNgD4(tester);
    final settledSubmits = List<String>.of(remote.submits);
    final settledDraft = _draft(tester);
    final sendEnabled =
        ngD4SendButton().evaluate().isNotEmpty &&
        _send(tester).onPressed != null;

    expect(
      (
        windingSubmits: windingSubmits,
        windingDraft: windingDraft,
        settledSubmits: settledSubmits,
        settledDraft: settledDraft,
        interrupts: List<Map<String, dynamic>>.of(remote.interrupts),
        sendEnabled: sendEnabled,
      ),
      (
        windingSubmits: ['Original task'],
        windingDraft: 'Explicit next prompt',
        settledSubmits: ['Original task'],
        settledDraft: 'Explicit next prompt',
        interrupts: [
          {'session_id': 'runtime'},
        ],
        sendEnabled: true,
      ),
    );
  });

  testWidgets('H1 terminal wins over a late Stop acknowledgement', (
    tester,
  ) async {
    final remote = _Remote();
    final h = await _mount(tester, remote);
    await _start(tester, remote);
    final stopping = h.chat.stop();
    await _until(tester, () => remote.interrupts.length == 1);
    remote.event('message.complete', {
      'text': 'True final',
      'status': 'completed',
    });
    await pumpNgD4(tester);
    expect(h.chat.running, isFalse);
    remote.finishStop({'status': 'running'});
    await stopping;
    await pumpNgD4(tester);
    expect(h.chat.running, isFalse);
    expect(find.text('True final'), findsOneWidget);
    expect(remote.submits, ['Original task']);
  });

  testWidgets(
    'M3 disposed preidentity queued Stop cannot interrupt a late admission',
    (tester) async {
      final remote = _Remote(holdCreate: true, holdSubmit: true);
      final h = await _mountNew(tester, remote);
      await tester.enterText(find.byKey(ngD4Composer), 'Original task');
      await tester.pump();
      await tester.tap(ngD4SendButton());
      await _until(tester, () => remote.creates == 1);
      await tester.tap(ngD4StopButton());
      await pumpNgD4(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      remote.finishCreate();
      h.dispose();
      await pumpNgD4(tester);
      expect(remote.interrupts, isEmpty);
      expect(remote.submits, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'L6 attachment-only action gives feedback and stays staged during live work',
    (tester) async {
      final file = File('${root.path}/notes.txt')..writeAsStringSync('note');
      FilePickerPlatform.instance = _Picker([
        PlatformFile(name: 'notes.txt', size: 4, path: file.path),
      ]);
      final remote = _Remote();
      final h = await _mount(tester, remote);
      await tester.tap(find.byTooltip('Attach'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Files'));
      for (
        var i = 0;
        i < 100 && find.text('notes.txt').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
        await tester.pump();
      }
      expect(find.text('notes.txt'), findsOneWidget);

      remote.event('message.start', const {}, turnId: 'recovered-turn');
      await pumpNgD4(tester);
      expect(h.chat.running, isTrue);
      final send = ngD4SendButton();
      if (send.evaluate().isNotEmpty) {
        await tester.tap(send);
        await pumpNgD4(tester);
      }
      expect(
        find.text(
          'Hermes could not accept this message. Your draft was kept; '
          'stop the response or wait, then send again.',
        ),
        findsOneWidget,
      );
      expect(find.text('notes.txt'), findsOneWidget);
      expect(remote.submits, isEmpty);
      expect(remote.interrupts, isEmpty);
    },
  );

  testWidgets(
    'L5 nonterminal Stop completion permits a fresh local Stop operation',
    (tester) async {
      final remote = _Remote();
      final h = await _mount(tester, remote);
      await _start(tester, remote);
      await tester.enterText(find.byKey(ngD4Composer), 'Next draft');

      final first = h.chat.stop();
      await _until(tester, () => remote.interrupts.length == 1);
      remote.finishStop({'status': 'running'}, index: 0);
      await first;
      final second = h.chat.stop();
      await _until(tester, () => remote.interrupts.length == 2);
      remote.finishStop({'status': 'running'}, index: 1);
      await second;
      await pumpNgD4(tester);

      expect(remote.submits, ['Original task']);
      expect(remote.interrupts, [
        {'session_id': 'runtime'},
        {'session_id': 'runtime'},
      ]);
      expect(_draft(tester), 'Next draft');
      expect(h.chat.running, isTrue);
      expect(_send(tester).onPressed, isNotNull);
    },
  );

  testWidgets(
    'L5 failed Stop completion permits a fresh local Stop operation',
    (tester) async {
      final remote = _Remote();
      final h = await _mount(tester, remote);
      await _start(tester, remote);
      await tester.enterText(find.byKey(ngD4Composer), 'Next draft');

      final first = h.chat.stop();
      await _until(tester, () => remote.interrupts.length == 1);
      remote.failStop(StateError('Synthetic Stop failure'), index: 0);
      await first;
      final second = h.chat.stop();
      await _until(tester, () => remote.interrupts.length == 2);
      remote.finishStop({'status': 'running'}, index: 1);
      await second;
      await pumpNgD4(tester);

      expect(remote.submits, ['Original task']);
      expect(remote.interrupts, hasLength(2));
      expect(_draft(tester), 'Next draft');
      expect(h.chat.running, isTrue);
      expect(_send(tester).onPressed, isNotNull);
    },
  );

  testWidgets('L5 REST cancellation rebuilds Send without another request', (
    tester,
  ) async {
    final rest = _HeldRest();
    final gateway = NextGenGateway(_restConnection, restHttpClient: rest);
    final h = await NgD4ChatHarness.mount(
      tester,
      gateway: gateway,
      sessionId: 'stored-rest',
    );
    addTearDown(rest.closeFixture);
    await tester.enterText(find.byKey(ngD4Composer), 'Original task');
    await tester.pump();
    await tester.tap(ngD4SendButton());
    await _until(tester, () => rest.prompts.length == 1);
    await tester.tap(ngD4StopButton());
    await pumpNgD4(tester);

    expect(h.chat.running, isFalse);
    expect(_send(tester).onPressed, isNotNull);
    expect(rest.prompts, ['Original task']);
    expect(rest.historyReads, 1);
    expect(rest.cancels, 1);
  });
}

final _gatewayConnection = SavedConnection(
  id: 'audit207-composer',
  label: 'Audit fixture',
  host: 'audit207.invalid',
  port: 9119,
  apiKey: 'synthetic',
  desktopGatewayUrl: 'http://audit207.invalid:9119',
  singleLogin: true,
  signInMethod: 'none',
);

final _restConnection = SavedConnection(
  id: 'audit207-rest',
  label: 'REST fixture',
  host: 'audit207.invalid',
  port: 8642,
  apiKey: 'synthetic',
);

Future<NgD4ChatHarness> _mount(WidgetTester tester, _Remote remote) async {
  final gateway = NgD4ScriptedGateway(_gatewayConnection, onCall: remote.call);
  remote.gateway = gateway;
  final h = await NgD4ChatHarness.mount(
    tester,
    gateway: gateway,
    sessionId: 'stored-audit207',
    open: false,
  );
  addTearDown(remote.close);
  h.chat.runtimeId = 'runtime';
  await h.remount(tester);
  return h;
}

Future<NgD4ChatHarness> _mountNew(WidgetTester tester, _Remote remote) async {
  final gateway = NgD4ScriptedGateway(_gatewayConnection, onCall: remote.call);
  remote.gateway = gateway;
  final harness = await NgD4ChatHarness.mount(
    tester,
    gateway: gateway,
    open: false,
  );
  addTearDown(remote.close);
  return harness;
}

Future<void> _start(WidgetTester tester, _Remote remote) async {
  await tester.enterText(find.byKey(ngD4Composer), 'Original task');
  await tester.pump();
  await tester.tap(ngD4SendButton());
  await _until(tester, () => remote.submits.length == 1);
  remote.event('message.start', const {}, turnId: 'turn-a');
  await pumpNgD4(tester);
}

String _draft(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(ngD4Composer)).controller!.text;

IconButton _send(WidgetTester tester) =>
    tester.widget<IconButton>(ngD4SendButton());

Future<void> _until(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 80 && !done(); i++) {
    await pumpNgD4(tester, frames: 1);
  }
  await tester.pump();
  expect(done(), isTrue);
}

class _Remote {
  _Remote({this.holdCreate = false, this.holdSubmit = false});

  final bool holdCreate;
  final bool holdSubmit;
  late NgD4ScriptedGateway gateway;
  int creates = 0;
  final createResult = Completer<Map<String, dynamic>>();
  final submits = <String>[];
  final submitResults = <Completer<Map<String, dynamic>>>[];
  final interrupts = <Map<String, dynamic>>[];
  final stopResults = <Completer<Map<String, dynamic>>>[];

  Future<Map<String, dynamic>> call(
    String method,
    Map<String, dynamic> params,
  ) async {
    if (method == 'session.create') {
      creates++;
      if (!holdCreate) finishCreate();
      return createResult.future;
    }
    if (method == 'prompt.submit') {
      submits.add(params['text'] as String);
      final result = Completer<Map<String, dynamic>>();
      submitResults.add(result);
      if (!holdSubmit) result.complete({'status': 'accepted'});
      return result.future;
    }
    if (method == 'session.interrupt') {
      interrupts.add(params);
      final result = Completer<Map<String, dynamic>>();
      stopResults.add(result);
      return result.future;
    }
    return {'ok': true};
  }

  void event(
    String type,
    Map<String, dynamic> data, {
    String turnId = 'turn-a',
  }) => gateway.event(type, data, turnId: turnId);

  void finishSubmit(int index, Map<String, dynamic> result) {
    if (!submitResults[index].isCompleted) {
      submitResults[index].complete(result);
    }
  }

  void failSubmit(int index, Object error) {
    if (!submitResults[index].isCompleted) {
      submitResults[index].completeError(error);
    }
  }

  void finishCreate() {
    if (!createResult.isCompleted) {
      createResult.complete({
        'session_id': 'runtime',
        'stored_session_id': 'stored-audit207',
        'running': false,
      });
    }
  }

  void finishStop(Map<String, dynamic> result, {int index = 0}) {
    if (!stopResults[index].isCompleted) stopResults[index].complete(result);
  }

  void failStop(Object error, {int index = 0}) {
    if (!stopResults[index].isCompleted) {
      stopResults[index].completeError(error);
    }
  }

  void close() {
    finishCreate();
    for (final result in submitResults) {
      if (!result.isCompleted) result.complete({'status': 'accepted'});
    }
    for (final result in stopResults) {
      if (!result.isCompleted) result.complete({'status': 'interrupted'});
    }
  }
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final Directory root;
  @override
  Future<String?> getTemporaryPath() async => root.path;
  @override
  Future<String?> getApplicationSupportPath() async => root.path;
}

class _Picker extends FilePickerPlatform {
  _Picker(this.files);
  final List<PlatformFile> files;
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool cancelUploadOnWindowBlur = true,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async => FilePickerResult(files);
}

class _HeldRest extends http.BaseClient {
  final prompts = <String>[];
  final streams = <StreamController<List<int>>>[];
  int historyReads = 0;
  int cancels = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.headers['Authorization'], 'Bearer synthetic');
    if (request.method == 'POST') {
      final body = jsonDecode(await request.finalize().bytesToString()) as Map;
      prompts.add(
        ((body['messages'] as List).last as Map)['content'] as String,
      );
      late final StreamController<List<int>> stream;
      stream = StreamController<List<int>>(
        onCancel: () {
          cancels++;
          if (!stream.isClosed) stream.close();
        },
      );
      streams.add(stream);
      return http.StreamedResponse(
        stream.stream,
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    historyReads++;
    return http.StreamedResponse(
      Stream.value(utf8.encode('{"data":[]}')),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  Future<void> closeFixture() async {
    for (final stream in streams) {
      if (!stream.isClosed) await stream.close();
    }
  }
}
