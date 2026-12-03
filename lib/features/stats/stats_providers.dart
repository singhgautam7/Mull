import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/user_db.dart';
import '../../core/database/user_repository.dart';
import '../../core/providers.dart';

/// Words seen on each day of this week (Monday first). A mirror, not a goal.
@immutable
class WeekSeen {
  const WeekSeen(this.counts);

  final List<int> counts;

  int get total => counts.fold<int>(0, (int a, int b) => a + b);
}

/// This week's seen activity for More's stats card: live over `seen_events`
/// since Monday 00:00 of the current week.
final StreamProvider<WeekSeen> weekSeenProvider = StreamProvider.autoDispose<WeekSeen>((Ref ref) {
  final DateTime now = DateTime.now();
  final DateTime today = DateTime(now.year, now.month, now.day);
  final DateTime start = DateTime(today.year, today.month, today.day - (today.weekday - 1));
  return ref.watch(userRepositoryProvider).watchSeenEventsSince(start).map((List<SeenEvent> events) {
    final List<int> counts = List<int>.filled(7, 0);
    for (final SeenEvent e in events) {
      final DateTime d = DateTime(e.at.year, e.at.month, e.at.day);
      final int dayIndex = d.difference(start).inDays;
      if (dayIndex >= 0 && dayIndex < 7) counts[dayIndex]++;
    }
    return WeekSeen(counts);
  });
});

@immutable
class MullStats {
  const MullStats({
    required this.wordsSeen,
    required this.bookmarked,
    required this.notes,
    required this.perDay,
    required this.heatmap,
    required this.mostRevisited,
    required this.longestRun,
    required this.daysIn,
  });

  final int wordsSeen;
  final int bookmarked;
  final int notes;

  /// Thirty buckets, oldest first; today is last.
  final List<int> perDay;

  /// 7 weekdays (Monday first) x 12 two-hour blocks.
  final List<List<int>> heatmap;
  final List<SeenWord> mostRevisited;
  final int longestRun;

  /// Days since the first seen event; drives the first-week copy.
  final int daysIn;

  int get heatmapMax => heatmap.fold(0, (int m, List<int> row) => row.fold(m, (int a, int b) => a > b ? a : b));
}

/// Stats is a mirror, not a scoreboard. No level, no estimate of words
/// known, no goal ring. autoDispose: it reads the whole seen_events log and
/// re-runs on every seen change, so it lives only while the screen does.
final FutureProvider<MullStats> statsProvider = FutureProvider.autoDispose<MullStats>((Ref ref) async {
  final UserRepository user = ref.watch(userRepositoryProvider);
  final AsyncValue<Map<String, SeenWord>> seenAsync = ref.watch(seenMapProvider);
  final Map<String, SeenWord> seenMap =
      seenAsync.value ?? await ref.watch(seenMapProvider.future);
  final Set<String>? bookmarks = ref.watch(bookmarksProvider).value;

  final int wordsSeen = seenMap.length;
  final int bookmarked = bookmarks?.length ?? await user.bookmarkCount();
  final int notes = await user.noteCount();
  final List<DateTime> eventTimes = await user.allSeenEventTimestamps();

  final DateTime now = DateTime.now();
  final DateTime today = DateTime(now.year, now.month, now.day);
  final List<int> perDay = List<int>.filled(30, 0);
  final List<List<int>> heat = List<List<int>>.generate(7, (_) => List<int>.filled(12, 0));
  final Set<DateTime> days = <DateTime>{};
  for (final DateTime at in eventTimes) {
    final DateTime d = DateTime(at.year, at.month, at.day);
    days.add(d);
    final int ago = today.difference(d).inDays;
    if (ago >= 0 && ago < 30) perDay[29 - ago]++;
    heat[at.weekday - 1][at.hour ~/ 2]++;
  }
  // Longest run of consecutive days with at least one word seen.
  final List<DateTime> sorted = days.toList()..sort();
  int longest = 0;
  int run = 0;
  DateTime? prev;
  for (final DateTime d in sorted) {
    run = prev != null && d.difference(prev).inDays == 1 ? run + 1 : 1;
    if (run > longest) longest = run;
    prev = d;
  }
  final int daysIn = sorted.isEmpty ? 0 : today.difference(sorted.first).inDays + 1;

  final List<SeenWord> revisited = <SeenWord>[
    for (final SeenWord w in seenMap.values)
      if (w.seenCount > 1) w,
  ]..sort((SeenWord a, SeenWord b) {
      final int byCount = b.seenCount.compareTo(a.seenCount);
      return byCount != 0 ? byCount : b.lastSeenAt.compareTo(a.lastSeenAt);
    });

  return MullStats(
    wordsSeen: wordsSeen,
    bookmarked: bookmarked,
    notes: notes,
    perDay: perDay,
    heatmap: heat,
    mostRevisited: revisited.take(8).toList(growable: false),
    longestRun: longest,
    daysIn: daysIn,
  );
});
