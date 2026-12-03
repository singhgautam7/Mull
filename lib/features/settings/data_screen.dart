import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/database/user_db.dart';
import '../../core/providers.dart';
import '../../core/router/router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/palette.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../core/utils/format.dart';
import '../../shared/widgets/app_bottom_sheet.dart';
import '../../shared/widgets/app_button.dart';
import '../home/home_widgets_config.dart';
import 'settings_controller.dart';
import 'settings_widgets.dart';

/// Data settings: export, clear notes, clear seen history, and reset.
class DataScreen extends ConsumerStatefulWidget {
  const DataScreen({super.key});

  @override
  ConsumerState<DataScreen> createState() => _DataScreenState();
}

class _DataScreenState extends ConsumerState<DataScreen> {
  int _noteCount = 0;
  bool _dismissedThisMonth = false;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  /// HANDOFF 16.1: a dismissed reminder stays hidden for the calendar month.
  static const String _dismissedKey = 'data.backup_dismissed_month';
  static String get _thisMonth => DateTime.now().toIso8601String().substring(0, 7);

  Future<void> _loadState() async {
    final bool dismissed = ref.read(prefsProvider).getString(_dismissedKey) == _thisMonth;
    final int count = await ref.read(userRepositoryProvider).noteCount();
    if (!mounted) return;
    setState(() {
      _noteCount = count;
      _dismissedThisMonth = dismissed;
    });
  }

  void _dismissReminder() {
    unawaited(ref.read(prefsProvider).setString(_dismissedKey, _thisMonth));
    setState(() => _dismissedThisMonth = true);
  }

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    final List<UserCollection> shelves = ref.watch(userCollectionsProvider).value ?? const <UserCollection>[];
    final int userShelfCount = shelves.where((UserCollection s) => s.kind == 'user').length;

    final DateTime? lastExport = ref.watch(lastBackupAtProvider);
    final bool hasDataWorthSaving = _noteCount > 0 || userShelfCount > 0;
    final bool exportStale = lastExport == null ||
        DateTime.now().difference(lastExport).inDays >= 30;
    final bool showReminder = hasDataWorthSaving && exportStale && !_dismissedThisMonth;

    return SettingsScaffold(
      title: 'Data',
      children: <Widget>[
        if (showReminder) ...<Widget>[
          Container(
            padding: const EdgeInsets.all(Space.md),
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              borderRadius: Radii.cardR,
              border: Border.all(color: c.outline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  lastExport == null
                      ? 'BACKUP · NEVER EXPORTED'
                      : 'LAST EXPORT · ${lastExport.toLocal().toIso8601String().substring(0, 10)}',
                  style: MullType.monoLabel.copyWith(color: c.onSurfaceVariant),
                ),
                const SizedBox(height: Space.xs),
                Text(
                  'There is no account and no sync, so an export is the only copy of your notes and shelves.',
                  style: MullType.note.copyWith(color: c.onSurface),
                ),
                const SizedBox(height: Space.md),
                Row(
                  children: <Widget>[
                    AppButton(
                      label: 'Export now',
                      type: AppButtonType.secondary,
                      onPressed: () => context.push(Routes.export),
                    ),
                    const SizedBox(width: Space.sm),
                    AppButton(
                      label: 'Not now',
                      type: AppButtonType.muted,
                      onPressed: _dismissReminder,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.lg),
        ],
        SettingsGroup(
          label: 'Import and export',
          children: <Widget>[
            SettingsRow(
              icon: Icons.ios_share_rounded,
              label: 'Export app data',
              subtitle: lastExport == null
                  ? 'Never backed up · JSON, no dictionary'
                  : 'Last backup ${backupAgo(lastExport)} · JSON, no dictionary',
              onTap: () => context.push(Routes.export),
            ),
            SettingsRow(
              icon: Icons.file_open_outlined,
              label: 'Import app data',
              subtitle: 'Merge or replace from a file',
              onTap: () => context.push(Routes.importData),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: Space.lg),
          child: Text(
            'A single shelf exports from its own menu',
            style: MullType.monoLabel.copyWith(color: c.onSurfaceMuted),
          ),
        ),
        SettingsGroup(
          label: 'Clear and reset',
          danger: true,
          children: <Widget>[
            SettingsRow(
              label: 'Clear seen history',
              subtitle: 'Every word counts as unseen again',
              danger: true,
              onTap: () async {
                final bool ok = await confirmDialog(
                  context,
                  title: 'Clear seen history?',
                  message: 'Every word will count as unseen again. Notes and shelves are not affected.',
                  confirmLabel: 'Clear',
                );
                if (ok) await ref.read(userRepositoryProvider).clearSeen();
              },
            ),
            SettingsRow(
              label: 'Clear notes',
              subtitle: _noteCount > 0 ? '$_noteCount notes' : 'No notes yet',
              danger: true,
              onTap: () async {
                final bool ok = await confirmDialog(
                  context,
                  title: 'Clear notes?',
                  message: 'Every note and reading context is removed. Shelves and seen history are not affected.',
                  confirmLabel: 'Clear',
                );
                if (ok) {
                  await ref.read(userRepositoryProvider).clearNotes();
                  if (mounted) setState(() => _noteCount = 0);
                }
              },
            ),
            SettingsRow(
              label: 'Reset everything',
              subtitle: 'Shelves, notes, mixes and history',
              danger: true,
              onTap: () async {
                final bool ok = await confirmDialog(
                  context,
                  title: 'Reset everything?',
                  message: 'Notes, shelves, bookmarks, mixes and seen history are all removed. The dictionary stays.',
                  confirmLabel: 'Reset',
                );
                if (!ok) return;
                await ref.read(userRepositoryProvider).resetAll();
                await ref.read(lastBackupAtProvider.notifier).clear();
                await ref.read(homeWidgetsProvider.notifier).reset();
                ref.invalidate(dictionaryProvider);
                if (context.mounted) {
                  unawaited(
                    ref
                        .read(settingsProvider.notifier)
                        .setOnboarded(value: false),
                  );
                }
              },
            ),
          ],
        ),
        const SizedBox(height: Space.sm),
        Text(
          'Everything stays on this phone unless you export it',
          style: MullType.monoLabel.copyWith(color: c.onSurfaceMuted),
        ),
      ],
    );
  }
}

