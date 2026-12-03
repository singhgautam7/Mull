import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'user_db.g.dart';

/// Rule D4: user data references a word by its stable string key,
/// `{headword_norm}|{pos}|{sense_index}`, never by a dictionary row id.

@DataClassName('Bookmark')
class Bookmarks extends Table {
  TextColumn get wordKey => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{wordKey};
}

@TableIndex(name: 'idx_notes_updated', columns: <Symbol>{#updatedAt})
@DataClassName('Note')
class Notes extends Table {
  TextColumn get wordKey => text()();
  TextColumn get body => text()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{wordKey};
}

/// The lists model before schema 3, with [Bookmarks]. Retained, unread,
/// until the migration into [UserCollections] has proven itself on real
/// installs; dropped a release later.
@DataClassName('WordList')
class WordLists extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 80)();

  /// An index into `MullColors.tags`, or null for the theme accent.
  IntColumn get color => integer().nullable()();
  BoolColumn get isReading => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
}

@DataClassName('ListWord')
class ListWords extends Table {
  IntColumn get listId =>
      integer().references(WordLists, #id, onDelete: KeyAction.cascade)();
  TextColumn get wordKey => text()();
  IntColumn get position => integer().withDefault(const Constant(0))();
  DateTimeColumn get addedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{listId, wordKey};
}

/// Every collection the user owns, as one model. `system` rows (Bookmarks,
/// From my reading) are auto-populated and cannot be deleted; `user` rows are
/// created by the user. Built-in bands and topics live in the dictionary and
/// are joined to these by the provider layer, never here (rule D3).
@DataClassName('UserCollection')
class UserCollections extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// The stable id every screen and every mix source uses: `bookmarks`,
  /// `reading`, or `u{n}` for a user collection.
  TextColumn get slug => text().unique()();

  /// system | user
  TextColumn get kind => text()();
  TextColumn get name => text().withLength(min: 1, max: 80)();

  /// An index into `MullColors.tags`, or null for the theme accent.
  IntColumn get color => integer().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  /// A stable id from `ShelfIcons` (never a code point), or null.
  TextColumn get icon => text().nullable()();
  TextColumn get note => text().nullable()();
}

