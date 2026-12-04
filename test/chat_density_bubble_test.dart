import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/chat_density_preference.dart';
import 'package:hermes_android/nextgen/data/chat_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/ng_migration_b_chat.dart';

Finder userBubble(NgMigrationBChat fixture) => find.byKey(
  ValueKey(
    'ng-user-bubble-${fixture.chat.items.whereType<NgUserItem>().first.key}',
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    chatDensitySelection.value = ChatDensity.comfortable;
  });
  tearDown(() => chatDensitySelection.value = ChatDensity.comfortable);

  testWidgets('comfortable user and assistant content retain their roles', (
    tester,
  ) async {
    final fixture = await NgMigrationBChat.create(
      history: [
        {'role': 'user', 'content': 'A question'},
        {'role': 'assistant', 'content': 'A short reply.'},
      ],
    );
    await fixture.pump(tester);
    expect(userBubble(fixture), findsOneWidget);
    expect(find.text('A question'), findsOneWidget);
    expect(find.text('A short reply.'), findsOneWidget);
    expect(
      fixture.chat.items.whereType<NgUserItem>().single.text,
      'A question',
    );
    expect(
      fixture.chat.items.whereType<NgAssistantItem>().single.text,
      'A short reply.',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'compact updates the same mounted transcript without losing content',
    (tester) async {
      final fixture = await NgMigrationBChat.create(
        history: [
          {'role': 'user', 'content': 'A question'},
          {'role': 'assistant', 'content': 'A short reply.'},
        ],
      );
      await fixture.pump(tester);
      final user = fixture.chat.items.whereType<NgUserItem>().single;
      chatDensitySelection.value = ChatDensity.compact;
      await tester.pump();
      expect(fixture.chat.items.whereType<NgUserItem>().single, same(user));
      expect(find.text('A question'), findsOneWidget);
      expect(find.text('A short reply.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('compact uses smaller real user bubble insets', (tester) async {
    final fixture = await NgMigrationBChat.create(
      history: [
        {'role': 'user', 'content': 'A short question.'},
      ],
    );
    await fixture.pump(tester);
    final comfortable =
        tester.widget<Container>(userBubble(fixture)).padding! as EdgeInsets;
    chatDensitySelection.value = ChatDensity.compact;
    await tester.pump();
    final compact =
        tester.widget<Container>(userBubble(fixture)).padding! as EdgeInsets;
    expect(compact.horizontal, lessThan(comfortable.horizontal));
    expect(compact.vertical, lessThan(comfortable.vertical));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compact gives the same long prompt more available width', (
    tester,
  ) async {
    final fixture = await NgMigrationBChat.create(
      history: [
        {
          'role': 'user',
          'content':
              'One long unbroken sentence that never wraps inside the test surface '
                  'because it is measured on a single line of prose. ' *
              3,
        },
      ],
    );
    await fixture.pump(tester);
    final comfortable = tester.getSize(userBubble(fixture)).width;
    chatDensitySelection.value = ChatDensity.compact;
    await tester.pump();
    expect(tester.getSize(userBubble(fixture)).width, greaterThan(comfortable));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compact fits the same conversation in less vertical space', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = await NgMigrationBChat.create(
      history: [
        for (var i = 0; i < 6; i++)
          {
            'role': i.isEven ? 'user' : 'assistant',
            'content': 'Message number $i.',
          },
      ],
    );
    await fixture.pump(tester);
    double extent() {
      final first = tester.getRect(find.text('Message number 0.'));
      final last = tester.getRect(find.text('Message number 5.'));
      return last.bottom - first.top;
    }

    final comfortable = extent();
    chatDensitySelection.value = ChatDensity.compact;
    await tester.pump();
    expect(extent(), lessThan(comfortable));
    await tester.pumpWidget(const SizedBox());
  });
}
