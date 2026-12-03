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
import '../../shared/widgets/app_snackbar.dart';
import '../../shared/widgets/fields.dart';
import '../../shared/widgets/states.dart';
import '../dictionary/idiom_sheet.dart';
import '../dictionary/word_sheet.dart';

final StreamProvider<int> _wordHistoryRevisionProvider =
    StreamProvider.autoDispose<int>(
      (Ref ref) => ref.watch(userRepositoryProvider).watchWordHistoryRevision(),
    );

/// Chronological log of opened words and phrases with SQLite pagination and
/// incremental off-isolate dictionary resolution.
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({this.pageSize = 40, super.key});

  final int pageSize;

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  final TextEditingController _search = TextEditingController();
  final Map<String, DictionaryWord> _words = <String, DictionaryWord>{};
  final Map<String, Phrase> _phrases = <String, Phrase>{};

  List<WordHistoryEntry> _entries = <WordHistoryEntry>[];
  int _totalAll = 0;
  int _totalFiltered = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  int _generation = 0;
  Timer? _debounce;

  String get _query => _search.text.trim();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadPage(reset: true));
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 140), () {
      if (mounted) unawaited(_loadPage(reset: true));
    });
    setState(() {});
  }

  Future<void> _loadPage({required bool reset}) async {
    if (!reset && (_loading || _loadingMore || !_hasMore)) return;
    final int gen = reset ? ++_generation : _generation;
    if (reset) {
      if (mounted) setState(() => _loadingMore = false);
    } else {
      if (mounted) setState(() => _loadingMore = true);
    }

    final UserRepository repo = ref.read(userRepositoryProvider);
    final DictionaryDb dict = ref.read(dictProvider);
    final String q = _query;
    final int offset = reset ? 0 : _entries.length;

    try {
      final List<WordHistoryEntry> page = await repo.wordHistoryPage(
        limit: widget.pageSize,
        offset: offset,
        query: q,
      );
      if (!mounted || gen != _generation) return;

      int totalAll = _totalAll;
      int totalFiltered = _totalFiltered;
      if (reset) {
        totalAll = q.isEmpty ? await repo.wordHistoryCount() : await repo.wordHistoryCount();
        totalFiltered = q.isEmpty ? totalAll : await repo.wordHistoryCount(query: q);
      }
      if (!mounted || gen != _generation) return;

      final List<String> missing = <String>{
        for (final WordHistoryEntry e in page)
          if (!_words.containsKey(e.wordKey) && !_phrases.containsKey(e.wordKey))
            e.wordKey,
      }.toList();
      if (missing.isNotEmpty) {
        final ShelfRows resolved = await dict.shelfRows(missing);
        if (!mounted || gen != _generation) return;
        for (final DictionaryWord w in resolved.words) {
          _words[w.wordKey] = w;
        }
        for (final Phrase p in resolved.phrases) {
          _phrases[p.phraseKey] = p;
        }
      }

      setState(() {
        _entries = reset ? page : <WordHistoryEntry>[..._entries, ...page];
        _totalAll = totalAll;
        _totalFiltered = totalFiltered;
        _hasMore = _entries.length < _totalFiltered && page.isNotEmpty;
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
      title: 'Clear lookup history?',
      message:
          'Every entry in History will be removed. Your shelves, bookmarks and seen progress stay untouched.',
      confirmLabel: 'Clear',
    );
    if (!ok) return;
    await ref.read(userRepositoryProvider).clearWordHistory();
  }

  Future<void> _deleteEntry(WordHistoryEntry entry) async {
    final UserRepository user = ref.read(userRepositoryProvider);
    setState(() {
      _entries = _entries.where((WordHistoryEntry e) => e.id != entry.id).toList();
      _totalAll = (_totalAll - 1).clamp(0, _totalAll);
      _totalFiltered = (_totalFiltered - 1).clamp(0, _totalFiltered);
    });
    await user.deleteWordHistoryEntry(entry.id);
    if (!mounted) return;
    AppSnackbar.undo(
      context,
      'Removed from history',
      () => user.insertWordHistoryEntry(
        wordKey: entry.wordKey,
        openedAt: entry.openedAt,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    ref.listen<AsyncValue<int>>(_wordHistoryRevisionProvider, (
      AsyncValue<int>? prev,
      AsyncValue<int> next,
    ) {
      if (prev?.value != null && next.value != null && prev!.value != next.value) {
        unawaited(_loadPage(reset: true));
      }
    });

    final List<({DateTime day, List<WordHistoryEntry> entries})> groups =
        <({DateTime day, List<WordHistoryEntry> entries})>[];
    for (final WordHistoryEntry entry in _entries) {
      final DateTime local = entry.openedAt.toLocal();
      final DateTime day = DateTime(local.year, local.month, local.day);
      if (groups.isEmpty || groups.last.day != day) {
        groups.add((day: day, entries: <WordHistoryEntry>[entry]));
      } else {
        groups.last.entries.add(entry);
      }
    }

    return Scaffold(
      body: HeaderPage(
        header: AppHeader(
          title: 'History',
          onBack: () => context.pop(),
          actions: <Widget>[
            if (_totalAll > 0)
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
                          label: 'Clear history',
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
            : _totalAll == 0
            ? const EmptyState(
                title: 'No history yet',
                message:
                    'Words and phrases you open appear here with when you looked them up.',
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
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => FocusScope.of(context).unfocus(),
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
                          child: SearchField(
                            controller: _search,
                            hint: 'Search history',
                            onChanged: _onSearchChanged,
                          ),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(
                            Space.screen,
                            0,
                            Space.screen,
                            Space.md,
                          ),
                          child: Text(
                            _query.isEmpty
                                ? plural(_totalAll, 'entry', 'entries').toUpperCase()
                                : 'SHOWING $_totalFiltered OF $_totalAll',
                            style: MullType.monoLabel.copyWith(color: c.onSurfaceMuted),
                          ),
                        ),
                      ),
                      if (_entries.isEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.all(Space.xl),
                            child: Center(
                              child: Text(
                                'No lookups match',
                                style: MullType.body.copyWith(color: c.onSurfaceMuted),
                              ),
                            ),
                          ),
                        )
                      else ...<Widget>[
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: Space.screen,
                          ),
                          sliver: SliverList.builder(
                            itemCount: groups.length,
                            itemBuilder: (BuildContext context, int groupIdx) {
                              final ({DateTime day, List<WordHistoryEntry> entries})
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
                                              group.entries.length,
                                              'word',
                                              'words',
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
                                              i < group.entries.length;
                                              i++) ...<Widget>[
                                            if (i > 0)
                                              Divider(color: c.divider, height: 1),
                                            _HistoryRow(
                                              entry: group.entries[i],
                                              word: _words[group.entries[i].wordKey],
                                              phrase: _phrases[group.entries[i].wordKey],
                                              onDelete: () => unawaited(
                                                _deleteEntry(group.entries[i]),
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
                                        'Loading older lookups',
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
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.entry,
    required this.word,
    required this.phrase,
    required this.onDelete,
  });

  final WordHistoryEntry entry;
  final DictionaryWord? word;
  final Phrase? phrase;
  final VoidCallback onDelete;

  String get _title =>
      word?.headword ?? phrase?.phrase ?? entry.wordKey.split('|').first;

  String get _posOrKind => word != null
      ? posLabel(word!.pos)
      : (phrase != null ? phrase!.type : '');

  String? get _definition => word?.definitionShort ?? phrase?.meaning;

  void _open(BuildContext context) {
    if (phrase != null) {
      final Phrase p = phrase!;
      unawaited(
        showIdiomSheet(
          context,
          idiom: p.toIdiom(),
          recordHistory: false,
        ),
      );
      return;
    }
    unawaited(
      showWordSheet(
        context,
        wordKey: entry.wordKey,
        recordHistory: false,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    final String time = timeOfDayClock(entry.openedAt);
    return Dismissible(
      key: ValueKey<int>(entry.id),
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
          onTap: () => _open(context),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.md,
            ),
            child: Row(
              spacing: Space.md,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        spacing: Space.sm,
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              _title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MullType.titleMedium.copyWith(color: c.onSurface),
                            ),
                          ),
                          if (_posOrKind.isNotEmpty)
                            Text(
                              _posOrKind,
                              style: MullType.monoLabel.copyWith(
                                color: c.onSurfaceMuted,
                              ),
                            ),
                        ],
                      ),
                      if (_definition != null) ...<Widget>[
                        const SizedBox(height: 2),
                        Text(
                          _definition!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MullType.bodySmall.copyWith(
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Text(
                  time,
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
