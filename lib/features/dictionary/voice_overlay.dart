import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/motion/motion.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/palette.dart';
import '../../core/theme/tokens.dart';
import '../../core/theme/typography.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_icon_button.dart';
import '../../shared/widgets/chips.dart';
import 'voice_controller.dart';
import 'voice_waveform.dart';

/// Opens the full-screen on-device voice search screen over the root
/// navigator (above the floating bottom bar) and returns the spoken query, or
/// null when cancelled (`''` when the user asks to type instead).
Future<String?> showVoiceSearch(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push<String?>(
    PageRouteBuilder<String?>(
      opaque: true,
      transitionDuration: Motion.of(context, Motion.fxDefault),
      reverseTransitionDuration: Motion.of(context, Motion.fxFast),
      pageBuilder: (BuildContext _, Animation<double> _, Animation<double> _) =>
          const _VoiceSearchScreen(),
      transitionsBuilder: (
        BuildContext _,
        Animation<double> anim,
        Animation<double> _,
        Widget child,
      ) =>
          FadeTransition(opacity: anim, child: child),
    ),
  );
}

class _VoiceSearchScreen extends StatefulWidget {
  const _VoiceSearchScreen();

  @override
  State<_VoiceSearchScreen> createState() => _VoiceSearchScreenState();
}

class _VoiceSearchScreenState extends State<_VoiceSearchScreen> {
  final VoiceSearchController _controller = VoiceSearchController();
  bool _popped = false;

  late final AppLifecycleListener _life = AppLifecycleListener(
    onResume: () {
      if (_controller.state.value == VoiceState.micBlocked) {
        unawaited(_start());
      }
    },
  );

