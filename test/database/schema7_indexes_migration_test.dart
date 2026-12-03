import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mull/core/database/user_db.dart';
import 'package:mull/core/database/user_repository.dart';
import 'package:sqlite3/sqlite3.dart';

/// Schema 7 adds performance indexes across append-only history, seen events,
/// quizzes, collections, and lookup tables while preserving existing rows.
void main() {
  test('schema 6 upgrades cleanly to schema 7 and builds all performance indexes', () async {
    final Directory dir = await Directory.systemTemp.createTemp('mull_s7_');
    addTearDown(() => dir.delete(recursive: true));
    final File file = File('${dir.path}/mull_user.db');

    final Database raw = sqlite3.open(file.path);
    raw.execute('''
      CREATE TABLE notes(word_key TEXT NOT NULL PRIMARY KEY, body TEXT NOT NULL, updated_at INTEGER NOT NULL);
      CREATE TABLE user_collections(id INTEGER PRIMARY KEY AUTOINCREMENT, slug TEXT NOT NULL UNIQUE, kind TEXT NOT NULL, name TEXT NOT NULL, color INTEGER, created_at INTEGER NOT NULL, icon TEXT, note TEXT);
      CREATE TABLE user_collection_words(collection_id INTEGER NOT NULL REFERENCES user_collections(id) ON DELETE CASCADE, word_key TEXT NOT NULL, position INTEGER NOT NULL DEFAULT 0, added_at INTEGER NOT NULL, PRIMARY KEY(collection_id, word_key));
      CREATE TABLE seen(word_key TEXT NOT NULL PRIMARY KEY, seen_count INTEGER NOT NULL DEFAULT 0, first_seen_at INTEGER NOT NULL, last_seen_at INTEGER NOT NULL);
      CREATE TABLE seen_events(id INTEGER PRIMARY KEY AUTOINCREMENT, word_key TEXT NOT NULL, at INTEGER NOT NULL);
      CREATE TABLE recent_searches(query TEXT NOT NULL PRIMARY KEY, at INTEGER NOT NULL);
      CREATE TABLE recent_lookups(word_key TEXT NOT NULL PRIMARY KEY, at INTEGER NOT NULL);
      CREATE TABLE word_history(id INTEGER PRIMARY KEY AUTOINCREMENT, word_key TEXT NOT NULL, opened_at INTEGER NOT NULL);
      CREATE TABLE word_contexts(id INTEGER PRIMARY KEY AUTOINCREMENT, word_key TEXT NOT NULL, context_text TEXT NOT NULL, captured_at INTEGER NOT NULL, source_hint TEXT);
      CREATE TABLE quiz_sessions(id INTEGER PRIMARY KEY AUTOINCREMENT, collection_slug TEXT NOT NULL, started_at INTEGER NOT NULL, completed_at INTEGER, question_count INTEGER NOT NULL, correct_count INTEGER NOT NULL DEFAULT 0, was_abandoned INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE quiz_answers(id INTEGER PRIMARY KEY AUTOINCREMENT, session_id INTEGER NOT NULL REFERENCES quiz_sessions(id) ON DELETE CASCADE, word_key TEXT NOT NULL, question_type TEXT NOT NULL, was_correct INTEGER NOT NULL, chosen_key TEXT, answered_at INTEGER NOT NULL);
      INSERT INTO word_history(word_key, opened_at) VALUES ('abate|verb|1', 100);
      INSERT INTO seen_events(word_key, at) VALUES ('abate|verb|1', 100);
      PRAGMA user_version = 6;
    ''');
    raw.close();

    final UserDatabase upgraded = UserDatabase.forTesting(NativeDatabase(file));
    final UserRepository repo = UserRepository(upgraded);
    expect(await repo.wordHistoryCount(), 1);
    expect((await repo.allSeenEventTimestamps()).length, 1);
    await upgraded.close();

    final Database after = sqlite3.open(file.path);
    expect(after.select('PRAGMA user_version').first.values.first, 7);
    final Set<String> indexNames = after
        .select("SELECT name FROM sqlite_master WHERE type = 'index'")
        .map((Row r) => r['name'] as String)
        .toSet();
    expect(
      indexNames,
      containsAll(<String>[
        'idx_notes_updated',
        'idx_collection_words_key',
        'idx_seen_count_last',
        'idx_seen_events_at',
        'idx_recent_searches_at',
        'idx_recent_lookups_at',
        'idx_word_history_opened',
        'idx_word_contexts_key',
        'idx_quiz_sessions_started',
        'idx_quiz_answers_session',
        'idx_quiz_answers_word_time',
      ]),
    );
    after.close();
  });
}
