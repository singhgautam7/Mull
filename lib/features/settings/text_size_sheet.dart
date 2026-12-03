import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/palette.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../shared/widgets/app_bottom_sheet.dart';
import '../../shared/widgets/app_button.dart';
import 'settings_controller.dart';

/// Kuber's five discrete text scale steps, preserved in [AppSettings.textScale].
const List<double> kTextSizeScales = <double>[0.85, 0.925, 1.0, 1.15, 1.30];

const List<String> _labels = <String>[
  'Small',
  'Compact',
  'Default',
  'Large',
  'Extra Large',
];

/// Returns 1..5 for the closest discrete step to [scale].
int textSizeLevelFor(double scale) {
  int bestIndex = 2;
  double bestDiff = double.infinity;
  for (int i = 0; i < kTextSizeScales.length; i++) {
    final double diff = (scale - kTextSizeScales[i]).abs();
    if (diff < bestDiff) {
      bestDiff = diff;
      bestIndex = i;
    }
  }
  return bestIndex + 1;
}

/// Human-readable label for [scale] (e.g. `Default`, `Large`).
String textSizeLabelFor(double scale) => _labels[textSizeLevelFor(scale) - 1];

/// Kuber-styled 5-step text size sheet with live Mull entry preview.
Future<void> showTextSizeSheet(BuildContext context) => showAppBottomSheet<void>(
  context: context,
  title: 'Text size',
  description: 'Applies on top of your phone font size.',
  showClose: true,
  actions: AppButton(
    label: 'Done',
    fullWidth: true,
    onPressed: () => Navigator.of(context).pop(),
  ),
  builder: (BuildContext _) => const _TextSizeSheetBody(),
);

class _TextSizeSheetBody extends ConsumerStatefulWidget {
  const _TextSizeSheetBody();

  @override
  ConsumerState<_TextSizeSheetBody> createState() => _TextSizeSheetBodyState();
}

class _TextSizeSheetBodyState extends ConsumerState<_TextSizeSheetBody> {
  double? _dragLevel;

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    final double savedScale = ref.watch(settingsProvider.select((AppSettings s) => s.textScale));
    final SettingsController ctl = ref.read(settingsProvider.notifier);
    final int currentLevel = textSizeLevelFor(savedScale);
    final double sliderValue = (_dragLevel ?? currentLevel.toDouble()).clamp(1.0, 5.0);
    final int activeLevel = sliderValue.round().clamp(1, 5);
    final double activeScale = kTextSizeScales[activeLevel - 1];
    final String activeLabel = _labels[activeLevel - 1];
    final int pct = (activeScale * 100).round();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text('Scale', style: MullType.titleMedium.copyWith(color: c.onSurface)),
            Text(
              '$activeLabel ($pct%)',
              style: MullType.monoLabel.copyWith(color: c.primary),
            ),
          ],
        ),
        const SizedBox(height: Space.xs),
        Slider(
          value: sliderValue,
          min: 1.0,
          max: 5.0,
          divisions: 4,
          label: '$activeLabel ($pct%)',
          onChanged: (double v) {
            setState(() => _dragLevel = v);
            final int nextLevel = v.round().clamp(1, 5);
            if (nextLevel != currentLevel) {
              ctl.setTextScale(kTextSizeScales[nextLevel - 1]);
            }
          },
          onChangeEnd: (_) => setState(() => _dragLevel = null),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text('A', style: MullType.bodySmall.copyWith(fontSize: 12, color: c.onSurfaceVariant)),
              Text(
                'Default',
                style: MullType.monoLabel.copyWith(
                  color: activeLevel == 3 ? c.primary : c.onSurfaceVariant,
                  fontWeight: activeLevel == 3 ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
              Text('A', style: MullType.titleMedium.copyWith(fontSize: 22, color: c.onSurfaceVariant)),
            ],
          ),
        ),
        const SizedBox(height: Space.lg),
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
              Text('PREVIEW', style: MullType.monoLabel.copyWith(color: c.onSurfaceVariant)),
              const SizedBox(height: 6),
              Text(
                'petrichor',
                style: MullType.sheetTitle.copyWith(
                  fontSize: MullType.sheetTitle.fontSize! * activeScale,
                  color: c.onSurface,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'The smell of rain falling on dry earth after a summer drought.',
                style: MullType.body.copyWith(
                  fontSize: MullType.body.fontSize! * activeScale,
                  color: c.onSurface,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
