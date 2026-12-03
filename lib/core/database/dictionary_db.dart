import 'dart:async';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

/// One sense of one word: a row of `words` in dictionary.db.
@immutable
class DictionaryWord {
  const DictionaryWord({
    required this.wordKey,
    required this.headword,
    required this.headwordNorm,
    required this.pos,
    required this.senseIndex,
    required this.definitionShort,
    required this.definitionFull,
    required this.ipa,
    required this.freqRank,
    required this.band,
    required this.inLearningSet,
  });

  /// `{headword_norm}|{pos}|{sense_index}`. The only thing user data stores.
  final String wordKey;
  final String headword;
  final String headwordNorm;
  final String pos;
  final int senseIndex;
  final String definitionShort;
  final String definitionFull;
  final String? ipa;
  final int freqRank;
  final String band;

  /// One of the ~5,000 curated words the Mull tab plays; the rest of the
  /// 136k headwords are lookup only.
  final bool inLearningSet;

  /// Rarer than the everyday band: worth stopping on when it turns up in a
  /// sentence sent from another app.
  bool get isUncommon => band != 'core' && band != 'everyday';

  factory DictionaryWord._from(Row r) => DictionaryWord(
    wordKey: r['word_key'] as String,
    headword: r['headword'] as String,
    headwordNorm: r['headword_norm'] as String,
    pos: r['pos'] as String,
    senseIndex: r['sense_index'] as int,
    // The pipeline stores '' when the short form would repeat the full one.
    definitionShort: (r['definition_short'] as String).isEmpty
        ? r['definition_full'] as String
        : r['definition_short'] as String,
    definitionFull: r['definition_full'] as String,
    ipa: r['ipa'] as String?,
    freqRank: r['freq_rank'] as int,
    band: r['band'] as String,
    inLearningSet: (r['in_learning_set'] as int) == 1,
  );
}

/// One row of a word import after matching (see [DictionaryDb.batchMatchWords]).
@immutable
class WordMatch {
  const WordMatch({
    required this.rawWord,
    this.word,
    this.isNearMatch = false,
    this.pastedDefinition,
  });

  final String rawWord;
  final DictionaryWord? word;

  /// Found by lemma or fuzzy match, so the user confirms it.
  final bool isNearMatch;

  /// What the table said the word means, shown beside a near match to help
  /// the user decide. Mull's own definition is what goes on the shelf.
  final String? pastedDefinition;

  bool get isMatched => word != null && !isNearMatch;
  bool get isNotFound => word == null;
}

/// One collection, whichever database it lives in. Bands, topics, idioms
/// and pairs come from the dictionary; `system` (Bookmarks, From my reading)
/// and `user` rows come from the user database. Screens read them through
/// one provider and never ask which is which.
@immutable
class Collection {
  const Collection({
    required this.id,
    required this.slug,
    required this.title,
    required this.description,
    required this.kind,
    required this.band,
    required this.icon,
    required this.sortOrder,
    required this.wordCount,
    this.color,
    this.note,
  });

  /// The row id in whichever database owns it. Never stored in user data.
  final int id;

  /// The stable id: a dictionary slug, `bookmarks`, `reading`, or `u{n}`.
  final String slug;
  final String title;
  final String description;

  /// band | topic | idiom | pairs | system | user
  final String kind;
  final String? band;
  final String? icon;
  final int sortOrder;
  final int wordCount;

  /// User collections only: an index into `MullColors.tags`.
  final int? color;

  /// User collections only: the shelf's own note. (`icon` above is the topic
  /// icon for dictionary shelves and a `ShelfIcons` id for user shelves.)
  final String? note;

  /// Lives in the user database: a system or user collection.
  bool get isUsers => kind == 'user' || kind == 'system';

  /// Can be a source in a mix.
  bool get isMixable => kind != 'idiom' && kind != 'pairs';
}

@immutable
class Phrase {
  const Phrase({
    required this.phraseKey,
    required this.phrase,
    required this.phraseNorm,
    required this.type,
    required this.meaning,
    this.usageNote,
    this.example,
    required this.register,
    this.origin,
    this.attribution,
    this.sourceLanguage,
    this.slotPattern,
    required this.freqRank,
    required this.inLearningSet,
  });

  /// `{phrase_norm}|{type}|1`
  final String phraseKey;
  final String phrase;
  final String phraseNorm;
  final String type;
  final String meaning;
  final String? usageNote;
  final String? example;
  final String register;
  final String? origin;
  final String? attribution;
  final String? sourceLanguage;
  final String? slotPattern;
  final int freqRank;
  final bool inLearningSet;

  factory Phrase._from(Row r) => Phrase(
    phraseKey: r['phrase_key'] as String,
    phrase: r['phrase'] as String,
    phraseNorm: r['phrase_norm'] as String,
    type: r['type'] as String,
    meaning: r['meaning'] as String,
    usageNote: r['usage_note'] as String?,
    example: r['example'] as String?,
    register: r['register'] as String,
    origin: r['origin'] as String?,
    attribution: r['attribution'] as String?,
    sourceLanguage: r['source_language'] as String?,
    slotPattern: r['slot_pattern'] as String?,
    freqRank: r['freq_rank'] as int,
    inLearningSet: (r['in_learning_set'] as int) == 1,
  );

  Idiom toIdiom() => Idiom(
    idiomKey: phraseKey,
    phrase: phrase,
    meaning: meaning,
    example: example,
    register: register,
  );
}

@immutable
class Idiom {
  const Idiom({
    required this.idiomKey,
    required this.phrase,
    required this.meaning,
    required this.example,
    required this.register,
  });

  final String idiomKey;
  final String phrase;
  final String meaning;
  final String? example;
  final String register;
}

/// What one search keystroke needs, answered in one trip to the worker.
@immutable
class SearchResults {
  const SearchResults(this.words, this.idioms, this.suggestions);

  static const SearchResults empty = SearchResults(
    <DictionaryWord>[],
    <Idiom>[],
    <DictionaryWord>[],
  );

  final List<DictionaryWord> words;
  final List<Idiom> idioms;

  /// The "Did you mean" candidates, only when [words] is empty.
  final List<DictionaryWord> suggestions;
}

