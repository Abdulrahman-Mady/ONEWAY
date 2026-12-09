import 'package:material_ui/material_ui.dart';

import '/features/ai_assistant/application/assistant_controller.dart';
import '/features/ai_assistant/presentation/assistant_screen.dart';

/// Route entry point for the ONEWAY Realtime Live Voice Assistant.
///
/// Preserves the canonical route name (`VoiceAssistantInterface`) and path
/// (`/assistant`) used by Home, Simple Home Mode, Map, Explorer, and the
/// floating microphone button.
class VoiceAssistantInterfaceWidget extends StatelessWidget {
  const VoiceAssistantInterfaceWidget({
    super.key,
    this.controller,
    this.autoStart = false,
  });

  final OneWayAssistantController? controller;
  final bool autoStart;

  static const String routeName = 'VoiceAssistantInterface';
  static const String routePath = '/assistant';

  @override
  Widget build(BuildContext context) {
    return OneWayAssistantScreen(
      controller: controller,
      autoStart: autoStart,
    );
  }
}
