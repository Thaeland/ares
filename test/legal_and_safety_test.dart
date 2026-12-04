import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/ng_migration_b_chat.dart';
import 'package:hermes_android/core/services/legal_links.dart';

const _launcher = MethodChannel('plugins.flutter.io/url_launcher');

void main() {
  test('public legal and AI report links use HTTPS GitHub destinations', () {
    expect(aresPrivacyPolicyUri.scheme, 'https');
    expect(aresPrivacyPolicyUri.host, 'github.com');
    expect(aresPrivacyPolicyUri.path, endsWith('/PRIVACY.md'));
    expect(aresAiOutputReportUri.scheme, 'https');
    expect(aresAiOutputReportUri.host, 'github.com');
    expect(aresAiOutputReportUri.path, endsWith('/issues/new'));
    expect(
      aresAiOutputReportUri.queryParameters['body'],
      isNot(contains('chat content')),
    );
  });

  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final isUser in [false, true]) {
    testWidgets('NextGen message report action is assistant-only: $isUser', (
      tester,
    ) async {
      final launches = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_launcher, (call) async {
            launches.add(call);
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(_launcher, null);
      });
      final fixture = await NgMigrationBChat.create(
        history: [
          {
            'role': isUser ? 'user' : 'assistant',
            'content': 'Private chat content',
            'completed': true,
          },
        ],
      );
      await fixture.pump(tester);
      if (isUser) {
        expect(find.byTooltip('Report AI output'), findsNothing);
        expect(launches, isEmpty);
        await tester.pumpWidget(const SizedBox());
        return;
      }
      await tester.tap(find.byTooltip('Report AI output'));
      await tester.pumpAndSettle();
      expect(launches, hasLength(1));
      final args = Map<Object?, Object?>.from(launches.single.arguments as Map);
      expect(args['url'], aresAiOutputReportUri.toString());
      expect(args['url'], isNot(contains('Private chat content')));
      await tester.pumpWidget(const SizedBox());
    });
  }
}
