import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/motion/pressable.dart';
import '../../core/router/router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/palette.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/utils/format.dart';
import '../stats/stats_providers.dart';

/// The card that leads More: words seen this week and seven small bars,
/// styled after HeadShorts's stats card and sensitive to every Mull theme.
/// Tapping it opens Stats.
///
/// The bars share one fixed ceiling rather than scaling to the week's best day,
/// so no day is ever "the best" and none reads as behind. It watches only its
/// own provider so a seen event rebuilds this card and nothing around it.
class MoreStatsCard extends ConsumerWidget {
  const MoreStatsCard({super.key});

  /// A day's bar is full at this many words; more is clamped.
  static const double ceilingWords = 30.0;

  static const double _barsHeight = 52.0;
  static const double _barWidth = 8.0;
  static const String _nbsp = '\u00a0';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final MullColors c = context.colors;
    final WeekSeen? week = ref.watch(weekSeenProvider).value;
    final int total = week?.total ?? 0;
    final bool loaded = week != null;
    final bool empty = loaded && total == 0;

    // Stable height while loading: the same two lines, holding a blank.
    final String value = !loaded
        ? _nbsp
        : (empty ? 'Nothing seen yet' : '${grouped(total)} ${total == 1 ? 'word' : 'words'}');
    final String sub = !loaded
        ? _nbsp
        : (empty ? 'Fills as you mull' : 'Seen this week');
    final Color onCard = c.onPrimaryContainer;
    final int today = DateTime.now().weekday - 1;
    final bool showBars = MediaQuery.textScalerOf(context).scale(1) < 1.5;

    return Semantics(
      button: true,
      label: 'Stats. ${value.trim()}. ${sub.trim()}',
      excludeSemantics: true,
      onTap: () => unawaited(context.push(Routes.stats)),
      child: Pressable(
        onTap: () => unawaited(context.push(Routes.stats)),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: c.primaryContainer,
            borderRadius: Radii.cardR,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 10, 16),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Icon(Icons.insights_rounded, size: 18, color: onCard),
                          const SizedBox(width: 6),
                          Text(
                            'Stats',
                            style: MullType.label.copyWith(
                              fontSize: 13,
                              letterSpacing: 0,
                              color: onCard,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        value,
                        style: MullType.title.copyWith(
                          fontSize: 26,
                          height: 1.1,
                          color: onCard,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        sub,
                        style: MullType.note.copyWith(
                          height: 1.35,
                          color: onCard,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                if (showBars)
                  SizedBox(
                    height: _barsHeight,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        for (int i = 0; i < 7; i++) ...<Widget>[
                          if (i > 0) const SizedBox(width: Space.xs),
                          _Bar(
                            count: week?.counts[i] ?? 0,
                            color: (week?.counts[i] ?? 0) == 0
                                ? onCard.withValues(alpha: 0.25)
                                : i == today
                                    ? onCard
                                    : c.primary,
                          ),
                        ],
                      ],
                    ),
                  ),
                Icon(Icons.chevron_right_rounded, size: 24, color: onCard),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.count, required this.color});

  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final double fraction = (count / MoreStatsCard.ceilingWords).clamp(0.0, 1.0);
    final double h = count <= 0
        ? 3.0
        : (fraction * MoreStatsCard._barsHeight).clamp(4.0, MoreStatsCard._barsHeight);
    return Container(
      width: MoreStatsCard._barWidth,
      height: h,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3),
      ),
    );
  }
}
