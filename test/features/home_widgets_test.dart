import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mull/core/database/dictionary_db.dart';
import 'package:mull/core/database/mix_repository.dart';
import 'package:mull/core/database/user_db.dart';
import 'package:mull/core/database/user_repository.dart';
import 'package:mull/core/providers.dart';
import 'package:mull/core/router/router.dart';
import 'package:mull/core/theme/app_theme.dart';
import 'package:mull/core/theme/palette.dart';
import 'package:mull/features/home/edit_home_widgets_screen.dart';
import 'package:mull/features/home/home_screen.dart';
import 'package:mull/features/home/home_widgets.dart';
import 'package:mull/features/home/home_widgets_config.dart';
import 'package:mull/features/linger/queue_builder.dart';
import 'package:mull/features/settings/settings_controller.dart';
import 'package:mull/shared/widgets/app_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/fake_dictionary.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DictionaryDb dict;
  late UserDatabase userDb;

  setUpAll(() async {
    final ByteData font = ByteData.sublistView(
      File('assets/fonts/InstrumentSans-Variable.ttf').readAsBytesSync(),
    );
    await (FontLoader(
      'Instrument Sans',
    )..addFont(Future<ByteData>.value(font))).load();
  });

  List<FakeWord> tenCoreWords() => <FakeWord>[
    const FakeWord('abate', 'verb', 'To become less strong.', band: 'core'),
    const FakeWord('brisk', 'adj', 'Quick and energetic.', band: 'core'),
    const FakeWord('candid', 'adj', 'Truthful and direct.', band: 'core'),
    const FakeWord('deft', 'adj', 'Neatly skilful and quick.', band: 'core'),
    const FakeWord('elide', 'verb', 'To omit a sound or syllable.', band: 'core'),
    const FakeWord('fervent', 'adj', 'Showing intense passion.', band: 'core'),
    const FakeWord('garner', 'verb', 'To gather or collect.', band: 'core'),
    const FakeWord('heed', 'verb', 'To pay attention to.', band: 'core'),
    const FakeWord('inert', 'adj', 'Lacking power to move.', band: 'core'),
    const FakeWord('jovial', 'adj', 'Cheerful and friendly.', band: 'core'),
  ];

  setUp(() {
    final List<FakeWord> words = tenCoreWords();
    dict = fakeDictionary(
      words: words,
      phrases: const <FakePhrase>[
        FakePhrase(
          'break the ice',
          'idiom',
          'Make people feel relaxed at first.',
          example: 'A warm joke can break the ice.',
        ),
      ],
      collections: <String, List<String>>{
        'core': <String>[for (final FakeWord w in words) w.key],
      },
      details: const <String, (String, String, String)>{
        'core': ('band', 'Easy Words', 'Common words.'),
      },
    );
    userDb = UserDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await userDb.close();
    dict.close();
  });

  group('HomeWidgetsConfig', () {
    test('phraseOfDay and mostRevisited are disabled by default while other widgets are enabled', () {
      final List<HomeWidgetConfig> defaults = defaultHomeWidgetConfigs();
      expect(defaults.length, kHomeWidgetCatalog.length);
      expect(defaults.first.id, HomeWidgetId.wordOfDay);
      const Set<HomeWidgetId> defaultOff = <HomeWidgetId>{
        HomeWidgetId.mostRevisited,
        HomeWidgetId.phraseOfDay,
      };
      for (final HomeWidgetConfig cfg in defaults) {
        expect(
          cfg.enabled,
          !defaultOff.contains(cfg.id),
          reason: '${cfg.id.name} default visibility mismatch',
        );
      }
    });

    test('reconcile preserves custom order and appends missing catalog items', () {
      final List<HomeWidgetConfig> reconciled = reconcileHomeWidgetConfigs(
        const <HomeWidgetConfig>[
          HomeWidgetConfig(id: HomeWidgetId.phraseOfDay, enabled: true),
          HomeWidgetConfig(id: HomeWidgetId.dueRevisit, enabled: false),
        ],
      );
      expect(reconciled.first.id, HomeWidgetId.phraseOfDay);
      expect(reconciled.first.enabled, isTrue);
      expect(reconciled[1].id, HomeWidgetId.dueRevisit);
      expect(reconciled[1].enabled, isFalse);
      expect(reconciled.length, kHomeWidgetCatalog.length);
    });
  });

  group('DictionaryDb.phraseOfTheDay & QueueBuilder dueReview', () {
    test('phraseOfTheDay picks deterministic clean phrase per day', () {
      final Phrase? a = dict.phraseOfTheDay(DateTime(2026, 5, 10));
      final Phrase? b = dict.phraseOfTheDay(DateTime(2026, 5, 10));
      expect(a, isNotNull);
      expect(a!.phraseKey, b!.phraseKey);
      expect(a.phrase, 'break the ice');
    });

    test('dueReview queue returns only due words sorted most overdue first', () async {
      final DateTime now = DateTime(2026, 6, 10, 12);
      // Abate: seen 1 time, 2 days ago (interval 1d -> due!)
      // Brisk: seen 1 time, 5 days ago (interval 1d -> most overdue!)
      // Candid: seen 1 time, 1 hour ago (interval 1d -> NOT due)
      await userDb.into(userDb.seen).insert(
        SeenCompanion.insert(
          wordKey: 'abate|verb|1',
          seenCount: const Value<int>(1),
          firstSeenAt: now.subtract(const Duration(days: 2)),
          lastSeenAt: now.subtract(const Duration(days: 2)),
        ),
      );
      await userDb.into(userDb.seen).insert(
        SeenCompanion.insert(
          wordKey: 'brisk|adj|1',
          seenCount: const Value<int>(1),
          firstSeenAt: now.subtract(const Duration(days: 5)),
          lastSeenAt: now.subtract(const Duration(days: 5)),
        ),
      );
      await userDb.into(userDb.seen).insert(
        SeenCompanion.insert(
          wordKey: 'candid|adj|1',
          seenCount: const Value<int>(1),
          firstSeenAt: now.subtract(const Duration(hours: 1)),
          lastSeenAt: now.subtract(const Duration(hours: 1)),
        ),
      );

      final QueueBuilder builder = QueueBuilder(dict, UserRepository(userDb));
      final List<String> queue = await builder.build(
        const MixSpec.dueReview(),
        now: now,
      );
      expect(queue, <String>['brisk|adj|1', 'abate|verb|1']);
    });
  });

  group('HomeScreen widgets & EditHomeWidgetsScreen', () {
    testWidgets('Home shows Quick quiz & Due when populated, Most revisited & Phrase hidden by default, Edit widgets button', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues(<String, Object>{'onboarded': true});
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        final UserRepository repo = UserRepository(userDb);
        await repo.ensureSystemCollections();

        final DateTime oldDue = DateTime.now().subtract(const Duration(days: 25));
        await userDb.into(userDb.seen).insert(
          SeenCompanion.insert(
            wordKey: 'abate|verb|1',
            seenCount: const Value<int>(4),
            firstSeenAt: oldDue,
            lastSeenAt: oldDue,
          ),
        );

        String? pushedRoute;
        final GoRouter router = GoRouter(
          initialLocation: Routes.home,
          routes: <RouteBase>[
            GoRoute(
              path: Routes.home,
              builder: (BuildContext _, GoRouterState _) => const HomeScreen(),
            ),
            GoRoute(
              path: Routes.editHomeWidgets,
              builder: (BuildContext _, GoRouterState _) => const EditHomeWidgetsScreen(),
            ),
            GoRoute(
              path: '/collection/:slug/quiz',
              builder: (BuildContext _, GoRouterState s) {
                pushedRoute = s.uri.toString();
                return Scaffold(body: Text('Quiz:${s.pathParameters['slug']}'));
              },
            ),
            GoRoute(
              path: Routes.search,
              builder: (BuildContext _, GoRouterState s) =>
                  Scaffold(body: Text('Search:${s.uri}')),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              prefsProvider.overrideWithValue(prefs),
              dictProvider.overrideWithValue(dict),
              userDatabaseProvider.overrideWithValue(userDb),
            ],
            child: MaterialApp.router(
              theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
              routerConfig: router,
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 120));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));

        // Word of the day at top; Quick search is removed from Home.
        expect(find.text('WORD OF THE DAY'), findsOneWidget);
        expect(find.text('Search words & phrases...'), findsNothing);

        await tester.scrollUntilVisible(
          find.text('DUE TO REVISIT'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        expect(find.text('DUE TO REVISIT'), findsOneWidget);
        expect(find.text('1 word due for review'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Test yourself on a shelf'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        expect(find.text('QUICK QUIZ'), findsOneWidget);

        // Most revisited and Phrase of the day are disabled by default.
        expect(find.text('MOST REVISITED'), findsNothing);
        expect(find.text('4×'), findsNothing);
        expect(find.text('PHRASE OF THE DAY'), findsNothing);

        // Tap Quick quiz -> opens shelf picker -> picking Easy Words opens quiz route.
        await tester.drag(find.byType(Scrollable).first, const Offset(0, 160));
        await tester.pump();
        await tester.tap(find.text('Test yourself on a shelf'));
        await tester.pumpAndSettle();
        expect(find.text('Pick a shelf for a 10-word quiz.'), findsOneWidget);
        await tester.tap(find.text('Easy Words').last);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();
        expect(pushedRoute, Routes.quiz('core'));

        // Return Home, scroll to bottom and confirm Edit widgets button exists.
        router.go(Routes.home);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Edit widgets'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        expect(find.text('Edit widgets'), findsOneWidget);
        final AppButton editBtn = tester.widget<AppButton>(
          find.descendant(of: find.byType(EditWidgetsButton), matching: find.byType(AppButton)),
        );
        expect(editBtn.fullWidth, isTrue);
        expect(editBtn.compact, isTrue);
        expect(editBtn.type, AppButtonType.outlined);

        await tester.pumpWidget(const SizedBox());
        await Future<void>.delayed(Duration.zero);
        await tester.pump();
      });
    });

    testWidgets('Most revisited shows definition subtitle alongside seen badge when enabled', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues(<String, Object>{'onboarded': true});
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        final DateTime oldDue = DateTime.now().subtract(const Duration(days: 2));
        await userDb.into(userDb.seen).insert(
          SeenCompanion.insert(
            wordKey: 'abate|verb|1',
            seenCount: const Value<int>(4),
            firstSeenAt: oldDue,
            lastSeenAt: oldDue,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              prefsProvider.overrideWithValue(prefs),
              dictProvider.overrideWithValue(dict),
              userDatabaseProvider.overrideWithValue(userDb),
            ],
            child: MaterialApp(
              theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
              home: const Scaffold(body: MostRevisitedWidget()),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();

        expect(find.text('MOST REVISITED'), findsOneWidget);
        expect(find.text('abate'), findsOneWidget);
        expect(find.text('verb · To become less strong.'), findsOneWidget);
        expect(find.text('4×'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await Future<void>.delayed(Duration.zero);
        await tester.pump();
      });
    });

    testWidgets('EditHomeWidgetsScreen enables Phrase of the day on Save and updates Home', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues(<String, Object>{'onboarded': true});
        final SharedPreferences prefs = await SharedPreferences.getInstance();

        late ProviderContainer container;
        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              prefsProvider.overrideWithValue(prefs),
              dictProvider.overrideWithValue(dict),
              userDatabaseProvider.overrideWithValue(userDb),
            ],
            child: Consumer(
              builder: (BuildContext ctx, WidgetRef ref, Widget? _) {
                container = ProviderScope.containerOf(ctx, listen: false);
                return MaterialApp(
                  theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
                  home: const EditHomeWidgetsScreen(),
                );
              },
            ),
          ),
        );
        await tester.pump();

        expect(find.text('ON YOUR HOME'), findsOneWidget);
        expect(find.text('MORE WIDGETS'), findsOneWidget);
        expect(find.text('Phrase of the day'), findsOneWidget);

        // Scroll down to Phrase of the day and toggle ON.
        await tester.drag(find.byType(ListView), const Offset(0, -500));
        await tester.pump();
        await tester.tap(find.byType(Switch).last);
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 260));
        await tester.pump();

        // Save changes button is now active; tap it and check persisted state.
        await tester.tap(find.text('Save changes'));
        await Future<void>.delayed(const Duration(milliseconds: 30));
        await tester.pump();

        final List<HomeWidgetConfig> saved = container.read(homeWidgetsProvider);
        expect(
          saved.firstWhere((HomeWidgetConfig c) => c.id == HomeWidgetId.phraseOfDay).enabled,
          isTrue,
        );

        await tester.pumpWidget(const SizedBox());
        await Future<void>.delayed(Duration.zero);
        await tester.pump();
      });
    });

    testWidgets('Shelves and My Shelf See all actions switch to Shelves tab instead of pushing onto Home', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues(<String, Object>{'onboarded': true});
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        final UserRepository repo = UserRepository(userDb);
        await repo.ensureSystemCollections();

        late StatefulNavigationShell capturedShell;
        final GoRouter router = GoRouter(
          initialLocation: Routes.home,
          routes: <RouteBase>[
            StatefulShellRoute.indexedStack(
              builder: (
                BuildContext _,
                GoRouterState _,
                StatefulNavigationShell shell,
              ) {
                capturedShell = shell;
                return shell;
              },
              branches: <StatefulShellBranch>[
                StatefulShellBranch(
                  routes: <RouteBase>[
                    GoRoute(
                      path: Routes.home,
                      builder: (BuildContext _, GoRouterState _) =>
                          const HomeScreen(),
                    ),
                  ],
                ),
                StatefulShellBranch(
                  routes: <RouteBase>[
                    GoRoute(
                      path: Routes.collections,
                      builder: (BuildContext _, GoRouterState _) =>
                          const Scaffold(body: Text('ShelvesTab')),
                    ),
                  ],
                ),
              ],
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              prefsProvider.overrideWithValue(prefs),
              dictProvider.overrideWithValue(dict),
              userDatabaseProvider.overrideWithValue(userDb),
            ],
            child: MaterialApp.router(
              theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
              routerConfig: router,
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
        await tester.pumpAndSettle();

        expect(capturedShell.currentIndex, 0);

        // 1. Shelves "See all N" switches to Shelves branch cleanly.
        await tester.drag(find.byType(ListView), const Offset(0, -360));
        await tester.pumpAndSettle();
        final Finder shelvesSeeAll = find.textContaining('See all ').first;
        await tester.tap(shelvesSeeAll);
        await tester.pumpAndSettle();
        expect(capturedShell.currentIndex, 1);
        expect(find.text('ShelvesTab'), findsOneWidget);

        // 2. Switch back to Home, scroll to My Shelf, tap "See all".
        capturedShell.goBranch(0);
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -320));
        await tester.pumpAndSettle();
        final Finder myShelfSeeAll = find.text('See all');
        await tester.tap(myShelfSeeAll);
        await tester.pumpAndSettle();
        expect(capturedShell.currentIndex, 1);

        // 3. Switch back to Home, scroll to top for header More -> All shelves.
        capturedShell.goBranch(0);
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, 700));
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('All shelves'));
        await tester.pumpAndSettle();
        expect(capturedShell.currentIndex, 1);

        await tester.pumpWidget(const SizedBox());
        await Future<void>.delayed(Duration.zero);
        await tester.pump();
      });
    });

    testWidgets('Home widgets keep uniform spacing regardless of trailing header actions or disabled widgets', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        tester.view.physicalSize = const Size(420, 2200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues(<String, Object>{'onboarded': true});
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        final UserRepository repo = UserRepository(userDb);
        await repo.ensureSystemCollections();

        late ProviderContainer container;
        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              prefsProvider.overrideWithValue(prefs),
              dictProvider.overrideWithValue(dict),
              userDatabaseProvider.overrideWithValue(userDb),
            ],
            child: Consumer(
              builder: (BuildContext ctx, WidgetRef ref, Widget? _) {
                container = ProviderScope.containerOf(ctx, listen: false);
                return MaterialApp(
                  theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
                  home: const HomeScreen(),
                );
              },
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();

        double headerTopInset(HomeWidgetId id, String label) {
          final double wrapperTop = tester
              .getTopLeft(find.byKey(ValueKey<HomeWidgetId>(id)))
              .dy;
          final double textTop = tester.getTopLeft(find.text(label)).dy;
          return textTop - wrapperTop;
        }

        // Plain section headers and headers with trailing SectionHeaderAction
        // (See all) share the exact same top inset above the title text.
        final double recentInset = headerTopInset(
          HomeWidgetId.recentLookups,
          'RECENTLY SEARCHED',
        );
        final double quizInset = headerTopInset(
          HomeWidgetId.quickQuiz,
          'QUICK QUIZ',
        );
        final double shelvesInset = headerTopInset(
          HomeWidgetId.shelvesGrid,
          'SHELVES',
        );
        final double myShelfInset = headerTopInset(
          HomeWidgetId.myShelf,
          'MY SHELF',
        );
        expect(shelvesInset, closeTo(quizInset, 0.5));
        expect(myShelfInset, closeTo(recentInset, 0.5));

        // Visual gap from Quick quiz bottom to SHELVES equals gap from
        // Recently searched bottom to QUICK QUIZ, and remains consistent when
        // Quick quiz is turned off.
        final double quizToShelves =
            tester.getTopLeft(find.text('SHELVES')).dy -
            tester.getBottomLeft(find.text('Choose any word shelf with at least 10 words')).dy;

        final List<HomeWidgetConfig> next = <HomeWidgetConfig>[
          for (final HomeWidgetConfig cfg in container.read(homeWidgetsProvider))
            if (cfg.id == HomeWidgetId.quickQuiz)
              cfg.copyWith(enabled: false)
            else
              cfg,
        ];
        await container.read(homeWidgetsProvider.notifier).save(next);
        await tester.pumpAndSettle();

        expect(find.text('QUICK QUIZ'), findsNothing);
        final double recentToShelves =
            tester.getTopLeft(find.text('SHELVES')).dy -
            tester.getBottomLeft(find.textContaining('Words you search land here')).dy;
        expect(recentToShelves, closeTo(quizToShelves, 1.0));

        await tester.pumpWidget(const SizedBox());
        await Future<void>.delayed(Duration.zero);
        await tester.pump();
      });
    });
  });
}
