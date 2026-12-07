import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '/app_state.dart';
import 'dictation_service.dart';
import 'spoken_text.dart';

/// Finds the text field that has keyboard focus, if any.
EditableTextState? focusedEditableText() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null || !ctx.mounted) return null;
  if (ctx is StatefulElement && ctx.state is EditableTextState) {
    return ctx.state as EditableTextState;
  }
  return ctx.findAncestorStateOfType<EditableTextState>();
}

/// Adds dictated [words] after the text already in a field. Number and phone
/// fields get spoken digits turned into digits ("صفر واحد" -> "01").
String appendDictation(String existing, String words, {bool numeric = false}) {
  var add = words.trim();
  if (numeric) add = SpokenText.digitsFromSpeech(add).replaceAll(' ', '');
  if (add.isEmpty) return existing;
  if (existing.trim().isEmpty) return add;
  return numeric ? '$existing$add' : '${existing.trimRight()} $add';
}

/// A microphone that floats over every screen.
///
/// When a text field has focus it writes what the person says into that
/// field, so nobody has to type. With no field focused it opens the voice
/// assistant. Hidden on [hiddenPaths] and when turned off in settings.
class GlobalVoiceButton extends StatefulWidget {
  const GlobalVoiceButton({
    super.key,
    required this.child,
    required this.routeListenable,
    required this.currentPath,
    required this.hiddenPaths,
    required this.onOpenAssistant,
  });

  final Widget child;
  final Listenable routeListenable;
  final String Function() currentPath;
  final Set<String> hiddenPaths;
  final VoidCallback onOpenAssistant;

  @override
  State<GlobalVoiceButton> createState() => _GlobalVoiceButtonState();
}

class _GlobalVoiceButtonState extends State<GlobalVoiceButton> {
  bool _listening = false;
  String _live = '';
  String? _notice;

  bool get _english => FFAppState().isEnglish;

  void _announce(String message) {
    final dir = _english ? TextDirection.ltr : TextDirection.rtl;
    // ignore: deprecated_member_use
    SemanticsService.announce(message, dir);
    setState(() => _notice = message);
    Future<void>.delayed(const Duration(seconds: 3), () {
      if (mounted && _notice == message) setState(() => _notice = null);
    });
  }

  Future<void> _onPressed() async {
    HapticFeedback.mediumImpact();
    if (_listening) {
      await DictationService.instance.stop();
      return;
    }
    final field = focusedEditableText();
    if (field == null) {
      widget.onOpenAssistant();
      return;
    }
    if (field.widget.obscureText) {
      _announce(_english
          ? 'For your safety, type your password yourself.'
          : 'علشان أمانك، اكتب كلمة السر بإيدك.');
      return;
    }
    if (field.widget.readOnly) return;

    setState(() {
      _listening = true;
      _live = '';
    });
    _announce(_english ? 'Listening… speak now' : 'بسمعك… اتكلم');
    final words = await DictationService.instance.listenOnce(
      english: _english,
      onPartial: (w) {
        if (mounted) setState(() => _live = w);
      },
    );
    if (!mounted) return;
    setState(() => _listening = false);
    if (words == null) {
      _announce(_english
          ? 'I did not catch that. Tap the mic and try again.'
          : 'مسمعتش كويس. دوس على المايك وجرب تاني.');
      return;
    }
    if (!field.mounted) return;
    final type = field.widget.keyboardType;
    final numeric = type == TextInputType.phone || type == TextInputType.number;
    final next = appendDictation(field.textEditingValue.text, words, numeric: numeric);
    field.userUpdateTextEditingValue(
      TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      ),
      SelectionChangedCause.keyboard,
    );
    _announce(_english ? 'Written: $words' : 'اتكتب: $words');
  }

  @override
  Widget build(BuildContext context) {
    final appState = FFAppState();
    return Stack(
      children: [
        widget.child,
        ListenableBuilder(
          listenable: Listenable.merge(
            [widget.routeListenable, FocusManager.instance, appState],
          ),
          builder: (context, _) {
            final path = widget.currentPath();
            if (!appState.floatingMicEnabled ||
                widget.hiddenPaths.contains(path)) {
              return const SizedBox.shrink();
            }
            final fieldFocused = focusedEditableText() != null;
            final insets = MediaQuery.viewInsetsOf(context).bottom;
            final bottom = insets > 0 ? insets + 12 : 96.0;
            final scheme = Theme.of(context).colorScheme;
            final label = fieldFocused
                ? (_english ? 'Speak instead of typing' : 'اتكلم بدل الكتابة')
                : (_english ? 'Voice assistant' : 'المساعد الصوتي');
            final bubble = _listening
                ? (_live.isEmpty ? (_english ? 'Listening…' : 'بسمعك…') : _live)
                : (_notice ?? (fieldFocused ? label : null));

            return PositionedDirectional(
              start: 12,
              bottom: bottom,
              child: Material(
                type: MaterialType.transparency,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Semantics(
                      button: true,
                      label: _listening
                          ? (_english ? 'Stop listening' : 'وقّف التسجيل')
                          : label,
                      excludeSemantics: true,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _onPressed,
                        child: Container(
                          width: 60,
                          height: 60,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _listening ? scheme.error : scheme.primary,
                            boxShadow: const [
                              BoxShadow(blurRadius: 8, color: Color(0x40000000)),
                            ],
                          ),
                          child: Icon(
                            _listening ? Icons.stop_rounded : Icons.mic_rounded,
                            color: Colors.white,
                            size: 30,
                          ),
                        ),
                      ),
                    ),
                    if (bubble != null) ...[
                      const SizedBox(width: 8),
                      ExcludeSemantics(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.sizeOf(context).width - 110,
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: scheme.inverseSurface,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              bubble,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: scheme.onInverseSurface,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
