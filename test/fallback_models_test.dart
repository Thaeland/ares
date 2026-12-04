import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/nextgen/data/model_settings_controller.dart';
import 'package:hermes_android/nextgen/ui/models_page.dart';
import 'package:hermes_android/nextgen/theme/nextgen_theme.dart';
import 'package:hermes_android/nextgen/nextgen_preferences.dart';
import 'package:hermes_android/core/widgets/fallback_models.dart';
import 'package:http/http.dart' as http;
import 'package:hermes_android/l10n/app_localizations.dart';

import 'support/fallback_model_fixture.dart';
import 'support/fallback_config_contract.dart';
import 'support/l10n_test_utils.dart';

Finder control(String id) => find.byKey(ValueKey(id));
Finder row(int i) => control('fallback-row-$i');
Finder picker(int i, int which) => find
    .descendant(
      of: row(i),
      matching: find.byType(DropdownButtonFormField<String>),
    )
    .at(which);
Future<void> reveal(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  await reveal(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, int i, int which, String value) async {
  await tap(tester, picker(i, which));
  await tester.tap(find.text(value).last);
  await tester.pumpAndSettle();
}

Future<void> mount(WidgetTester tester, FallbackFixture fixture) async {
  await tester.pumpWidget(
    testAppWithL10n(
      Scaffold(
        body: SingleChildScrollView(
          child: FallbackModels(client: fixture.client),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

bool saveEnabled(WidgetTester tester) =>
    tester.widget<FilledButton>(control('fallback-save')).onPressed != null;

Future<NgModelSettingsController> controller(FallbackFixture f) async {
  final c = NgModelSettingsController(f.client);
  addTearDown(c.dispose);
  addTearDown(f.client.close);
  await c.load();
  return c;
}

Widget page(
  FallbackFixture f, {
  String? label,
  double scale = 1,
  EdgeInsets insets = EdgeInsets.zero,
}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(scale), viewInsets: insets),
    child: child!,
  ),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: nextGenTheme(Brightness.light, NextGenLook.instance),
  home: NgModelsPage(
    connection: fallbackConnection.copyWith(
      gatewayProfile: f.profile,
      label: label,
    ),
    client: f.client,
  ),
);
Future<void> frames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump();
  }
}

Future<void> addNg(WidgetTester tester) async {
  final add = find.byKey(const ValueKey('ng-fallback-add'));
  await tester.scrollUntilVisible(
    add,
    120,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.ensureVisible(add);
  await tester.pumpAndSettle();
  await tester.tap(add);
  await tester.pumpAndSettle();
  final choice = find.byKey(const ValueKey('ng-choice-other/other-2'));
  await tester.scrollUntilVisible(
    choice,
    120,
    scrollable: find
        .descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.ensureVisible(choice);
  await tester.tap(choice);
  await tester.pumpAndSettle();
}

Future<void> saveNg(WidgetTester tester) async {
  final save = find.byKey(const ValueKey('ng-fallback-save'));
  await tester.ensureVisible(save);
  await tester.pumpAndSettle();
  await tester.tap(save);
  await frames(tester);
}

void main() {
  testWidgets(
    'initial empty: add is draft-only and complete selections must be saved explicitly',
    (tester) async {
      final fixture = FallbackFixture();
      addTearDown(fixture.client.close);
      await mount(tester, fixture);
      expect(find.text('No entries in this fallback list.'), findsOneWidget);
      expect(fixture.writes, isEmpty);
      await tap(tester, control('fallback-add'));
      expect(saveEnabled(tester), isFalse);
      await choose(tester, 0, 0, 'other');
      expect(saveEnabled(tester), isFalse);
      await choose(tester, 0, 1, 'other-2');
      expect(fixture.writes, isEmpty);
      await tap(tester, control('fallback-save'));
      expect(fixture.writes.single, {
        'config': {
          'fallback_providers': [
            {'provider': 'other', 'model': 'other-2'},
          ],
        },
        'profile': 'research & development',
      });
      expect(fixture.configReads, 2);
      expect(find.text('Fallback list saved and verified.'), findsOneWidget);
      for (final request in fixture.requests.where((r) => r.method == 'GET')) {
        if (request.url.path.endsWith('/openapi.json')) {
          expect(request.url.path, '/proxy/openapi.json');
          expect(request.url.queryParameters, isEmpty);
          continue;
        }
        expect(request.url.path, startsWith('/proxy/api/'));
        expect(
          request.url.queryParameters['profile'],
          'research & development',
        );
        if (request.url.path.endsWith('/config')) {
          expect(request.url.queryParameters['include_defaults'], 'false');
        }
      }
    },
  );

  testWidgets(
    'populated: change model and provider, add, reorder both ways and delete final row',
    (tester) async {
      final fixture = FallbackFixture()
        ..config = {
          'fallback_providers': [
            {'provider': 'openai', 'model': 'old'},
          ],
        };
      addTearDown(fixture.client.close);
      await mount(tester, fixture);
      await choose(tester, 0, 1, 'new');
      await tap(tester, control('fallback-save'));
      expect(
        (fixture.config['fallback_providers'] as List).single['model'],
        'new',
      );
      await choose(tester, 0, 0, 'other');
      expect(saveEnabled(tester), isFalse);
      await choose(tester, 0, 1, 'other-1');
      await tap(tester, control('fallback-add'));
      await choose(tester, 1, 0, 'openai');
      await choose(tester, 1, 1, 'old');
      await tap(tester, control('fallback-up-1'));
      expect(
        find.descendant(of: row(0), matching: find.text('openai')),
        findsWidgets,
      );
      await tap(tester, control('fallback-down-0'));
      await tap(tester, control('fallback-save'));
      expect(fixture.config['fallback_providers'], [
        {'provider': 'other', 'model': 'other-1'},
        {'provider': 'openai', 'model': 'old'},
      ]);
      await tap(tester, control('fallback-delete-0'));
      await tap(tester, control('fallback-save'));
      expect(fixture.config['fallback_providers'], [
        {'provider': 'openai', 'model': 'old'},
      ]);
      await tap(tester, control('fallback-delete-0'));
      await tap(tester, control('fallback-save'));
      expect(fixture.config['fallback_providers'], isEmpty);
      expect(find.text('Fallback list saved and verified.'), findsOneWidget);
      expect(fixture.modelWrites, isEmpty);
    },
  );

  testWidgets(
    'unknown pair, custom/secret metadata and legacy are preserved, never displayed',
    (tester) async {
      final metadata = <String, dynamic>{
        'provider': 'openai',
        'model': 'private-model',
        'base_url': 'https://private.invalid/v1/',
        'api_key': r'${RAW_SECRET}',
        'key_env': 'FALLBACK_SECRET',
        'api_key_env': 'ALIAS_SECRET',
        'future': {
          'raw': [null, true, 3, 'preserve me'],
        },
      };
      final unknown = {
        'provider': 'retired-provider',
        'model': 'retired-model',
      };
      final legacy = {
        'provider': 'legacy',
        'model': 'legacy-model',
        'api_key': 'legacy-secret',
      };
      final fixture = FallbackFixture()
        ..config = {
          'fallback_providers': [
            metadata,
            unknown,
            {'provider': 'openai', 'model': 'unlisted-model'},
          ],
          'fallback_model': legacy,
          'unrelated': {'api_key': 'unrelated-secret'},
        };
      addTearDown(fixture.client.close);
      await mount(tester, fixture);
      expect(
        find.descendant(
          of: row(0),
          matching: find.byType(DropdownButtonFormField<String>),
        ),
        findsNothing,
      );
      expect(find.text('retired-provider / retired-model'), findsOneWidget);
      expect(
        find.descendant(of: row(2), matching: find.text('unlisted-model')),
        findsWidgets,
      );
      for (final secret in [
        'private.invalid',
        r'${RAW_SECRET}',
        'FALLBACK_SECRET',
        'ALIAS_SECRET',
        'legacy-secret',
        'unrelated-secret',
      ]) {
        expect(find.textContaining(secret), findsNothing);
      }
      await tap(tester, control('fallback-up-1'));
      await tap(tester, control('fallback-save'));
      expect(fixture.config['fallback_providers'], [
        unknown,
        metadata,
        {'provider': 'openai', 'model': 'unlisted-model'},
      ]);
      expect(fixture.writes.single['config'], {
        'fallback_providers': fixture.config['fallback_providers'],
      });
      expect(fixture.config['fallback_model'], legacy);
      for (var i = 0; i < 3; i++) {
        await tap(tester, control('fallback-delete-0'));
      }
      await tap(tester, control('fallback-save'));
      expect(fixture.config['fallback_providers'], isEmpty);
      expect(fixture.config['fallback_model'], legacy);
      expect(find.text('Legacy fallbacks (read-only)'), findsOneWidget);
      expect(find.text('legacy / legacy-model'), findsOneWidget);
      expect(
        find.textContaining('even when the list above is empty'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final mode in [
    'rejected',
    'ignored',
    'metadata changed',
    'legacy changed',
  ]) {
    testWidgets(
      '$mode fails verification without losing draft or announcing success',
      (tester) async {
        final fixture = FallbackFixture()
          ..config = {
            'fallback_providers': [
              {'provider': 'openai', 'model': 'old'},
              {
                'provider': 'custom',
                'model': 'secret-model',
                'api_key': r'${KEY}',
              },
            ],
            'fallback_model': {'provider': 'legacy', 'model': 'legacy-model'},
          };
        if (mode == 'rejected') fixture.accepted = false;
        if (mode == 'ignored') fixture.persist = false;
        if (mode == 'metadata changed') {
          fixture.corrupt = (c) =>
              (c['fallback_providers'] as List)[1]['api_key'] = 'redacted';
        }
        if (mode == 'legacy changed') {
          fixture.corrupt = (c) => c['fallback_model'] = [];
        }
        addTearDown(fixture.client.close);
        await mount(tester, fixture);
        await choose(tester, 0, 0, 'other');
        await choose(tester, 0, 1, 'other-2');
        await tap(tester, control('fallback-save'));
        expect(find.text('Fallback list saved and verified.'), findsNothing);
        expect(find.textContaining('Your draft is preserved.'), findsOneWidget);
        expect(
          find.descendant(of: row(0), matching: find.text('other-2')),
          findsWidgets,
        );
        expect(saveEnabled(tester), isTrue);
        expect(fixture.configReads, mode == 'rejected' ? 1 : 2);
        expect(find.textContaining(r'${KEY}'), findsNothing);
      },
    );
  }

  testWidgets(
    'discovery failure and retry keep unknown pairs and draft additions',
    (tester) async {
      final fixture = FallbackFixture()
        ..failDiscovery = true
        ..config = {
          'fallback_providers': [
            {'provider': 'unknown', 'model': 'unlisted'},
          ],
        };
      addTearDown(fixture.client.close);
      await mount(tester, fixture);
      expect(find.text('unknown / unlisted'), findsOneWidget);
      await tap(tester, control('fallback-add'));
      expect(saveEnabled(tester), isFalse);
      fixture.failDiscovery = false;
      await tap(tester, control('fallback-discovery-retry'));
      expect(row(1), findsOneWidget);
      await choose(tester, 1, 0, 'other');
      await choose(tester, 1, 1, 'other-1');
      await tap(tester, control('fallback-save'));
      expect(fixture.config['fallback_providers'], [
        {'provider': 'unknown', 'model': 'unlisted'},
        {'provider': 'other', 'model': 'other-1'},
      ]);
      expect(find.textContaining('never-show-server-secret'), findsNothing);
    },
  );

  testWidgets(
    'held schema leaves main and auxiliary usable, then enables fallback without writes',
    (tester) async {
      final f = FallbackFixture()..heldSchema = Completer<http.Response>();
      addTearDown(f.client.close);
      await tester.pumpWidget(page(f));
      await frames(tester);
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(const ValueKey('ng-models-change-default')),
            )
            .onPressed,
        isNotNull,
      );
      expect(find.byKey(const ValueKey('ng-aux-vision')), findsOneWidget);
      expect(find.byKey(const ValueKey('ng-fallback-add')), findsNothing);
      expect(f.configReads, 0);
      f.heldSchema!.complete(f.response(fallbackConfigSchema()));
      await tester.pumpAndSettle();
      await addNg(tester);
      expect(f.configReads, 1);
      expect(f.writes, isEmpty);
      expect(find.byKey(const ValueKey('ng-fallback-save')), findsOneWidget);
    },
  );
  for (final mode in [
    'malformed primary',
    'malformed legacy',
    'old host',
    'old HTTP-200 ignored query',
    'missing schema',
    'malformed schema',
    'denied schema',
  ]) {
    test(
      '$mode fails closed independently of main and auxiliary, retry recovers',
      () async {
        final fixture = FallbackFixture();
        if (mode == 'malformed primary') {
          fixture.config['fallback_providers'] = [
            {'provider': 'p'},
          ];
        }
        if (mode == 'malformed legacy') {
          fixture.config['fallback_model'] = [false];
        }
        if (mode == 'old host') fixture.configStatus = 404;
        final schemaFailure = {
          'old HTTP-200 ignored query',
          'missing schema',
          'malformed schema',
          'denied schema',
        }.contains(mode);
        if (mode == 'old HTTP-200 ignored query') {
          fixture.schema = fallbackConfigSchema(older: true);
          // The actual old producer returns this expanded value with HTTP 200
          // despite include_defaults=false. The editor must never request it.
          fixture.config =
              fallbackConfigContract()['old_ignored_query']['response']
                  as Map<String, dynamic>;
        }
        if (mode == 'missing schema') fixture.schemaStatus = 404;
        if (mode == 'malformed schema') {
          fixture.schema = 'never-show-schema-secret';
        }
        if (mode == 'denied schema') fixture.schemaStatus = 401;
        final c = await controller(fixture);
        expect(c.canEditFallbacks, isFalse);
        expect(c.fallbackFailed, isTrue);
        expect(c.canChangeMain, isTrue);
        expect(c.canEditAux, isTrue);
        expect(await c.saveFallbacks(), isA<NgModelSaveFailed>());
        expect(fixture.writes, isEmpty);
        if (schemaFailure) expect(fixture.configReads, 0);
        fixture.configStatus = 200;
        fixture.schemaStatus = 200;
        fixture.schema = fallbackConfigSchema();
        fixture.config = {'fallback_providers': []};
        await c.load();
        expect(c.canEditFallbacks, isTrue);
        expect(fixture.writes, isEmpty);
      },
    );
  }

  for (final stage in ['initial', 'write', 'readback']) {
    for (final dispose in [false, true]) {
      for (final failure in [false, true]) {
        testWidgets(
          'NextGen held $stage ${failure ? 'failure' : 'success'} fenced on ${dispose ? 'dispose' : 'profile/client replacement'}',
          (tester) async {
            final old = FallbackFixture();
            final gate = Completer<http.Response>();
            if (stage == 'initial') old.heldInitial = gate;
            if (stage == 'write') old.heldWrite = gate;
            if (stage == 'readback') old.heldReadback = gate;
            final fresh = FallbackFixture(profile: 'different-profile')
              ..config = {
                'fallback_providers': [
                  {'provider': 'other', 'model': 'other-1'},
                ],
              };
            addTearDown(old.client.close);
            addTearDown(fresh.client.close);
            await tester.pumpWidget(page(old));
            await frames(tester);
            if (stage != 'initial') {
              await addNg(tester);
              await saveNg(tester);
            }
            final reads = old.configReads;
            await tester.pumpWidget(dispose ? const SizedBox() : page(fresh));
            await tester.pumpAndSettle();
            if (!dispose) {
              expect(find.text('other-1'), findsWidgets);
              expect(
                find.byKey(const ValueKey('ng-fallback-row-0')),
                findsOneWidget,
              );
            }
            if (failure) {
              gate.completeError(Exception('never-show-stale-secret'));
            } else {
              gate.complete(
                old.response(
                  stage == 'write' ? {'ok': true} : {'fallback_providers': []},
                ),
              );
            }
            await tester.pumpAndSettle();
            expect(old.configReads, reads);
            expect(fresh.writes, isEmpty);
            expect(
              find.text('Fallback list saved and verified.'),
              findsNothing,
            );
            expect(
              find.textContaining('never-show-stale-secret'),
              findsNothing,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }
  for (final stage in ['initial', 'write', 'readback']) {
    testWidgets(
      'NextGen connection replacement fences held $stage with same injected client',
      (tester) async {
        final f = FallbackFixture();
        final gate = Completer<http.Response>();
        addTearDown(f.client.close);
        if (stage == 'initial') f.heldInitial = gate;
        if (stage == 'write') f.heldWrite = gate;
        if (stage == 'readback') f.heldReadback = gate;
        await tester.pumpWidget(page(f));
        await frames(tester);
        if (stage != 'initial') {
          await addNg(tester);
          await saveNg(tester);
        }
        f.heldInitial = null;
        f.heldReadback = null;
        f.config = {
          'fallback_providers': [
            {'provider': 'other', 'model': 'other-1'},
          ],
        };
        await tester.pumpWidget(page(f, label: 'Replacement'));
        await tester.pumpAndSettle();
        expect(find.text('other-1'), findsWidgets);
        final reads = f.configReads;
        gate.complete(
          f.response(
            stage == 'write' ? {'ok': true} : {'fallback_providers': []},
          ),
        );
        await tester.pumpAndSettle();
        expect(f.configReads, reads);
        expect(find.text('other-1'), findsWidgets);
        expect(find.text('Fallback list saved and verified.'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final stage in ['write', 'readback']) {
    testWidgets(
      'late old $stage cannot release replacement NextGen save lock',
      (tester) async {
        final old = FallbackFixture();
        final oldGate = Completer<http.Response>();
        if (stage == 'write') {
          old.heldWrite = oldGate;
        } else {
          old.heldReadback = oldGate;
        }
        final fresh = FallbackFixture(profile: 'new-profile')
          ..heldWrite = Completer<http.Response>();
        addTearDown(old.client.close);
        addTearDown(fresh.client.close);
        await tester.pumpWidget(page(old));
        await tester.pumpAndSettle();
        await addNg(tester);
        await saveNg(tester);
        await tester.pumpWidget(page(fresh));
        await tester.pumpAndSettle();
        await addNg(tester);
        await saveNg(tester);
        oldGate.complete(
          old.response(
            stage == 'write' ? {'ok': true} : {'fallback_providers': []},
          ),
        );
        await frames(tester);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('ng-fallback-save')),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<IconButton>(
                find.byKey(const ValueKey('ng-models-refresh')),
              )
              .onPressed,
          isNull,
        );
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('ng-models-change-default')),
          -150,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          tester
              .widget<OutlinedButton>(
                find.byKey(const ValueKey('ng-models-change-default')),
              )
              .onPressed,
          isNull,
        );
        fresh.heldWrite!.complete(fresh.response({'ok': true}));
        await tester.pumpAndSettle();
        expect(find.text('Fallback list saved and verified.'), findsOneWidget);
        expect(fresh.writes, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );
  }
  test('main status changes preserve atomic NextGen fallback draft', () async {
    final f = FallbackFixture();
    final c = await controller(f);
    expect(c.addFallback('other', 'other-2'), isTrue);
    expect(await c.setMain('openai', 'new'), isA<NgModelSaveFailed>());
    expect(c.fallbackDraft.single.model, 'other-2');
    expect(c.fallbackDirty, isTrue);
    expect(f.modelWrites, hasLength(1));
    expect(f.writes, isEmpty);
  });
  test('fallback stays independently usable while main loading held', () async {
    final f = FallbackFixture()..heldMainInfo = Completer<http.Response>();
    final c = NgModelSettingsController(f.client);
    addTearDown(c.dispose);
    addTearDown(f.client.close);
    final loading = c.load();
    // Flush actual async schema/config reads while main remains held.
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(Duration.zero);
      if (c.canEditFallbacks) break;
    }
    expect(c.mainLoading, isTrue);
    expect(c.canEditFallbacks, isTrue);
    expect(c.addFallback('other', 'other-1'), isTrue);
    expect(await c.saveFallbacks(), isA<NgModelSaved>());
    expect(f.writes, hasLength(1));
    f.heldMainInfo!.complete(
      f.response({'provider': 'openai', 'model': 'old'}),
    );
    await loading;
    expect(c.canChangeMain, isTrue);
    expect(c.fallbackDraft.single.model, 'other-1');
  });
  test(
    'fallback write/readback locks every editing scope and refresh',
    () async {
      final f = FallbackFixture()
        ..heldWrite = Completer<http.Response>()
        ..heldReadback = Completer<http.Response>();
      final c = await controller(f);
      c.addFallback('other', 'other-2');
      final save = c.saveFallbacks();
      Future<void> locked() async {
        expect(c.saving, isTrue);
        expect(c.canChangeMain, isFalse);
        expect(c.canEditAux, isFalse);
        expect(c.canEditFallbacks, isFalse);
        expect(c.addFallback('openai', 'new'), isFalse);
        expect(await c.setMain('openai', 'new'), isA<NgModelSaveFailed>());
        expect(
          await c.setAux('vision', 'openai', 'new'),
          isA<NgModelSaveFailed>(),
        );
        final reads = f.requests.length;
        await c.load();
        expect(f.requests.length, reads);
      }

      await locked();
      f.heldWrite!.complete(f.response({'ok': true}));
      for (var i = 0; i < 15; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      await locked();
      f.heldReadback!.complete(f.response(f.config));
      expect(await save, isA<NgModelSaved>());
      expect(c.canChangeMain, isTrue);
      expect(c.canEditAux, isTrue);
      expect(c.canEditFallbacks, isTrue);
    },
  );
  for (final scope in ['main', 'auxiliary']) {
    test(
      '$scope save locks fallback edits and refresh until complete',
      () async {
        final f = FallbackFixture()
          ..heldModelWrite = Completer<http.Response>();
        final c = await controller(f);
        final save = scope == 'main'
            ? c.setMain('openai', 'new')
            : c.setAux('vision', 'openai', 'new');
        expect(c.canEditFallbacks, isFalse);
        expect(c.addFallback('other', 'other-1'), isFalse);
        final reads = f.requests.length;
        await c.load();
        expect(f.requests.length, reads);
        f.heldModelWrite!.complete(f.response({'ok': false}));
        expect(await save, isA<NgModelSaveFailed>());
        expect(c.canEditFallbacks, isTrue);
        expect(f.writes, isEmpty);
      },
    );
  }
  test(
    'NextGen refresh reloads all sections without losing an unsaved draft',
    () async {
      final f = FallbackFixture();
      final c = await controller(f);
      c.addFallback('other', 'other-1');
      final reads = f.configReads;
      final aux = f.requests
          .where((r) => r.url.path.endsWith('/auxiliary'))
          .length;
      await c.load();
      expect(f.configReads, reads + 1);
      expect(
        f.requests.where((r) => r.url.path.endsWith('/auxiliary')),
        hasLength(aux + 1),
      );
      expect(c.fallbackDraft.single.model, 'other-1');
      expect(c.fallbackDirty, isTrue);
      expect(f.writes, isEmpty);
    },
  );
  testWidgets(
    'NextGen fallback editing fits 320px, 2x text and keyboard inset',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final f = FallbackFixture()
        ..config = {
          'fallback_providers': [
            {
              'provider': 'openai',
              'model': 'unlisted-model-with-a-very-long-name',
            },
          ],
        };
      addTearDown(f.client.close);
      await tester.pumpWidget(
        page(f, scale: 2, insets: const EdgeInsets.only(bottom: 260)),
      );
      await tester.pumpAndSettle();
      await addNg(tester);
      expect(find.byKey(const ValueKey('ng-fallback-row-1')), findsOneWidget);
      expect(f.writes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