/// The rows behind one shelf, read in one trip to the worker: whichever of
/// the shelf's keys are words, whichever are phrases, and the idioms of an
/// idiom collection when it holds neither.
@immutable
class ShelfRows {
  const ShelfRows(this.words, this.phrases, this.idioms);

  static const ShelfRows empty = ShelfRows(
    <DictionaryWord>[],
    <Phrase>[],
    <Idiom>[],
  );

  final List<DictionaryWord> words;
  final List<Phrase> phrases;
  final List<Idiom> idioms;
}

/// One related member of a word family with its part of speech.
@immutable
class WordFamilyMember {
  const WordFamilyMember(this.headword, this.pos);

  final String headword;
  final String pos;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WordFamilyMember &&
          runtimeType == other.runtimeType &&
          headword == other.headword &&
          pos == other.pos;

  @override
  int get hashCode => Object.hash(headword, pos);
}

/// Everything one Mull card draws, read in one trip to the worker.
@immutable
class WordEntry {
  const WordEntry(this.word, this.examples, this.synonyms);

  final DictionaryWord word;
  final List<String> examples;
  final List<String> synonyms;
}

/// The shipped dictionary, opened read-only (rule D3). Never written to by
/// the app; replaced wholesale on update. Nothing here touches user data and
/// nothing here shares a connection with [UserDatabase].
///
/// The indexed lookups are synchronous: each is well under a millisecond and
/// the screens call them inline. Anything that loops over many rows (search
/// per keystroke, quiz generation, a word import) goes through [compute],
/// which runs it on a long-lived worker isolate with its own connection.
class DictionaryDb {
  DictionaryDb._(this._db, this._path);

  final Database _db;

  /// The file behind [_db], or null for an in-memory test database. The
  /// worker isolate opens its own read-only connection to it.
  final String? _path;

  static DictionaryDb open(String path) =>
      DictionaryDb._(sqlite3.open(path, mode: OpenMode.readOnly), path);

  /// Test constructor over an in-memory database the test has populated.
  @visibleForTesting
  DictionaryDb.forTesting(this._db) : _path = null;

  void close() {
    _worker?.then((_DictionaryWorker w) => w.close());
    _worker = null;
    _db.close();
  }

  Future<_DictionaryWorker>? _worker;

  /// Runs [work] against this dictionary off the calling isolate and returns
  /// its result (which must be sendable: the model classes here all are). One
  /// worker per open dictionary, spawned on first use and kept, so its page
  /// cache stays warm between keystrokes. An in-memory test database has no
  /// file for a second connection, so there the work runs inline.
  ///
  /// Make [work] in a synchronous function: a closure created inside an
  /// `async` method captures that method's completer and cannot be sent.
  Future<T> compute<T>(T Function(DictionaryDb db) work) {
    final String? path = _path;
    if (path == null) return Future<T>.sync(() => work(this));
    return (_worker ??= _DictionaryWorker.spawn(path)).then(
      (_DictionaryWorker w) => w.run(work),
    );
  }

  /// Everything the search screen shows for one query, in one worker trip:
  /// the word ladder, the phrase scan, and the typo suggestion when the ladder
  /// came back empty.
  Future<SearchResults> searchAll(String query, {int limit = 30}) =>
      compute((DictionaryDb db) {
        final List<DictionaryWord> words = db.search(query, limit: limit);
        return SearchResults(
          words,
          db.searchIdioms(query, limit: limit),
          words.isEmpty ? db.suggestions(query) : const <DictionaryWord>[],
        );
      });

  String? meta(String key) {
    final ResultSet rs = _db.select(
      'SELECT value FROM meta WHERE key = ?',
      <Object>[key],
    );
    return rs.isEmpty ? null : rs.first['value'] as String;
  }

  String get version => meta('dict_version') ?? 'unknown';

  int get entryCount =>
      _db.select('SELECT count(*) AS n FROM words').first['n'] as int;

  int get headwordCount =>
      _db
              .select('SELECT count(DISTINCT headword_norm) AS n FROM words')
              .first['n']
          as int;

  int get phraseCount =>
      _db.select('SELECT count(*) AS n FROM phrases').first['n'] as int;

  int get idiomCount => phraseCount;

  static const String _cols =
      'word_key, headword, headword_norm, pos, sense_index, definition_short, '
      'definition_full, ipa, freq_rank, band, in_learning_set';

  DictionaryWord? byKey(String wordKey) {
    final ResultSet rs = _db.select(
      'SELECT $_cols FROM words WHERE word_key = ?',
      <Object>[wordKey],
    );
    return rs.isEmpty ? null : DictionaryWord._from(rs.first);
  }

  List<DictionaryWord> byKeys(Iterable<String> keys) {
    final List<String> list = keys.toList();
    if (list.isEmpty) return const <DictionaryWord>[];
    final String marks = List<String>.filled(list.length, '?').join(',');
    return _db
        .select('SELECT $_cols FROM words WHERE word_key IN ($marks)', list)
        .map(DictionaryWord._from)
        .toList();
  }

  /// Like [byKeys], but preserves [keys] order and supports >250 keys safely.
  List<DictionaryWord> byKeysInOrder(List<String> keys) {
    if (keys.isEmpty) return const <DictionaryWord>[];
    final Map<String, DictionaryWord> byKeyMap = <String, DictionaryWord>{};
    for (int i = 0; i < keys.length; i += 250) {
      final List<String> chunk = keys.sublist(i, min(i + 250, keys.length));
      for (final DictionaryWord w in byKeys(chunk)) {
        byKeyMap[w.wordKey] = w;
      }
    }
    return <DictionaryWord>[
      for (final String k in keys)
        if (byKeyMap[k] case final DictionaryWord w) w,
    ];
  }

  /// Whether any of [keys] is a word, without reading the rows.
  bool hasAnyWord(Iterable<String> keys) => _exists('words', 'word_key', keys);

  /// Whether any of [keys] is a phrase, without reading the rows.
  bool hasAnyPhrase(Iterable<String> keys) =>
      _exists('phrases', 'phrase_key', keys);

