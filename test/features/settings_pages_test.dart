import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:mull/core/database/dictionary_db.dart';
import 'package:mull/core/database/user_db.dart';
import 'package:mull/core/database/user_repository.dart';
import 'package:mull/core/providers.dart';
import 'package:mull/core/theme/app_theme.dart';
import 'package:mull/core/theme/palette.dart';
import 'package:mull/features/settings/settings_controller.dart';
import 'package:mull/features/settings/settings_screen.dart';
import 'package:mull/features/settings/settings_widgets.dart';
import 'package:mull/features/settings/theme_screen.dart';
import 'package:mull/features/settings/wotd_shelves_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/fake_dictionary.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DictionaryDb dict;
  late UserDatabase userDb;

  setUp(() {
    dict = fakeDictionary(words: const <FakeWord>[FakeWord('abate', 'verb', 'To lessen.')]);
    userDb = UserDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await userDb.close();
    dict.close();
  });

  Future<SharedPreferences> pump(WidgetTester tester, Widget page, [Map<String, Object> initial = const <String, Object>{}]) async {
    SharedPreferences.setMockInitialValues(initial);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          prefsProvider.overrideWithValue(prefs),
          userDatabaseProvider.overrideWithValue(userDb),
          dictProvider.overrideWithValue(dict),
        ],
        child: MaterialApp(theme: AppTheme.of(ThemeFamily.byId('mull'), Tone.light), home: page),
      ),
    );
    await tester.pump();
    return prefs;
  }

  List<String> labels(WidgetTester tester) => <String>[
    for (final SettingsRow r in tester.widgetList<SettingsRow>(find.byType(SettingsRow))) r.label,
  ];

  testWidgets('every setting sits on exactly one page', (WidgetTester tester) async {
    final List<String> all = <String>[];
    for (final Widget page in const <Widget>[LookSettingsScreen(), WordsSettingsScreen(), RemindersSettingsScreen()]) {
      await pump(tester, page);
      all.addAll(labels(tester));
    }
    expect(all.toSet().length, all.length, reason: 'a label appears on two pages: $all');
    expect(
      all,
      containsAll(<String>[
        'Home widgets', 'Theme', 'Floating header', 'Text size', 'Search results', 'Haptics', 'Motion',
        'Show synonyms', 'Spelling', 'Pronunciation speed', 'Word of the day', 'Arrives at',
      ]),
    );
  });

  testWidgets('Floating header opens its sheet', (WidgetTester tester) async {
    await pump(tester, const LookSettingsScreen());
    expect(find.text('Always'), findsOneWidget);
    await tester.tap(find.text('Floating header'));
    // The sheet's previews loop forever: settle by time, not by idle.
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('The header follows you as you scroll'), findsOneWidget);
  });

  testWidgets('the haptics switch persists', (WidgetTester tester) async {
    await pump(tester, const LookSettingsScreen());
    expect(AppSettings.read(await SharedPreferences.getInstance()).haptics, isTrue);
    await tester.tap(find.text('Haptics'));
    await tester.pumpAndSettle();
    expect(AppSettings.read(await SharedPreferences.getInstance()).haptics, isFalse);
  });

  testWidgets('ThemeScreen omits dark-mode info note in system mode', (WidgetTester tester) async {
    await tester.runAsync(() async {
      await pump(tester, const ThemeScreen());
      expect(find.text('Applies when your phone is in dark mode'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(Duration.zero);
      await tester.pump();
    });
  });

  testWidgets('WotdShelvesScreen lists only word shelves, defaults pre-built on, and persists toggles', (WidgetTester tester) async {
    await tester.runAsync(() async {
      dict.close();
      dict = fakeDictionary(
        words: const <FakeWord>[
          FakeWord('abate', 'verb', 'To lessen.', band: 'core'),
          FakeWord('lucid', 'adj', 'Clear and easy to understand.', band: 'everyday'),
        ],
        phrases: const <FakePhrase>[
          FakePhrase('break the ice', 'idiom', 'Ease tension.'),
        ],
        collections: <String, List<String>>{
          'core': <String>['abate|verb|1'],
          'weather_and_light': <String>['lucid|adj|1'],
          'idioms_everyday': <String>['break the ice|idiom|1'],
        },
        details: const <String, (String, String, String)>{
          'core': ('band', 'Easy Words', 'Common words'),
          'weather_and_light': ('topic', 'Weather and Light', 'Skies and light'),
          'idioms_everyday': ('idiom', 'Idioms: Everyday', 'Common phrases'),
        },
      );
      final UserRepository user = UserRepository(userDb);
      await user.ensureSystemCollections();
      final String wordShelf = await user.createCollection('My Word Shelf');
      await user.addToCollection(wordShelf, 'abate|verb|1');
      final String phraseOnlyShelf = await user.createCollection('My Phrase Shelf');
      await user.addToCollection(phraseOnlyShelf, 'break the ice|idiom|1');

      final SharedPreferences prefs = await pump(tester, const WotdShelvesScreen());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();

      expect(find.text('Easy Words'), findsOneWidget);
      expect(find.text('Weather and Light'), findsOneWidget);
      expect(find.text('Bookmarks'), findsOneWidget);
      expect(find.text('My Word Shelf'), findsOneWidget);
      expect(find.text('Idioms: Everyday'), findsNothing);
      expect(find.text('My Phrase Shelf'), findsNothing);

      Switch switchFor(String label) {
        final Finder sem = find.byWidgetPredicate(
          (Widget w) => w is Semantics && w.properties.label == label,
        );
        return tester.widget<Switch>(find.descendant(of: sem, matching: find.byType(Switch)));
      }

      expect(switchFor('Easy Words').value, isTrue);
      expect(switchFor('Weather and Light').value, isTrue);
      expect(switchFor('My Word Shelf').value, isFalse);

      await tester.tap(find.text('Easy Words'));
      await tester.pump();
      await tester.tap(find.text('My Word Shelf'));
      await tester.pump();

      final AppSettings saved = AppSettings.read(prefs);
      expect(saved.wotdExcludedBuiltin, <String>['core']);
      expect(saved.wotdIncludedUser, <String>[wordShelf]);

      await tester.pumpWidget(const SizedBox());
      await Future<void>.delayed(Duration.zero);
      await tester.pump();
    });
  });
}