  @override
  void initState() {
    super.initState();
    _life;
    _controller.state.addListener(_onStateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  @override
  void dispose() {
    _controller.state.removeListener(_onStateChanged);
    _life.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _finish(String? result) {
    if (_popped || !mounted) return;
    _popped = true;
    Navigator.of(context).pop(result);
  }

  void _onStateChanged() {
    if (_controller.state.value == VoiceState.idle &&
        _controller.transcript.value.trim().isNotEmpty) {
      _finish(_controller.transcript.value.trim());
    }
  }

  Future<void> _start() async {
    MicPermission perm = await _controller.checkPermission();
    if (perm == MicPermission.denied) {
      perm = await _controller.requestPermission();
    }
    if (!mounted) return;
    if (perm != MicPermission.granted) {
      _controller.showPermission(perm);
      return;
    }
    await _controller.start(onTranscript: (_) {});
  }

  Future<void> _cancel() async {
    await _controller.cancel();
    _finish(null);
  }

  Future<void> _typeInstead() async {
    await _controller.cancel();
    _finish('');
  }

  Future<void> _stopAndKeep() async {
    final String current = _controller.transcript.value.trim();
    if (current.isNotEmpty) {
      await _controller.cancel();
      _finish(current);
      return;
    }
    await _controller.stop();
  }

  static const List<String> _examples = <String>[
    'petrichor',
    'serendipity',
    'break the ice',
  ];

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    final bool reduced = Motion.levelOf(context) == MotionLevel.off;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop) unawaited(_cancel());
      },
      child: Scaffold(
        backgroundColor: c.surface,
        body: ValueListenableBuilder<VoiceState>(
          valueListenable: _controller.state,
          builder: (BuildContext context, VoiceState state, _) => Stack(
            children: <Widget>[
              if (state == VoiceState.listening)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: const Alignment(0, -0.28),
                        radius: 0.9,
                        colors: <Color>[
                          c.primary.withValues(alpha: 0.28),
                          c.surface.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(Space.lg),
                  child: switch (state) {
                    VoiceState.listening || VoiceState.idle => _listening(c, reduced),
                    VoiceState.processing => _processing(c),
                    VoiceState.error when _controller.isUnavailable => _message(
                      c,
                      title: 'Voice search is not available on this phone',
                      body: 'This phone has no speech recognition. You can still type it.',
                      primary: null,
                    ),
                    VoiceState.error => _error(c),
                    VoiceState.micOff => _message(
                      c,
                      title: 'Microphone is off',
                      body: 'Mull needs microphone access to hear the word you speak.',
                      primary: AppButton(
                        label: 'Allow microphone',
                        type: AppButtonType.primary,
                        icon: Icons.mic_rounded,
                        fullWidth: true,
                        onPressed: () => unawaited(_start()),
                      ),
                    ),
                    VoiceState.micBlocked => _message(
                      c,
                      title: 'Microphone is blocked',
                      body: 'Turn it on in Android settings > Apps > Mull > Permissions.',
                      primary: AppButton(
                        label: 'Open settings',
                        type: AppButtonType.primary,
                        icon: Icons.open_in_new_rounded,
                        fullWidth: true,
                        onPressed: () => unawaited(openAppSettings()),
                      ),
                    ),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _listening(MullColors c, bool reduced) => Column(
    children: <Widget>[
      Expanded(
        child: Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                VoiceWaveform(
                  amplitude: _controller.amplitude,
                  color: c.primary,
                  reducedMotion: reduced,
                ),
                const SizedBox(height: Space.xl),
                ValueListenableBuilder<String>(
                  valueListenable: _controller.transcript,
                  builder: (BuildContext _, String text, _) => Text(
                    text.isEmpty ? 'Listening…' : text,
                    textAlign: TextAlign.center,
                    style: MullType.sheetTitle.copyWith(
                      fontSize: 22,
                      height: 1.35,
                      color: text.isEmpty ? c.onSurfaceVariant : c.onSurface,
                    ),
                  ),
                ),
                const SizedBox(height: Space.lg),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(Icons.lock_outline_rounded, size: 13, color: c.onSurfaceVariant),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'On-device · nothing leaves your phone',
                        style: MullType.monoLabel.copyWith(color: c.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Space.lg),
                ValueListenableBuilder<String>(
                  valueListenable: _controller.transcript,
                  builder: (BuildContext _, String text, Widget? child) => AnimatedOpacity(
                    opacity: text.isEmpty ? 1 : 0,
                    duration: Motion.of(context, Motion.fxFast),
                    child: ExcludeSemantics(excluding: text.isNotEmpty, child: child),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: Space.sm,
                    runSpacing: PillChip.runSpacing,
                    children: <Widget>[
                      for (final String e in _examples) PillChip(label: '"$e"'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: Space.md),
      Row(
        children: <Widget>[
          Expanded(
            child: AppButton(
              label: 'Cancel',
              type: AppButtonType.outlined,
              fullWidth: true,
              onPressed: () => unawaited(_cancel()),
            ),
          ),
          const SizedBox(width: Space.md),
          Expanded(
            child: AppButton(
              label: 'Okay',
              type: AppButtonType.primary,
              fullWidth: true,
              onPressed: () => unawaited(_stopAndKeep()),
            ),
          ),
        ],
      ),
    ],
  );

  Widget _processing(MullColors c) => Column(
    children: <Widget>[
      const Spacer(),
      VoiceWaveform(
        amplitude: _controller.amplitude,
        color: c.outline,
        frozen: true,
      ),
      const SizedBox(height: Space.xl),
      SizedBox(
        width: 22,
        height: 22,
        child: ShapeLoader(size: 22, color: c.primary),
      ),
      const SizedBox(height: Space.md),
      Text('Understanding…', style: MullType.body.copyWith(color: c.onSurfaceVariant)),
      const SizedBox(height: Space.sm),
      ValueListenableBuilder<String>(
        valueListenable: _controller.transcript,
        builder: (BuildContext _, String text, _) => Text(
          text,
          textAlign: TextAlign.center,
          style: MullType.note.copyWith(color: c.onSurfaceVariant),
        ),
      ),
      const Spacer(),
      AppButton(
        label: 'Cancel',
        type: AppButtonType.secondary,
        fullWidth: true,
        onPressed: () => unawaited(_cancel()),
      ),
    ],
  );

  Widget _message(
    MullColors c, {
    required String title,
    required String body,
    required Widget? primary,
  }) {
    final Widget typeInstead = AppButton(
      label: 'Type instead',
      type: AppButtonType.outlined,
      fullWidth: true,
      onPressed: () => unawaited(_typeInstead()),
    );
    return Column(
      children: <Widget>[
        const Spacer(),
        Container(
          width: 96,
          height: 96,
          decoration: BoxDecoration(
            color: c.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.mic_off_rounded, size: 40, color: c.onPrimaryContainer),
        ),
        const SizedBox(height: Space.xl),
        Text(
          title,
          textAlign: TextAlign.center,
          style: MullType.sheetTitle.copyWith(color: c.onSurface),
        ),
        const SizedBox(height: Space.sm),
        Text(
          body,
          textAlign: TextAlign.center,
          style: MullType.body.copyWith(color: c.onSurfaceVariant),
        ),
        const Spacer(),
        ?primary,
        if (primary != null) const SizedBox(height: Space.sm),
        typeInstead,
      ],
    );
  }

  Widget _error(MullColors c) => Column(
    children: <Widget>[
      const Spacer(),
      Container(
        width: 88,
        height: 88,
        decoration: BoxDecoration(
          color: c.danger.withValues(alpha: 0.10),
          shape: BoxShape.circle,
          border: Border.all(color: c.danger.withValues(alpha: 0.40)),
        ),
        child: Icon(Icons.mic_off_rounded, size: 36, color: c.danger),
      ),
      const SizedBox(height: Space.lg),
      Text(
        "Didn't catch that",
        style: MullType.sheetTitle.copyWith(color: c.onSurface),
      ),
      const SizedBox(height: Space.sm),
      Text(
        'No speech detected. Try again in a quieter spot, or type it instead.',
        textAlign: TextAlign.center,
        style: MullType.note.copyWith(color: c.onSurfaceVariant),
      ),
      const Spacer(),
      Row(
        children: <Widget>[
          Expanded(
            child: AppButton(
              label: 'Type instead',
              type: AppButtonType.outlined,
              icon: Icons.keyboard_alt_outlined,
              fullWidth: true,
              onPressed: () => unawaited(_typeInstead()),
            ),
          ),
          const SizedBox(width: Space.md),
          Expanded(
            child: AppButton(
              label: 'Try again',
              type: AppButtonType.primary,
              icon: Icons.refresh_rounded,
              fullWidth: true,
              onPressed: () => unawaited(_start()),
            ),
          ),
        ],
      ),
    ],
  );
}

/// Kuber's 52–56dp primary circular mic button with a 3-cycle breathing pulse
/// ring on first paint at Expressive motion, used by Home's Quick Lookup bar.
class VoiceMicButton extends StatefulWidget {
  const VoiceMicButton({
    required this.onTap,
    this.size = 56,
    super.key,
  });

  final VoidCallback onTap;
  final double size;

  @override
  State<VoiceMicButton> createState() => _VoiceMicButtonState();
}

class _VoiceMicButtonState extends State<VoiceMicButton>
    with SingleTickerProviderStateMixin {
  static const Duration _cycle = Duration(milliseconds: 1600);
  static const int _cycles = 3;

  late final AnimationController _ring = AnimationController(
    vsync: this,
    duration: _cycle * _cycles,
  );
  Timer? _delay;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (Motion.levelOf(context) == MotionLevel.off) return;
    _delay = Timer(const Duration(milliseconds: 250), () {
      if (mounted) _ring.forward();
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final MullColors c = context.colors;
    final bool expressive = Motion.levelOf(context) == MotionLevel.expressive;
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: <Widget>[
          RepaintBoundary(
            child: AnimatedBuilder(
              animation: _ring,
              builder: (BuildContext _, _) {
                final double v = _ring.value;
                if (v == 0 || v >= 1) return const SizedBox.shrink();
                final double raw = (v * _cycles) % 1;
                final double t = Motion.curveEffects.transform(raw);
                return Opacity(
                  opacity: 0.34 * (1 - t),
                  child: Transform.scale(
                    scale: expressive ? 1 + 0.18 * t : 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: c.primary,
                        shape: BoxShape.circle,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                );
              },
            ),
          ),
          AppIconButton(
            icon: Icons.mic_rounded,
            semanticLabel: 'Voice search',
            kind: AppIconButtonKind.filled,
            size: widget.size,
            glyphSize: widget.size * 0.46,
            targetSize: widget.size,
            onPressed: widget.onTap,
          ),
        ],
      ),
    );
  }
}
