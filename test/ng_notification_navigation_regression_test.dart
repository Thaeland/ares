import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/ui/chat_view.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/mobile_push_service.dart';
import 'package:hermes_android/core/services/notification_approval_authority.dart';
import 'package:hermes_android/core/services/ws_client.dart';
import 'package:hermes_android/core/services/turn_notification_service.dart';
import 'package:hermes_android/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'independent_push_quality_edit_race_test.dart' as race;

class _Push extends MobilePushService {
  _Push() : super(supported: false);
  final queue = <MobilePushRoute>[];
  bool current = true;
  Completer<bool>? heldCheck;
  final checkEntered = Completer<void>();
  @override
  Future<void> initialize(ConnectionManager manager) async => notifyListeners();
  @override
  bool get hasPendingTap => queue.isNotEmpty;
  void tap(SavedConnection c, String id) {
    queue.add(MobilePushRoute(c, id, 'event-$id', const {}));
    notifyListeners();
  }

  @override
  Future<MobilePushRoute?> takePendingNotificationRoute() async =>
      queue.isEmpty ? null : queue.removeAt(0);
  @override
  Future<bool> isRouteCurrent(MobilePushRoute route) async {
    final held = heldCheck;
    if (held != null) {
      heldCheck = null;
      checkEntered.complete();
      return held.future;
    }
    return current;
  }
}

// Only dart:io transport is replaced: root constructs the production ApiClient,
// IOClient, authenticated requests and session pagination, not the lookup seam.
class _Wire extends HttpOverrides {
  _Wire({this.canonicalRoot = false});
  final bool canonicalRoot;
  final contexts = <SecurityContext?>[];
  // Root lookup pages use 50 rows; the real NextGen sidebar uses 60.
  // Keep those independent, without mistaking sidebar I/O for route proof.
  final requests = <(Uri, Map<String, String>)>[];
  final allRequests = <(Uri, Map<String, String>)>[];
  final firstPage = Completer<HttpClientResponse>();
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    contexts.add(context);
    return _Client(this);
  }

  Future<HttpClientResponse> respond(Uri uri, _Headers headers) async {
    allRequests.add((uri, Map.of(headers.values)));
    final routePage =
        uri.path == '/api/sessions' && uri.queryParameters['limit'] == '50';
    if (!routePage) {
      return _Response({'data': <Object>[], 'has_more': false});
    }
    requests.add((uri, Map.of(headers.values)));
    if (uri.queryParameters['offset'] == '0') {
      return firstPage.future;
    }
    return _Response({
      'data': [
        {
          'id': canonicalRoot ? 'current-tip' : 'exact',
          if (canonicalRoot) '_lineage_root_id': 'exact',
          'title': 'Target',
          'source': 'mobile',
        },
      ],
      'has_more': false,
    });
  }

  void releaseFirst() => firstPage.complete(
    _Response({
      'data': [
        {
          'id': 'not-the-target',
          '_lineage_root_id': 'other-root',
          'title': 'Other',
          'source': 'mobile',
        },
      ],
      'has_more': true,
    }),
  );
}

