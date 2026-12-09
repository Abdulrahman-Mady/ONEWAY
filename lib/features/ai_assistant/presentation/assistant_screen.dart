import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '/app_state.dart';
import '/core/theme/oneway_theme.dart';
import '/features/moderation/moderation_service.dart' show ReportTarget;
import '/features/moderation/report_content_sheet.dart';
import '../application/assistant_controller.dart';
import '../domain/assistant_message.dart';
import '../domain/assistant_state.dart';
import 'widgets/confirmation_card.dart';
import 'widgets/place_result_card.dart';
import 'widgets/voice_orb.dart';

/// Executive, accessible Realtime Voice Assistant screen for ONEWAY AI
/// powered by Gemini Live API (via server-minted Ephemeral Tokens).
class OneWayAssistantScreen extends StatefulWidget {
  const OneWayAssistantScreen({
    super.key,
    this.controller,
    this.autoStart = false,
  });

  /// Optional injected controller for widget tests.
  final OneWayAssistantController? controller;

  /// When true, begins connecting immediately on open.
  final bool autoStart;

  @override
  State<OneWayAssistantScreen> createState() => _OneWayAssistantScreenState();
}

class _OneWayAssistantScreenState extends State<OneWayAssistantScreen> {
  late final OneWayAssistantController _controller;
  late final bool _ownsController;
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _showKeyboard = false;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? OneWayAssistantController();
    _controller.addListener(_onControllerChanged);

    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _controller.startSession();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.bindContext(context);
  }

  void _onControllerChanged() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _controller.bindContext(null);
    if (_ownsController) {
      _controller.dispose();
    }
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _handleOrbTap() async {
    HapticFeedback.mediumImpact();
    if (_controller.state == AssistantVisualState.speaking) {
      await _controller.interruptAssistant();
    } else if (_controller.isSessionActive) {
      await _controller.toggleMicMute();
    } else {
      await _controller.startSession();
    }
  }

  Future<void> _submitText() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    _textController.clear();
    await _controller.sendTextMessage(text);
  }

  @override
  Widget build(BuildContext context) {
    final appState = FFAppState();
    final isEn = appState.isEnglish;
    final simpleMode = appState.simpleMode;
    final scheme = Theme.of(context).colorScheme;
    final hasFeed = _controller.messages.isNotEmpty ||
        _controller.pendingConfirmation != null;

    final starters = isEn
        ? const [
            'Nearest hospital with a ramp',
            'Accessible cafe near me',
            'Open the map',
            'Update my profile',
          ]
        : const [
            'أقرب مستشفى فيها منحدر',
            'كافيه مجهز قريب مني',
            'افتح الخريطة',
            'عدّل بيانات حسابي',
          ];

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        backgroundColor: scheme.surface,
        elevation: 0,
        title: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _controller.isSessionActive
                    ? const Color(0xFF10B981)
                    : scheme.outlineVariant,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              isEn ? 'OneWay Live AI' : 'مساعد وان واي المباشر',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: _controller.speakerMuted
                ? (isEn ? 'Unmute voice' : 'تشغيل الصوت')
                : (isEn ? 'Mute voice' : 'كتم الصوت'),
            icon: Icon(
              _controller.speakerMuted
                  ? Icons.volume_off_rounded
                  : Icons.volume_up_rounded,
            ),
            onPressed: _controller.toggleSpeakerMute,
          ),
          IconButton(
            tooltip: isEn ? 'Type instead' : 'الكتابة بدل الصوت',
            icon: Icon(
              _showKeyboard ? Icons.keyboard_hide_rounded : Icons.keyboard_rounded,
            ),
            onPressed: () => setState(() => _showKeyboard = !_showKeyboard),
          ),
          if (_controller.messages.isNotEmpty)
            IconButton(
              tooltip: isEn ? 'Clear chat' : 'مسح المحادثة',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: _controller.clearConversation,
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Live Orb header — large when idle, compact once conversation begins
            AnimatedPadding(
              duration: const Duration(milliseconds: 220),
              padding: EdgeInsets.fromLTRB(
                20,
                hasFeed ? 8 : 24,
                20,
                hasFeed ? 8 : 16,
              ),
              child: VoiceOrb(
                state: _controller.state,
                audioLevel: _controller.audioLevel,
                isEnglish: isEn,
                compact: hasFeed && !simpleMode,
                onTap: _handleOrbTap,
              ),
            ),

            if (_controller.errorMessage != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Material(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          color: scheme.onErrorContainer,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _controller.errorMessage!,
                            style: TextStyle(
                              color: scheme.onErrorContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

            // Conversation stream OR starter suggestions
            Expanded(
              child: _controller.messages.isNotEmpty
                  ? ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      itemCount: _controller.messages.length,
                      itemBuilder: (context, index) => _MessageBubble(
                        message: _controller.messages[index],
                        isEnglish: isEn,
                      ),
                    )
                  : _controller.pendingConfirmation != null
                      ? const SizedBox.shrink()
                      : SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 8,
                      ),
                      child: Column(
                        children: [
                          Text(
                            isEn
                                ? 'Try saying or tapping:'
                                : 'جرّب تقول أو تضغط على مثال:',
                            style: TextStyle(
                              fontSize: simpleMode ? 17 : 14,
                              color: scheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 10,
                            alignment: WrapAlignment.center,
                            children: starters.map((prompt) {
                              return ActionChip(
                                padding: EdgeInsets.symmetric(
                                  horizontal: simpleMode ? 14 : 10,
                                  vertical: simpleMode ? 12 : 8,
                                ),
                                label: Text(
                                  prompt,
                                  style: TextStyle(
                                    fontSize: simpleMode ? 16 : 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                onPressed: () =>
                                    _controller.sendTextMessage(prompt),
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),
            ),

            // Pinned confirmation card so write/sensitive approvals are always visible
            if (_controller.pendingConfirmation != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ConfirmationCard(
                  confirmation: _controller.pendingConfirmation!,
                  isEnglish: isEn,
                  isBusy: _controller.committingConfirmation,
                  onConfirm: _controller.confirmPendingAction,
                  onCancel: _controller.cancelPendingAction,
                ),
              ),

            // Optional keyboard fallback bar
            if (_showKeyboard)
              Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  border: Border(top: BorderSide(color: scheme.outlineVariant)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('assistant_text_input'),
                        controller: _textController,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _submitText(),
                        decoration: InputDecoration(
                          hintText: isEn
                              ? 'Type your request...'
                              : 'اكتب طلبك هنا...',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      key: const Key('assistant_send_text_btn'),
                      onPressed: _submitText,
                      icon: const Icon(Icons.send_rounded),
                    ),
                  ],
                ),
              ),

            // Essential bottom control dock: Repeat | Start/Interrupt/Mute | Stop
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              decoration: BoxDecoration(
                color: scheme.surface,
                border: Border(top: BorderSide(color: scheme.outlineVariant)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  // 1. Repeat last spoken reply
                  _ControlAction(
                    key: const Key('assistant_repeat_btn'),
                    icon: Icons.replay_rounded,
                    label: isEn ? 'Repeat' : 'كرّر الرد',
                    enabled: _controller.canRepeatLastReply,
                    large: simpleMode,
                    onTap: _controller.repeatLastReply,
                  ),

                  // 2. Primary Talk / Interrupt / Mic toggle
                  Semantics(
                    button: true,
                    label: _primaryActionLabel(isEn),
                    excludeSemantics: true,
                    child: FilledButton.icon(
                      key: const Key('assistant_primary_btn'),
                      onPressed: () {
                        HapticFeedback.mediumImpact();
                        if (_controller.state == AssistantVisualState.speaking) {
                          _controller.interruptAssistant();
                        } else if (_controller.isSessionActive) {
                          _controller.toggleMicMute();
                        } else {
                          _controller.startSession();
                        }
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: _primaryButtonColor(scheme),
                        minimumSize: Size(simpleMode ? 170 : 150, simpleMode ? 60 : 54),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(28),
                        ),
                      ),
                      icon: Icon(_primaryActionIcon(), size: 24),
                      label: Text(
                        _primaryActionLabel(isEn),
                        style: TextStyle(
                          fontSize: simpleMode ? 17 : 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),

                  // 3. Stop session immediately
                  _ControlAction(
                    key: const Key('assistant_stop_btn'),
                    icon: Icons.stop_circle_rounded,
                    label: isEn ? 'Stop' : 'إيقاف',
                    color: scheme.error,
                    enabled: _controller.isSessionActive,
                    large: simpleMode,
                    onTap: () {
                      HapticFeedback.heavyImpact();
                      _controller.stopSession();
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _primaryActionLabel(bool isEn) {
    if (_controller.state == AssistantVisualState.speaking) {
      return isEn ? 'Interrupt' : 'قاطعني';
    }
    if (_controller.isSessionActive) {
      return _controller.micMuted
          ? (isEn ? 'Unmute Mic' : 'افتح المايك')
          : (isEn ? 'Mute Mic' : 'اكتم المايك');
    }
    return isEn ? 'Start Talking' : 'ابدأ الكلام';
  }

  IconData _primaryActionIcon() {
    if (_controller.state == AssistantVisualState.speaking) {
      return Icons.pan_tool_rounded;
    }
    if (_controller.isSessionActive) {
      return _controller.micMuted ? Icons.mic_off_rounded : Icons.mic_rounded;
    }
    return Icons.mic_rounded;
  }

  Color _primaryButtonColor(ColorScheme scheme) {
    if (_controller.state == AssistantVisualState.speaking) {
      return const Color(0xFFF59E0B);
    }
    if (_controller.isSessionActive && _controller.micMuted) {
      return scheme.secondary;
    }
    return OnewayPalette.primaryLightMode;
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.isEnglish,
  });

  final AssistantMessage message;
  final bool isEnglish;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final align =
        message.isUser ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart;

    return Align(
      alignment: align,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.88,
        ),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: message.isUser
                ? OnewayPalette.navy
                : scheme.surfaceContainerHighest.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                message.text,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.4,
                  color: message.isUser ? Colors.white : scheme.onSurface,
                  fontWeight: message.isUser ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              if (message.places.isNotEmpty)
                ...message.places.map(
                  (item) => PlaceResultCard(item: item, isEnglish: isEnglish),
                ),
              // Every AI answer can be reported (Google Play AI-Generated
              // Content policy); reports reach the moderation tab.
              if (!message.isUser &&
                  !message.isStreaming &&
                  message.text.trim().isNotEmpty)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton.icon(
                    key: ValueKey('report_ai_${message.id}'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 40),
                      foregroundColor: scheme.onSurfaceVariant,
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => showReportContentSheet(
                      context,
                      ReportTarget.aiResponse(
                        messageId: message.id,
                        text: message.text,
                      ),
                    ),
                    icon: const Icon(Icons.flag_outlined, size: 16),
                    label: Text(
                      isEnglish ? 'Report answer' : 'الإبلاغ عن الرد',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ControlAction extends StatelessWidget {
  const _ControlAction({
    super.key,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.color,
    this.large = false,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final Color? color;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = enabled
        ? (color ?? scheme.onSurface)
        : scheme.onSurface.withValues(alpha: 0.35);

    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: large ? 12 : 8,
          vertical: large ? 8 : 6,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: fg, size: large ? 30 : 26),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: fg,
                fontSize: large ? 13 : 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
