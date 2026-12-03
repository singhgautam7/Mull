import 'package:drift/drift.dart';

import 'dictionary_db.dart';
import 'user_db.dart';

/// Collections (bookmarks, reading, user lists), notes, seen state, lookups
/// and app state. Owns the user connection and nothing else (rule D3); every
/// word is a `word_key` string (rule D4).
class UserRepository {
  UserRepository(this._db);

  final UserDatabase _db;

  // ---------------------------------------------------------------- collections

  /// The two system collections. Auto-populated, never deleted.
  static const String bookmarksSlug = 'bookmarks';
  static const String readingSlug = 'reading';
  static const String readingListName = 'From my reading';

  static const Map<String, String> _systemNames = <String, String>{
    bookmarksSlug: 'Bookmarks',
    readingSlug: readingListName,
  };

  /// Creates the system rows if they are missing. Called once the user
  /// database is open, and again after a reset.
  Future<void> ensureSystemCollections() async {
    for (final String slug in _systemNames.keys) {
      await _idOf(slug);
    }
  }

  /// The row id behind a slug. A missing system row is created on demand so
  /// The row id behind a slug. A missing system row is created on demand so
  /// a bookmark can never land nowhere. Any collection (even built-in) gets an
  /// on-demand row so words can be added to it.
  Future<int?> _idOf(String slug) async {
    final UserCollection? row = await (_db.select(
      _db.userCollections,
    )..where((UserCollections c) => c.slug.equals(slug))).getSingleOrNull();
    if (row != null) return row.id;
    final String? name = _systemNames[slug];
    return _db
        .into(_db.userCollections)
        .insert(
          UserCollectionsCompanion.insert(
            slug: slug,
            kind: name != null ? 'system' : 'builtin',
            name: name ?? slug,
            createdAt: DateTime.now(),
          ),
        );
  }

  /// System rows first (Bookmarks, then From my reading), then user
  /// collections in creation order. Builtin extension rows are excluded.
  Stream<List<UserCollection>> watchCollections() =>
      (_db.select(_db.userCollections)
            ..where(
              (UserCollections c) => c.kind.isNotIn(const <String>['builtin']),
            )
            ..orderBy(<OrderingTerm Function(UserCollections)>[
              (UserCollections c) => OrderingTerm.desc(c.kind.equals('system')),
              (UserCollections c) =>
                  OrderingTerm.asc(c.slug.equals(readingSlug)),
              (UserCollections c) => OrderingTerm.asc(c.createdAt),
            ]))
          .watch();

  Future<List<UserCollection>> collections() => watchCollections().first;

  Future<UserCollection?> collection(String slug) => (_db.select(
    _db.userCollections,
  )..where((UserCollections c) => c.slug.equals(slug))).getSingleOrNull();

  /// Returns the new collection's slug.
  Future<String> createCollection(
    String name, {
    int? color,
    String? icon,
    String? note,
    DateTime? now,
  }) async {
    final DateTime at = now ?? DateTime.now();
    final String slug = 'u${at.microsecondsSinceEpoch}';
    await _db
        .into(_db.userCollections)
        .insert(
          UserCollectionsCompanion.insert(
            slug: slug,
            kind: 'user',
            name: name,
            color: Value<int?>(color),
            icon: Value<String?>(icon),
            note: Value<String?>(note),
            createdAt: at,
          ),
        );
    return slug;
  }

  /// Name, colour, icon and note together (the shelf editor's save).
  Future<void> updateCollection(
    String slug, {
    required String name,
    int? color,
    String? icon,
    String? note,
  }) => (_db.update(_db.userCollections)
        ..where((UserCollections c) => c.slug.equals(slug)))
      .write(
        UserCollectionsCompanion(
          name: Value<String>(name),
          color: Value<int?>(color),
          icon: Value<String?>(icon),
          note: Value<String?>(note),
        ),
      );

  Future<void> renameCollection(String slug, String name) =>
      (_db.update(_db.userCollections)
            ..where((UserCollections c) => c.slug.equals(slug)))
          .write(UserCollectionsCompanion(name: Value<String>(name)));

  Future<void> setCollectionColor(String slug, int? color) =>
      (_db.update(_db.userCollections)
            ..where((UserCollections c) => c.slug.equals(slug)))
          .write(UserCollectionsCompanion(color: Value<int?>(color)));

  /// System collections cannot be deleted; the call is a no-op for them.
  Future<void> deleteCollection(String slug) =>
      (_db.delete(_db.userCollections)..where(
            (UserCollections c) => c.slug.equals(slug) & c.kind.equals('user'),
          ))
          .go();

  Future<void> addToCollection(
    String slug,
    String wordKey, {
    DateTime? now,
  }) => addAllToCollection(slug, <String>[wordKey], now: now);

