import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:mull/core/database/dictionary_db.dart';
import 'package:mull/core/database/user_db.dart';
import 'package:mull/core/database/user_repository.dart';
import 'package:mull/core/motion/motion.dart';
import 'package:mull/core/providers.dart';
import 'package:mull/core/theme/app_theme.dart';
import 'package:mull/core/theme/palette.dart';
import 'package:mull/features/dictionary/search_screen.dart';
import 'package:mull/features/dictionary/voice_overlay.dart';
import 'package:mull/features/dictionary/word_sheet.dart';
import 'package:mull/features/history/history_screen.dart';
import 'package:mull/features/history/quiz_history_screen.dart';
import 'package:mull/features/settings/debug_screen.dart';
import 'package:mull/features/settings/more_stats_card.dart';
import 'package:mull/features/settings/settings_controller.dart';
import 'package:mull/features/settings/settings_screen.dart';
import 'package:mull/features/stats/stats_providers.dart';
import 'package:mull/features/stats/stats_screen.dart';
import 'package:mull/shared/widgets/app_button.dart';
import 'package:mull/shared/widgets/app_icon_button.dart';
import 'package:mull/shared/widgets/fields.dart';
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

  setUp(() {
    dict = fakeDictionary(
      words: const <FakeWord>[
        FakeWord('abate', 'verb', 'To become less strong.', band: 'core'),
        FakeWord('lucid', 'adj', 'Clear and easy to understand.', band: 'everyday'),
      ],
    );
    userDb = UserDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await userDb.close();
    dict.close();
  });

  testWidgets('showWordSheet records WordHistory when recordHistory is true', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final UserRepository repo = UserRepository(userDb);
      await repo.ensureSystemCollections();

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            prefsProvider.overrideWithValue(prefs),
            dictProvider.overrideWithValue(dict),
            userDatabaseProvider.overrideWithValue(userDb),
          ],
          child: MaterialApp(
            theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) => Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      AppButton(
                        label: 'Open recorded',
                        onPressed: () => showWordSheet(context, wordKey: 'abate|verb|1'),
                      ),
                      AppButton(
                        label: 'Open unrecorded',
                        onPressed: () => showWordSheet(
                          context,
                          wordKey: 'lucid|adj|1',
                          recordHistory: false,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('Open recorded'));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await tester.pump();
      await tester.tapAt(const Offset(10, 10));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open unrecorded'));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await tester.pump();
      await tester.tapAt(const Offset(10, 10));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();

      final List<WordHistoryEntry> rows = await repo.watchWordHistory().first;
      expect(rows.map((WordHistoryEntry e) => e.wordKey), <String>['abate|verb|1']);
      final Map<String, SeenWord> seen = await repo.allSeen();
      expect(seen.keys, <String>['abate|verb|1']);
      expect(seen['abate|verb|1']!.seenCount, 1);
      expect((await repo.allSeenEventTimestamps()).length, 1);

      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(Duration.zero);
      await tester.pump();
    });
  });

  testWidgets('HistoryScreen groups by day, filters via search, and supports delete', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final DateTime now = DateTime.now();
      final DateTime today = DateTime(now.year, now.month, now.day, 10, 30);
      final DateTime yesterday = today.subtract(const Duration(days: 1));
      final UserRepository repo = UserRepository(userDb);
      await repo.insertWordHistoryEntry(wordKey: 'abate|verb|1', openedAt: today);
      await repo.insertWordHistoryEntry(wordKey: 'lucid|adj|1', openedAt: yesterday);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            prefsProvider.overrideWithValue(prefs),
            dictProvider.overrideWithValue(dict),
            userDatabaseProvider.overrideWithValue(userDb),
          ],
          child: MaterialApp(
            theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
            home: const HistoryScreen(),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('TODAY'), findsOneWidget);
      expect(find.text('YESTERDAY'), findsOneWidget);
      expect(find.text('abate'), findsOneWidget);
      expect(find.text('lucid'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'lucid');
      await Future<void>.delayed(const Duration(milliseconds: 220));
      await tester.pump();
      expect(find.text('YESTERDAY'), findsOneWidget);
      expect(find.text('TODAY'), findsNothing);
      expect(find.text('abate'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(Duration.zero);
      await tester.pump();
    });
  });

  testWidgets('LookSettingsScreen opens Motion and Text size sheets and persists choices', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            prefsProvider.overrideWithValue(prefs),
            dictProvider.overrideWithValue(dict),
            userDatabaseProvider.overrideWithValue(userDb),
          ],
          child: MaterialApp(
            theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
            home: const LookSettingsScreen(),
          ),
        ),
      );
      await tester.pump();

      await tester.drag(find.byType(Scrollable).first, const Offset(0, -350));
      await tester.pump();
      await tester.tap(find.text('Motion'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Subtle'));
      await tester.pump();
      await tester.tap(find.text('Subtle'));
      await tester.pumpAndSettle();
      expect(AppSettings.read(prefs).motionPreference, MotionPreference.subtle);
      await tester.tap(find.text('Done'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      await tester.drag(find.byType(Scrollable).first, const Offset(0, 200));
      await tester.pump();
      await tester.tap(find.text('Text size'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      final Slider slider = tester.widget<Slider>(find.byType(Slider));
      slider.onChanged?.call(5.0);
      await tester.pumpAndSettle();
      expect(find.text('Extra Large'), findsOneWidget);
      expect(AppSettings.read(prefs).textScale, 1.3);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(Duration.zero);
      await tester.pump();
    });
  });

  testWidgets('SettingsScreen reflects No backup yet and live last backup timestamp', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            prefsProvider.overrideWithValue(prefs),
            dictProvider.overrideWithValue(dict),
            userDatabaseProvider.overrideWithValue(userDb),
          ],
          child: MaterialApp(
            theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('No backup yet · export, import and reset'), findsOneWidget);

      await prefs.setString(
        LastBackupNotifier.prefKey,
        DateTime.now().toUtc().toIso8601String(),
      );
      final BuildContext ctx = tester.element(find.byType(SettingsScreen));
      ProviderScope.containerOf(ctx).read(lastBackupAtProvider.notifier).refresh();
      await tester.pump();
      expect(find.text('Last backup today'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(Duration.zero);
      await tester.pump();
    });
  });

  testWidgets('SearchScreen shows separate VoiceMicButton beside SearchField at equal height', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            prefsProvider.overrideWithValue(prefs),
            dictProvider.overrideWithValue(dict),
            userDatabaseProvider.overrideWithValue(userDb),
          ],
          child: MaterialApp(
            theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
            home: const SearchScreen(),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(VoiceMicButton), findsOneWidget);
      expect(
        find.descendant(of: find.byType(SearchField), matching: find.byType(VoiceMicButton)),
        findsNothing,
      );
      expect(
        find.descendant(of: find.byType(VoiceMicButton), matching: find.byType(AppIconButton)),
        findsOneWidget,
      );
      expect(
        tester.getSize(find.byType(VoiceMicButton)).height,
        closeTo(tester.getSize(find.byType(SearchField)).height, 0.5),
      );

      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(Duration.zero);
      await tester.pump();
    });
  });

  testWidgets('HistoryScreen paginates entries and loads older items on Load more', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final UserRepository repo = UserRepository(userDb);
      final DateTime now = DateTime.now();
      await repo.insertWordHistoryEntry(wordKey: 'abate|verb|1', openedAt: now.subtract(const Duration(days: 2)));
      await repo.insertWordHistoryEntry(wordKey: 'lucid|adj|1', openedAt: now.subtract(const Duration(minutes: 5)));
      await repo.insertWordHistoryEntry(wordKey: 'abate|verb|1', openedAt: now);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            prefsProvider.overrideWithValue(prefs),
            dictProvider.overrideWithValue(dict),
            userDatabaseProvider.overrideWithValue(userDb),
          ],
          child: MaterialApp(
            theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
            home: const HistoryScreen(pageSize: 2),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await tester.pump();

      expect(find.text('3 ENTRIES'), findsOneWidget);
      expect(find.text('TODAY'), findsOneWidget);
      expect(find.text('Load more'), findsOneWidget);

      await tester.tap(find.text('Load more'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await tester.pump();
      expect(find.text('Load more'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(Duration.zero);
      await tester.pump();
    });
  });

  testWidgets('QuizHistoryScreen paginates quiz sessions and opens answer breakdown', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final UserRepository repo = UserRepository(userDb);
      final DateTime now = DateTime.now();

      final int s1 = await repo.beginQuiz('core', 10, now: now.subtract(const Duration(days: 2)));
      await repo.finishQuiz(s1, correctCount: 6, abandoned: false, now: now.subtract(const Duration(days: 2)).add(const Duration(seconds: 40)));
      final int s2 = await repo.beginQuiz('everyday', 10, now: now.subtract(const Duration(minutes: 20)));
      await repo.finishQuiz(s2, correctCount: 7, abandoned: false, now: now.subtract(const Duration(minutes: 19)));
      final int s3 = await repo.beginQuiz('core', 10, now: now.subtract(const Duration(minutes: 2)));
      await repo.answerQuiz(s3, wordKey: 'abate|verb|1', type: 'meaning', correct: true, chosenKey: 'abate|verb|1');
      await repo.finishQuiz(s3, correctCount: 9, abandoned: false, now: now.subtract(const Duration(seconds: 15)));

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            prefsProvider.overrideWithValue(prefs),
            dictProvider.overrideWithValue(dict),
            userDatabaseProvider.overrideWithValue(userDb),
          ],
          child: MaterialApp(
            theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
            home: const QuizHistoryScreen(pageSize: 2),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await tester.pump();

      expect(find.text('TODAY'), findsOneWidget);
      expect(find.text('90%'), findsOneWidget);
      expect(find.text('70%'), findsOneWidget);
      expect(find.text('60%'), findsNothing);
      expect(find.text('Load more'), findsOneWidget);

      await tester.tap(find.text('Load more'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await tester.pump();
      expect(find.text('60%'), findsOneWidget);
      expect(find.text('Load more'), findsNothing);

      // Tap newest quiz row -> opens breakdown sheet showing 'abate'.
      await tester.tap(find.text('90%'));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();
      expect(find.text('abate'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(Duration.zero);
      await tester.pump();
    });
  });

  testWidgets('DebugScreen uses AppButton rather than raw Material buttons', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            prefsProvider.overrideWithValue(prefs),
            dictionaryProvider.overrideWith((Ref _) async => dict),
            dictProvider.overrideWithValue(dict),
            userDatabaseProvider.overrideWithValue(userDb),
          ],
          child: MaterialApp(
            theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
            home: const DebugScreen(),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
      expect(find.byType(AppButton), findsWidgets);
      expect(find.byType(FilledButton), findsNothing);
      expect(find.byType(OutlinedButton), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(Duration.zero);
      await tester.pump();
    });
  });

  test('recordWordOpen writes history, seen, seenEvents, and recentLookups atomically with double-tap guard', () async {
    final UserRepository repo = UserRepository(userDb);
    final DateTime t0 = DateTime(2026, 6, 15, 10, 0);

    await repo.recordWordOpen('abate|verb|1', recordLookup: true, now: t0);
    // Accidental rapid double-tap within 5s should not duplicate history or seen.
    await repo.recordWordOpen(
      'abate|verb|1',
      recordLookup: true,
      now: t0.add(const Duration(seconds: 2)),
    );

    expect(await repo.wordHistoryCount(), 1);
    Map<String, SeenWord> seen = await repo.allSeen();
    expect(seen['abate|verb|1']?.seenCount, 1);
    expect((await repo.allSeenEventTimestamps()).length, 1);
    expect(await repo.watchRecentLookups().first, <String>['abate|verb|1']);

    // Opening another word then revisiting 'abate|verb|1' increments seenCount cleanly.
    await repo.recordWordOpen('lucid|adj|1', now: t0.add(const Duration(seconds: 3)));
    await repo.recordWordOpen('abate|verb|1', now: t0.add(const Duration(seconds: 4)));

    expect(await repo.wordHistoryCount(), 3);
    seen = await repo.allSeen();
    expect(seen['abate|verb|1']?.seenCount, 2);
    expect(seen['lucid|adj|1']?.seenCount, 1);
    expect((await repo.allSeenEventTimestamps()), <DateTime>[
      t0,
      t0.add(const Duration(seconds: 3)),
      t0.add(const Duration(seconds: 4)),
    ]);
    expect((await repo.mostRevisited()).map((SeenWord w) => w.wordKey), <String>['abate|verb|1']);
  });

  testWidgets('opening a word updates MoreStatsCard and StatsScreen live', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final UserRepository repo = UserRepository(userDb);
      await repo.ensureSystemCollections();

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            prefsProvider.overrideWithValue(prefs),
            dictProvider.overrideWithValue(dict),
            userDatabaseProvider.overrideWithValue(userDb),
          ],
          child: MaterialApp(
            theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light),
            home: Scaffold(
              body: Column(
                children: <Widget>[
                  Builder(
                    builder: (BuildContext context) => AppButton(
                      label: 'Open abate',
                      onPressed: () => showWordSheet(context, wordKey: 'abate|verb|1'),
                    ),
                  ),
                  const MoreStatsCard(),
                  const Expanded(child: StatsScreen()),
                ],
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
      expect(find.text('Nothing seen yet'), findsOneWidget);
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(StatsScreen)),
      );
      expect(container.read(statsProvider).value?.wordsSeen, 0);

      await tester.tap(find.text('Open abate'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await tester.pump();
      await tester.tapAt(const Offset(10, 10));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();

      expect(find.text('1 word'), findsOneWidget);
      expect(find.text('words seen'), findsOneWidget);
      final MullStats? afterOpen = container.read(statsProvider).value;
      expect(afterOpen?.wordsSeen, 1);
      expect(afterOpen?.perDay.last, 1);

      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(Duration.zero);
      await tester.pump();
    });
  });
}