  /// 250 keys a query, as [_inChunks] does: an imported shelf can hold more
  /// than SQLite will bind (32,766), and it stops on the first chunk that
  /// answers, so a shelf whose first words are words costs one query.
  bool _exists(String table, String column, Iterable<String> keys) {
    final List<String> list = keys.toList();
    for (int i = 0; i < list.length; i += 250) {
      final List<String> chunk = list.sublist(i, min(i + 250, list.length));
      final String marks = List<String>.filled(chunk.length, '?').join(',');
      final bool hit = _db
          .select('SELECT 1 FROM $table WHERE $column IN ($marks) LIMIT 1', chunk)
          .isNotEmpty;
      if (hit) return true;
    }
    return false;
  }

  List<Phrase> phrasesByKeys(Iterable<String> keys) {
    final List<String> list = keys.toList();
    if (list.isEmpty) return const <Phrase>[];
    final String marks = List<String>.filled(list.length, '?').join(',');
    return _db
        .select(
          'SELECT $_phraseCols FROM phrases WHERE phrase_key IN ($marks)',
          list,
        )
        .map(Phrase._from)
        .toList();
  }

  /// Every sense of a headword, grouped by part of speech in dictionary order.
  List<DictionaryWord> senses(String headwordNorm) => _db
      .select(
        'SELECT $_cols FROM words WHERE headword_norm = ? ORDER BY id',
        <Object>[headwordNorm],
      )
      .map(DictionaryWord._from)
      .toList();

  List<String> examples(String wordKey) => _db
      .select(
        'SELECT text FROM examples WHERE word_key = ? ORDER BY id',
        <Object>[wordKey],
      )
      .map((Row r) => r['text'] as String)
      .toList();

  List<String> synonyms(String wordKey) => _db
      .select(
        'SELECT synonym FROM synonyms WHERE word_key = ? ORDER BY id',
        <Object>[wordKey],
      )
      .map((Row r) => r['synonym'] as String)
      .toList();

  List<String> antonyms(String wordKey) => _db
      .select(
        'SELECT antonym FROM antonyms WHERE word_key = ? ORDER BY id',
        <Object>[wordKey],
      )
      .map((Row r) => r['antonym'] as String)
      .toList();

  List<WordFamilyMember> wordFamily(String wordKey) => _db
      .select(
        'SELECT member_headword, member_pos FROM word_family WHERE word_key = ? ORDER BY id',
        <Object>[wordKey],
      )
      .map((Row r) => WordFamilyMember(r['member_headword'] as String, r['member_pos'] as String))
      .toList();

  /// The US spelling of a headword, if the dictionary carries one.
  String? usSpelling(String wordKey) {
    final ResultSet rs = _db.select(
      "SELECT alias_norm FROM aliases WHERE word_key = ? AND kind = 'us_spelling'",
      <Object>[wordKey],
    );
    return rs.isEmpty ? null : rs.first['alias_norm'] as String;
  }

  /// Rule D5. Exact, then prefix, then FTS, then trigram for typos. Results
  /// are deduplicated by headword so a word with four senses is one row.
  List<DictionaryWord> search(String query, {int limit = 30}) {
    final String q = normalise(query);
    if (q.isEmpty) return const <DictionaryWord>[];
    final Map<String, DictionaryWord> out = <String, DictionaryWord>{};

    void take(ResultSet rs) {
      for (final Row r in rs) {
        if (out.length >= limit) return;
        out.putIfAbsent(
          r['headword_norm'] as String,
          () => DictionaryWord._from(r),
        );
      }
    }

    // Exact headword, then an alias (US spelling, inflection) that resolves.
    take(
      _db.select(
        'SELECT $_cols FROM words WHERE headword_norm = ? AND sense_index = 1 '
        'ORDER BY id',
        <Object>[q],
      ),
    );
    take(
      _db.select(
        'SELECT w.$_colsW FROM aliases a JOIN words w ON w.word_key = a.word_key '
        'WHERE a.alias_norm = ? ORDER BY w.freq_rank',
        <Object>[q],
      ),
    );
    if (out.length < limit) {
      // A headword with several parts of speech is several sense-1 rows, so
      // fetch headroom for the dedupe: a common prefix must fill the page
      // here, or the FTS rung below scans every definition containing it.
      take(
        _db.select(
          'SELECT $_cols FROM words WHERE headword_norm > ? AND headword_norm < ? '
          'AND sense_index = 1 ORDER BY freq_rank LIMIT ?',
          <Object>[q, '$q￿', limit * 3],
        ),
      );
    }
    if (out.length < limit && q.length >= 3) {
      take(
        _db.select(
          'SELECT w.$_colsW FROM words_fts f JOIN words w ON w.id = f.rowid '
          'WHERE words_fts MATCH ? ORDER BY bm25(words_fts), w.freq_rank LIMIT ?',
          <Object>[_ftsQuery(q), limit],
        ),
      );
    }
    if (out.length < limit && q.length >= 3) {
      for (final DictionaryWord w in _fuzzy(q, limit - out.length)) {
        out.putIfAbsent(w.headwordNorm, () => w);
      }
    }
    return out.values.toList();
  }

  static const String _colsW =
      'word_key, w.headword, w.headword_norm, w.pos, w.sense_index, '
      'w.definition_short, w.definition_full, w.ipa, w.freq_rank, w.band, w.in_learning_set';

  /// A safe FTS5 query: every token quoted, prefix-matched, AND-ed.
  static String _ftsQuery(String q) => q
      .split(' ')
      .where((String t) => t.isNotEmpty)
      .map((String t) => '"$t"*')
      .join(' ');

  /// The single-word "Did you mean" candidate for a query with no results.
  String? suggest(String query) => suggestions(query, limit: 1).firstOrNull?.headword;

  /// "Did you mean": the headwords nearest to [query], one row per headword,
  /// closest and commonest first. The one answer for every no-result state
  /// (search, an arrival Mull does not have, an import row), so they agree.
  List<DictionaryWord> suggestions(String query, {int limit = 5}) =>
      _fuzzy(normalise(query), limit);

