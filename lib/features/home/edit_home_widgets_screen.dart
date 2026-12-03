import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/motion/motion.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/palette.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../shared/widgets/app_bottom_sheet.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_header.dart';
import '../../shared/widgets/app_icon_button.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_snackbar.dart';
import '../settings/settings_widgets.dart';
import 'home_widgets_config.dart';

/// Edit Home widgets (Kuber-inspired grouped reorderable editor): toggle
/// visibility and drag to reorder widgets shown on the Home tab.
class EditHomeWidgetsScreen extends ConsumerStatefulWidget {
  const EditHomeWidgetsScreen({super.key});

  @override
  ConsumerState<EditHomeWidgetsScreen> createState() =>
      _EditHomeWidgetsScreenState();
}

class _EditorRow {
  _EditorRow({required this.id, required this.enabled}) : group = enabled;

  final HomeWidgetId id;
  bool enabled;
  bool group;
}

class _EditHomeWidgetsScreenState extends ConsumerState<EditHomeWidgetsScreen> {
  late List<_EditorRow> _rows;
  late final String _initialSig;
  final Set<HomeWidgetId> _justMoved = <HomeWidgetId>{};

  static String _signature(List<_EditorRow> rows) => rows
      .map((_EditorRow r) => '${r.id.name}:${r.enabled ? 1 : 0}')
      .join(',');

  static List<_EditorRow> _grouped(List<_EditorRow> rows) => <_EditorRow>[
    ...rows.where((_EditorRow r) => r.group),
    ...rows.where((_EditorRow r) => !r.group),
  ];

  @override
  void initState() {
    super.initState();
    final List<HomeWidgetConfig> configs = ref.read(homeWidgetsProvider);
    _rows = _grouped(<_EditorRow>[
      for (final HomeWidgetConfig c in configs)
        _EditorRow(id: c.id, enabled: c.enabled),
    ]);
    _initialSig = _signature(_rows);
  }

  bool get _dirty => _signature(_rows) != _initialSig;

  void _toggle(_EditorRow row, bool value) {
    if (!value && _rows.where((_EditorRow r) => r.enabled).length <= 1) {
      AppSnackbar.show(
        context,
        const SnackMessage(
          text: 'Keep at least one widget on Home.',
          isError: true,
        ),
      );
      return;
    }
    setState(() => row.enabled = value);
    Future<void>.delayed(const Duration(milliseconds: 220), () {
      if (!mounted || row.group == row.enabled) return;
      setState(() {
        row.group = row.enabled;
        _justMoved.add(row.id);
        _rows = _grouped(_rows);
      });
    });
  }

  void _reorder(int oldIndex, int newIndex) {
    final List<_EditorRow> onHome = _rows
        .where((_EditorRow r) => r.group)
        .toList();
    final _EditorRow moved = onHome.removeAt(oldIndex);
    onHome.insert(newIndex, moved);
    setState(() {
      _rows = <_EditorRow>[
        ...onHome,
        ..._rows.where((_EditorRow r) => !r.group),
      ];
    });
  }

  void _resetDefaults() {
    final List<HomeWidgetConfig> defaults = defaultHomeWidgetConfigs();
    setState(() {
      _rows = _grouped(<_EditorRow>[
        for (final HomeWidgetConfig c in defaults)
          _EditorRow(id: c.id, enabled: c.enabled),
      ]);
    });
  }

  Future<void> _save() async {
    for (final _EditorRow r in _rows) {
      r.group = r.enabled;
    }
    final List<_EditorRow> sorted = _grouped(_rows);
    await ref.read(homeWidgetsProvider.notifier).save(<HomeWidgetConfig>[
      for (final _EditorRow r in sorted)
        HomeWidgetConfig(id: r.id, enabled: r.enabled),
    ]);
    if (mounted) Navigator.of(context).pop();
  }

  Future<bool> _confirmDiscard() async {
    if (!_dirty) return true;
    return confirmDialog(
      context,
      title: 'Discard changes?',
      message: 'Your changes to Home widgets have not been saved.',
      confirmLabel: 'Discard',
    );
  }

