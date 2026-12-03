import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../settings/settings_controller.dart';

/// All customizable widgets available on the Home tab.
enum HomeWidgetId {
  wordOfDay,
  dueRevisit,
  continueShelf,
  recentLookups,
  quickQuiz,
  mostRevisited,
  shelvesGrid,
  myShelf,
  phraseOfDay,
}

@immutable
class HomeWidgetMeta {
  const HomeWidgetMeta({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.defaultEnabled = true,
  });

  final HomeWidgetId id;
  final String title;
  final String subtitle;
  final IconData icon;
  final bool defaultEnabled;
}

/// Ordered catalog of all Home widgets and their default visibility.
const List<HomeWidgetMeta> kHomeWidgetCatalog = <HomeWidgetMeta>[
  HomeWidgetMeta(
    id: HomeWidgetId.wordOfDay,
    title: 'Word of the day',
    subtitle: 'One curated word each day',
    icon: Icons.wb_sunny_outlined,
  ),
  HomeWidgetMeta(
    id: HomeWidgetId.dueRevisit,
    title: 'Due to revisit',
    subtitle: 'Words ready for spaced review',
    icon: Icons.schedule_rounded,
  ),
  HomeWidgetMeta(
    id: HomeWidgetId.continueShelf,
    title: 'Continue',
    subtitle: 'Your most recent unfinished shelf',
    icon: Icons.play_circle_outline_rounded,
  ),
  HomeWidgetMeta(
    id: HomeWidgetId.recentLookups,
    title: 'Recently searched',
    subtitle: 'Words opened from Search',
    icon: Icons.history_rounded,
  ),
  HomeWidgetMeta(
    id: HomeWidgetId.quickQuiz,
    title: 'Quick quiz',
    subtitle: 'Pick any shelf for a 10-word quiz',
    icon: Icons.quiz_outlined,
  ),
  HomeWidgetMeta(
    id: HomeWidgetId.mostRevisited,
    title: 'Most revisited',
    subtitle: 'Words you have looked up most',
    icon: Icons.repeat_rounded,
    defaultEnabled: false,
  ),
  HomeWidgetMeta(
    id: HomeWidgetId.shelvesGrid,
    title: 'Shelves',
    subtitle: 'Browse topic and band shelves',
    icon: Icons.grid_view_rounded,
  ),
  HomeWidgetMeta(
    id: HomeWidgetId.myShelf,
    title: 'My shelf',
    subtitle: 'Bookmarks, reading, and custom shelves',
    icon: Icons.bookmarks_outlined,
  ),
  HomeWidgetMeta(
    id: HomeWidgetId.phraseOfDay,
    title: 'Phrase of the day',
    subtitle: 'One daily idiom or common phrase',
    icon: Icons.format_quote_rounded,
    defaultEnabled: false,
  ),
];

final Map<HomeWidgetId, HomeWidgetMeta> kHomeWidgetMetaById =
    <HomeWidgetId, HomeWidgetMeta>{
      for (final HomeWidgetMeta m in kHomeWidgetCatalog) m.id: m,
    };

@immutable
class HomeWidgetConfig {
  const HomeWidgetConfig({required this.id, required this.enabled});

  final HomeWidgetId id;
  final bool enabled;

  HomeWidgetConfig copyWith({bool? enabled}) =>
      HomeWidgetConfig(id: id, enabled: enabled ?? this.enabled);

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id.name,
    'enabled': enabled,
  };

  @override
  bool operator ==(Object other) =>
      other is HomeWidgetConfig && other.id == id && other.enabled == enabled;

  @override
  int get hashCode => Object.hash(id, enabled);
}

List<HomeWidgetConfig> defaultHomeWidgetConfigs() => <HomeWidgetConfig>[
  for (final HomeWidgetMeta meta in kHomeWidgetCatalog)
    HomeWidgetConfig(id: meta.id, enabled: meta.defaultEnabled),
];

/// Reconciles stored Home widget config against [kHomeWidgetCatalog], keeping
/// user order for known IDs and appending any new catalog items at their
/// default state.
List<HomeWidgetConfig> reconcileHomeWidgetConfigs(List<HomeWidgetConfig> stored) {
  final Set<HomeWidgetId> seen = <HomeWidgetId>{};
  final List<HomeWidgetConfig> result = <HomeWidgetConfig>[];
  for (final HomeWidgetConfig cfg in stored) {
    if (kHomeWidgetMetaById.containsKey(cfg.id) && seen.add(cfg.id)) {
      result.add(cfg);
    }
  }
  for (final HomeWidgetMeta meta in kHomeWidgetCatalog) {
    if (seen.add(meta.id)) {
      result.add(HomeWidgetConfig(id: meta.id, enabled: meta.defaultEnabled));
    }
  }
  if (!result.any((HomeWidgetConfig c) => c.enabled)) {
    return defaultHomeWidgetConfigs();
  }
  return result;
}

class HomeWidgetsNotifier extends Notifier<List<HomeWidgetConfig>> {
  static const String prefKey = 'home.widgets';

  SharedPreferences get _prefs => ref.read(prefsProvider);

  @override
  List<HomeWidgetConfig> build() {
    final SharedPreferences prefs = ref.watch(prefsProvider);
    return _decode(prefs.getString(prefKey));
  }

  static List<HomeWidgetConfig> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return defaultHomeWidgetConfigs();
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! List<Object?>) return defaultHomeWidgetConfigs();
      final Map<String, HomeWidgetId> byName = <String, HomeWidgetId>{
        for (final HomeWidgetId id in HomeWidgetId.values) id.name: id,
      };
      final List<HomeWidgetConfig> parsed = <HomeWidgetConfig>[];
      for (final Object? entry in decoded) {
        if (entry is! Map<Object?, Object?>) continue;
        final HomeWidgetId? id = byName[entry['id']];
        if (id == null) continue;
        final bool enabled = entry['enabled'] is bool
            ? entry['enabled']! as bool
            : (kHomeWidgetMetaById[id]?.defaultEnabled ?? true);
        parsed.add(HomeWidgetConfig(id: id, enabled: enabled));
      }
      return reconcileHomeWidgetConfigs(parsed);
    } on Object {
      return defaultHomeWidgetConfigs();
    }
  }

  void refresh() {
    state = _decode(_prefs.getString(prefKey));
  }

  Future<void> save(List<HomeWidgetConfig> configs) async {
    final List<HomeWidgetConfig> next = List<HomeWidgetConfig>.unmodifiable(
      reconcileHomeWidgetConfigs(configs),
    );
    state = next;
    await _prefs.setString(
      prefKey,
      jsonEncode(<Map<String, Object?>>[
        for (final HomeWidgetConfig c in next) c.toJson(),
      ]),
    );
  }

  Future<void> reset() => save(defaultHomeWidgetConfigs());
}

final NotifierProvider<HomeWidgetsNotifier, List<HomeWidgetConfig>>
homeWidgetsProvider =
    NotifierProvider<HomeWidgetsNotifier, List<HomeWidgetConfig>>(
      HomeWidgetsNotifier.new,
    );