  /// One transaction for a whole import, so a 500-row paste is one write and
  /// a failure halfway leaves the shelf as it was.
  Future<void> addAllToCollection(
    String slug,
    Iterable<String> wordKeys, {
    DateTime? now,
  }) async {
    final int? id = await _idOf(slug);
    if (id == null) return;
    final DateTime at = now ?? DateTime.now();
    await _db.batch(
      (Batch batch) => batch.insertAll(
        _db.userCollectionWords,
        <UserCollectionWordsCompanion>[
          for (final String wordKey in wordKeys)
            UserCollectionWordsCompanion.insert(
              collectionId: id,
              wordKey: wordKey,
              addedAt: at,
            ),
        ],
        mode: InsertMode.insertOrIgnore,
      ),
    );
  }

  /// When each word joined a user collection; empty for dictionary shelves.
  Future<Map<String, DateTime>> collectionAddedDates(String slug) async {
    final List<TypedResult> rows =
        await (_wordsJoin()..where(_db.userCollections.slug.equals(slug))).get();
    return <String, DateTime>{
      for (final TypedResult r in rows)
        r.readTable(_db.userCollectionWords).wordKey:
            r.readTable(_db.userCollectionWords).addedAt,
    };
  }

  Future<void> removeFromCollection(String slug, String wordKey) async {
    final int? id = await _idOf(slug);
    if (id == null) return;
    await (_db.delete(_db.userCollectionWords)..where(
          (UserCollectionWords w) =>
              w.collectionId.equals(id) & w.wordKey.equals(wordKey),
        ))
        .go();
  }

  JoinedSelectStatement<HasResultSet, dynamic> _wordsJoin() =>
      _db.select(_db.userCollectionWords).join(<Join<HasResultSet, dynamic>>[
        innerJoin(
          _db.userCollections,
          _db.userCollections.id.equalsExp(
            _db.userCollectionWords.collectionId,
          ),
        ),
      ])..orderBy(<OrderingTerm>[
        OrderingTerm.asc(_db.userCollectionWords.position),
        OrderingTerm.desc(_db.userCollectionWords.addedAt),
      ]);

  /// Word keys of one collection: by position, then newest first.
  Future<List<String>> collectionWordKeys(String slug) =>
      collectionWordKeysFor(<String>[slug]);

  /// Word keys of every collection in [slugs], deduplicated. Slugs that name
  /// a dictionary collection are simply not here; the queue builder unions
  /// the two.
  Future<List<String>> collectionWordKeysFor(Iterable<String> slugs) async {
    final List<String> list = slugs.toList();
    if (list.isEmpty) return const <String>[];
    final List<TypedResult> rows =
        await (_wordsJoin()..where(_db.userCollections.slug.isIn(list))).get();
    return <String>{
      for (final TypedResult r in rows)
        r.readTable(_db.userCollectionWords).wordKey,
    }.toList();
  }

  /// Every collection's word keys, live, by slug.
  Stream<Map<String, List<String>>> watchCollectionWordKeys() =>
      _wordsJoin().watch().map((List<TypedResult> rows) {
        final Map<String, List<String>> m = <String, List<String>>{};
        for (final TypedResult r in rows) {
          m
              .putIfAbsent(
                r.readTable(_db.userCollections).slug,
                () => <String>[],
              )
              .add(r.readTable(_db.userCollectionWords).wordKey);
        }
        return m;
      });

  /// Slugs of the collections holding a word.
  Future<Set<String>> collectionsContaining(String wordKey) async {
    final List<TypedResult> rows =
        await (_wordsJoin()
              ..where(_db.userCollectionWords.wordKey.equals(wordKey)))
            .get();
    return <String>{
      for (final TypedResult r in rows) r.readTable(_db.userCollections).slug,
    };
  }

  /// For list reorder by drag (HANDOFF 3.7), when it lands.
  Future<void> reorderCollection(String slug, List<String> orderedKeys) async {
    final int? id = await _idOf(slug);
    if (id == null) return;
    await _db.batch((Batch b) {
      for (int i = 0; i < orderedKeys.length; i++) {
        b.update(
          _db.userCollectionWords,
          UserCollectionWordsCompanion(position: Value<int>(i)),
          where: (UserCollectionWords w) =>
              w.collectionId.equals(id) & w.wordKey.equals(orderedKeys[i]),
        );
      }
    });
  }

  // ---------------------------------------------------------------- bookmarks

  /// Bookmarks are the `bookmarks` system collection; these are its verbs.

  Future<bool> isBookmarked(String wordKey) async =>
      (await collectionsContaining(wordKey)).contains(bookmarksSlug);

  /// Returns the new state.
  Future<bool> toggleBookmark(String wordKey, {DateTime? now}) async {
    if (await isBookmarked(wordKey)) {
      await removeBookmark(wordKey);
      return false;
    }
    await addBookmark(wordKey, now: now);
    return true;
  }