class _Client implements HttpClient {
  _Client(this.wire);
  final _Wire wire;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _Request(wire, url);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Headers implements HttpHeaders {
  final values = <String, String>{};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      values[name.toLowerCase()] = value.toString();
  @override
  void forEach(void Function(String, List<String>) action) =>
      values.forEach((name, value) => action(name, [value]));
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Request implements HttpClientRequest {
  _Request(this.wire, this.uri);
  final _Wire wire;
  @override
  final Uri uri;
  @override
  final _Headers headers = _Headers();
  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();
  @override
  Future<HttpClientResponse> close() => wire.respond(uri, headers);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(Map<String, Object> data) : bytes = utf8.encode(jsonEncode(data));
  final List<int> bytes;
  @override
  int get statusCode => 200;
  @override
  int get contentLength => bytes.length;
  @override
  bool get isRedirect => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  bool get persistentConnection => false;
  @override
  String get reasonPhrase => 'OK';
  @override
  HttpHeaders get headers => _Headers();
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(bytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    pendingNotificationApprovals.value = const [];
  });
  for (final boundary in [
    'initial proof same-value edit',
    'initial proof newer tap',
    'initial proof dispose',
    'unknown ordinary',
    'ordinary busy owner',
    'wrong lookup identity',
    'windows late same-value edit',
    'windows canonical root',
  ]) {
    testWidgets(boundary, (tester) async {
      final manager = ConnectionManager(
        await SharedPreferences.getInstance(),
        credentialStore: race.GatedSecrets(),
      );
      await manager.saveConnection(
        'Fixture',
        'fixture.invalid',
        8642,
        'test-credential',
        gatewayProfile: 'selected-profile',
      );
      final c = manager.getConnections().single;
      final push = _Push();
      final initialProof = boundary.startsWith('initial proof');
      final proof = Completer<bool>();
      if (initialProof) {
        push.heldCheck = proof;
        push.tap(c, 'exact');
      }
      final wire = _Wire(canonicalRoot: boundary == 'windows canonical root');
      await HttpOverrides.runZoned(() async {
        try {
          await tester.pumpWidget(
            HermesApp(
              connManager: manager,
              mobilePush: push,
              testNotificationSessionLookup: boundary == 'wrong lookup identity'
                  ? (_, _) async => Session(
                      id: 'unrelated',
                      title: 'Not this chat',
                      model: '',
                      source: 'mobile',
                      messageCount: 0,
                      isActive: false,
                      preview: '',
                      startedAt: 0,
                    )
                  : null,
            ),
          );
          await _pump(tester);
          if (initialProof) {
            expect(push.checkEntered.isCompleted, isTrue);
            expect(wire.requests, isEmpty);
            if (boundary.endsWith('edit')) {
              await manager.updateApiKey(c.id, c.apiKey);
            }
            if (boundary.endsWith('tap')) push.tap(c, 'not-the-target');
            if (boundary.endsWith('dispose')) {
              await tester.pumpWidget(const SizedBox());
            }
            proof.complete(true);
            wire.releaseFirst();
          } else {
            if (boundary.startsWith('windows')) {
              final origin = NotificationApprovalAuthority.origin(c);
              notificationResponseHandler!(
                WindowsToastResponse(
                  WindowsToastTarget(
                    c.id,
                    'exact',
                    origin['approvalAccount']!,
                    origin['approvalMutation']!,
                    profile: c.gatewayProfile,
                    hasProfile: true,
                  ),
                ),
              );
            } else {
              notificationResponseHandler!(
                NotificationResponse(
                  notificationResponseType:
                      NotificationResponseType.selectedNotification,
                  payload: jsonEncode({
                    'connectionId': c.id,
                    'sessionId': boundary == 'ordinary busy owner'
                        ? 'exact'
                        : 'missing',
                  }),
                ),
              );
            }
            await _pump(tester);
            if (boundary.startsWith('windows')) {
              expect(wire.requests, hasLength(1));
            }
            if (boundary == 'windows late same-value edit') {
              await manager.updateApiKey(c.id, c.apiKey);
            }
            wire.releaseFirst();
          }
          await _pump(tester);
          final chats = tester.widgetList<NgChatView>(
            find.byType(NgChatView, skipOffstage: false),
          );
          if (boundary == 'ordinary busy owner') {
            expect(chats, hasLength(1));
            final owner = chats.single.chat;
            expect(owner.storedId, 'exact');
            owner.gateway.debugEmit(
              StreamEvent(
                type: 'message.start',
                sessionId: 'exact',
                data: const {},
              ),
            );
            await _pump(tester);
            expect(owner.running, isTrue);
            final reply = owner.items.last;
            await tester.enterText(
              find.byKey(const Key('ng-composer-field')),
              'Keep this unsent draft',
            );
            final before = wire.requests.length;
            notificationResponseHandler!(
              NotificationResponse(
                notificationResponseType:
                    NotificationResponseType.selectedNotification,
                payload: jsonEncode({
                  'connectionId': c.id,
                  'sessionId': 'exact',
                }),
              ),
            );
            await _pump(tester);
            final current = tester.widget<NgChatView>(find.byType(NgChatView));
            expect(current.chat, same(owner));
            expect(current.chat.running, isTrue);
            expect(current.chat.items.last, same(reply));
            expect(
              tester
                  .widget<TextField>(find.byKey(const Key('ng-composer-field')))
                  .controller!
                  .text,
              'Keep this unsent draft',
            );
            expect(wire.requests, hasLength(before));
          } else if (boundary == 'windows canonical root' ||
              boundary == 'initial proof newer tap') {
            expect(chats.map((v) => v.chat.storedId), [
              boundary == 'windows canonical root'
                  ? 'current-tip'
                  : 'not-the-target',
            ]);
            expect(
              chats.single.chat.gateway.connection.gatewayProfile,
              'selected-profile',
            );
          } else {
            expect(chats, isEmpty);
          }
          if (initialProof && boundary != 'initial proof newer tap') {
            expect(wire.requests, isEmpty);
          }
          if (boundary == 'windows late same-value edit') {
            expect(wire.requests, hasLength(1));
          }
          expect(
            wire.requests.every(
              (r) => r.$2['authorization'] == 'Bearer test-credential',
            ),
            isTrue,
          );
          expect(pendingNotificationApprovals.value, isEmpty);
          expect(tester.takeException(), isNull);
        } finally {
          if (!proof.isCompleted) proof.complete(false);
          if (!wire.firstPage.isCompleted) wire.releaseFirst();
          await tester.pumpWidget(const SizedBox());
          await _pump(tester);
          push.dispose();
        }
      }, createHttpClient: wire.createHttpClient);
    });
  }
}