  /// The typo rung. Any trigram of the query pulls a candidate from the
  /// trigram index; candidates are then ranked by Damerau-Levenshtein
  /// distance to the query, then frequency, and only near misses survive.
  List<DictionaryWord> _fuzzy(String q, int limit) {
    if (q.length < 3 || limit <= 0) return const <DictionaryWord>[];
    final Set<String> grams = <String>{
      for (int i = 0; i + 3 <= q.length; i++) q.substring(i, i + 3),
    };
    final String match = grams.map((String g) => '"$g"').join(' OR ');
    final ResultSet rs = _db.select(
      'SELECT w.$_colsW FROM words_trigram t JOIN words w ON w.id = t.rowid '
      'WHERE words_trigram MATCH ? AND w.sense_index = 1 '
      'ORDER BY bm25(words_trigram), w.freq_rank LIMIT 300',
      <Object>[match],
    );
    final int tolerance = q.length <= 5 ? 1 : 2;
    final List<(int, DictionaryWord)> scored = <(int, DictionaryWord)>[];
    for (final Row r in rs) {
      final DictionaryWord w = DictionaryWord._from(r);
      final int d = _editDistance(q, w.headwordNorm);
      if (d <= tolerance) scored.add((d, w));
    }
    scored.sort(
      ((int, DictionaryWord) a, (int, DictionaryWord) b) => a.$1 != b.$1
          ? a.$1.compareTo(b.$1)
          : a.$2.freqRank.compareTo(b.$2.freqRank),
    );
    return scored.take(limit).map(((int, DictionaryWord) e) => e.$2).toList();
  }