  Future<void> addBookmark(String wordKey, {DateTime? now}) =>
      addToCollection(bookmarksSlug, wordKey, now: now);

  Future<void> removeBookmark(String wordKey) =>
      removeFromCollection(bookmarksSlug, wordKey);

  /// Newest first.
  Future<List<String>> bookmarkedKeys() => collectionWordKeys(bookmarksSlug);

  Future<int> bookmarkCount() async {
    final Expression<int> n = _db.userCollectionWords.wordKey.count();
    final TypedResult r =
        await (_db.selectOnly(_db.userCollectionWords).join(
                <Join<HasResultSet, dynamic>>[
                  innerJoin(
                    _db.userCollections,
                    _db.userCollections.id.equalsExp(
                      _db.userCollectionWords.collectionId,
                    ),
                  ),
                ],
              )
              ..addColumns(<Expression<Object>>[n])
              ..where(_db.userCollections.slug.equals(bookmarksSlug)))
            .getSingle();
    return r.read(n) ?? 0;
  }

  Stream<Set<String>> watchBookmarkedKeys() =>
      (_wordsJoin()..where(_db.userCollections.slug.equals(bookmarksSlug)))
          .watch()
          .map(
            (List<TypedResult> rows) => <String>{
              for (final TypedResult r in rows)
                r.readTable(_db.userCollectionWords).wordKey,
            },
          );

  // ---------------------------------------------------------------- notes

  Future<String?> note(String wordKey) async => (await (_db.select(
    _db.notes,
  )..where((Notes n) => n.wordKey.equals(wordKey))).getSingleOrNull())?.body;

  Stream<String?> watchNote(String wordKey) =>
      (_db.select(_db.notes)..where((Notes n) => n.wordKey.equals(wordKey)))
          .watchSingleOrNull()
          .map((Note? n) => n?.body);

  /// Every note, newest first.
  Stream<List<Note>> watchAllNotes() => (_db.select(_db.notes)
        ..orderBy(<OrderingTerm Function(Notes)>[
          (Notes n) => OrderingTerm.desc(n.updatedAt),
        ]))
      .watch();

  /// Empty text deletes the note; there is no such thing as an empty note.
  Future<void> putNote(String wordKey, String body, {DateTime? now}) async {
    if (body.trim().isEmpty) {
      await (_db.delete(
        _db.notes,
      )..where((Notes n) => n.wordKey.equals(wordKey))).go();
      return;
    }
    await _db
        .into(_db.notes)
        .insertOnConflictUpdate(
          NotesCompanion.insert(
            wordKey: wordKey,
            body: body,
            updatedAt: now ?? DateTime.now(),
          ),
        );
  }

  Future<Map<String, String>> allNotes() async {
    final List<Note> rows = await _db.select(_db.notes).get();
    return <String, String>{for (final Note n in rows) n.wordKey: n.body};
  }

  Future<int> noteCount() async {
    final Expression<int> n = _db.notes.wordKey.count();
    final TypedResult r = await (_db.selectOnly(
      _db.notes,
    )..addColumns(<Expression<Object>>[n])).getSingle();
    return r.read(n) ?? 0;
  }

  Future<void> clearNotes() async {
    await _db.delete(_db.notes).go();
    await _db.delete(_db.wordContexts).go();
  }

  Future<void> clearContexts() => _db.delete(_db.wordContexts).go();

  // ---------------------------------------------------------------- seen

  /// Written on card exit after the dwell threshold, never on entry.
  Future<void> markSeen(String wordKey, {DateTime? now}) async {
    final DateTime at = now ?? DateTime.now();
    try {
      await _db.transaction(() => _upsertSeenAndEvent(wordKey, at));
    } on StateError {
      // Database may be closing during widget test teardown.
    }
  }

  Future<void> _upsertSeenAndEvent(String wordKey, DateTime at) async {
    await _db
        .into(_db.seen)
        .insert(
          SeenCompanion.insert(
            wordKey: wordKey,
            seenCount: const Value<int>(1),
            firstSeenAt: at,
            lastSeenAt: at,
          ),
          onConflict: DoUpdate<$SeenTable, SeenWord>(
            ($SeenTable s) => SeenCompanion.custom(
              seenCount: s.seenCount + const Constant<int>(1),
              lastSeenAt: Variable<DateTime>(at),
            ),
          ),
        );
    await _db
        .into(_db.seenEvents)
        .insert(SeenEventsCompanion.insert(wordKey: wordKey, at: at));
  }

  /// Seen state for every word in [keys]; a key with no row is unseen.
  Future<Map<String, SeenWord>> seenStates(Iterable<String> keys) async {
    final List<String> list = keys.toList();
    if (list.isEmpty) return const <String, SeenWord>{};
    final List<SeenWord> rows = await (_db.select(
      _db.seen,
    )..where((Seen s) => s.wordKey.isIn(list))).get();
    return <String, SeenWord>{for (final SeenWord r in rows) r.wordKey: r};
  }

