import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/dictionary_db.dart';
import '../../core/database/user_db.dart';
import '../../core/motion/motion.dart';
import '../../core/providers.dart';
import '../../core/router/router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/palette.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/utils/format.dart';
import '../../shared/widgets/app_bottom_sheet.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/section_header.dart';
import '../../shared/widgets/shelf_icon.dart';
import '../../shared/widgets/states.dart';
import '../collections/collection_cards.dart';
import '../dictionary/idiom_sheet.dart';
import '../dictionary/word_sheet.dart';
import '../quiz/quiz_screen.dart';

/// Data-gated spaced-repetition review card. Hidden when nothing is due.
class DueToRevisitWidget extends ConsumerWidget {
  const DueToRevisitWidget({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final int dueCount = ref.watch(dueWordsCountProvider);
    if (dueCount == 0) return const SizedBox.shrink();
    final MullColors c = context.colors;
    final String noun = dueCount == 1 ? 'word' : 'words';
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SectionHeader(
            label: 'Due to revisit',
            trailing: SectionHeaderAction(
              label: 'Review',
              onTap: () => context.go(Routes.dueReview),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.screen),
            child: _HomeActionCard(
              icon: Icons.schedule_rounded,
              title: '${grouped(dueCount)} $noun due for review',
              subtitle: 'Ready to mull on your spaced-repetition schedule',
              badgeColor: c.primaryContainer,
              badgeIconColor: c.onPrimaryContainer,
              onTap: () => context.go(Routes.dueReview),
            ),
          ),
        ],
      ),
    );
  }
}

