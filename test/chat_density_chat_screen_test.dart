import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/chat_density_preference.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:hermes_android/nextgen/data/nextgen_gateway.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_d2_chat.dart';

Future<NgChatController> _pumpChat(WidgetTester tester) async {
  final requests = <http.Request>[];
  final gateway = NextGenGateway(
    SavedConnection(
      id: 'density-fixture',
      label: 'Density fixture',
      host: 'density-fixture.invalid',
      port: 8642,
      apiKey: 'fixture-key',
    ),
    restHttpClient: MockClient((request) async {
      requests.add(request);
      expect(request.method, 'GET');
      expect(request.headers['authorization'], 'Bearer fixture-key');
      return http.Response(
        jsonEncode({
          'data': request.url.path.endsWith('/messages')
              ? [
                  {'role': 'user', 'content': 'Hello there'},
                  {
                    'role': 'assistant',
                    'content': 'Hello back',
                    'completed': true,
                  },
                ]
              : [],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
  final chat = NgChatController(gateway, sessionId: 'density-session');
  addTearDown(() {
    chat.dispose();
    gateway.dispose();
  });
  addTearDown(() async => tester.pumpWidget(const SizedBox()));
  await chat.open();
  await ngMigrationD2Mount(tester, chat);
  expect(
    requests.map((r) => r.url.path),
    contains('/api/sessions/density-session/messages'),
  );
  expect(find.text('Hello there'), findsOneWidget);
  expect(find.text('Hello back'), findsOneWidget);
  return chat;
}

EdgeInsets _insets(WidgetTester tester, NgChatController chat) =>
    tester
            .widget<Container>(
              find.byKey(
                ValueKey(
                  'ng-user-bubble-${chat.items.whereType<NgUserItem>().single.key}',
                ),
              ),
            )
            .padding!
        as EdgeInsets;

void main() {
  setUp(() => chatDensitySelection.value = ChatDensity.comfortable);
  tearDown(() => chatDensitySelection.value = ChatDensity.comfortable);

  testWidgets('stored compact density controls the actual REST transcript', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'verbose_mode': false,
      ChatDensity.preferenceKey: 'compact',
    });
    final chat = await _pumpChat(tester);
    final compact = _insets(tester, chat);
    await ChatDensityStore(
      await SharedPreferences.getInstance(),
    ).save(ChatDensity.comfortable);
    await tester.pump();
    expect(compact.horizontal, lessThan(_insets(tester, chat).horizontal));
    expect(compact.vertical, lessThan(_insets(tester, chat).vertical));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('absent density preference defaults to comfortable geometry', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    final chat = await _pumpChat(tester);
    expect(chatDensitySelection.value, ChatDensity.comfortable);
    final comfortable = _insets(tester, chat);
    await ChatDensityStore(
      await SharedPreferences.getInstance(),
    ).save(ChatDensity.compact);
    await tester.pump();
    expect(_insets(tester, chat).vertical, lessThan(comfortable.vertical));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('stored default wins over a stale density broadcast', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    chatDensitySelection.value = ChatDensity.compact;
    final chat = await _pumpChat(tester);
    final initial = _insets(tester, chat);
    expect(chatDensitySelection.value, ChatDensity.comfortable);
    await ChatDensityStore(
      await SharedPreferences.getInstance(),
    ).save(ChatDensity.compact);
    await tester.pump();
    expect(_insets(tester, chat).vertical, lessThan(initial.vertical));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('saving density reflows the same open chat in both directions', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'verbose_mode': false});
    final chat = await _pumpChat(tester);
    final originalItems = List<NgItem>.of(chat.items);
    final comfortable = _insets(tester, chat);
    final store = ChatDensityStore(await SharedPreferences.getInstance());
    await store.save(ChatDensity.compact);
    await tester.pump();
    expect(_insets(tester, chat).vertical, lessThan(comfortable.vertical));
    expect(chat.items, orderedEquals(originalItems));
    await store.save(ChatDensity.comfortable);
    await tester.pump();
    expect(_insets(tester, chat), comfortable);
    expect(chat.items, orderedEquals(originalItems));
    expect(find.text('Hello there'), findsOneWidget);
    expect(find.text('Hello back'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final density in ChatDensity.values) {
    testWidgets('${density.name} announces each message speaker exactly once', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'verbose_mode': false,
        ChatDensity.preferenceKey: density.storageValue,
      });
      final semantics = tester.ensureSemantics();
      addTearDown(semantics.dispose);
      await _pumpChat(tester);
      // Colour/alignment replaces Classic's visible sender header, but it
      // cannot replace the speaker identity for someone using a screen reader.
      expect(
        find.bySemanticsLabel(RegExp(r'\bYou\b.*Hello there', dotAll: true)),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp(r'\bHermes\b.*Hello back', dotAll: true)),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
}
