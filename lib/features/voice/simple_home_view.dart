import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '/flutter_flow/flutter_flow_util.dart';
import 'voice_tour.dart';

/// Home screen for simple mode: four large picture buttons, each with a
/// spoken label, for older people and anyone who finds the full home busy.
class SimpleHomeView extends StatelessWidget {
  const SimpleHomeView({super.key});

  @override
  Widget build(BuildContext context) {
    final en = FFAppState().isEnglish;
    final scheme = Theme.of(context).colorScheme;
    final items = <_SimpleItem>[
      _SimpleItem(
        icon: Icons.location_on_rounded,
        label: en ? 'Places near me' : 'أماكن قريبة مني',
        color: const Color(0xFF1565C0),
        onTap: () => context.pushNamed('ExploreMap'),
      ),
      _SimpleItem(
        icon: Icons.mic_rounded,
        label: en ? 'Talk to the assistant' : 'كلّم المساعد',
        color: const Color(0xFF2E7D32),
        onTap: () => context.pushNamed('VoiceAssistantInterface'),
      ),
      _SimpleItem(
        icon: Icons.sos_rounded,
        label: en ? 'Emergency' : 'طوارئ',
        color: const Color(0xFFC62828),
        onTap: () => context.pushNamed('EmergencySOS'),
      ),
      _SimpleItem(
        icon: Icons.favorite_rounded,
        label: en ? 'My favorites' : 'أماكني المفضلة',
        color: const Color(0xFF6A1B9A),
        onTap: () => context.pushNamed('FavoritesPage'),
      ),
    ];

    return Scaffold(
      backgroundColor: scheme.surface,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'ONEWAY',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: en ? 'Listen to the app tour' : 'اسمع شرح التطبيق',
                    iconSize: 34,
                    icon: const Icon(Icons.hearing_rounded),
                    onPressed: () => VoiceTour.play(),
                  ),
                  IconButton(
                    tooltip: en ? 'Settings' : 'الإعدادات',
                    iconSize: 34,
                    icon: const Icon(Icons.settings_rounded),
                    onPressed: () => context.pushNamed('SettingsPage'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: GridView.count(
                  crossAxisCount: 2,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 14,
                  childAspectRatio: 0.9,
                  children: [for (final item in items) _SimpleTile(item: item)],
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => FFAppState().setSimpleMode(false),
                child: Text(
                  en ? 'Show the full home screen' : 'اعرض الشاشة الكاملة',
                  style: const TextStyle(fontSize: 17),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SimpleItem {
  const _SimpleItem({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
}

class _SimpleTile extends StatelessWidget {
  const _SimpleTile({required this.item});
  final _SimpleItem item;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: item.label,
      excludeSemantics: true,
      child: Material(
        color: item.color,
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: () {
            HapticFeedback.mediumImpact();
            item.onTap();
          },
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(item.icon, size: 72, color: Colors.white),
                const SizedBox(height: 12),
                Text(
                  item.label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