  Future<Map<String, SeenWord>> allSeen() async {
    final List<SeenWord> rows = await _db.select(_db.seen).get();
    return <String, SeenWord>{for (final SeenWord r in rows) r.wordKey: r};
  }

  Stream<Map<String, SeenWord>> watchAllSeen() => _db
      .select(_db.seen)
      .watch()
      .map(
        (List<SeenWord> rows) => <String, SeenWord>{
          for (final SeenWord r in rows) r.wordKey: r,
        },
      );

  Future<List<SeenEvent>> seenEventsSince(DateTime since) =>
      (_db.select(_db.seenEvents)
            ..where((SeenEvents e) => e.at.isBiggerOrEqualValue(since))
            ..orderBy(<OrderingTerm Function(SeenEvents)>[
              (SeenEvents e) => OrderingTerm.asc(e.at),
            ]))
          .get();

  /// Live seen events since [since], for the More screen's weekly summary card.
  Stream<List<SeenEvent>> watchSeenEventsSince(DateTime since) =>
      (_db.select(_db.seenEvents)
            ..where((SeenEvents e) => e.at.isBiggerOrEqualValue(since))
            ..orderBy(<OrderingTerm Function(SeenEvents)>[
              (SeenEvents e) => OrderingTerm.asc(e.at),
            ]))
          .watch();

  Future<List<SeenEvent>> allSeenEvents() =>
      (_db.select(_db.seenEvents)..orderBy(<OrderingTerm Function(SeenEvents)>[
            (SeenEvents e) => OrderingTerm.asc(e.at),
          ]))
          .get();

  /// Ascending timestamps across `seen_events`, reading only the indexed `at`
  /// column for lightweight stats aggregation.
  Future<List<DateTime>> allSeenEventTimestamps() async {
    final List<TypedResult> rows =
        await (_db.selectOnly(_db.seenEvents)
              ..addColumns(<Expression<Object>>[_db.seenEvents.at])
              ..orderBy(<OrderingTerm>[OrderingTerm.asc(_db.seenEvents.at)]))
            .get();
    return <DateTime>[
      for (final TypedResult r in rows)
        if (r.read(_db.seenEvents.at) case final DateTime at) at,
    ];
  }

  Future<List<SeenWord>> mostRevisited({int limit = 8}) =>
      (_db.select(_db.seen)
            ..where((Seen s) => s.seenCount.isBiggerThanValue(1))
            ..orderBy(<OrderingTerm Function(Seen)>[
              (Seen s) => OrderingTerm.desc(s.seenCount),
              (Seen s) => OrderingTerm.desc(s.lastSeenAt),
            ])
            ..limit(limit))
          .get();

  Future<void> clearSeen() => _db.transaction(() async {
    await _db.delete(_db.seen).go();
    await _db.delete(_db.seenEvents).go();
  });

  // ---------------------------------------------------------------- contexts

  /// Stores a small, private reading context. Keeping only the newest five
  /// avoids silently turning a word sheet into an unbounded clip archive.
  Future<void> addContext(
    String wordKey,
    String text, {
    String? sourceHint,
    DateTime? now,
  }) async {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final DateTime at = now ?? DateTime.now();
    await _db.transaction(() async {
      await _db
          .into(_db.wordContexts)
          .insert(
            WordContextsCompanion.insert(
              wordKey: wordKey,
              contextText: trimmed,
              capturedAt: at,
              sourceHint: Value<String?>(sourceHint),
            ),
          );
      final List<WordContext> stale =
          await (_db.select(_db.wordContexts)
                ..where((WordContexts c) => c.wordKey.equals(wordKey))
                ..orderBy(<OrderingTerm Function(WordContexts)>[
                  (WordContexts c) => OrderingTerm.desc(c.capturedAt),
                ])
                ..limit(100, offset: 5))
              .get();
      for (final WordContext context in stale) {
        await (_db.delete(
          _db.wordContexts,
        )..where((WordContexts c) => c.id.equals(context.id))).go();
      }
    });
  }

  Future<List<WordContext>> contexts(String wordKey) =>
      (_db.select(_db.wordContexts)
            ..where((WordContexts c) => c.wordKey.equals(wordKey))
            ..orderBy(<OrderingTerm Function(WordContexts)>[
              (WordContexts c) => OrderingTerm.desc(c.capturedAt),
            ]))
          .get();

  Future<void> deleteContext(int id) =>
      (_db.delete(_db.wordContexts)..where((WordContexts c) => c.id.equals(id))).go();

  Stream<List<WordContext>> watchContexts(String wordKey) =>
      (_db.select(_db.wordContexts)
            ..where((WordContexts c) => c.wordKey.equals(wordKey))
            ..orderBy(<OrderingTerm Function(WordContexts)>[
              (WordContexts c) => OrderingTerm.desc(c.capturedAt),
            ]))
          .watch();

