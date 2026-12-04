import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/hermes_deeplink.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d5_binding.dart';
import 'support/ng_migration_d5_root.dart';
import 'support/ng_migration_d5_pump.dart';
import 'support/pump_chat_updates.dart' show mockChatImageRecovery;

NgChatController _chat(WidgetTester tester) =>
    tester.widget<NgChatView>(find.byType(NgChatView)).chat;
Finder _card(String text) => find.byWidgetPredicate(
  (widget) =>
      widget.runtimeType.toString() == '_AssistantBlock' &&
      (widget as dynamic).item.reasoning == text,
);
bool _expanded(String text) => find
    .descendant(of: _card(text), matching: find.text(text))
    .evaluate()
    .isNotEmpty;
Future<void> _toggle(WidgetTester tester, String text) async {
  final header = find
      .descendant(
        of: _card(text),
        matching: find.textContaining(RegExp('Thought|Thinking')),
      )
      .first;
  await tester.tap(header);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 80 && !ready(); i++) {
    await pumpNgD5(tester);
  }
  expect(
    ready(),
    isTrue,
    reason: 'the actual NextGen wire barrier must complete',
  );
}

void main() {
  setUp(() {
    // NextGen expands by default in Verbose. Start closed, then pin both
    // explicit outcomes; live Verbose consumption has separate settings tests.
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    mockChatImageRecovery();
    HermesDeepLinkService.shared.resetForTesting();
  });
  tearDown(() => HermesDeepLinkService.shared.resetForTesting());
  for (final width in [400.0, 1000.0]) {
    for (final keepOpen in [false, true]) {
      testWidgets('actual NextGen reasoning pin survives import, owner binding '
          'and lazy eviction width=$width open=$keepOpen', (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 1400));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final previous = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previous);
        final wire = (await tester.runAsync(_Wire.start))!;
        final gateway = NextGenGateway(wire.connection);
        addTearDown(() async {
          if (wire.createEntered.isCompleted) wire.releaseCreate();
          await tester.pumpWidget(const SizedBox.shrink());
          if (!gateway.isDisposed) gateway.dispose();
          await tester.runAsync(wire.close);
          await tester.pump(const Duration(seconds: 21));
        });
        await tester.runAsync(() async {
          gateway.start();
          await gateway.connected();
        });
        await mountNgD5Root(tester, gateway);
        final source = _chat(tester);
        await tester.enterText(
          find.byKey(const Key('ng-composer-field')),
          'Current prompt',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await _until(tester, () => wire.createEntered.isCompleted);
        wire.rows.add({
          'id': 37,
          'role': 'assistant',
          'content': 'Old context',
        });
        HermesDeepLinkService.shared.handleRawLink('hermes://session/stored');
        await _until(tester, () => _chat(tester).storedId == 'stored');
        final donor = _chat(tester);
        final mounted = tester.state(find.byType(NgChatView));
        await tester.enterText(
          find.byKey(const Key('ng-composer-field')),
          'Donor prompt',
        );
        await tester.pump();
        await tester.tap(find.byTooltip('Send'));
        await _until(tester, () => wire.prompts.length == 1);
        wire.event('message.start', {}, turnId: 'wire-1');
        wire.event('reasoning.delta', {
          'text': 'Donor reasoning',
        }, turnId: 'wire-1');
        wire.finishReceived('Donor answer');
        await _until(
          tester,
          () =>
              !donor.running && _card('Donor reasoning').evaluate().isNotEmpty,
        );
        final before = donor.items
            .whereType<NgAssistantItem>()
            .singleWhere((i) => i.reasoning == 'Donor reasoning')
            .key;
        expect(_expanded('Donor reasoning'), isFalse);
        await _toggle(tester, 'Donor reasoning');
        if (!keepOpen) await _toggle(tester, 'Donor reasoning');
        expect(_expanded('Donor reasoning'), keepOpen);
        // Import an older canonical snapshot through real HTTP on this mounted
        // route: received reasoning must not vanish or borrow another pin.
        final reads = wire.reads;
        resumeNgD5Root(tester);
        await _until(tester, () => wire.reads > reads);
        expect(_card('Donor reasoning'), findsOneWidget);
        expect(_expanded('Donor reasoning'), keepOpen);
        wire.releaseCreate();
        await _until(tester, () => wire.prompts.length == 2);
        wire.event('message.start', {}, turnId: 'wire-2');
        wire.event('reasoning.delta', {
          'text': 'Current reasoning',
        }, turnId: 'wire-2');
        await _until(
          tester,
          () => _card('Current reasoning').evaluate().isNotEmpty,
        );
        expect(tester.state(find.byType(NgChatView)), same(mounted));
        expect(
          donor.items
              .whereType<NgAssistantItem>()
              .singleWhere((i) => i.reasoning == 'Donor reasoning')
              .key,
          before,
        );
        expect(_expanded('Donor reasoning'), keepOpen);
        expect(_expanded('Current reasoning'), isFalse);
        await _toggle(tester, 'Current reasoning');
        expect(_expanded('Current reasoning'), isTrue);
        final list = find.byKey(const Key('ng-transcript'));
        final scroll = tester.widget<ListView>(list).controller!;
        wire.event('message.delta', {
          'text': List.generate(240, (i) => 'Line $i').join('\n\n'),
        }, turnId: 'wire-2');
        await _until(
          tester,
          () => source.items.whereType<NgAssistantItem>().any(
            (i) => i.text.contains('Line 239'),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        final ids = donor.items.map((i) => i.key).toList();
        scroll.jumpTo(scroll.position.maxScrollExtent);
        await tester.pump();
        expect(_card('Donor reasoning'), findsNothing);
        expect(
          _card('Current reasoning'),
          findsNothing,
          reason:
              'the real sliver must evict the reasoning widget, not merely clip it',
        );
        scroll.jumpTo(0);
        await tester.pump();
        expect(_expanded('Donor reasoning'), keepOpen);
        expect(_expanded('Current reasoning'), isTrue);
        expect(tester.state(find.byType(NgChatView)), same(mounted));
        expect(donor.items.map((i) => i.key), ids);
        expect(wire.prompts.map((p) => p['text']), [
          'Donor prompt',
          'Current prompt',
        ]);
      });
    }
  }
}

class _Wire extends NgD5BindingServer {
  _Wire(super.server);
  int reads = 0;
  static Future<_Wire> start() async {
    final wire = _Wire(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    wire.server.listen(wire.handle);
    return wire;
  }

  @override
  Future<void> handle(HttpRequest request) async {
    await super.handle(request);
    if (request.uri.path.endsWith('/messages')) reads++;
  }

  void finishReceived(String text) {
    running = false;
    event('message.delta', {'text': text}, turnId: 'wire-1');
    event('message.complete', {'text': text}, turnId: 'wire-1');
    event('turn.error', {'message': 'fixture failure'}, turnId: 'wire-1');
  }
}
