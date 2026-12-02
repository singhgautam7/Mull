import 'package:flutter_test/flutter_test.dart';
import 'package:mull/core/database/dictionary_db.dart';

import 'fake_dictionary.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('wordOfTheDayPool uses all pre-built word shelves by default and excludes idioms and inappropriate entries', () {
    final DictionaryDb dict = fakeDictionary(
      words: const <FakeWord>[
        FakeWord('abate', 'verb', 'To lessen in strength.', band: 'core'),
        FakeWord('lucid', 'adj', 'Clear and easy to understand.', band: 'everyday'),
        FakeWord('serene', 'adj', 'Calm and peaceful.', band: 'well_read'),
        FakeWord('chlamydia', 'noun', 'A disease passed through sex.', band: 'everyday'),
      ],
      phrases: const <FakePhrase>[
        FakePhrase('break the ice', 'idiom', 'Ease tension.'),
      ],
      collections: <String, List<String>>{
        'core': <String>['abate|verb|1'],
        'everyday': <String>['lucid|adj|1', 'chlamydia|noun|1'],
        'weather_and_light': <String>['serene|adj|1'],
        'idioms_everyday': <String>['break the ice|idiom|1'],
      },
      details: const <String, (String, String, String)>{
        'core': ('band', 'Easy Words', ''),
        'everyday': ('band', 'Everyday', ''),
        'weather_and_light': ('topic', 'Weather and Light', ''),
        'idioms_everyday': ('idiom', 'Idioms', ''),
      },
    );
    addTearDown(dict.close);

    final List<String> pool = dict.wordOfTheDayPool();
    expect(pool, <String>['abate|verb|1', 'lucid|adj|1', 'serene|adj|1']);
    expect(pool, isNot(contains('chlamydia|noun|1')));
    expect(pool, isNot(contains('break the ice|idiom|1')));
  });

  test('wordOfTheDay respects excluded pre-built shelves and ignores phrase keys in user shelves', () {
    final DictionaryDb dict = fakeDictionary(
      words: const <FakeWord>[
        FakeWord('abate', 'verb', 'To lessen.', band: 'core'),
        FakeWord('lucid', 'adj', 'Clear.', band: 'everyday'),
        FakeWord('halcyon', 'adj', 'Calm and happy.', band: 'uncommon'),
      ],
      phrases: const <FakePhrase>[
        FakePhrase('bite the bullet', 'idiom', 'Endure something difficult.'),
      ],
      collections: <String, List<String>>{
        'core': <String>['abate|verb|1'],
        'everyday': <String>['lucid|adj|1'],
      },
      details: const <String, (String, String, String)>{
        'core': ('band', 'Easy Words', ''),
        'everyday': ('band', 'Everyday', ''),
      },
    );
    addTearDown(dict.close);

    final List<String> pool = dict.wordOfTheDayPool(
      excludedBuiltinSlugs: const <String>{'core', 'everyday'},
      extraWordKeys: const <String>['halcyon|adj|1', 'bite the bullet|idiom|1'],
    );
    expect(pool, <String>['halcyon|adj|1']);
    expect(
      dict.wordOfTheDay(
        DateTime(2026, 12, 2),
        excludedBuiltinSlugs: const <String>{'core', 'everyday'},
        extraWordKeys: const <String>['halcyon|adj|1', 'bite the bullet|idiom|1'],
      )?.wordKey,
      'halcyon|adj|1',
    );
  });

  test('wordOfTheDay returns null when all shelves are turned off and visits all words across days', () {
    final DictionaryDb dict = fakeDictionary(
      words: const <FakeWord>[
        FakeWord('alpha', 'noun', 'First.', band: 'core'),
        FakeWord('beta', 'noun', 'Second.', band: 'core'),
        FakeWord('gamma', 'noun', 'Third.', band: 'core'),
      ],
      collections: <String, List<String>>{
        'core': <String>['alpha|noun|1', 'beta|noun|1', 'gamma|noun|1'],
      },
      details: const <String, (String, String, String)>{
        'core': ('band', 'Easy Words', ''),
      },
    );
    addTearDown(dict.close);

    expect(
      dict.wordOfTheDay(
        DateTime(2026, 12, 2),
        excludedBuiltinSlugs: const <String>{'core'},
      ),
      isNull,
    );

    final Set<String> seen = <String>{
      for (int i = 0; i < 3; i++)
        dict.wordOfTheDay(DateTime(2026, 12, 2 + i))!.wordKey,
    };
    expect(seen, <String>{'alpha|noun|1', 'beta|noun|1', 'gamma|noun|1'});
  });
}