  Future<void> _handleBack() async {
    if (await _confirmDiscard() && mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    final List<_EditorRow> onRows = _rows
        .where((_EditorRow r) => r.group)
        .toList();
    final List<_EditorRow> offRows = _rows
        .where((_EditorRow r) => !r.group)
        .toList();

    Widget sectionLabel(String title) => Padding(
      padding: const EdgeInsets.only(top: Space.lg, bottom: Space.sm),
      child: Semantics(
        header: true,
        child: Text(
          title.toUpperCase(),
          style: MullType.sectionHeader.copyWith(color: c.onSurfaceVariant),
        ),
      ),
    );

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (bool didPop, Object? _) async {
        if (didPop) return;
        if (await _confirmDiscard() && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        body: HeaderPage(
          header: AppHeader(
            title: 'Edit widgets',
            backIcon: Icons.close_rounded,
            backLabel: 'Close',
            onBack: () => unawaited(_handleBack()),
            actions: <Widget>[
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
                          value: 'reset',
                          label: 'Reset to defaults',
                          icon: Icons.restart_alt_rounded,
                        ),
                      ],
                    );
                    if (action == 'reset' && mounted) _resetDefaults();
                  },
                ),
              ),
            ],
          ),
          body: ListView(
            padding: EdgeInsets.fromLTRB(
              Space.screen,
              0,
              Space.screen,
              Space.bottomSafe + MediaQuery.paddingOf(context).bottom,
            ),
            children: <Widget>[
              HeaderPage.gap(),
              Text(
                'Drag the handle to reorder. Toggle to show or hide.',
                style: MullType.body.copyWith(color: c.onSurfaceVariant),
              ),
              AnimatedSize(
                duration: Motion.of(context, Motion.reflow),
                curve: Motion.curveOf(context, Motion.decelerate),
                alignment: Alignment.topCenter,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (onRows.isNotEmpty) ...<Widget>[
                      sectionLabel('On your Home'),
                      ReorderableListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        buildDefaultDragHandles: false,
                        proxyDecorator: (Widget child, int index, Animation<double> anim) =>
                            Material(
                              color: Colors.transparent,
                              elevation: 4,
                              borderRadius: Radii.cardR,
                              child: child,
                            ),
                        itemCount: onRows.length,
                        onReorderStart: (_) => MullHaptics.tick(),
                        onReorderItem: _reorder,
                        itemBuilder: (BuildContext _, int i) {
                          final _EditorRow r = onRows[i];
                          final HomeWidgetMeta meta =
                              kHomeWidgetMetaById[r.id]!;
                          return _Appear(
                            key: ValueKey<HomeWidgetId>(r.id),
                            animate: _justMoved.remove(r.id),
                            child: _EditorWidgetRow(
                              index: i,
                              isFirst: i == 0,
                              isLast: i == onRows.length - 1,
                              reorderable: true,
                              meta: meta,
                              value: r.enabled,
                              onChanged: (bool v) => _toggle(r, v),
                            ),
                          );
                        },
                      ),
                    ],
                    if (offRows.isNotEmpty) ...<Widget>[
                      sectionLabel('More widgets'),
                      for (int i = 0; i < offRows.length; i++)
                        _Appear(
                          key: ValueKey<HomeWidgetId>(offRows[i].id),
                          animate: _justMoved.remove(offRows[i].id),
                          child: _EditorWidgetRow(
                            index: i,
                            isFirst: i == 0,
                            isLast: i == offRows.length - 1,
                            reorderable: false,
                            meta: kHomeWidgetMetaById[offRows[i].id]!,
                            value: offRows[i].enabled,
                            onChanged: (bool v) => _toggle(offRows[i], v),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: Container(
          padding: EdgeInsets.fromLTRB(
            Space.screen,
            Space.md,
            Space.screen,
            Space.md + MediaQuery.paddingOf(context).bottom,
          ),
          decoration: BoxDecoration(
            color: c.surface,
            border: Border(top: BorderSide(color: c.divider)),
          ),
          child: AppButton(
            label: 'Save changes',
            type: AppButtonType.primary,
            fullWidth: true,
            onPressed: _dirty ? () => unawaited(_save()) : null,
          ),
        ),
      ),
    );
  }
}

class _EditorWidgetRow extends StatelessWidget {
  const _EditorWidgetRow({
    required this.index,
    required this.isFirst,
    required this.isLast,
    required this.reorderable,
    required this.meta,
    required this.value,
    required this.onChanged,
  });

  final int index;
  final bool isFirst;
  final bool isLast;
  final bool reorderable;
  final HomeWidgetMeta meta;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    const Radius r = Radius.circular(Radii.card);
    return Transform.translate(
      // Overlap horizontal borders cleanly inside grouped rows.
      offset: Offset(0, -index.toDouble()),
      child: Container(
        constraints: const BoxConstraints(minHeight: 72),
        padding: EdgeInsets.fromLTRB(reorderable ? 4 : 16, 10, 14, 10),
        decoration: BoxDecoration(
          color: c.surfaceContainer,
          borderRadius: BorderRadius.vertical(
            top: isFirst ? r : Radius.zero,
            bottom: isLast ? r : Radius.zero,
          ),
          border: Border.all(color: c.outline),
        ),
        child: Row(
          children: <Widget>[
            if (reorderable) ...<Widget>[
              ReorderableDragStartListener(
                index: index,
                child: SizedBox(
                  width: IconSpec.tapTarget,
                  height: IconSpec.tapTarget,
                  child: Icon(
                    Icons.drag_indicator_rounded,
                    color: c.onSurfaceVariant,
                    size: 22,
                  ),
                ),
              ),
              const SizedBox(width: 2),
            ] else ...<Widget>[
              SettingsIconTile(icon: meta.icon),
              const SizedBox(width: Space.md),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    meta.title,
                    style: MullType.titleMedium.copyWith(color: c.onSurface),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    meta.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MullType.note.copyWith(color: c.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: Space.sm),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

class _Appear extends StatelessWidget {
  const _Appear({required this.animate, required this.child, super.key});

  final bool animate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!animate) return child;
    final MotionLevel level = Motion.levelOf(context);
    if (level == MotionLevel.off) {
      return TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: 1),
        duration: Motion.fxInstant,
        curve: Motion.curveEffects,
        builder: (BuildContext _, double v, Widget? c) =>
            Opacity(opacity: v, child: c),
        child: child,
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: level == MotionLevel.subtle
          ? Motion.fxDefault
          : const Duration(milliseconds: 230),
      curve: Curves.easeOutCubic,
      builder: (BuildContext _, double v, Widget? c) => ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: v,
          child: Opacity(opacity: v, child: c),
        ),
      ),
      child: child,
    );
  }
}
