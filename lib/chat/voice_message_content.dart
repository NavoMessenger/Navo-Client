import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../components/desktop.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'voice_recognition_controller.dart';

String voiceDurationString(int seconds) =>
    '${(math.max(0, seconds) ~/ 60).toString().padLeft(2, '0')}:${(math.max(0, seconds) % 60).toString().padLeft(2, '0')}';

/// Voice controls use the same presentation on touch and desktop surfaces.
class VoiceMessageContent extends StatefulWidget {
  const VoiceMessageContent({
    super.key,
    required this.voice,
    required this.accountSlot,
    required this.chatId,
    required this.messageId,
    required this.accent,
    required this.secondary,
    required this.track,
    required this.onPlay,
    required this.onSeek,
    this.playing = false,
    this.loading = false,
    this.fraction = 0,
    this.position = Duration.zero,
    this.metadata,
    this.textColor,
    this.controller,
  });

  final MessageVoice voice;
  final int accountSlot;
  final int chatId;
  final int messageId;
  final Color accent;
  final Color secondary;
  final Color track;
  final VoidCallback onPlay;
  final ValueChanged<double> onSeek;
  final bool playing;
  final bool loading;
  final double fraction;
  final Duration position;
  final Widget? metadata;
  final Color? textColor;
  final VoiceRecognitionController? controller;

  @override
  State<VoiceMessageContent> createState() => _VoiceMessageContentState();
}

class _VoiceMessageContentState extends State<VoiceMessageContent> {
  VoiceRecognitionController? _recognition;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  void _attach() {
    _recognition =
        widget.controller ??
        VoiceRecognitionController.acquire(
          slot: widget.accountSlot,
          chatId: widget.chatId,
          messageId: widget.messageId,
          initial: widget.voice.recognition,
        );
    _recognition?.addListener(_changed);
    final controller = _recognition;
    if (controller != null) {
      unawaited(
        Future<void>.microtask(() async {
          if (mounted && identical(_recognition, controller)) {
            await controller.checkPermission();
          }
        }),
      );
    }
  }

