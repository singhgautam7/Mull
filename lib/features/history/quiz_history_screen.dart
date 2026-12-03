import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/dictionary_db.dart';
import '../../core/database/user_db.dart';
import '../../core/database/user_repository.dart';
import '../../core/motion/pressable.dart';
import '../../core/motion/shape_loader.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/palette.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/utils/format.dart';
import '../../shared/widgets/app_bottom_sheet.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_header.dart';
import '../../shared/widgets/app_icon_button.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/states.dart';
import '../dictionary/word_sheet.dart';

final StreamProvider<int> _quizHistoryRevisionProvider =
    StreamProvider.autoDispose<int>(
      (Ref ref) => ref.watch(userRepositoryProvider).watchQuizHistoryRevision(),
    );

/// Chronological log of quizzes taken across shelves with SQLite pagination
/// and per-session answer breakdown sheets.
class QuizHistoryScreen extends ConsumerStatefulWidget {
  const QuizHistoryScreen({this.pageSize = 30, super.key});

  final int pageSize;

  @override
  ConsumerState<QuizHistoryScreen> createState() => _QuizHistoryScreenState();
}

class _QuizHistoryScreenState extends ConsumerState<QuizHistoryScreen> {
  List<QuizSession> _sessions = <QuizSession>[];
  ({int totalCount, int completedCount, int totalQuestions, int totalCorrect})
  _summary = (
    totalCount: 0,
    completedCount: 0,
    totalQuestions: 0,
    totalCorrect: 0,
  );
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadPage(reset: true));
    });
  }

  Future<void> _loadPage({required bool reset}) async {
    if (!reset && (_loading || _loadingMore || !_hasMore)) return;
    final int gen = reset ? ++_generation : _generation;
    if (!reset && mounted) {
      setState(() => _loadingMore = true);
    }

    final UserRepository repo = ref.read(userRepositoryProvider);
    final int offset = reset ? 0 : _sessions.length;
    try {
      final List<QuizSession> page = await repo.quizSessionsPage(
        limit: widget.pageSize,
        offset: offset,
      );
      if (!mounted || gen != _generation) return;
      final ({
        int totalCount,
        int completedCount,
        int totalQuestions,
        int totalCorrect,
      }) summary = reset ? await repo.quizHistorySummary() : _summary;
      if (!mounted || gen != _generation) return;
      setState(() {
        _summary = summary;
        _sessions = reset ? page : <QuizSession>[..._sessions, ...page];
        _hasMore = _sessions.length < _summary.totalCount && page.isNotEmpty;
        _loading = false;
        _loadingMore = false;
      });
    } on StateError {
      // Ignored when database closes during widget test teardown.
    }
  }

  Future<void> _clearAll(BuildContext context) async {
    final bool ok = await confirmDialog(
      context,
      title: 'Clear quiz history?',
      message:
          'All saved quiz sessions and answer logs will be removed. Shelf word counts and seen progress stay unchanged.',
      confirmLabel: 'Clear',
    );
    if (!ok) return;
    await ref.read(userRepositoryProvider).clearQuizHistory();
  }

  Future<void> _deleteSession(QuizSession session) async {
    setState(() {
      _sessions = _sessions.where((QuizSession s) => s.id != session.id).toList();
    });
    await ref.read(userRepositoryProvider).deleteQuizSession(session.id);
    if (mounted) unawaited(_loadPage(reset: true));
  }

  Future<void> _openBreakdown(QuizSession session, String shelfTitle) async {
    final UserRepository repo = ref.read(userRepositoryProvider);
    final DictionaryDb dict = ref.read(dictProvider);
    final List<QuizAnswer> answers = await repo.quizAnswersForSession(session.id);
    final List<String> keys = answers
        .map((QuizAnswer a) => a.wordKey)
        .toSet()
        .toList();
    final ShelfRows rows = keys.isEmpty
        ? ShelfRows.empty
        : await dict.shelfRows(keys);
    final Map<String, DictionaryWord> wordsByKey = <String, DictionaryWord>{
      for (final DictionaryWord w in rows.words) w.wordKey: w,
    };
    if (!mounted) return;

    final int pct = session.questionCount == 0
        ? 0
        : ((session.correctCount * 100) / session.questionCount).round();
    final String whenLabel =
        '${dayGroupLabel(session.startedAt)} at ${timeOfDayClock(session.startedAt)}';
    final String scoreLabel = session.wasAbandoned
        ? 'Ended early · ${session.correctCount} / ${answers.length} answered'
        : '${session.correctCount} / ${session.questionCount} correct ($pct%)';

    await showAppBottomSheet<void>(
      context: context,
      title: shelfTitle,
      description: '$whenLabel · $scoreLabel',
      builder: (BuildContext ctx) {
        final MullColors c = ctx.colors;
        if (answers.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.md),
            child: Text(
              'No questions were answered in this session.',
              style: MullType.body.copyWith(color: c.onSurfaceVariant),
            ),
          );
        }
        return Container(
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: Radii.cardR,
            border: Border.all(color: c.outline),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: <Widget>[
              for (int i = 0; i < answers.length; i++) ...<Widget>[
                if (i > 0) Divider(color: c.divider, height: 1),
                _AnswerRow(
                  answer: answers[i],
                  word: wordsByKey[answers[i].wordKey],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  static String _durationText(DateTime start, DateTime end) {
    final Duration diff = end.difference(start);
    if (diff.inSeconds < 1) return '<1s';
    if (diff.inMinutes < 1) return '${diff.inSeconds}s';
    final int secs = diff.inSeconds % 60;
    return '${diff.inMinutes}m ${secs}s';
  }

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    ref.listen<AsyncValue<int>>(_quizHistoryRevisionProvider, (
      AsyncValue<int>? prev,
      AsyncValue<int> next,
    ) {
      if (prev?.value != null && next.value != null && prev!.value != next.value) {
        unawaited(_loadPage(reset: true));
      }
    });

    final Map<String, Collection> bySlug = ref.watch(collectionBySlugProvider);
    final int avgAccuracy = _summary.totalQuestions == 0
        ? 0
        : ((_summary.totalCorrect * 100) / _summary.totalQuestions).round();

    final List<({DateTime day, List<QuizSession> sessions})> groups =
        <({DateTime day, List<QuizSession> sessions})>[];
    for (final QuizSession s in _sessions) {
      final DateTime local = s.startedAt.toLocal();
      final DateTime day = DateTime(local.year, local.month, local.day);
      if (groups.isEmpty || groups.last.day != day) {
        groups.add((day: day, sessions: <QuizSession>[s]));
      } else {
        groups.last.sessions.add(s);
      }
    }

    return Scaffold(
      body: HeaderPage(
        header: AppHeader(
          title: 'Quiz history',
          onBack: () => context.pop(),
          actions: <Widget>[
            if (_summary.totalCount > 0)
              Builder(
                builder: (BuildContext anchor) => AppIconButton(
                  icon: Icons.more_horiz_rounded,
                  semanticLabel: 'More',
                  onPressed: () async {
                    final String? action = await showAppMenu<String>(
                      context: context,
                      anchorContext: anchor,
                      entries: const <AppMenuEntry<String>>[
                        AppMenuEntry<String>(
                          value: 'clear',
                          label: 'Clear quiz history',
                          icon: Icons.delete_outline_rounded,
                          danger: true,
                        ),
                      ],
                    );
                    if (action == 'clear' && context.mounted) {
                      await _clearAll(context);
                    }
                  },
                ),
              ),
          ],
        ),
        body: _loading
            ? const SizedBox.shrink()
            : _summary.totalCount == 0
            ? const EmptyState(
                title: 'No quizzes taken yet',
                message:
                    'Quizzes you take on any shelf appear here with your score, duration, and answers.',
              )
            : NotificationListener<ScrollNotification>(
                onNotification: (ScrollNotification n) {
                  if (_hasMore &&
                      !_loadingMore &&
                      n.metrics.pixels >= n.metrics.maxScrollExtent - 320) {
                    unawaited(_loadPage(reset: false));
                  }
                  return false;
                },
                child: CustomScrollView(
                  slivers: <Widget>[
                    HeaderPage.sliverGap(),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          Space.screen,
                          0,
                          Space.screen,
                          Space.md,
                        ),
                        child: Text(
                          _summary.completedCount > 0
                              ? '${plural(_summary.totalCount, 'quiz', 'quizzes').toUpperCase()} · $avgAccuracy% ACCURACY'
                              : plural(_summary.totalCount, 'quiz', 'quizzes').toUpperCase(),
                          style: MullType.monoLabel.copyWith(color: c.onSurfaceMuted),
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: Space.screen,
                      ),
                      sliver: SliverList.builder(
                        itemCount: groups.length,
                        itemBuilder: (BuildContext context, int groupIdx) {
                          final ({DateTime day, List<QuizSession> sessions})
                          group = groups[groupIdx];
                          return Padding(
                            padding: const EdgeInsets.only(bottom: Space.xl),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                Padding(
                                  padding: const EdgeInsets.only(bottom: Space.sm),
                                  child: Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Text(
                                          dayGroupLabel(group.day).toUpperCase(),
                                          style: MullType.sectionHeader.copyWith(
                                            color: c.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        plural(
                                          group.sessions.length,
                                          'quiz',
                                          'quizzes',
                                        ),
                                        style: MullType.monoLabel.copyWith(
                                          color: c.onSurfaceMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  decoration: BoxDecoration(
                                    color: c.surfaceContainer,
                                    borderRadius: Radii.cardR,
                                    border: Border.all(color: c.outline),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Column(
                                    children: <Widget>[
                                      for (int i = 0;
                                          i < group.sessions.length;
                                          i++) ...<Widget>[
                                        if (i > 0)
                                          Divider(color: c.divider, height: 1),
                                        _QuizSessionRow(
                                          session: group.sessions[i],
                                          shelfTitle:
                                              bySlug[group.sessions[i].collectionSlug]
                                                  ?.title ??
                                              group.sessions[i].collectionSlug,
                                          durationText:
                                              group.sessions[i].completedAt != null
                                              ? _durationText(
                                                  group.sessions[i].startedAt,
                                                  group.sessions[i].completedAt!,
                                                )
                                              : null,
                                          onTap: () => unawaited(
                                            _openBreakdown(
                                              group.sessions[i],
                                              bySlug[group.sessions[i].collectionSlug]
                                                      ?.title ??
                                                  group.sessions[i].collectionSlug,
                                            ),
                                          ),
                                          onDelete: () => unawaited(
                                            _deleteSession(group.sessions[i]),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          Space.screen,
                          Space.xs,
                          Space.screen,
                          Space.bottomSafe,
                        ),
                        child: _loadingMore
                            ? Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                spacing: Space.sm,
                                children: <Widget>[
                                  ShapeLoader(size: 18, color: c.primary),
                                  Text(
                                    'Loading older quizzes',
                                    style: MullType.monoLabel.copyWith(
                                      color: c.onSurfaceMuted,
                                    ),
                                  ),
                                ],
                              )
                            : _hasMore
                            ? Center(
                                child: AppButton(
                                  label: 'Load more',
                                  type: AppButtonType.outlined,
                                  compact: true,
                                  onPressed: () => unawaited(_loadPage(reset: false)),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

class _QuizSessionRow extends StatelessWidget {
  const _QuizSessionRow({
    required this.session,
    required this.shelfTitle,
    required this.durationText,
    required this.onTap,
    required this.onDelete,
  });

  final QuizSession session;
  final String shelfTitle;
  final String? durationText;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    final int pct = session.questionCount == 0
        ? 0
        : ((session.correctCount * 100) / session.questionCount).round();
    final bool good = !session.wasAbandoned && pct >= 60;
    final String badgeText = session.wasAbandoned ? 'Left' : '$pct%';
    final String subtitle = session.wasAbandoned
        ? 'Ended early · ${session.correctCount} / ${session.questionCount} correct'
        : '${session.correctCount} / ${session.questionCount} correct${durationText != null ? ' · $durationText' : ''}';

    return Dismissible(
      key: ValueKey<int>(session.id),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => onDelete(),
      background: Container(
        color: c.dangerContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: Space.lg),
        child: Icon(Icons.delete_outline_rounded, color: c.onDangerContainer),
      ),
      child: Pressable(
        kind: PressKind.row,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.md,
            ),
            child: Row(
              spacing: Space.md,
              children: <Widget>[
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: good ? c.primaryContainer : c.surfaceContainerHigh,
                    borderRadius: Radii.mediumR,
                  ),
                  child: Text(
                    badgeText,
                    style: MullType.monoLabel.copyWith(
                      color: good ? c.onPrimaryContainer : c.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        shelfTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MullType.titleMedium.copyWith(color: c.onSurface),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MullType.bodySmall.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  timeOfDayClock(session.startedAt),
                  style: MullType.monoTabular.copyWith(color: c.onSurfaceMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AnswerRow extends StatelessWidget {
  const _AnswerRow({required this.answer, required this.word});

  final QuizAnswer answer;
  final DictionaryWord? word;

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    final String headword = word?.headword ?? answer.wordKey.split('|').first;
    final bool ok = answer.wasCorrect;
    return Pressable(
      kind: PressKind.row,
      child: InkWell(
        onTap: word == null
            ? null
            : () => showWordSheet(
                context,
                wordKey: answer.wordKey,
                recordHistory: false,
              ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Space.lg,
            vertical: Space.md,
          ),
          child: Row(
            spacing: Space.md,
            children: <Widget>[
              Icon(
                ok ? Icons.check_circle_outline_rounded : Icons.cancel_outlined,
                size: 20,
                color: ok ? c.success : c.danger,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      headword,
                      style: MullType.titleMedium.copyWith(color: c.onSurface),
                    ),
                    if (word != null)
                      Text(
                        word!.definitionShort,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MullType.bodySmall.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              if (word != null)
                Icon(Icons.chevron_right_rounded, color: c.onSurfaceMuted),
            ],
          ),
        ),
      ),
    );
  }
}