  /// Damerau-Levenshtein (optimal string alignment): a transposition costs 1.
  static int _editDistance(String a, String b) {
    final List<List<int>> d = List<List<int>>.generate(
      a.length + 1,
      (int i) => List<int>.filled(b.length + 1, 0),
    );
    for (int i = 0; i <= a.length; i++) {
      d[i][0] = i;
    }
    for (int j = 0; j <= b.length; j++) {
      d[0][j] = j;
    }
    for (int i = 1; i <= a.length; i++) {
      for (int j = 1; j <= b.length; j++) {
        final int cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        int v = d[i - 1][j - 1] + cost;
        if (d[i - 1][j] + 1 < v) v = d[i - 1][j] + 1;
        if (d[i][j - 1] + 1 < v) v = d[i][j - 1] + 1;
        if (i > 1 &&
            j > 1 &&
            a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
            a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1) &&
            d[i - 2][j - 2] + 1 < v) {
          v = d[i - 2][j - 2] + 1;
        }
        d[i][j] = v;
      }
    }
    return d[a.length][b.length];
  }

  static const String _phraseCols =
      'phrase_key, phrase, phrase_norm, type, meaning, usage_note, example, '
      'register, origin, attribution, source_language, slot_pattern, freq_rank, in_learning_set';

  List<Phrase> searchPhrases(String query, {int limit = 30}) {
    final String q = normalise(query);
    if (q.isEmpty) return const <Phrase>[];
    return _db
        .select(
          'SELECT $_phraseCols FROM phrases '
          "WHERE phrase_norm LIKE '%' || ? || '%' ORDER BY length(phrase_norm) LIMIT ?",
          <Object>[q, limit],
        )
        .map(Phrase._from)
        .toList();
  }

  List<Idiom> searchIdioms(String query, {int limit = 30}) {
    final String q = normalise(query);
    if (q.isEmpty) return const <Idiom>[];
    return _db
        .select(
          'SELECT phrase_key AS idiom_key, phrase, meaning, example, register FROM phrases '
          "WHERE phrase_norm LIKE '%' || ? || '%' ORDER BY length(phrase_norm) LIMIT ?",
          <Object>[q, limit],
        )
        .map(_idiomFrom)
        .toList();
  }

  List<Collection> collections() => _db
      .select(
        'SELECT c.id, c.slug, c.title, c.description, c.kind, c.band, c.icon, '
        'c.sort_order, (SELECT count(*) FROM collection_words cw WHERE cw.collection_id = c.id) AS n '
        // The pairs kind needs a two-word card the app does not have yet.
        "FROM collections c WHERE c.kind != 'pairs' ORDER BY c.sort_order",
      )
      .map(
        (Row r) => Collection(
          id: r['id'] as int,
          slug: r['slug'] as String,
          title: r['title'] as String,
          description: r['description'] as String,
          kind: r['kind'] as String,
          band: r['band'] as String?,
          icon: r['icon'] as String?,
          sortOrder: r['sort_order'] as int,
          wordCount: r['n'] as int,
        ),
      )
      .toList();

  /// Word keys of every collection in [slugs], deduplicated, in position order.
  List<String> collectionWordKeys(Iterable<String> slugs) {
    final List<String> list = slugs.toList();
    if (list.isEmpty) return const <String>[];
    final String marks = List<String>.filled(list.length, '?').join(',');
    return _db
        .select(
          'SELECT DISTINCT cw.word_key FROM collection_words cw '
          'JOIN collections c ON c.id = cw.collection_id '
          'WHERE c.slug IN ($marks) ORDER BY cw.position',
          list,
        )
        .map((Row r) => r['word_key'] as String)
        .toList();
  }

  /// One batch of Mull cards, off the UI isolate.
  ///
  /// Three indexed queries per card: thirty of them is ninety round trips
  /// and 3 ms of synchronous sqlite, which is a dropped frame on the card
  /// the user is already reading. Keys with no row are skipped, so the
  /// result can be shorter than [keys].
  Future<List<WordEntry>> wordEntries(List<String> keys) =>
      compute((DictionaryDb db) => <WordEntry>[
        for (final String k in keys)
          if (db.byKey(k) case final DictionaryWord w)
            WordEntry(w, db.examples(k), db.synonyms(k)),
      ]);

  /// [collectionWordKeys] off the UI isolate: a mix over every band reads
  /// 5,151 keys, which is 3 ms in the frame that asks for them.
  Future<List<String>> collectionWordKeysAsync(Iterable<String> slugs) {
    final List<String> list = slugs.toList();
    return compute((DictionaryDb db) => db.collectionWordKeys(list));
  }

  /// One shelf's rows, off the UI isolate and 250 keys a query.
  ///
  /// A 1,600-word shelf costs 13.7 ms of synchronous sqlite to materialise
  /// and an imported one can hold more keys than SQLite will bind, so this
  /// never runs inline. [idiomSlug] is set only for an idiom collection,
  /// whose members are phrase keys the word tables do not answer for.
  Future<ShelfRows> shelfRows(List<String> keys, {String? idiomSlug}) =>
      compute((DictionaryDb db) {
        final List<DictionaryWord> words = <DictionaryWord>[];
        final List<Phrase> phrases = <Phrase>[];
        for (int i = 0; i < keys.length; i += 250) {
          final List<String> chunk = keys.sublist(i, min(i + 250, keys.length));
          words.addAll(db.byKeys(chunk));
          phrases.addAll(db.phrasesByKeys(chunk));
        }
        return ShelfRows(
          words,
          phrases,
          words.isEmpty && phrases.isEmpty && idiomSlug != null
              ? db.collectionIdioms(idiomSlug)
              : const <Idiom>[],
        );
      });

  /// Every collection's word keys in one trip to the worker, in position
  /// order, keyed by slug.
  ///
  /// The map is what counts and progress are derived from, so it is read
  /// whole; reading it 27 queries at a time on the UI isolate cost 22 ms in
  /// whichever `build()` touched it first. The closure is built here, in a
  /// synchronous method, because one made inside an `async` method captures
  /// that method's completer and cannot be sent.
  Future<Map<String, List<String>>> collectionKeysBySlug() =>
      compute((DictionaryDb db) {
        final Map<String, List<String>> out = <String, List<String>>{};
        for (final Row r in db._db.select(
          'SELECT c.slug AS slug, cw.word_key AS word_key '
          'FROM collection_words cw JOIN collections c ON c.id = cw.collection_id '
          "WHERE c.kind != 'pairs' ORDER BY c.slug, cw.position",
        )) {
          (out[r['slug'] as String] ??= <String>[]).add(r['word_key'] as String);
        }
        return out;
      });

  /// The inflections the dictionary knows for a word (plural, past...).
  List<String> inflections(String wordKey) => _db
      .select(
        "SELECT alias_norm FROM aliases WHERE word_key = ? AND kind = 'inflection' ORDER BY alias_norm",
        <Object>[wordKey],
      )
      .map((Row r) => r['alias_norm'] as String)
      .toList();

  /// Members of a phrase collection, in position order.
  List<Phrase> collectionPhrases(String slug) => _db
      .select(
        'SELECT p.$_phraseCols FROM collection_words cw '
        'JOIN collections c ON c.id = cw.collection_id '
        'JOIN phrases p ON p.phrase_key = cw.word_key '
        'WHERE c.slug = ? ORDER BY cw.position',
        <Object>[slug],
      )
      .map(Phrase._from)
      .toList();

  /// Members of an idiom collection, in position order. For kind = idiom,
  /// `collection_words.word_key` holds an `idiom_key` / `phrase_key`.
  List<Idiom> collectionIdioms(String slug) => _db
      .select(
        'SELECT p.phrase_key AS idiom_key, p.phrase, p.meaning, p.example, p.register FROM collection_words cw '
        'JOIN collections c ON c.id = cw.collection_id '
        'JOIN phrases p ON p.phrase_key = cw.word_key '
        'WHERE c.slug = ? ORDER BY cw.position',
        <Object>[slug],
      )
      .map(_idiomFrom)
      .toList();

  /// Look up a phrase by key. If [key] matches a legacy idiom key
  /// `{phrase_norm}|idiom|1`, it resolves by phrase_norm to the canonical phrase.
  Phrase? phraseByKey(String key) {
    final ResultSet rs = _db.select(
      'SELECT $_phraseCols FROM phrases WHERE phrase_key = ?',
      <Object>[key],
    );
    if (rs.isNotEmpty) return Phrase._from(rs.first);
    if (key.contains('|')) {
      final String norm = key.split('|').first;
      final ResultSet byNorm = _db.select(
        'SELECT $_phraseCols FROM phrases WHERE phrase_norm = ? LIMIT 1',
        <Object>[norm],
      );
      if (byNorm.isNotEmpty) return Phrase._from(byNorm.first);
    }
    return null;
  }

  Idiom? idiomByKey(String key) {
    final Phrase? p = phraseByKey(key);
    if (p == null) return null;
    return Idiom(
      idiomKey: p.phraseKey,
      phrase: p.phrase,
      meaning: p.meaning,
      example: p.example,
      register: p.register,
    );
  }

  static Idiom _idiomFrom(Row r) => Idiom(
    idiomKey: r['idiom_key'] as String,
    phrase: r['phrase'] as String,
    meaning: r['meaning'] as String,
    example: r['example'] as String?,
    register: r['register'] as String,
  );

  /// Members of one collection, in position order.
  List<DictionaryWord> collectionWords(String slug) => _db
      .select(
        'SELECT w.$_colsW FROM collection_words cw '
        'JOIN collections c ON c.id = cw.collection_id '
        'JOIN words w ON w.word_key = cw.word_key '
        'WHERE c.slug = ? ORDER BY cw.position',
        <Object>[slug],
      )
      .map(DictionaryWord._from)
      .toList();

  static final RegExp _wotdInappropriatePattern = RegExp(
    r'\b(adultery|anal|anus|aphrodisiac|bastard|bestiality|bitch|buggery|castrate|chlamydia|'
    r'clitoris|cock|copulate|cunt|dick|ejaculate|ejaculation|erotic|faggot|fetish|fuck|'
    r'geld|genital|genitals|genocide|horny|incest|intercourse|kike|lewd|libido|'
    r'malignancy|masturbate|masturbation|metastasis|molest|nigger|orgasm|paedophile|'
    r'pedophile|penis|phallus|porn|pornography|prostitute|prostitution|pussy|rape|'
    r'raping|rapist|raunchy|rectum|scrotum|semen|sex|sexual|shit|slut|sodomy|spastic|'
    r'suicide|testicle|testicles|toxoplasmosis|ulcerative|vagina|venereal|vulva|whore)\b'
    r'|\((?:vulgar|offensive|derogatory|taboo|obscene)\b',
    caseSensitive: false,
  );

  static bool isAppropriateForWotd({
    required String headwordNorm,
    required String definitionShort,
    required String definitionFull,
  }) {
    final String combined = '$headwordNorm $definitionShort $definitionFull'.trim();
    if (definitionShort.trim().isEmpty && definitionFull.trim().isEmpty) {
      return false;
    }
    return !_wotdInappropriatePattern.hasMatch(combined);
  }

  String? _wotdCacheSig;
  List<String> _wotdCachePool = const <String>[];

  /// Word keys eligible for Word of the Day across the selected shelves.
  /// Built-in word shelves (`band` and `topic`, never `idiom` or `pairs`) are
  /// included unless listed in [excludedBuiltinSlugs]. [extraWordKeys] come
  /// from enabled user shelves and are filtered against `words` so idioms and
  /// phrases are never selected. Appropriate entries are preferred whenever at
  /// least one clean candidate exists.
  List<String> wordOfTheDayPool({
    Set<String> excludedBuiltinSlugs = const <String>{},
    Iterable<String> extraWordKeys = const <String>[],
  }) {
    final List<String> sortedExcluded = excludedBuiltinSlugs.toList()..sort();
    final List<String> sortedExtra = extraWordKeys.toSet().toList()..sort();
    final String sig = '${sortedExcluded.join(',')}|${sortedExtra.join(',')}';
    if (_wotdCacheSig == sig) return _wotdCachePool;

    final List<String> clean = <String>[];
    final List<String> fallback = <String>[];
    final Set<String> seenClean = <String>{};
    final Set<String> seenAll = <String>{};

    void consider(Row r) {
      final String wk = r['word_key'] as String;
      if (!seenAll.add(wk)) return;
      fallback.add(wk);
      if (isAppropriateForWotd(
        headwordNorm: r['headword_norm'] as String,
        definitionShort: r['definition_short'] as String,
        definitionFull: r['definition_full'] as String,
      )) {
        if (seenClean.add(wk)) clean.add(wk);
      }
    }

    final String notIn = sortedExcluded.isEmpty
        ? ''
        : ' AND c.slug NOT IN (${List<String>.filled(sortedExcluded.length, '?').join(',')})';
    final ResultSet builtIn = _db.select(
      'SELECT DISTINCT w.word_key, w.headword_norm, w.definition_short, w.definition_full '
      'FROM collection_words cw '
      'JOIN collections c ON c.id = cw.collection_id '
      'JOIN words w ON w.word_key = cw.word_key '
      "WHERE c.kind IN ('band', 'topic')$notIn "
      'ORDER BY c.sort_order, cw.position',
      sortedExcluded,
    );
    for (final Row r in builtIn) {
      consider(r);
    }

    for (int i = 0; i < sortedExtra.length; i += 250) {
      final List<String> chunk = sortedExtra.sublist(i, min(i + 250, sortedExtra.length));
      final String marks = List<String>.filled(chunk.length, '?').join(',');
      final ResultSet rs = _db.select(
        'SELECT word_key, headword_norm, definition_short, definition_full '
        'FROM words WHERE word_key IN ($marks) ORDER BY word_key',
        chunk,
      );
      for (final Row r in rs) {
        consider(r);
      }
    }

    _wotdCacheSig = sig;
    _wotdCachePool = clean.isNotEmpty ? clean : fallback;
    return _wotdCachePool;
  }

  /// Picks one word for [date] from [pool] using a deterministic coprime stride
  /// so every word in the pool is visited once before repeating.
  DictionaryWord? wordOfTheDayFromPool(List<String> pool, DateTime date) {
    if (pool.isEmpty) return null;
    final int day = date.difference(DateTime(2026)).inDays;
    int stride = pool.length <= 2 ? 1 : 7919;
    while (stride > 1 && stride.gcd(pool.length) != 1) {
      stride--;
    }
    final int index = ((day * stride) % pool.length + pool.length) % pool.length;
    return byKey(pool[index]);
  }

  /// One word a day for [date] from the enabled shelves.
  DictionaryWord? wordOfTheDay(
    DateTime date, {
    Set<String> excludedBuiltinSlugs = const <String>{},
    Iterable<String> extraWordKeys = const <String>[],
  }) {
    final List<String> pool = wordOfTheDayPool(
      excludedBuiltinSlugs: excludedBuiltinSlugs,
      extraWordKeys: extraWordKeys,
    );
    return wordOfTheDayFromPool(pool, date);
  }

  List<String>? _phraseOfDayPool;

  /// One phrase or idiom a day, deterministic per calendar day and cycling
  /// through the clean learning-set pool before repeating.
  Phrase? phraseOfTheDay(DateTime date) {
    final List<String> pool = _phraseOfDayPool ??= _loadPhraseOfDayPool();
    if (pool.isEmpty) return null;
    final int day = date.difference(DateTime(2026)).inDays;
    int stride = pool.length <= 2 ? 1 : 7919;
    while (stride > 1 && stride.gcd(pool.length) != 1) {
      stride--;
    }
    final int index = ((day * stride) % pool.length + pool.length) % pool.length;
    return phraseByKey(pool[index]);
  }

  List<String> _loadPhraseOfDayPool() {
    ResultSet rs = _db.select(
      'SELECT phrase_key, phrase_norm, meaning, usage_note '
      'FROM phrases WHERE in_learning_set = 1 ORDER BY freq_rank, phrase_key',
    );
    if (rs.isEmpty) {
      rs = _db.select(
        'SELECT phrase_key, phrase_norm, meaning, usage_note '
        'FROM phrases ORDER BY freq_rank, phrase_key',
      );
    }
    final List<String> clean = <String>[];
    final List<String> fallback = <String>[];
    for (final Row r in rs) {
      final String pk = r['phrase_key'] as String;
      fallback.add(pk);
      if (isAppropriateForWotd(
        headwordNorm: r['phrase_norm'] as String,
        definitionShort: r['meaning'] as String,
        definitionFull: (r['usage_note'] as String?) ?? '',
      )) {
        clean.add(pk);
      }
    }
    return clean.isNotEmpty ? clean : fallback;
  }

  /// The wider learning set used only when a shelf cannot supply three fair
  /// quiz distractors. It remains local and read-only.
  List<DictionaryWord> quizCandidates() => _db
      .select(
        'SELECT $_cols FROM words WHERE in_learning_set = 1 AND sense_index = 1',
      )
      .map(DictionaryWord._from)
      .toList();

  /// [batchMatchWords] off the calling isolate. The trigram step costs tens
  /// of milliseconds per unmatched word, so a shared paragraph or a pasted
  /// table full of names would otherwise block the UI thread for seconds.
  Future<List<WordMatch>> matchWords(
    List<({String word, String? definition})> rows,
  ) => compute((DictionaryDb db) => db.batchMatchWords(rows));

  /// What a selected string is, for "Define": the first sense of a headword
  /// by exact then alias (US spellings, plurals, inflections), then, with
  /// [phrases], a phrase entry, then, with [lemma], a single word whose
  /// stem is a real headword ("angered" is "anger"). Never the trigram
  /// fuzzy step, so a typo cannot define a different word. At most four
  /// indexed point queries, so it may run on the calling isolate. Shares its
  /// steps with [batchMatchWords].
  ({DictionaryWord? word, Idiom? idiom}) resolveSelection(
    String text, {
    bool phrases = false,
    bool lemma = false,
  }) {
    const ({DictionaryWord? word, Idiom? idiom}) none = (word: null, idiom: null);
    final String n = normalise(text);
    if (n.isEmpty) return none;
    DictionaryWord? w = _byHeadwordNorm(<String>[n])[n] ?? _byAliasNorm(<String>[n])[n];
    if (w != null) return (word: w, idiom: null);
    if (phrases) {
      final ResultSet rs = _db.select(
        'SELECT $_phraseCols FROM phrases WHERE phrase_norm = ? LIMIT 1',
        <Object>[n],
      );
      if (rs.isNotEmpty) {
        final Phrase p = Phrase._from(rs.first);
        return (
          word: null,
          idiom: Idiom(
            idiomKey: p.phraseKey,
            phrase: p.phrase,
            meaning: p.meaning,
            example: p.example,
            register: p.register,
          ),
        );
      }
    }
    if (lemma && !n.contains(' ')) {
      final List<String> forms = _candidateLemmas(n);
      final Map<String, DictionaryWord> byForm = _byHeadwordNorm(forms);
      for (final MapEntry<String, DictionaryWord> e in _byAliasNorm(forms).entries) {
        byForm.putIfAbsent(e.key, () => e.value);
      }
      for (final String f in forms) {
        w = byForm[f];
        if (w != null) return (word: w, idiom: null);
      }
    }
    return none;
  }

  /// The matching pipeline for a word import, in order, stopping at the
  /// first hit: exact on `headword_norm`, alias (US spellings, plurals,
  /// inflections), lemma (a rough stem retried through both), trigram fuzzy
  /// for typos, then unmatched. Exact and alias hits are automatic; lemma
  /// and fuzzy hits are near matches the user confirms. The indexed steps
  /// are one batched query per 250 words; the fuzzy step is one query per
  /// word still missing, which is why callers go through [matchWords].
  List<WordMatch> batchMatchWords(List<({String word, String? definition})> rows) {
    if (rows.isEmpty) return const <WordMatch>[];
    final Map<String, String> norms = <String, String>{
      for (final ({String word, String? definition}) r in rows)
        r.word: normalise(r.word),
    };
    final List<String> wanted = norms.values
        .where((String n) => n.isNotEmpty)
        .toSet()
        .toList();

    // 1 and 2: exact, then alias, for whatever is still missing.
    final Map<String, DictionaryWord> direct = _byHeadwordNorm(wanted);
    direct.addAll(
      _byAliasNorm(
        wanted.where((String n) => !direct.containsKey(n)).toList(),
      ),
    );

    // 3: lemmatise the rest and retry 1 and 2 on the candidates.
    final Map<String, List<String>> lemmas = <String, List<String>>{
      for (final String n in wanted)
        if (!direct.containsKey(n)) n: _candidateLemmas(n),
    };
    final List<String> lemmaForms = lemmas.values.expand((List<String> l) => l).toSet().toList();
    final Map<String, DictionaryWord> byLemma = _byHeadwordNorm(lemmaForms);
    byLemma.addAll(
      _byAliasNorm(
        lemmaForms.where((String n) => !byLemma.containsKey(n)).toList(),
      ),
    );
    final Map<String, DictionaryWord> near = <String, DictionaryWord>{
      for (final MapEntry<String, List<String>> e in lemmas.entries)
        for (final String lemma in e.value)
          if (byLemma[lemma] case final DictionaryWord w) e.key: w,
    };

    // 4: trigram fuzzy, one query per remaining word.
    for (final String n in lemmas.keys) {
      if (near.containsKey(n) || n.length < 3) continue;
      final List<DictionaryWord> hits = _fuzzy(n, 1);
      if (hits.isNotEmpty) near[n] = hits.first;
    }

    return <WordMatch>[
      for (final ({String word, String? definition}) r in rows)
        WordMatch(
          rawWord: r.word,
          word: direct[norms[r.word]] ?? near[norms[r.word]],
          isNearMatch: !direct.containsKey(norms[r.word]) && near.containsKey(norms[r.word]),
          pastedDefinition: r.definition,
        ),
    ];
  }

  /// First sense of each headword in [norms], by `headword_norm`.
  Map<String, DictionaryWord> _byHeadwordNorm(List<String> norms) => _inChunks(
    norms,
    (String marks) =>
        'SELECT $_cols FROM words WHERE headword_norm IN ($marks) '
        'AND sense_index = 1 ORDER BY freq_rank',
    'headword_norm',
  );

  /// The word each alias in [norms] points at, by `alias_norm`.
  Map<String, DictionaryWord> _byAliasNorm(List<String> norms) => _inChunks(
    norms,
    (String marks) =>
        'SELECT a.alias_norm, w.$_colsW FROM aliases a '
        'JOIN words w ON w.word_key = a.word_key '
        'WHERE a.alias_norm IN ($marks) ORDER BY w.freq_rank',
    'alias_norm',
  );

  /// Runs [sql] over [keys] 250 at a time (SQLite's bind limit is 999) and
  /// keeps the first, best-ranked row per [keyColumn].
  Map<String, DictionaryWord> _inChunks(
    List<String> keys,
    String Function(String marks) sql,
    String keyColumn,
  ) {
    final Map<String, DictionaryWord> out = <String, DictionaryWord>{};
    for (int i = 0; i < keys.length; i += 250) {
      final List<String> chunk = keys.sublist(i, min(i + 250, keys.length));
      final String marks = List<String>.filled(chunk.length, '?').join(',');
      for (final Row r in _db.select(sql(marks), chunk)) {
        out.putIfAbsent(r[keyColumn] as String, () => DictionaryWord._from(r));
      }
    }
    return out;
  }

  static List<String> _candidateLemmas(String s) {
    final List<String> candidates = <String>[];
    void add(String c) {
      if (c.length >= 2 && c != s && !candidates.contains(c)) candidates.add(c);
    }

    if (s.endsWith('ies') && s.length > 3) {
      add('${s.substring(0, s.length - 3)}y');
    }
    if (s.endsWith('es') && s.length > 3) {
      add(s.substring(0, s.length - 2));
      add(s.substring(0, s.length - 1));
    }
    if (s.endsWith('s') && !s.endsWith('ss') && s.length > 2) {
      add(s.substring(0, s.length - 1));
    }
    if (s.endsWith('ed') && s.length > 3) {
      add(s.substring(0, s.length - 2));
      add(s.substring(0, s.length - 1));
      // double consonant: hopped -> hop
      if (s.length > 4 && s[s.length - 3] == s[s.length - 4]) {
        add(s.substring(0, s.length - 3));
      }
    }
    if (s.endsWith('ing') && s.length > 4) {
      add(s.substring(0, s.length - 3));
      add('${s.substring(0, s.length - 3)}e');
      // double consonant: running -> run
      if (s.length > 5 && s[s.length - 4] == s[s.length - 5]) {
        add(s.substring(0, s.length - 4));
      }
    }
    if (s.endsWith('ly') && s.length > 3) {
      add(s.substring(0, s.length - 2));
      add('${s.substring(0, s.length - 2)}le');
    }
    if (s.endsWith('er') && s.length > 3) {
      add(s.substring(0, s.length - 2));
      add(s.substring(0, s.length - 1));
    }
    if (s.endsWith('est') && s.length > 4) {
      add(s.substring(0, s.length - 3));
      add(s.substring(0, s.length - 2));
    }
    if (s.endsWith('ence') && s.length > 4) {
      add('${s.substring(0, s.length - 4)}ent');
    }
    if (s.endsWith('ance') && s.length > 4) {
      add('${s.substring(0, s.length - 4)}ant');
    }
    return candidates;
  }

  /// The same normalisation the build pipeline applies to `headword_norm`:
  /// lowercase, diacritics stripped, punctuation removed, whitespace collapsed.
  static String normalise(String s) {
    final StringBuffer b = StringBuffer();
    for (final int cu in s.toLowerCase().runes) {
      final String ch = String.fromCharCode(cu);
      final String? plain = _diacritics[ch];
      if (plain != null) {
        b.write(plain);
      } else if (ch == '-') {
        b.write(' ');
      } else if ((cu >= 0x61 && cu <= 0x7a) ||
          (cu >= 0x30 && cu <= 0x39) ||
          cu == 0x20) {
        b.write(ch);
      }
    }
    return b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static const Map<String, String> _diacritics = <String, String>{
    'à': 'a',
    'á': 'a',
    'â': 'a',
    'ã': 'a',
    'ä': 'a',
    'å': 'a',
    'æ': 'ae',
    'ç': 'c',
    'è': 'e',
    'é': 'e',
    'ê': 'e',
    'ë': 'e',
    'ì': 'i',
    'í': 'i',
    'î': 'i',
    'ï': 'i',
    'ñ': 'n',
    'ò': 'o',
    'ó': 'o',
    'ô': 'o',
    'õ': 'o',
    'ö': 'o',
    'ø': 'o',
    'œ': 'oe',
    'ù': 'u',
    'ú': 'u',
    'û': 'u',
    'ü': 'u',
    'ý': 'y',
    'ÿ': 'y',
    'ß': 'ss',
  };
}

