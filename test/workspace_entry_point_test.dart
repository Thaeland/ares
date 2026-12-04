// The shipped More entry must keep the immutable NextGen runtime owner.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/nextgen/ui/more_page.dart';
import 'package:hermes_android/nextgen/ui/parallel_workspace_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_d3_app.dart';
import 'support/parallel_workspace_fixture.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'workspace entry preserves profile, history and application gateway owner',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 940);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final fixture = ParallelFixture(profile: 'work', dashboard: true);
      final gateway = ParallelFixtureGateway(fixture);
      addTearDown(gateway.dispose);
      await tester.pumpWidget(
        ngD3App(
          preferences: await SharedPreferences.getInstance(),
          gateway: gateway,
          child: NgMorePage(onOpenSession: (_) {}),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Parallel workspace'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<NgParallelWorkspacePage>(
              find.byType(NgParallelWorkspacePage),
            )
            .gateway,
        same(gateway),
      );
      await tester.tap(find.byTooltip('Add chat'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chat alpha').last);
      await tester.pumpAndSettle();
      final chat = tester.widget<NgChatView>(find.byType(NgChatView)).chat;
      expect(chat.gateway, same(gateway));
      expect(chat.storedId, 'alpha');
      expect(chat.gateway.profile, 'work');
      expect(gateway.resumes, contains('alpha'));
      expect(
        find.text('History work alpha', findRichText: true),
        findsOneWidget,
      );
      final historyReads = fixture.requests.where(
        (uri) => uri.path.endsWith('/alpha/messages'),
      );
      expect(historyReads, isNotEmpty);
      expect(
        historyReads.every((uri) => uri.queryParameters['profile'] == 'work'),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