  // ---------------------------------------------------------------- quiz

  Future<void> recordCollectionOpened(String slug, {DateTime? now}) {
    final DateTime at = now ?? DateTime.now();
    return _db
        .into(_db.collectionStats)
        .insert(
          CollectionStatsCompanion.insert(
            collectionSlug: slug,
            timesOpened: const Value<int>(1),
            lastOpenedAt: Value<DateTime>(at),
          ),
          onConflict: DoUpdate<$CollectionStatsTable, CollectionStat>(
            ($CollectionStatsTable s) => CollectionStatsCompanion.custom(
              timesOpened: s.timesOpened + const Constant<int>(1),
              lastOpenedAt: Variable<DateTime>(at),
            ),
          ),
        );
  }

  Future<int> beginQuiz(String slug, int questionCount, {DateTime? now}) => _db
      .into(_db.quizSessions)
      .insert(
        QuizSessionsCompanion.insert(
          collectionSlug: slug,
          startedAt: now ?? DateTime.now(),
          questionCount: questionCount,
        ),
      );

  Future<void> answerQuiz(
    int sessionId, {
    required String wordKey,
    required String type,
    required bool correct,
    String? chosenKey,
    DateTime? now,
  }) async {
    await _db
        .into(_db.quizAnswers)
        .insert(
          QuizAnswersCompanion.insert(
            sessionId: sessionId,
            wordKey: wordKey,
            questionType: type,
            wasCorrect: correct,
            chosenKey: Value<String?>(chosenKey),
            answeredAt: now ?? DateTime.now(),
          ),
        );
  }

  Future<void> finishQuiz(
    int sessionId, {
    required int correctCount,
    required bool abandoned,
    DateTime? now,
  }) =>
      (_db.update(
        _db.quizSessions,
      )..where((QuizSessions s) => s.id.equals(sessionId))).write(
        QuizSessionsCompanion(
          completedAt: Value<DateTime>(now ?? DateTime.now()),
          correctCount: Value<int>(correctCount),
          wasAbandoned: Value<bool>(abandoned),
        ),
      );

  Future<int> completedQuizCount() async {
    final Expression<int> n = _db.quizSessions.id.count();
    final TypedResult r =
        await (_db.selectOnly(_db.quizSessions)
              ..addColumns(<Expression<Object>>[n])
              ..where(_db.quizSessions.wasAbandoned.equals(false)))
            .getSingle();
    return r.read(n) ?? 0;
  }

  /// Watches row count + max id so UI refreshes incrementally on new quizzes,
  /// imports, or clears without streaming the full table.
  Stream<int> watchQuizHistoryRevision() {
    final Expression<int> n = _db.quizSessions.id.count();
    final Expression<int> maxId = _db.quizSessions.id.max();
    return (_db.selectOnly(_db.quizSessions)..addColumns(<Expression<Object>>[n, maxId]))
        .watchSingle()
        .map((TypedResult r) => Object.hash(r.read(n) ?? 0, r.read(maxId) ?? 0));
  }

  Future<({
    int totalCount,
    int completedCount,
    int totalQuestions,
    int totalCorrect,
  })> quizHistorySummary() async {
    final QueryRow row = await _db.customSelect('''
      SELECT
        count(*) AS total_n,
        coalesce(sum(CASE WHEN was_abandoned = 0 THEN 1 ELSE 0 END), 0) AS done_n,
        coalesce(sum(CASE WHEN was_abandoned = 0 THEN question_count ELSE 0 END), 0) AS q_sum,
        coalesce(sum(CASE WHEN was_abandoned = 0 THEN correct_count ELSE 0 END), 0) AS c_sum
      FROM quiz_sessions
    ''').getSingle();
    return (
      totalCount: row.read<int>('total_n'),
      completedCount: row.read<int>('done_n'),
      totalQuestions: row.read<int>('q_sum'),
      totalCorrect: row.read<int>('c_sum'),
    );
  }

  Future<List<QuizSession>> quizSessionsPage({
    int limit = 30,
    int offset = 0,
  }) =>
      (_db.select(_db.quizSessions)
            ..orderBy(<OrderingTerm Function(QuizSessions)>[
              (QuizSessions s) => OrderingTerm.desc(s.startedAt),
              (QuizSessions s) => OrderingTerm.desc(s.id),
            ])
            ..limit(limit, offset: offset))
          .get();

  Future<List<QuizAnswer>> quizAnswersForSession(int sessionId) =>
      (_db.select(_db.quizAnswers)
            ..where((QuizAnswers a) => a.sessionId.equals(sessionId))
            ..orderBy(<OrderingTerm Function(QuizAnswers)>[
              (QuizAnswers a) => OrderingTerm.asc(a.id),
            ]))
          .get();