@TableIndex(name: 'idx_collection_words_key', columns: <Symbol>{#wordKey})
@DataClassName('UserCollectionWord')
class UserCollectionWords extends Table {
  IntColumn get collectionId =>
      integer().references(UserCollections, #id, onDelete: KeyAction.cascade)();
  TextColumn get wordKey => text()();
  IntColumn get position => integer().withDefault(const Constant(0))();
  DateTimeColumn get addedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{collectionId, wordKey};
}

/// One row per word the user has dwelt on. The whole spaced repetition
/// state: a count and a last-seen time, nothing more.
@TableIndex(name: 'idx_seen_count_last', columns: <Symbol>{#seenCount, #lastSeenAt})
@DataClassName('SeenWord')
class Seen extends Table {
  TextColumn get wordKey => text()();
  IntColumn get seenCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get firstSeenAt => dateTime()();
  DateTimeColumn get lastSeenAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{wordKey};
}

/// Append-only log behind Stats: words seen per day, time-of-day heatmap.
@TableIndex(name: 'idx_seen_events_at', columns: <Symbol>{#at})
@DataClassName('SeenEvent')
class SeenEvents extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get wordKey => text()();
  DateTimeColumn get at => dateTime()();
}

@TableIndex(name: 'idx_recent_searches_at', columns: <Symbol>{#at})
@DataClassName('RecentSearch')
class RecentSearches extends Table {
  TextColumn get query => text()();
  DateTimeColumn get at => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{query};
}

/// Words opened from a search result: Home's "Recently looked up".
@TableIndex(name: 'idx_recent_lookups_at', columns: <Symbol>{#at})
@DataClassName('RecentLookup')
class RecentLookups extends Table {
  TextColumn get wordKey => text()();
  DateTimeColumn get at => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{wordKey};
}

/// Chronological log of words and phrases the user explicitly opened.
@TableIndex(name: 'idx_word_history_opened', columns: <Symbol>{#openedAt, #id})
@DataClassName('WordHistoryEntry')
class WordHistory extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get wordKey => text()();
  DateTimeColumn get openedAt => dateTime()();
}

/// A mix is a query over collections plus a rule about seen words. It is
/// what the Mull tab plays; it never plays a collection directly.
@DataClassName('Mix')
class Mixes extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().withLength(min: 1, max: 80)();
  BoolColumn get isPreset => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
}

@DataClassName('MixSource')
class MixSources extends Table {
  IntColumn get mixId =>
      integer().references(Mixes, #id, onDelete: KeyAction.cascade)();
  TextColumn get collectionSlug => text()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{mixId, collectionSlug};
}

@DataClassName('MixSetting')
class MixSettings extends Table {
  IntColumn get mixId =>
      integer().references(Mixes, #id, onDelete: KeyAction.cascade)();

  /// unseen_only | light | mixed | review_only
  TextColumn get seenPolicy => text()();
  BoolColumn get shuffle => boolean().withDefault(const Constant(true))();
  BoolColumn get includeBookmarkedOnly =>
      boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{mixId};
}

/// Context captured from Android text processing or sharing. Contexts are
/// private user text and are deliberately separate from curated examples.
@TableIndex(name: 'idx_word_contexts_key', columns: <Symbol>{#wordKey, #capturedAt})
@DataClassName('WordContext')
class WordContexts extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get wordKey => text()();
  TextColumn get contextText => text()();
  DateTimeColumn get capturedAt => dateTime()();
  TextColumn get sourceHint => text().nullable()();
}

/// A completed or abandoned quiz belongs to a shelf, never the other way
/// around. Keeping the shelf slug as text also supports shipped shelves.
@TableIndex(name: 'idx_quiz_sessions_started', columns: <Symbol>{#startedAt, #id})
@DataClassName('QuizSession')
class QuizSessions extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get collectionSlug => text()();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get completedAt => dateTime().nullable()();
  IntColumn get questionCount => integer()();
  IntColumn get correctCount => integer().withDefault(const Constant(0))();
  BoolColumn get wasAbandoned => boolean().withDefault(const Constant(false))();
}

@TableIndex(name: 'idx_quiz_answers_session', columns: <Symbol>{#sessionId})
@TableIndex(name: 'idx_quiz_answers_word_time', columns: <Symbol>{#wordKey, #answeredAt})
@DataClassName('QuizAnswer')
class QuizAnswers extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get sessionId =>
      integer().references(QuizSessions, #id, onDelete: KeyAction.cascade)();
  TextColumn get wordKey => text()();
  TextColumn get questionType => text()();
  BoolColumn get wasCorrect => boolean()();
  TextColumn get chosenKey => text().nullable()();
  DateTimeColumn get answeredAt => dateTime()();
}

@DataClassName('CollectionStat')
class CollectionStats extends Table {
  TextColumn get collectionSlug => text()();
  IntColumn get timesOpened => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastOpenedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{collectionSlug};
}

/// Key/value app state: `active_mix_id`, `last_scoped_collection`.
@DataClassName('AppStateRow')
class AppState extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{key};
}

/// Everything the user makes. One SQLite file, separate from the dictionary
/// (rule D3). A dictionary replacement cannot touch this; a migration here
/// cannot touch the dictionary.
@DriftDatabase(
  tables: <Type>[
    Bookmarks,
    Notes,
    WordLists,
    ListWords,
    UserCollections,
    UserCollectionWords,
    Seen,
    SeenEvents,
    RecentSearches,
    RecentLookups,
    WordHistory,
    Mixes,
    MixSources,
    MixSettings,
    WordContexts,
    QuizSessions,
    QuizAnswers,
    CollectionStats,
    AppState,
  ],
)
class UserDatabase extends _$UserDatabase {
  /// One drift server isolate for the process, found by name: the app and
  /// the define sheet each run their own Dart isolate, and sharing keeps one
  /// writer and lets a bookmark made in the sheet reach the app's streams.
  UserDatabase()
    : super(
        driftDatabase(
          name: 'mull_user',
          native: const DriftNativeOptions(shareAcrossIsolates: true),
        ),
      );

  /// Test constructor: an in-memory database with the same schema.
  UserDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 7;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) => m.createAll(),
    onUpgrade: (Migrator m, int from, int to) async {
      if (from < 3) {
        await m.createTable(userCollections);
        await m.createTable(userCollectionWords);
        await _migrateListsToCollections();
      }
      if (from < 4) {
        await m.createTable(wordContexts);
        await m.createTable(quizSessions);
        await m.createTable(quizAnswers);
        await m.createTable(collectionStats);
      }
      // From < 3 just created the table with these columns already.
      if (from >= 3 && from < 5) {
        await m.addColumn(userCollections, userCollections.icon);
        await m.addColumn(userCollections, userCollections.note);
      }
      if (from < 6) {
        await m.createTable(wordHistory);
        // Seed history from existing recent lookups when that table exists.
        final QueryRow? hasRecent = await customSelect(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'recent_lookups'",
        ).getSingleOrNull();
        if (hasRecent != null) {
          await customStatement('''
            INSERT INTO word_history(word_key, opened_at)
            SELECT word_key, at FROM recent_lookups ORDER BY at ASC
          ''');
        }
      }
      if (from < 7) {
        await _createPerformanceIndexes();
      }
    },
    beforeOpen: (OpeningDetails details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA journal_mode = WAL');
      await customStatement('PRAGMA synchronous = NORMAL');
    },
  );

  Future<void> _createPerformanceIndexes() async {
    final List<QueryRow> tablesRows = await customSelect(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    ).get();
    final Set<String> tables = <String>{
      for (final QueryRow r in tablesRows) r.read<String>('name'),
    };
    const Map<String, List<String>> indexes = <String, List<String>>{
      'notes': <String>[
        'CREATE INDEX IF NOT EXISTS idx_notes_updated ON notes (updated_at)',
      ],
      'user_collection_words': <String>[
        'CREATE INDEX IF NOT EXISTS idx_collection_words_key ON user_collection_words (word_key)',
      ],
      'seen': <String>[
        'CREATE INDEX IF NOT EXISTS idx_seen_count_last ON seen (seen_count, last_seen_at)',
      ],
      'seen_events': <String>[
        'CREATE INDEX IF NOT EXISTS idx_seen_events_at ON seen_events (at)',
      ],
      'recent_searches': <String>[
        'CREATE INDEX IF NOT EXISTS idx_recent_searches_at ON recent_searches (at)',
      ],
      'recent_lookups': <String>[
        'CREATE INDEX IF NOT EXISTS idx_recent_lookups_at ON recent_lookups (at)',
      ],
      'word_history': <String>[
        'CREATE INDEX IF NOT EXISTS idx_word_history_opened ON word_history (opened_at, id)',
      ],
      'word_contexts': <String>[
        'CREATE INDEX IF NOT EXISTS idx_word_contexts_key ON word_contexts (word_key, captured_at)',
      ],
      'quiz_sessions': <String>[
        'CREATE INDEX IF NOT EXISTS idx_quiz_sessions_started ON quiz_sessions (started_at, id)',
      ],
      'quiz_answers': <String>[
        'CREATE INDEX IF NOT EXISTS idx_quiz_answers_session ON quiz_answers (session_id)',
        'CREATE INDEX IF NOT EXISTS idx_quiz_answers_word_time ON quiz_answers (word_key, answered_at)',
      ],
    };
    for (final MapEntry<String, List<String>> e in indexes.entries) {
      if (!tables.contains(e.key)) continue;
      for (final String sql in e.value) {
        await customStatement(sql);
      }
    }
  }

  /// Schema 3: bookmarks, "From my reading" and every user list become rows
  /// of [UserCollections], keyed by `word_key` (rule D4). The old tables are
  /// copied from, never dropped, so a bug here loses nothing.
  Future<void> _migrateListsToCollections() async {
    await customStatement('''
      INSERT OR IGNORE INTO user_collections(slug, kind, name, color, created_at)
      SELECT CASE WHEN is_reading THEN 'reading' ELSE 'u' || id END,
             CASE WHEN is_reading THEN 'system' ELSE 'user' END,
             name, color, created_at
      FROM word_lists
    ''');
    await customStatement('''
      INSERT OR IGNORE INTO user_collection_words(collection_id, word_key, position, added_at)
      SELECT uc.id, lw.word_key, lw.position, lw.added_at
      FROM list_words lw
      JOIN word_lists wl ON wl.id = lw.list_id
      JOIN user_collections uc
        ON uc.slug = CASE WHEN wl.is_reading THEN 'reading' ELSE 'u' || wl.id END
    ''');
    await customStatement('''
      INSERT OR IGNORE INTO user_collections(slug, kind, name, color, created_at)
      VALUES ('bookmarks', 'system', 'Bookmarks', NULL, strftime('%s', 'now'))
    ''');
    await customStatement('''
      INSERT OR IGNORE INTO user_collection_words(collection_id, word_key, position, added_at)
      SELECT (SELECT id FROM user_collections WHERE slug = 'bookmarks'), word_key, 0, created_at
      FROM bookmarks
    ''');
  }
}