/// Card that asks the user which shelf to quiz, then launches [QuizScreen].
class QuickQuizWidget extends ConsumerWidget {
  const QuickQuizWidget({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final MullColors c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const SectionHeader(label: 'Quick quiz'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.screen),
            child: _HomeActionCard(
              icon: Icons.quiz_outlined,
              title: 'Test yourself on a shelf',
              subtitle:
                  'Choose any word shelf with at least ${QuizScreen.minimumWords} words',
              badgeColor: c.primaryContainer,
              badgeIconColor: c.onPrimaryContainer,
              onTap: () => unawaited(_pickShelfAndStartQuiz(context, ref)),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickShelfAndStartQuiz(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final ({Set<String> withWords, Set<String> withPhrases}) kinds = ref.read(
      shelfKindsProvider,
    );
    final List<Collection> all = ref.read(collectionsProvider);
    final List<Collection> eligible = <Collection>[
      for (final Collection col in all)
        if (col.isMixable &&
            kinds.withWords.contains(col.slug) &&
            col.wordCount >= QuizScreen.minimumWords)
          col,
    ];
    final String? slug = await showAppBottomSheet<String>(
      context: context,
      title: 'Quick quiz',
      description: 'Pick a shelf for a ${QuizScreen.minimumWords}-word quiz.',
      builder: (BuildContext ctx) {
        final MullColors c = ctx.colors;
        if (eligible.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.lg),
            child: Text(
              'No shelves with at least ${QuizScreen.minimumWords} words are ready yet.',
              style: MullType.body.copyWith(color: c.onSurfaceVariant),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: <Widget>[
            for (final Collection col in eligible)
              Pressable(
                kind: PressKind.row,
                child: Material(
                  color: c.surfaceContainer,
                  shape: RoundedRectangleBorder(
                    borderRadius: Radii.cardR,
                    side: BorderSide(color: c.outline),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    splashFactory: InkSparkle.splashFactory,
                    splashColor: c.onSurface.withValues(alpha: 0.1),
                    highlightColor: c.onSurface.withValues(alpha: 0.06),
                    onTap: () => Navigator.of(ctx).pop(col.slug),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        spacing: Space.md,
                        children: <Widget>[
                          if (col.isUsers)
                            ShelfIcon.of(
                              slug: col.slug,
                              icon: col.icon,
                              color: col.color,
                              size: 38,
                            )
                          else
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: c.primaryContainer,
                                borderRadius: Radii.mediumR,
                              ),
                              child: Icon(
                                topicIcon(col.icon),
                                size: 20,
                                color: c.onPrimaryContainer,
                              ),
                            ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  col.title,
                                  style: MullType.titleMedium.copyWith(
                                    color: c.onSurface,
                                  ),
                                ),
                                Text(
                                  '${grouped(col.wordCount)} words',
                                  style: MullType.monoLabel.copyWith(
                                    color: c.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: c.onSurfaceMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
    if (slug != null && context.mounted) {
      unawaited(context.push(Routes.quiz(slug)));
    }
  }
}

/// Data-gated horizontal strip of the user's most revisited words.
class MostRevisitedWidget extends ConsumerWidget {
  const MostRevisitedWidget({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final WordKeyList keyList = ref.watch(mostRevisitedWordKeysProvider);
    if (keyList.keys.isEmpty) return const SizedBox.shrink();

    final AsyncValue<List<DictionaryWord>> wordsAsync = ref.watch(
      mostRevisitedWordsProvider,
    );
    final List<DictionaryWord> words =
        wordsAsync.value ?? const <DictionaryWord>[];
    if (words.isEmpty && !wordsAsync.isLoading) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const SectionHeader(label: 'Most revisited'),
          if (words.isEmpty && wordsAsync.isLoading)
            const Delayed(child: _RevisitedSkeleton())
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Space.screen),
              child: Row(
                spacing: Space.sm,
                children: <Widget>[
                  for (final DictionaryWord w in words)
                    _RevisitedChip(word: w),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _RevisitedChip extends ConsumerWidget {
  const _RevisitedChip({required this.word});

  final DictionaryWord word;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final MullColors c = context.colors;
    final int seenCount = ref.watch(
      seenMapProvider.select(
        (AsyncValue<Map<String, SeenWord>> v) =>
            v.value?[word.wordKey]?.seenCount ?? 2,
      ),
    );
    return Pressable(
      kind: PressKind.chip,
      morphCorners: false,
      child: Material(
        color: c.surfaceContainer,
        shape: StadiumBorder(side: BorderSide(color: c.outline)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          splashFactory: InkSparkle.splashFactory,
          splashColor: c.onSurface.withValues(alpha: 0.1),
          highlightColor: c.onSurface.withValues(alpha: 0.06),
          onTap: () => showWordSheet(context, wordKey: word.wordKey),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: IconSpec.tapTarget),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: Space.sm,
                children: <Widget>[
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 187),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          word.headword,
                          style: MullType.titleSmall.copyWith(color: c.onSurface),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${posLabel(word.pos)} · ${word.definitionShort}',
                          style: MullType.monoLabel.copyWith(
                            fontSize: 10,
                            color: c.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: c.primaryContainer,
                      borderRadius: Radii.fullR,
                    ),
                    child: Text(
                      '$seenCount×',
                      style: MullType.monoLabel.copyWith(
                        color: c.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RevisitedSkeleton extends StatelessWidget {
  const _RevisitedSkeleton();

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    Widget pill(double width) => Container(
      width: width,
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: c.surfaceContainer,
        borderRadius: Radii.fullR,
        border: Border.all(color: c.outline),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          SkeletonLine(width: 82, height: 11),
          SizedBox(height: 5),
          SkeletonLine(width: 116, height: 9),
        ],
      ),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Space.screen),
      child: Row(
        spacing: Space.sm,
        children: <Widget>[pill(184), pill(204)],
      ),
    );
  }
}

/// Daily deterministic phrase/idiom card (disabled by default in Edit Widgets).
class PhraseOfTheDayWidget extends ConsumerWidget {
  const PhraseOfTheDayWidget({super.key});

  static String _typeLabel(String type) => switch (type) {
    'idiom' => 'Idiom',
    'phrasal_verb' => 'Phrasal verb',
    'proverb' => 'Proverb',
    'collocation' => 'Collocation',
    _ => 'Phrase',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<Phrase?> phraseAsync = ref.watch(phraseOfTheDayProvider);
    final Phrase? phrase = phraseAsync.value;
    if (!phraseAsync.isLoading && phraseAsync.hasValue && phrase == null) {
      return const SizedBox.shrink();
    }
    final MullColors c = context.colors;
    final bool loading = phrase == null || phraseAsync.isLoading;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.screen,
        0,
        Space.screen,
        Space.xl,
      ),
      child: Pressable(
        onTap: loading
            ? null
            : () => showIdiomSheet(context, idiom: phrase.toIdiom()),
        child: Container(
          padding: const EdgeInsets.all(Space.lg),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: Radii.cardR,
            border: Border.all(color: c.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const SectionHeader(
                label: 'Phrase of the day',
                accent: true,
                inset: false,
              ),
              AnimatedSize(
                duration: Motion.of(context, Motion.reflow),
                curve: Motion.curveOf(context, Motion.decelerate),
                alignment: Alignment.topLeft,
                child: SkeletonCrossFade(
                  loading: loading,
                  placeholder: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      SizedBox(height: Space.sm),
                      SkeletonLine(width: 200, height: 28, radius: Radii.thumb),
                      SizedBox(height: Space.sm),
                      SkeletonLine(width: double.infinity, height: 14),
                      SizedBox(height: Space.xs),
                      SkeletonLine(width: 180, height: 14),
                    ],
                  ),
                  child: phrase == null
                      ? const SizedBox(width: double.infinity)
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const SizedBox(height: Space.sm),
                            Text(
                              phrase.phrase,
                              style: MullType.headwordM.copyWith(
                                color: c.onSurface,
                              ),
                            ),
                            const SizedBox(height: Space.xs),
                            Text(
                              '${_typeLabel(phrase.type)} · ${phrase.register}',
                              style: MullType.monoLabel.copyWith(
                                color: c.onSurfaceMuted,
                              ),
                            ),
                            const SizedBox(height: Space.md),
                            Text(
                              phrase.meaning,
                              style: MullType.body.copyWith(
                                fontSize: 16,
                                color: c.onSurface,
                              ),
                            ),
                            if (phrase.example case final String ex
                                when ex.isNotEmpty) ...<Widget>[
                              const SizedBox(height: Space.sm),
                              Text(
                                ex,
                                style: MullType.note.copyWith(
                                  color: c.onSurfaceVariant,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            ],
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Outlined full-width button at the bottom of Home opening the widget editor.
class EditWidgetsButton extends StatelessWidget {
  const EditWidgetsButton({required this.onPressed, super.key});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.screen, 0, Space.screen, Space.md),
      child: AppButton(
        label: 'Edit widgets',
        type: AppButtonType.outlined,
        icon: Icons.tune_rounded,
        compact: true,
        fullWidth: true,
        onPressed: onPressed,
      ),
    );
  }
}

class _HomeActionCard extends StatelessWidget {
  const _HomeActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.badgeColor,
    required this.badgeIconColor,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color badgeColor;
  final Color badgeIconColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    return Pressable(
      kind: PressKind.card,
      child: Material(
        color: c.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: Radii.cardR,
          side: BorderSide(color: c.outline),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          splashFactory: InkSparkle.splashFactory,
          splashColor: c.onSurface.withValues(alpha: 0.1),
          highlightColor: c.onSurface.withValues(alpha: 0.06),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(Space.lg),
            child: Row(
              spacing: Space.md,
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: badgeColor,
                    borderRadius: Radii.mediumR,
                  ),
                  child: Icon(icon, size: 22, color: badgeIconColor),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        title,
                        style: MullType.titleMedium.copyWith(color: c.onSurface),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: MullType.note.copyWith(
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: c.onSurfaceMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