  Future<void> deleteQuizSession(int sessionId) =>
      (_db.delete(_db.quizSessions)..where((QuizSessions s) => s.id.equals(sessionId)))
          .go();

  Future<void> clearQuizHistory() => _db.transaction(() async {
    await _db.delete(_db.quizAnswers).go();
    await _db.delete(_db.quizSessions).go();
  });

  /// Words missed in a quiz, most recently missed first, dropping any word
  /// answered correctly twice since it was last missed.
  Future<List<String>> wrongQuizKeys() async {
    final List<QueryRow> rows = await _db.customSelect('''
      SELECT a.word_key FROM quiz_answers a
      WHERE a.was_correct = 0
      AND (SELECT count(*) FROM quiz_answers newer
           WHERE newer.word_key = a.word_key AND newer.was_correct = 1
             AND newer.answered_at > a.answered_at) < 2
      GROUP BY a.word_key ORDER BY max(a.answered_at) DESC
    ''').get();
    return rows.map((QueryRow row) => row.read<String>('word_key')).toList();
  }

  Future<({
    int timesOpened,
    int quizzesTaken,
    int totalQuestions,
    int totalCorrect,
    List<({String wordKey, int wrongCount, int totalCount})> consistentlyMissed,
  })> shelfQuizStats(String slug) async {
    final CollectionStat? stat = await (_db.select(_db.collectionStats)
      ..where((CollectionStats s) => s.collectionSlug.equals(slug))).getSingleOrNull();

    final List<QuizSession> sessions = await (_db.select(_db.quizSessions)
      ..where((QuizSessions s) => s.collectionSlug.equals(slug) & s.wasAbandoned.equals(false))).get();

    int totalQ = 0;
    int totalC = 0;
    for (final QuizSession s in sessions) {
      totalQ += s.questionCount;
      totalC += s.correctCount;
    }

    final List<QueryRow> missedRows = await _db.customSelect('''
      SELECT a.word_key,
             COUNT(CASE WHEN a.was_correct = 0 THEN 1 END) as wrong_count,
             COUNT(*) as total_count
      FROM quiz_answers a
      JOIN quiz_sessions s ON s.id = a.session_id
      WHERE s.collection_slug = ?
      AND (SELECT count(*) FROM quiz_answers newer
           WHERE newer.word_key = a.word_key AND newer.was_correct = 1
             AND newer.answered_at > a.answered_at) < 2
      GROUP BY a.word_key
      HAVING COUNT(CASE WHEN a.was_correct = 0 THEN 1 END) >= 2
      ORDER BY wrong_count DESC
    ''', variables: <Variable<Object>>[Variable<String>(slug)]).get();

    final List<({String wordKey, int wrongCount, int totalCount})> missed = missedRows.map((QueryRow r) => (
      wordKey: r.read<String>('word_key'),
      wrongCount: r.read<int>('wrong_count'),
      totalCount: r.read<int>('total_count'),
    )).toList();

    return (
      timesOpened: stat?.timesOpened ?? 0,
      quizzesTaken: sessions.length,
      totalQuestions: totalQ,
      totalCorrect: totalC,
      consistentlyMissed: missed,
    );
  }

  /// Reset everything: every table. The dictionary is untouched (rule D3).
  Future<void> resetAll() async {
    await _db.transaction(() async {
      for (final TableInfo<Table, Object?> t in _db.allTables) {
        await _db.delete(t).go();
      }
    });
    await ensureSystemCollections();
  }

  // ---------------------------------------------------------------- app state

  /// The slug of the collection opened most recently.
  static const String kLastOpened = 'last_opened_collection';

  Future<String?> appState(String key) async => (await (_db.select(
    _db.appState,
  )..where((AppState a) => a.key.equals(key))).getSingleOrNull())?.value;

  Stream<String?> watchAppState(String key) =>
      (_db.select(_db.appState)..where((AppState a) => a.key.equals(key)))
          .watchSingleOrNull()
          .map((AppStateRow? r) => r?.value);

  Future<void> setAppState(String key, String? value) async {
    if (value == null) {
      await (_db.delete(
        _db.appState,
      )..where((AppState a) => a.key.equals(key))).go();
      return;
    }
    await _db
        .into(_db.appState)
        .insertOnConflictUpdate(
          AppStateCompanion.insert(key: key, value: value),
        );
  }

  // ---------------------------------------------------------------- searches

  Future<void> recordSearch(String query, {DateTime? now}) => _db
      .into(_db.recentSearches)
      .insertOnConflictUpdate(
        RecentSearchesCompanion.insert(query: query, at: now ?? DateTime.now()),
      );

  /// Forgets one history entry; the other entries are untouched.
  Future<void> deleteRecentSearch(String query) =>
      (_db.delete(_db.recentSearches)..where((RecentSearches r) => r.query.equals(query))).go();

