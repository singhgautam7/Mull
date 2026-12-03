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
import 'settings_controller.dart';

/// Display name for a [MotionLevel].
String motionLevelName(MotionLevel level) => switch (level) {
  MotionLevel.expressive => 'Expressive',
  MotionLevel.subtle => 'Subtle',
  MotionLevel.off => 'Off',
};

/// Value string shown in Settings -> Look and feel -> Motion.
String motionRowValue(
  MotionPreference pref,
  DeviceClass device, {
  required bool systemOff,
}) {
  if (systemOff) return 'Off (phone setting)';
  final MotionLevel auto = resolveMotionLevel(device);
  return switch (pref) {
    MotionPreference.auto => 'Auto (${motionLevelName(auto)})',
    MotionPreference.expressive => 'Expressive',
    MotionPreference.subtle => 'Subtle',
    MotionPreference.off => 'Off',
  };
}

/// Kuber-styled Motion preference sheet with a live pressable preview card
/// demonstrating the active motion level and four selectable options.
Future<void> showMotionSheet(BuildContext context) => showAppBottomSheet<void>(
  context: context,
  title: 'Motion',
  description: 'How much Mull responds when you tap, swipe and navigate.',
  showClose: true,
  actions: AppButton(
    label: 'Done',
    fullWidth: true,
    onPressed: () => Navigator.of(context).pop(),
  ),
  builder: (BuildContext _) => const _MotionSheetBody(),
);

class _MotionSheetBody extends ConsumerWidget {
  const _MotionSheetBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final MullColors c = context.colors;
    final AppSettings s = ref.watch(settingsProvider);
    final SettingsController ctl = ref.read(settingsProvider.notifier);
    final bool sys = systemMotionOff(context);
    final MotionLevel effective = resolveMotionLevel(
      s.deviceClass,
      pref: s.motionPreference,
      systemOff: sys,
    );
    final MotionLevel autoLevel = resolveMotionLevel(s.deviceClass);
    final String autoDesc = sys
        ? 'Off while phone animations are turned off'
        : switch (autoLevel) {
            MotionLevel.expressive => 'Expressive on this phone',
            MotionLevel.subtle => 'Subtle on phones with less memory',
            MotionLevel.off => 'Off',
          };
    final MotionPreference shown = sys ? MotionPreference.off : s.motionPreference;

    void pick(MotionPreference pref) {
      MullHaptics.tick();
      unawaited(ctl.setMotionPreference(pref));
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _MotionPreviewCard(level: effective, systemOff: sys),
        const SizedBox(height: Space.md),
        _MotionRadioRow(
          title: 'Auto',
          description: autoDesc,
          selected: shown == MotionPreference.auto,
          disabled: false,
          onTap: () => pick(MotionPreference.auto),
        ),
        _MotionRadioRow(
          title: 'Expressive',
          description: 'Springs, corner morphs and theme ripples',
          selected: shown == MotionPreference.expressive,
          disabled: sys,
          onTap: () => pick(MotionPreference.expressive),
        ),
        _MotionRadioRow(
          title: 'Subtle',
          description: 'Gentle transitions and lighter press response',
          selected: shown == MotionPreference.subtle,
          disabled: sys,
          onTap: () => pick(MotionPreference.subtle),
        ),
        _MotionRadioRow(
          title: 'Off',
          description: 'Instant state changes with minimal fades',
          selected: shown == MotionPreference.off,
          disabled: false,
          onTap: () => pick(MotionPreference.off),
        ),
        if (sys)
          Padding(
            padding: const EdgeInsets.only(top: Space.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.sm,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(Icons.info_outline_rounded, size: 16, color: c.onSurfaceVariant),
                ),
                Expanded(
                  child: Text(
                    'Your phone has animations disabled in Accessibility settings, so Mull keeps motion off.',
                    style: MullType.note.copyWith(color: c.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _MotionPreviewCard extends StatelessWidget {
  const _MotionPreviewCard({required this.level, required this.systemOff});

  final MotionLevel level;
  final bool systemOff;

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    return MotionScope(
      level: level,
      systemOff: systemOff,
      child: Pressable(
        kind: PressKind.card,
        onTap: () {},
        child: Container(
          padding: const EdgeInsets.all(Space.lg),
          decoration: BoxDecoration(
            color: c.surfaceContainer,
            borderRadius: Radii.cardR,
            border: Border.all(color: c.outline),
          ),
          child: Row(
            spacing: Space.md,
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: c.primaryContainer,
                  borderRadius: Radii.mediumR,
                ),
                child: Icon(Icons.touch_app_outlined, size: 20, color: c.onPrimaryContainer),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('petrichor', style: MullType.titleMedium.copyWith(color: c.onSurface)),
                    Text(
                      'Tap here to feel ${motionLevelName(level).toLowerCase()} motion',
                      style: MullType.bodySmall.copyWith(color: c.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MotionRadioRow extends StatelessWidget {
  const _MotionRadioRow({
    required this.title,
    required this.description,
    required this.selected,
    required this.disabled,
    required this.onTap,
  });

  final String title;
  final String description;
  final bool selected;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    final Color fg = selected ? c.onPrimaryContainer : c.onSurface;
    final Color muted = selected ? c.onPrimaryContainer : c.onSurfaceVariant;
    return Opacity(
      opacity: disabled ? 0.38 : 1,
      child: Semantics(
        button: true,
        selected: selected,
        enabled: !disabled,
        label: '$title, $description',
        child: Material(
          color: selected ? c.primaryContainer : Colors.transparent,
          borderRadius: Radii.largeR,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: disabled ? null : onTap,
            splashFactory: InkSparkle.splashFactory,
            child: Container(
              constraints: const BoxConstraints(minHeight: 56),
              padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.sm),
              child: Row(
                spacing: Space.md,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(title, style: MullType.titleMedium.copyWith(color: fg)),
                        Text(description, style: MullType.bodySmall.copyWith(color: muted)),
                      ],
                    ),
                  ),
                  Icon(
                    selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    size: 20,
                    color: selected ? c.primary : c.outline,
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
