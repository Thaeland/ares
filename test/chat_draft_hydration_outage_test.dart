import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/chat_presentation_state.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'support/draft_read_outage_preferences.dart';
import 'support/fifo_shared_preferences.dart' show draftPreferenceKey;
import 'support/fake_voice_composer_adapter.dart';
import 'support/ng_migration_d5_chat.dart';
import 'support/ng_migration_d5_pump.dart';
import 'support/ng_migration_d5_rpc.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

String _key(String id) => draftPreferenceKey(id, connection: 'ng-d5-hydration');
String _marker(String id) => _key(
  id,
).replaceFirst('flutter.composer_draft.', 'flutter.composer_draft_written.');
String _alias(String id) => _key(
  id,
).replaceFirst('flutter.composer_draft.', 'flutter.composer_draft_alias.');

class _Routes {
  _Routes(this.tester);
  final WidgetTester tester;
  NgD5ChatFixture? fixture;
  late DraftReadOutagePreferences platform;
  NgD5RestGateway? restartedGateway;
  String get visible => ngD5Draft(tester);
  ChatPresentationRegistry get registry => fixture!.gateway.draftPresentation;
  Future<void> open([String id = 'local']) async {
    final existing = fixture;
    if (existing == null) {
      fixture = await NgD5ChatFixture.mount(
        tester,
        id: 'ng-d5-hydration',
        sessionId: id,
      );
    } else {
      final chat = NgChatController(existing.gateway, sessionId: id);
      addTearDown(chat.dispose);
      await mountNgD5Widget(
        tester,
        existing.gateway,
        NgChatView(
          chat: chat,
          voiceComposerAdapter: FakeVoiceComposerAdapter(),
        ),
      );
    }
    await pumpNgD5(tester);
  }

  Future<void> edit(String text) async {
    await tester.enterText(find.byKey(ngD5Composer), 'explicit precursor');
    await tester.enterText(find.byKey(ngD5Composer), text);
    expect(visible, text);
  }

  Future<void> closeRoute() async {
    final route = tester.state(find.byType(NgChatView));
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpNgD5(tester);
    expect(route.mounted, isFalse);
  }

  Future<void> seed(String text, [String id = 'local']) async {
    await open(id);
    await edit(text);
    await closeRoute();
  }

  Future<void> installOutagePlatform() async {
    final previous = SharedPreferencesStorePlatform.instance;
    platform = DraftReadOutagePreferences(await previous.getAll());
    SharedPreferencesStorePlatform.instance = platform;
    addTearDown(() async {
      if (!platform.releaseRead.isCompleted) platform.releaseRead.complete();
      await platform.tail;
      SharedPreferencesStorePlatform.instance = previous;
    });
  }

  Future<void> physical(String id, String text) async {
    final disk = await platform.disk();
    expect(disk[_key(id)], text.isEmpty ? null : text);
    expect(disk[_marker(id)], isTrue);
  }

  Future<void> bind(String expected) async {
    registry.bind('local', 'stored');
    await pumpNgD5(tester);
    expect(
      identical(registry.chatFor('local'), registry.chatFor('stored')),
      isTrue,
    );
    expect(visible, expected);
    await physical('stored', expected);
    expect((await platform.disk())[_alias('local')], 'stored');
  }