  Future<List<String>> recentSearches({int limit = 12}) async =>
      (await (_db.select(_db.recentSearches)
                ..orderBy(<OrderingTerm Function(RecentSearches)>[
                  (RecentSearches r) => OrderingTerm.desc(r.at),
                ])
                ..limit(limit))
              .get())
          .map((RecentSearch r) => r.query)
          .toList();

  Future<void> recordLookup(String wordKey, {DateTime? now}) => _db
      .into(_db.recentLookups)
      .insertOnConflictUpdate(
        RecentLookupsCompanion.insert(
          wordKey: wordKey,
          at: now ?? DateTime.now(),
        ),
      );

  static const Duration _kDuplicateOpenWindow = Duration(seconds: 5);

  /// Records an explicit word or phrase open across `word_history`, `seen` /
  /// `seen_events`, and optionally `recent_lookups` inside one transaction.
  ///
  /// Consecutive duplicate opens of the same [wordKey] within 5 seconds skip
  /// history and seen writes so rapid double-taps neither clutter History
  /// nor inflate revisit stats.
  Future<void> recordWordOpen(
    String wordKey, {
    bool recordHistory = true,
    bool recordSeen = true,
    bool recordLookup = false,
    DateTime? now,
  }) async {
    if (!recordHistory && !recordSeen && !recordLookup) return;
    final DateTime at = now ?? DateTime.now();
    try {
      await _db.transaction(() async {
        if (recordLookup) {
          await _db
              .into(_db.recentLookups)
              .insertOnConflictUpdate(
                RecentLookupsCompanion.insert(wordKey: wordKey, at: at),
              );
        }
        if (!recordHistory && !recordSeen) return;

        bool duplicateTap = false;
        if (recordHistory) {
          final WordHistoryEntry? latest =
              await (_db.select(_db.wordHistory)
                    ..orderBy(<OrderingTerm Function(WordHistory)>[
                      (WordHistory h) => OrderingTerm.desc(h.openedAt),
                      (WordHistory h) => OrderingTerm.desc(h.id),
                    ])
                    ..limit(1))
                  .getSingleOrNull();
          duplicateTap =
              latest != null &&
              latest.wordKey == wordKey &&
              at.difference(latest.openedAt).abs() < _kDuplicateOpenWindow;
        } else if (recordSeen) {
          final SeenWord? existing =
              await (_db.select(_db.seen)
                    ..where((Seen s) => s.wordKey.equals(wordKey)))
                  .getSingleOrNull();
          duplicateTap =
              existing != null &&
              at.difference(existing.lastSeenAt).abs() < _kDuplicateOpenWindow;
        }
        if (duplicateTap) return;

        if (recordHistory) {
          await _db
              .into(_db.wordHistory)
              .insert(
                WordHistoryCompanion.insert(wordKey: wordKey, openedAt: at),
              );
        }
        if (recordSeen) {
          await _upsertSeenAndEvent(wordKey, at);
        }
      });
    } on StateError {
      // Database may be closing during widget test teardown.
    }
  }

  /// Records an explicit word or phrase open in chronological history. Skips
  /// back-to-back duplicate taps on the exact same key within 5 seconds.
  Future<void> recordWordHistory(String wordKey, {DateTime? now}) =>
      recordWordOpen(
        wordKey,
        recordHistory: true,
        recordSeen: false,
        recordLookup: false,
        now: now,
      );

  Stream<int> watchWordHistoryRevision() {
    final Expression<int> n = _db.wordHistory.id.count();
    final Expression<int> maxId = _db.wordHistory.id.max();
    return (_db.selectOnly(_db.wordHistory)..addColumns(<Expression<Object>>[n, maxId]))
        .watchSingle()
        .map((TypedResult r) => Object.hash(r.read(n) ?? 0, r.read(maxId) ?? 0));
  }

  Future<int> wordHistoryCount({String query = ''}) async {
    final String q = query.trim().toLowerCase();
    final Expression<int> n = _db.wordHistory.id.count();
    final JoinedSelectStatement<HasResultSet, dynamic> stmt =
        _db.selectOnly(_db.wordHistory)..addColumns(<Expression<Object>>[n]);
    if (q.isNotEmpty) {
      stmt.where(_db.wordHistory.wordKey.lower().contains(q));
    }
    final TypedResult r = await stmt.getSingle();
    return r.read(n) ?? 0;
  }

  Future<List<WordHistoryEntry>> wordHistoryPage({
    int limit = 40,
    int offset = 0,
    String query = '',
  }) {
    final String q = query.trim().toLowerCase();
    final SimpleSelectStatement<$WordHistoryTable, WordHistoryEntry> sel =
        _db.select(_db.wordHistory)
          ..orderBy(<OrderingTerm Function(WordHistory)>[
            (WordHistory h) => OrderingTerm.desc(h.openedAt),
            (WordHistory h) => OrderingTerm.desc(h.id),
          ])
          ..limit(limit, offset: offset);
    if (q.isNotEmpty) {
      sel.where((WordHistory h) => h.wordKey.lower().contains(q));
    }
    return sel.get();
  }

