import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/dictionary_db.dart';
import '../../core/motion/motion.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/palette.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/utils/format.dart';
import '../../shared/widgets/section_header.dart';
import '../../shared/widgets/shelf_icon.dart';
import '../collections/collection_cards.dart';
import 'settings_controller.dart';
import 'settings_widgets.dart';

/// Word shelves eligible for Word of the day: every pre-built word shelf
/// (`band`, `topic`) and every user shelf that is not phrase-only.
List<Collection> wotdEligibleShelves(
  List<Collection> all,
  ({Set<String> withWords, Set<String> withPhrases}) kinds,
) => <Collection>[
  for (final Collection c in all)
    if (c.isUsers
        ? !kinds.withPhrases.contains(c.slug) || kinds.withWords.contains(c.slug)
        : c.isMixable)
      c,
];

IconData _bandIcon(String slug) => switch (slug) {
  'core' => Icons.spa_outlined,
  'everyday' => Icons.wb_sunny_outlined,
  'well_read' => Icons.menu_book_outlined,
  'uncommon' => Icons.auto_awesome_outlined,
  _ => Icons.layers_outlined,
};

/// Lets the user pick which word shelves feed Word of the day (Home, widget,
/// and notification). All pre-built word shelves are on by default; idiom and
/// phrase-only shelves never appear here.
class WotdShelvesScreen extends ConsumerWidget {
  const WotdShelvesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppSettings s = ref.watch(settingsProvider);
    final SettingsController ctl = ref.read(settingsProvider.notifier);
    final List<Collection> all = ref.watch(collectionsProvider);
    final ({Set<String> withWords, Set<String> withPhrases}) kinds =
        ref.watch(shelfKindsProvider);
    final List<Collection> eligible = wotdEligibleShelves(all, kinds);

    final List<Collection> yours =
        eligible.where((Collection c) => c.isUsers).toList();
    final List<Collection> bands =
        eligible.where((Collection c) => c.kind == 'band').toList();
    final List<Collection> topics =
        eligible.where((Collection c) => c.kind == 'topic').toList();

    Widget group(String label, List<Collection> items) => SettingsGroup(
      label: label,
      children: <Widget>[
        for (final Collection c in items)
          _ShelfToggleRow(
            collection: c,
            checked: s.isWotdShelfEnabled(c),
            onChanged: (bool v) => ctl.setWotdShelf(c, enabled: v),
          ),
      ],
    );

    return SettingsScaffold(
      title: 'Word of the day',
      children: <Widget>[
        const Padding(
          padding: EdgeInsets.only(bottom: Space.lg),
          child: InfoNote(
            'Choose which shelves supply today\'s word. Only words are included, never idioms or phrases.',
          ),
        ),
        if (bands.isNotEmpty) group('Bands', bands),
        if (topics.isNotEmpty) group('Topics', topics),
        if (yours.isNotEmpty) group('My Shelf', yours),
      ],
    );
  }
}

/// One shelf row styled after the Add-to-shelf toggle sheet: 40dp shelf tile,
/// title, word count, and a trailing switch; the whole row toggles it.
class _ShelfToggleRow extends StatelessWidget {
  const _ShelfToggleRow({
    required this.collection,
    required this.checked,
    required this.onChanged,
  });

  final Collection collection;
  final bool checked;
  final ValueChanged<bool> onChanged;

  void _toggle() {
    MullHaptics.tick();
    onChanged(!checked);
  }

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    final Widget leading = collection.isUsers
        ? ShelfIcon.of(
            slug: collection.slug,
            icon: collection.icon,
            color: collection.color,
          )
        : Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: c.primaryContainer,
              borderRadius: Radii.mediumR,
            ),
            child: Icon(
              collection.kind == 'band'
                  ? _bandIcon(collection.slug)
                  : topicIcon(collection.icon),
              size: 22,
              color: c.onPrimaryContainer,
            ),
          );

    return MergeSemantics(
      child: Semantics(
        toggled: checked,
        label: collection.title,
        child: Pressable(
          kind: PressKind.row,
          child: InkWell(
            borderRadius: Radii.largeR,
            onTap: _toggle,
            child: Container(
              constraints: const BoxConstraints(minHeight: 64),
              padding: const EdgeInsets.symmetric(
                horizontal: Space.lg,
                vertical: Space.sm,
              ),
              child: Row(
                spacing: Space.md,
                children: <Widget>[
                  leading,
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          collection.title,
                          style: MullType.titleMedium.copyWith(color: c.onSurface),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${grouped(collection.wordCount)} ${collection.wordCount == 1 ? 'word' : 'words'}',
                          style: MullType.monoLabel.copyWith(
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // The row's tap is the only toggle; the switch only draws it.
                  ExcludeSemantics(
                    child: IgnorePointer(
                      child: Switch.adaptive(
                        value: checked,
                        onChanged: onChanged,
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