/// The isolate behind [DictionaryDb.compute]: one read-only connection, one
/// request at a time in arrival order, closures sent over the port.
class _DictionaryWorker {
  _DictionaryWorker._(this._isolate, this._replies) {
    _replies.listen((Object? message) {
      // The worker's first message is the port to send it work on.
      if (message is SendPort) {
        _requests.complete(message);
        return;
      }
      final (int id, Object? value, Object? error) =
          message! as (int, Object?, Object?);
      final Completer<Object?> c = _pending.remove(id)!;
      error == null ? c.complete(value) : c.completeError(error);
    });
  }

  final Isolate _isolate;
  final ReceivePort _replies;
  final Completer<SendPort> _requests = Completer<SendPort>();
  final Map<int, Completer<Object?>> _pending = <int, Completer<Object?>>{};
  int _nextId = 0;

  static Future<_DictionaryWorker> spawn(String path) async {
    final ReceivePort replies = ReceivePort();
    final Isolate isolate = await Isolate.spawn(
      _main,
      (path, replies.sendPort),
      debugName: 'dictionary worker',
    );
    final _DictionaryWorker w = _DictionaryWorker._(isolate, replies);
    await w._requests.future;
    return w;
  }

  Future<T> run<T>(T Function(DictionaryDb db) work) async {
    final int id = _nextId++;
    final Completer<Object?> c = Completer<Object?>();
    _pending[id] = c;
    (await _requests.future).send((id, work));
    return (await c.future) as T;
  }

  void close() {
    _replies.close();
    _isolate.kill();
  }

  static void _main((String, SendPort) args) {
    final (String path, SendPort replies) = args;
    final DictionaryDb db = DictionaryDb.open(path);
    final ReceivePort requests = ReceivePort();
    replies.send(requests.sendPort);
    requests.listen((Object? message) {
      final (int id, Object? Function(DictionaryDb) work) =
          message! as (int, Object? Function(DictionaryDb));
      try {
        replies.send((id, work(db), null));
      } catch (e) {
        // Exceptions are not always sendable; the message is.
        replies.send((id, null, '$e'));
      }
    });
  }
}