  void _detach(VoiceMessageContent previous) {
    _recognition?.removeListener(_changed);
    if (_recognition != null && previous.controller == null) {
      VoiceRecognitionController.release(_recognition!);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(VoiceMessageContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.accountSlot != widget.accountSlot ||
        oldWidget.chatId != widget.chatId ||
        oldWidget.messageId != widget.messageId ||
        oldWidget.controller != widget.controller) {
      _detach(oldWidget);
      _expanded = false;
      _attach();
    } else if (!identical(
      oldWidget.voice.recognition,
      widget.voice.recognition,
    )) {
      // The scoped update subscription owns live state; newly hydrated content
      // is also useful when a result was fetched without a broadcast update.
      final next = widget.voice.recognition;
      final controller = _recognition;
      final previous = controller?.result;
      if (next.status != VoiceRecognitionStatus.none &&
          controller != null &&
          !(previous?.status == VoiceRecognitionStatus.text &&
              next.status != VoiceRecognitionStatus.text)) {
        // A second presentation can share this controller. Notify after build,
        // and discard this snapshot if a newer live update arrives meanwhile.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              identical(_recognition, controller) &&
              identical(controller.result, previous)) {
            controller.accept(next);
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _detach(widget);
    super.dispose();
  }

  void _toggleText() {
    final controller = _recognition;
    if (controller == null || !controller.isPremium) return;
    setState(() => _expanded = !_expanded);
    if (_expanded &&
        !controller.busy &&
        controller.result.status != VoiceRecognitionStatus.text) {
      unawaited(controller.recognize());
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _recognition;
    final expanded = _expanded && controller?.isPremium == true;
    final result = controller?.result ?? widget.voice.recognition;
    final error =
        controller?.requestError ??
        (result.status == VoiceRecognitionStatus.error ? result.error : null);
    final time = widget.playing || widget.position > Duration.zero
        ? widget.position.inSeconds
        : widget.voice.duration;
    final playForeground = widget.accent.computeLuminance() > .5
        ? Colors.black87
        : Colors.white;
    final caption = TextStyle(
      fontSize: AppTextSize.footnote,
      color: widget.secondary,
    );
    final metadata = widget.metadata;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Semantics(
              button: true,
              label: AppStrings.t(widget.playing ? 'voicePause' : 'voicePlay'),
              child: DesktopClickable(
                borderRadius: BorderRadius.circular(AppRadius.sheet),
                onTap: widget.onPlay,
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: widget.accent,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: widget.loading
                      ? SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: playForeground,
                          ),
                        )
                      : Icon(
                          widget.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: playForeground,
                          size: 32,
                        ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: VoiceWaveform(
                          samples: widget.voice.waveform,
                          fraction: widget.fraction,
                          active: widget.accent,
                          inactive: widget.track,
                          onSeek: widget.onSeek,
                        ),
                      ),
                      if ((expanded || (controller?.showButton ?? false))) ...[
                        const SizedBox(width: 8),
                        Semantics(
                          button: true,
                          expanded: expanded,
                          label: AppStrings.t('voiceTranscribe'),
                          child: Tooltip(
                            message: AppStrings.t('voiceTranscribe'),
                            child: InkWell(
                              onTap: _toggleText,
                              borderRadius: BorderRadius.circular(
                                AppRadius.control,
                              ),
                              child: Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: widget.accent.withValues(alpha: .09),
                                  borderRadius: BorderRadius.circular(
                                    AppRadius.control,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: controller!.busy
                                    ? SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: widget.accent,
                                        ),
                                      )
                                    : expanded
                                    ? Icon(
                                        Icons.keyboard_arrow_up,
                                        size: 21,
                                        color: widget.accent,
                                      )
                                    : Text(
                                        '→A',
                                        textScaler: TextScaler.noScaling,
                                        style: TextStyle(
                                          fontSize: 18,
                                          height: 1,
                                          color: widget.accent,
                                        ),
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  // Wrap the footer on narrow screens or large text settings.
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        Text(voiceDurationString(time), style: caption),
                        if (!expanded && metadata != null) metadata,
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (expanded) ...[
          const SizedBox(height: 10),
          if (result.text.isNotEmpty)
            SelectableText(
              result.text,
              style: TextStyle(
                fontSize: AppTextSize.body,
                color:
                    widget.textColor ?? Theme.of(context).colorScheme.onSurface,
              ),
            ),
          if (controller?.busy ?? false)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(AppStrings.t('voiceTranscribing'), style: caption),
            ),
          if (error != null) ...[
            Text(AppStrings.t(voiceRecognitionErrorKey(error)), style: caption),
            TextButton(
              onPressed: controller?.busy == true
                  ? null
                  : () => controller?.recognize(),
              child: Text(AppStrings.t('voiceTranscriptionRetry')),
            ),
          ],
          if (controller?.canRecognize == false &&
              !controller!.hasResult &&
              error == null)
            Text(AppStrings.t('voiceTranscriptionUnavailable'), style: caption),
          if (result.status == VoiceRecognitionStatus.text &&
              result.text.isEmpty)
            Text(AppStrings.t('voiceTranscriptionEmpty'), style: caption),
          if (metadata != null)
            Align(alignment: AlignmentDirectional.centerEnd, child: metadata),
        ],
      ],
    );
  }
}

class VoiceWaveform extends StatelessWidget {
  const VoiceWaveform({
    super.key,
    required this.samples,
    required this.fraction,
    required this.active,
    required this.inactive,
    required this.onSeek,
  });
  final List<int> samples;
  final double fraction;
  final Color active;
  final Color inactive;
  final ValueChanged<double> onSeek;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      void seek(double x) {
        if (constraints.maxWidth > 0) {
          onSeek((x / constraints.maxWidth).clamp(0.0, 1.0));
        }
      }

      return Semantics(
        slider: true,
        label: AppStrings.t('voiceSeek'),
        value: '${(fraction.clamp(0.0, 1.0) * 100).round()}%',
        increasedValue: '${((fraction + .05).clamp(0.0, 1.0) * 100).round()}%',
        decreasedValue: '${((fraction - .05).clamp(0.0, 1.0) * 100).round()}%',
        onIncrease: () => onSeek((fraction + .05).clamp(0.0, 1.0)),
        onDecrease: () => onSeek((fraction - .05).clamp(0.0, 1.0)),
        child: Focus(
          onKeyEvent: (node, event) {
            if (event is KeyUpEvent ||
                HardwareKeyboard.instance.isMetaPressed ||
                HardwareKeyboard.instance.isControlPressed ||
                HardwareKeyboard.instance.isAltPressed) {
              return KeyEventResult.ignored;
            }
            final delta = switch (event.logicalKey) {
              LogicalKeyboardKey.arrowLeft => -.05,
              LogicalKeyboardKey.arrowRight => .05,
              _ => null,
            };
            if (delta == null) return KeyEventResult.ignored;
            onSeek((fraction + delta).clamp(0.0, 1.0));
            return KeyEventResult.handled;
          },
          child: Builder(
            builder: (context) => DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.small),
                border: Focus.of(context).hasPrimaryFocus
                    ? Border.all(color: active, width: 2)
                    : null,
              ),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (event) => seek(event.localPosition.dx),
                onHorizontalDragStart: (event) => seek(event.localPosition.dx),
                onHorizontalDragUpdate: (event) => seek(event.localPosition.dx),
                child: SizedBox(
                  height: 36,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _WaveformPainter(
                      samples,
                      fraction,
                      active,
                      inactive,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _WaveformPainter extends CustomPainter {
  const _WaveformPainter(
    this.samples,
    this.fraction,
    this.active,
    this.inactive,
  );
  final List<int> samples;
  final double fraction;
  final Color active;
  final Color inactive;

  @override
  void paint(Canvas canvas, Size size) {
    final count = math.max(1, (size.width / 4).floor());
    final step = size.width / count;
    final paint = Paint();
    for (var i = 0; i < count; i++) {
      var amplitude = 0;
      if (samples.isNotEmpty) {
        final start = i * samples.length ~/ count;
        final end = math.max(start + 1, (i + 1) * samples.length ~/ count);
        for (var j = start; j < math.min(end, samples.length); j++) {
          amplitude = math.max(amplitude, samples[j]);
        }
      }
      final height = samples.isEmpty
          ? 5.0
          : 3 + amplitude.clamp(0, 31) / 31 * 17;
      final x = (i + .5) * step;
      final rect = Rect.fromCenter(
        center: Offset(x, (size.height + 20) / 2 - height / 2),
        width: math.min(2.5, step),
        height: height,
      );
      paint.color = inactive;
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(2)),
        paint,
      );
    }
    // Clip the played overlay so seeking is continuous between bar boundaries.
    if (fraction > 0) {
      canvas.save();
      canvas.clipRect(
        Rect.fromLTWH(0, 0, size.width * fraction.clamp(0.0, 1.0), size.height),
      );
      _WaveformPainter(samples, 0, active, active).paint(canvas, size);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter old) =>
      old.samples != samples ||
      old.fraction != fraction ||
      old.active != active ||
      old.inactive != inactive;
}
