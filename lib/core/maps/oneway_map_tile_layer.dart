import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '/core/constants/app_constants.dart';

/// Dynamic map configuration state supporting:
/// 1. MapTiler Cloud Light & Dark raster tiles (100k free tiles/month, CDN-accelerated)
/// 2. Remote override from Firestore (`appConfig/maps`) without needing an app update
/// 3. Automatic quota circuit-breaker failover to [AppConstants.mapFallbackTileUrlTemplate]
///    while preserving `flutter_map`'s full in-memory tile caching.
class MapConfigSnapshot {
  const MapConfigSnapshot({
    required this.lightTileUrl,
    required this.darkTileUrl,
    required this.fallbackTileUrl,
    required this.attributionText,
    this.usingFallback = false,
  });

  final String lightTileUrl;
  final String darkTileUrl;
  final String fallbackTileUrl;
  final String attributionText;
  final bool usingFallback;

  String resolveUrl({required bool isDark}) {
    if (usingFallback) {
      return fallbackTileUrl;
    }
    return isDark && darkTileUrl.isNotEmpty ? darkTileUrl : lightTileUrl;
  }

  String get activeAttribution =>
      usingFallback ? '© OpenStreetMap contributors' : attributionText;

  MapConfigSnapshot copyWith({
    String? lightTileUrl,
    String? darkTileUrl,
    String? fallbackTileUrl,
    String? attributionText,
    bool? usingFallback,
  }) {
    return MapConfigSnapshot(
      lightTileUrl: lightTileUrl ?? this.lightTileUrl,
      darkTileUrl: darkTileUrl ?? this.darkTileUrl,
      fallbackTileUrl: fallbackTileUrl ?? this.fallbackTileUrl,
      attributionText: attributionText ?? this.attributionText,
      usingFallback: usingFallback ?? this.usingFallback,
    );
  }
}

class MapConfigService {
  MapConfigService._();

  static final MapConfigService instance = MapConfigService._();

  static const String _kPrefLightUrl = 'oneway_remote_map_tile_url';
  static const String _kPrefDarkUrl = 'oneway_remote_map_dark_tile_url';
  static const String _kPrefFallbackUrl = 'oneway_remote_map_fallback_url';
  static const String _kPrefAttribution = 'oneway_remote_map_attribution';

  final ValueNotifier<MapConfigSnapshot> state = ValueNotifier(
    const MapConfigSnapshot(
      lightTileUrl: AppConstants.mapTileUrlTemplate,
      darkTileUrl: AppConstants.mapDarkTileUrlTemplate,
      fallbackTileUrl: AppConstants.mapFallbackTileUrlTemplate,
      attributionText: AppConstants.mapAttributionText,
    ),
  );

  bool _initialized = false;
  int _consecutiveQuotaOrAuthErrors = 0;

  /// Loads cached overrides immediately and checks `appConfig/maps` in Firestore
  /// once per session in the background.
  Future<void> ensureInitialized() async {
    if (_initialized) return;
    _initialized = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedLight = prefs.getString(_kPrefLightUrl);
      final cachedDark = prefs.getString(_kPrefDarkUrl);
      final cachedFallback = prefs.getString(_kPrefFallbackUrl);
      final cachedAttr = prefs.getString(_kPrefAttribution);

      if ((cachedLight != null && cachedLight.isNotEmpty) ||
          (cachedDark != null && cachedDark.isNotEmpty) ||
          (cachedFallback != null && cachedFallback.isNotEmpty)) {
        state.value = state.value.copyWith(
          lightTileUrl: (cachedLight != null && cachedLight.isNotEmpty)
              ? cachedLight
              : null,
          darkTileUrl:
              (cachedDark != null && cachedDark.isNotEmpty) ? cachedDark : null,
          fallbackTileUrl: (cachedFallback != null && cachedFallback.isNotEmpty)
              ? cachedFallback
              : null,
          attributionText:
              (cachedAttr != null && cachedAttr.isNotEmpty) ? cachedAttr : null,
        );
      }
    } catch (_) {
      // Ignore SharedPreferences read errors in isolated test environments.
    }