  Future<void> restart(String expected) async {
    final disk = await platform.disk();
    if (find.byType(NgChatView).evaluate().isNotEmpty) await closeRoute();
    fixture!.gateway.draftPresentation.close();
    platform.expectDrainedFifo();
    SharedPreferences.setMockInitialValues({
      for (final e in disk.entries) e.key.replaceFirst('flutter.', ''): e.value,
    });
    fixture = null;
    await open('stored');
    expect(visible, expected);
    expect(
      (fixture!.gateway as NgD5RpcGateway).calls.where(
        (c) => c.$1 == 'prompt.submit',
      ),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  }

  Future<void> recover(String expected) async {
    await open();
    expect(visible, expected);
    await bind(expected);
    await closeRoute();
    await physical('stored', expected);
    await restart(expected);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    mockChatImageRecovery();
  });
  for (final fail in [false, true]) {
    for (final saved in ['last successfully saved draft', '']) {
      testWidgets(
        'retained untouched close preserves physical intent through hydration outage fail=$fail saved="$saved"',
        (tester) async {
          final r = _Routes(tester);
          await r.seed(saved);
          await r.installOutagePlatform();
          await r.physical('local', saved);
          r.platform.failNextRead = fail;
          await r.open();
          expect(r.visible, fail ? '' : saved);
          expect(r.platform.failures, fail ? 1 : 0);
          for (final s in [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(s);
          }
          await pumpNgD5(tester);
          await r.physical('local', saved);
          for (final s in [
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(s);
          }
          await pumpNgD5(tester);
          await r.closeRoute();
          await r.physical('local', saved);
          if (fail) expect(r.platform.draftMutations, isEmpty);
          await r.recover(saved);
        },
      );
    }
  }
  for (final latest in ['new explicit text after failed hydration', '']) {
    testWidgets(
      'explicit text/clear after failed hydration remains authoritative "$latest"',
      (tester) async {
        final r = _Routes(tester);
        await r.seed('previous saved draft');
        await r.installOutagePlatform();
        r.platform.failNextRead = true;
        await r.open();
        expect(r.visible, '');
        expect(r.platform.failures, 1);
        await r.physical('local', 'previous saved draft');
        await r.edit(latest);
        await r.closeRoute();
        await r.physical('local', latest);
        await r.recover(latest);
      },
    );
    testWidgets(
      'held failed hydration cannot borrow revoked root or replacement lease "$latest"',
      (tester) async {
        final r = _Routes(tester);
        await r.seed('prior saved draft');
        final revoked = r.registry;
        await r.installOutagePlatform();
        r.platform
          ..holdNextRead = true
          ..failNextRead = true;
        await r.open();
        expect(r.platform.readEntered.isCompleted, isTrue);
        expect(r.visible, '');
        revoked.close();
        expect(revoked.isClosed, isTrue);
        await r.closeRoute();
        r.fixture = null;
        await r.open();
        await r.edit(latest);
        expect(identical(revoked, r.registry), isFalse);
        await r.closeRoute();
        r.platform.releaseRead.complete();
        await pumpNgD5(tester);
        expect(r.platform.failures, 1);
        await r.physical('local', latest);
        await r.recover(latest);
      },
    );
  }
  for (final localNewer in [false, true]) {
    for (final latest in ['newest alias intent despite read outage', '']) {
      testWidgets(
        'alias convergence retains explicit chronology localNewer=$localNewer latest="$latest"',
        (tester) async {
          final r = _Routes(tester);
          if (localNewer) {
            await r.seed('older canonical draft', 'stored');
            await r.seed(latest);
          } else {
            await r.seed('older local draft');
            await r.seed(latest, 'stored');
          }
          await r.installOutagePlatform();
          r.platform.failNextRead = true;
          await r.open(localNewer ? 'local' : 'stored');
          expect(r.visible, '');
          expect(r.platform.failures, 1);
          await r.bind(latest);
          await r.closeRoute();
          await r.physical('stored', latest);
          await r.restart(latest);
        },
      );
    }
  }
  for (final fail in [false, true]) {
    testWidgets(
      'NextGen physical alias baseline outage retains source and recovers fail=$fail',
      (tester) async {
        final r = _Routes(tester);
        await r.seed('saved before alias');
        await r.open();
        await r.installOutagePlatform();
        r.platform.failNextRead = fail;
        r.registry.bind('local', 'stored');
        await pumpNgD5(tester);
        expect(r.platform.failures, fail ? 1 : 0);
        await r.physical('local', 'saved before alias');
        await r.closeRoute();
        await r.open('stored');
        expect(r.visible, 'saved before alias');
        await r.physical('stored', 'saved before alias');
        await r.restart('saved before alias');
      },
    );
  }
  for (final saved in ['saved across hydration and alias outages', '']) {
    testWidgets(
      'unavailable hydration and alias baseline cannot manufacture source clear "$saved"',
      (tester) async {
        final r = _Routes(tester);
        await r.seed(saved);
        await r.installOutagePlatform();
        r.platform.failNextRead = true;
        await r.open();
        expect(r.visible, '');
        expect(r.platform.failures, 1);
        // NextGen has one registry owner, not a redundant Classic normal-owner bind.
        r.platform.failingReads.add(2);
        r.registry.bind('local', 'stored');
        await pumpNgD5(tester);
        expect(r.platform.failures, 2);
        await r.physical('local', saved);
        final disk = await r.platform.disk();
        expect(disk[_alias('local')], isNull);
        expect(disk[_key('stored')], isNull);
        expect(disk[_marker('stored')], isNull);
        await r.closeRoute();
        await r.physical('local', saved);
        await r.open('local');
        expect(r.visible, saved);
        await r.bind(saved);
        await r.restart(saved);
      },
    );
  }
  for (final asynchronous in [false, true]) {
    testWidgets(
      'legacy reader failure is contained without empty authority async=$asynchronous',
      (tester) async {
        final r = _Routes(tester);
        await r.seed('saved before legacy reader failure');
        await r.installOutagePlatform();
        // The reader injection is a surviving shared writer API, not a fake view hook.
        final writer = r.registry.chatFor('local').openWriter();
        final text = await writer.read(
          reader: ({required connectionId, required sessionId}) {
            final error = StateError('Fixture private legacy reader detail');
            if (asynchronous) return Future<String?>.error(error);
            throw error;
          },
          requireProvenance: true,
        );
        expect(text, isNull);
        await writer.close();
        await pumpNgD5(tester);
        expect(r.platform.draftMutations, isEmpty);
        await r.physical('local', 'saved before legacy reader failure');
        await r.recover('saved before legacy reader failure');
      },
    );
  }
}
