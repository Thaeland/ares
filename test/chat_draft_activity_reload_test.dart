import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/composer_draft_store.dart';
import 'package:hermes_android/core/services/operational_activity_store.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'support/fifo_shared_preferences.dart';
import 'support/ng_migration_d4_draft_chat.dart';

const _sessionId = 'stored';
const _field = ValueKey('ng-composer-field');

class _EmptyHistory extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    expect(request.method, 'GET');
    expect(request.headers['Authorization'], 'Bearer fixture-key');
    return http.StreamedResponse(
      Stream.value(utf8.encode('{"data":[]}')),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

String _draftKey() => draftPreferenceKey(
  _sessionId,
  connection: ngMigrationD4RestConnection().id,
);

Future<NgMigrationD4DraftChat> _open(WidgetTester tester) async {
  final fixture = await NgMigrationD4DraftChat.create(
    client: _EmptyHistory(),
    sessionId: _sessionId,
  );
  await fixture.mount(tester);
  return fixture;
}

void main() {
  for (final racing in [false, true]) {
    for (final latest in ['newest route draft', '']) {
      testWidgets('NextGen retains draft through FIFO Activity reload: '
          'racing=$racing latest="$latest"', (tester) async {
        SharedPreferences.setMockInitialValues({'verbose_mode': false});
        final fixtures = <NgMigrationD4DraftChat>[];
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          for (final fixture in fixtures) {
            fixture.dispose();
          }
        });
        var chat = await _open(tester);
        fixtures.add(chat);
        await tester.enterText(find.byKey(_field), 'obsolete instruction');
        await tester.pump(const Duration(milliseconds: 350));
        await chat.unmount(tester);
        chat.dispose();

        chat = await _open(tester);
        fixtures.add(chat);
        expect(
          tester.widget<TextField>(find.byKey(_field)).controller!.text,
          'obsolete instruction',
        );

        final original = SharedPreferencesStorePlatform.instance;
        final platform = FifoPreferences(await original.getAll())
          ..watchedKey = _draftKey();
        SharedPreferencesStorePlatform.instance = platform;
        addTearDown(() async {
          if (!platform.releaseRead.isCompleted) {
            platform.releaseRead.complete();
          }
          await platform.tail;
          SharedPreferencesStorePlatform.instance = original;
        });

        Future<List<OperationalActivityRecord>>? reading;
        if (racing) {
          platform.holdRead = true;
          reading = OperationalActivityStore().load('another-chat');
          await tester.pump();
          expect(platform.readEntered.isCompleted, isTrue);
        }

        await tester.enterText(find.byKey(_field), latest);
        await chat.unmount(tester);
        if (racing) {
          platform.releaseRead.complete();
          await reading;
        }
        await pumpNgMigrationD4(tester, frames: 20);
        expect(platform.writeQueued.isCompleted, isTrue);
        expect(
          (await platform.disk())[_draftKey()],
          latest.isEmpty ? null : latest,
          reason:
              'The disposed production NgChatView physically saved the edit.',
        );
        chat.dispose();

        final reopened = await _open(tester);
        fixtures.add(reopened);
        final visible = tester
            .widget<TextField>(find.byKey(_field))
            .controller!
            .text;
        await reopened.unmount(tester);
        reopened.dispose();
        final canonical = await ComposerDraftStore.read(
          connectionId: ngMigrationD4RestConnection().id,
          sessionId: _sessionId,
        );

        final observed = {
          'visibleReopenedComposer': visible,
          'physicalCanonical': canonical,
        };
        platform.expectDrainedFifo();
        // Machine-readable evidence for the serialized platform boundary.
        debugPrint(
          jsonEncode({
            'racing': racing,
            'latest': latest,
            'observed': observed,
            'fifoTrace': platform.trace,
          }),
        );
        expect(observed, {
          'visibleReopenedComposer': latest,
          'physicalCanonical': latest.isEmpty ? null : latest,
        });
      });
    }
  }
}