    unawaited(_refreshFromFirestore());
  }

  Future<void> _refreshFromFirestore() async {
    try {
      if (Firebase.apps.isEmpty) return;
      final doc = await FirebaseFirestore.instance
          .collection('appConfig')
          .doc('maps')
          .get()
          .timeout(const Duration(seconds: 6));

      if (!doc.exists) return;
      final data = doc.data();
      if (data == null) return;

      final enabled = data['enabled'];
      final remoteLight = (data['tileUrlTemplate'] as String?)?.trim();
      final remoteDark = (data['darkTileUrlTemplate'] as String?)?.trim();
      final remoteFallback =
          (data['fallbackTileUrlTemplate'] as String?)?.trim();
      final remoteAttr = (data['attributionText'] as String?)?.trim();

      final validLight = _isValidTemplate(remoteLight)
          ? remoteLight!
          : AppConstants.mapTileUrlTemplate;
      final validDark = _isValidTemplate(remoteDark)
          ? remoteDark!
          : (_isValidTemplate(remoteLight)
              ? remoteLight!
              : AppConstants.mapDarkTileUrlTemplate);
      final validFallback = _isValidTemplate(remoteFallback)
          ? remoteFallback!
          : AppConstants.mapFallbackTileUrlTemplate;
      final validAttr = (remoteAttr != null && remoteAttr.isNotEmpty)
          ? remoteAttr
          : AppConstants.mapAttributionText;

      state.value = MapConfigSnapshot(
        lightTileUrl: validLight,
        darkTileUrl: validDark,
        fallbackTileUrl: validFallback,
        attributionText: validAttr,
        usingFallback: enabled == false,
      );
      _consecutiveQuotaOrAuthErrors = 0;

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kPrefLightUrl, validLight);
      await prefs.setString(_kPrefDarkUrl, validDark);
      await prefs.setString(_kPrefFallbackUrl, validFallback);
      await prefs.setString(_kPrefAttribution, validAttr);
    } catch (_) {
      // Keep bundled / cached config silently when offline or unauthenticated.
    }
  }

  static bool _isValidTemplate(String? url) {
    if (url == null || url.isEmpty) return false;
    return url.startsWith('https://') &&
        url.contains('{z}') &&
        url.contains('{x}') &&
        url.contains('{y}');
  }

  /// Automatically trips over to [MapConfigSnapshot.fallbackTileUrl] if the
  /// primary provider returns quota/auth HTTP errors (401/402/403/429) or
  /// repeated server failures, while avoiding false trips on single transient drops.
  void reportTileError(Object error) {
    if (state.value.usingFallback) return;

    final msg = error.toString();
    final isQuotaOrAuthStatus = msg.contains('429') ||
        msg.contains('402') ||
        msg.contains('403') ||
        msg.contains('401');

    _consecutiveQuotaOrAuthErrors += isQuotaOrAuthStatus ? 2 : 1;
    if (_consecutiveQuotaOrAuthErrors >= 4) {
      state.value = state.value.copyWith(usingFallback: true);
    }
  }
}

/// Drop-in [TileLayer] wrapper used across all ONEWAY maps.
class OnewayMapTileLayer extends StatefulWidget {
  const OnewayMapTileLayer({super.key});

  @override
  State<OnewayMapTileLayer> createState() => _OnewayMapTileLayerState();
}

class _OnewayMapTileLayerState extends State<OnewayMapTileLayer> {
  @override
  void initState() {
    super.initState();
    unawaited(MapConfigService.instance.ensureInitialized());
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ValueListenableBuilder<MapConfigSnapshot>(
      valueListenable: MapConfigService.instance.state,
      builder: (context, snapshot, _) {
        final activeUrl = snapshot.resolveUrl(isDark: isDark);
        return TileLayer(
          key: ValueKey<String>(activeUrl),
          urlTemplate: activeUrl,
          userAgentPackageName: AppConstants.mapUserAgentPackage,
          maxNativeZoom: 19,
          evictErrorTileStrategy: EvictErrorTileStrategy.notVisibleRespectMargin,
          errorTileCallback: (tile, error, stackTrace) {
            MapConfigService.instance.reportTileError(error);
          },
        );
      },
    );
  }
}

/// Compact map attribution badge required by MapTiler Free & OpenStreetMap terms.
class OnewayMapAttribution extends StatelessWidget {
  const OnewayMapAttribution({
    super.key,
    this.alignment = AlignmentDirectional.bottomStart,
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
  });

  final AlignmentGeometry alignment;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: alignment,
      child: Padding(
        padding: padding,
        child: IgnorePointer(
          child: ValueListenableBuilder<MapConfigSnapshot>(
            valueListenable: MapConfigService.instance.state,
            builder: (context, snapshot, _) {
              return DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.48),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Text(
                    snapshot.activeAttribution,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      height: 1.25,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
