import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '/core/theme/oneway_theme.dart';
import '../../domain/assistant_state.dart';

/// Animated 4-state Voice Orb for OneWay Live AI:
/// - Ready (جاهز للاستماع)
/// - Listening (بيسمعك)
/// - Thinking (بيفهم طلبك)
/// - Speaking (بيرد عليك)
class VoiceOrb extends StatefulWidget {
  const VoiceOrb({
    super.key,
    required this.state,
    required this.audioLevel,
    required this.isEnglish,
    required this.onTap,
    this.compact = false,
  });

  final AssistantVisualState state;
  final double audioLevel;
  final bool isEnglish;
  final VoidCallback onTap;
  final bool compact;

  @override
  State<VoiceOrb> createState() => _VoiceOrbState();
}

class _VoiceOrbState extends State<VoiceOrb>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Color _primaryColor(ColorScheme scheme) {
    switch (widget.state) {
      case AssistantVisualState.ready:
        return OnewayPalette.primaryLightMode;
      case AssistantVisualState.connecting:
        return OnewayPalette.navy;
      case AssistantVisualState.listening:
        return const Color(0xFF10B981);
      case AssistantVisualState.thinking:
        return const Color(0xFFF59E0B);
      case AssistantVisualState.speaking:
        return const Color(0xFF2563EB);
      case AssistantVisualState.error:
        return scheme.error;
    }
  }

  IconData _icon() {
    switch (widget.state) {
      case AssistantVisualState.ready:
        return Icons.mic_rounded;
      case AssistantVisualState.connecting:
        return Icons.sync_rounded;
      case AssistantVisualState.listening:
        return Icons.graphic_eq_rounded;
      case AssistantVisualState.thinking:
        return Icons.auto_awesome_rounded;
      case AssistantVisualState.speaking:
        return Icons.volume_up_rounded;
      case AssistantVisualState.error:
        return Icons.refresh_rounded;
    }
  }

  String _headline() {
    final en = widget.isEnglish;
    switch (widget.state) {
      case AssistantVisualState.ready:
        return en ? 'Ready to listen' : 'جاهز للاستماع';
      case AssistantVisualState.connecting:
        return en ? 'Connecting live...' : 'جاري الاتصال المباشر...';
      case AssistantVisualState.listening:
        return en ? 'Listening to you' : 'بيسمعك';
      case AssistantVisualState.thinking:
        return en ? 'Understanding your request' : 'بيفهم طلبك';
      case AssistantVisualState.speaking:
        return en ? 'Speaking' : 'بيرد عليك';
      case AssistantVisualState.error:
        return en ? 'Connection paused' : 'تعذر الاتصال';
    }
  }

  String _subtitle() {
    final en = widget.isEnglish;
    switch (widget.state) {
      case AssistantVisualState.ready:
        return en ? 'Tap and talk naturally' : 'اضغط وتكلم معايا بالمصري';
      case AssistantVisualState.connecting:
        return en ? 'Preparing secure voice channel' : 'بنجهّز جلسة الصوت المباشر';
      case AssistantVisualState.listening:
        return en ? 'Speak naturally — I am listening' : 'اتكلم براحتك وأنا معاك لحظة بلحظة';
      case AssistantVisualState.thinking:
        return en ? 'Checking OneWay places & tools' : 'بيجهّز الإجراء المناسب من وان واي';
      case AssistantVisualState.speaking:
        return en ? 'Tap or speak to interrupt anytime' : 'تقدر تقاطعني بالكلام أو بالضغط في أي وقت';
      case AssistantVisualState.error:
        return en ? 'Tap the orb to try again' : 'اضغط للمحاولة مرة تانية';
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = _primaryColor(scheme);
    final baseSize = widget.compact ? 84.0 : 132.0;
    final outerSize = widget.compact ? 116.0 : 184.0;
    final active = widget.state == AssistantVisualState.listening ||
        widget.state == AssistantVisualState.speaking ||
        widget.state == AssistantVisualState.thinking ||
        widget.state == AssistantVisualState.connecting;

    return Semantics(
      button: true,
      label: '${_headline()}. ${_subtitle()}',
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: widget.onTap,
            child: SizedBox(
              width: outerSize,
              height: outerSize,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, child) {
                  final wave = math.sin(_controller.value * 2 * math.pi);
                  final dynamicBoost = active
                      ? (widget.audioLevel * 22.0 + (wave * 6.0))
                      : (wave * 3.0);
                  final ring1 = (baseSize + 18 + dynamicBoost).clamp(baseSize, outerSize);
                  final ring2 = (baseSize + 36 + dynamicBoost * 1.25)
                      .clamp(baseSize, outerSize);

                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: ring2,
                        height: ring2,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: color.withValues(alpha: active ? 0.14 : 0.08),
                        ),
                      ),
                      Container(
                        width: ring1,
                        height: ring1,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: color.withValues(alpha: active ? 0.24 : 0.14),
                        ),
                      ),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        width: baseSize,
                        height: baseSize,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            colors: [
                              color.withValues(alpha: 0.92),
                              color,
                            ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: color.withValues(alpha: 0.35),
                              blurRadius: active ? 24 : 14,
                              spreadRadius: active ? 2 : 0,
                            ),
                          ],
                        ),
                        child: widget.state == AssistantVisualState.connecting ||
                                widget.state == AssistantVisualState.thinking
                            ? Transform.rotate(
                                angle: _controller.value * 2 * math.pi,
                                child: child,
                              )
                            : child,
                      ),
                    ],
                  );
                },
                child: Icon(
                  _icon(),
                  color: Colors.white,
                  size: widget.compact ? 36 : 52,
                ),
              ),
            ),
          ),
          SizedBox(height: widget.compact ? 6 : 12),
          Text(
            _headline(),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: widget.compact ? 17 : 22,
              fontWeight: FontWeight.w800,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _subtitle(),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: widget.compact ? 13 : 15,
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