  Stream<List<WordHistoryEntry>> watchWordHistory({int limit = 250}) =>
      (_db.select(_db.wordHistory)
            ..orderBy(<OrderingTerm Function(WordHistory)>[
              (WordHistory h) => OrderingTerm.desc(h.openedAt),
              (WordHistory h) => OrderingTerm.desc(h.id),
            ])
            ..limit(limit))
          .watch();

  Future<void> deleteWordHistoryEntry(int id) =>
      (_db.delete(_db.wordHistory)..where((WordHistory h) => h.id.equals(id))).go();

  Future<void> insertWordHistoryEntry({
    required String wordKey,
    required DateTime openedAt,
  }) => _db
      .into(_db.wordHistory)
      .insert(WordHistoryCompanion.insert(wordKey: wordKey, openedAt: openedAt));

  Future<void> clearWordHistory() => _db.delete(_db.wordHistory).go();

  Stream<List<String>> watchRecentLookups({int limit = 12}) =>
      (_db.select(_db.recentLookups)
            ..orderBy(<OrderingTerm Function(RecentLookups)>[
              (RecentLookups r) => OrderingTerm.desc(r.at),
            ])
            ..limit(limit))
          .watch()
          .map(
            (List<RecentLookup> rows) =>
                rows.map((RecentLookup r) => r.wordKey).toList(),
          );

  /// Rule D4 forward migration: remapped phrase types.
  /// If a user saved a legacy `{phrase_norm}|idiom|1` key and the phrase was
  /// reclassified (e.g. to proverb or binomial), updates all user tables
  /// to the new canonical `phrase_key`.
  Future<int> migrateLegacyPhraseKeys(DictionaryDb dict) async {
    int count = 0;
    final List<QueryRow> rows = await _db
        .customSelect(
          "SELECT DISTINCT word_key FROM user_collection_words WHERE word_key LIKE '%|idiom|1' "
          "UNION SELECT DISTINCT word_key FROM notes WHERE word_key LIKE '%|idiom|1' "
          "UNION SELECT DISTINCT word_key FROM seen WHERE word_key LIKE '%|idiom|1' "
          "UNION SELECT DISTINCT word_key FROM recent_lookups WHERE word_key LIKE '%|idiom|1' "
          "UNION SELECT DISTINCT word_key FROM word_history WHERE word_key LIKE '%|idiom|1'",
        )
        .get();

    for (final QueryRow r in rows) {
      final String oldKey = r.read<String>('word_key');
      final Phrase? phrase = dict.phraseByKey(oldKey);
      if (phrase != null && phrase.phraseKey != oldKey) {
        final String newKey = phrase.phraseKey;
        await _db.customUpdate(
          'UPDATE OR REPLACE user_collection_words SET word_key = ? WHERE word_key = ?',
          variables: <Variable<Object>>[
            Variable<String>(newKey),
            Variable<String>(oldKey),
          ],
          updates: <TableInfo<Table, Object?>>{_db.userCollectionWords},
        );
        await _db.customUpdate(
          'UPDATE OR REPLACE notes SET word_key = ? WHERE word_key = ?',
          variables: <Variable<Object>>[
            Variable<String>(newKey),
            Variable<String>(oldKey),
          ],
          updates: <TableInfo<Table, Object?>>{_db.notes},
        );
        await _db.customUpdate(
          'UPDATE OR REPLACE seen SET word_key = ? WHERE word_key = ?',
          variables: <Variable<Object>>[
            Variable<String>(newKey),
            Variable<String>(oldKey),
          ],
          updates: <TableInfo<Table, Object?>>{_db.seen},
        );
        await _db.customUpdate(
          'UPDATE recent_lookups SET word_key = ? WHERE word_key = ?',
          variables: <Variable<Object>>[
            Variable<String>(newKey),
            Variable<String>(oldKey),
          ],
          updates: <TableInfo<Table, Object?>>{_db.recentLookups},
        );
        await _db.customUpdate(
          'UPDATE word_history SET word_key = ? WHERE word_key = ?',
          variables: <Variable<Object>>[
            Variable<String>(newKey),
            Variable<String>(oldKey),
          ],
          updates: <TableInfo<Table, Object?>>{_db.wordHistory},
        );
        await _db.customUpdate(
          'UPDATE seen_events SET word_key = ? WHERE word_key = ?',
          variables: <Variable<Object>>[
            Variable<String>(newKey),
            Variable<String>(oldKey),
          ],
          updates: <TableInfo<Table, Object?>>{_db.seenEvents},
        );
        count++;
      }
    }
    return count;
  }
}
