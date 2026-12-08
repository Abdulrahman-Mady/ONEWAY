import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '/auth/firebase_auth/auth_util.dart';
import '/backend/schema/accessibility_reports_record.dart';
import '/backend/schema/favorites_record.dart';
import '/backend/schema/places_record.dart';
import '/backend/schema/reviews_record.dart';
import '/core/analytics/analytics_service.dart';
import '/core/constants/feature_flags.dart';
import '/core/utils/arabic_normalizer.dart';
import '/features/accessibility/accessibility_score.dart';
import '/features/ai/egypt_knowledge_base.dart';
import '/features/discovery/places_repository.dart';
import '/features/emergency/emergency_service.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/main.dart';
import '../data/gemini_live_client.dart';
import '../domain/assistant_message.dart';
import '../domain/assistant_state.dart';
import '../domain/oneway_tool_registry.dart';

/// Result of dispatching a single Gemini Live tool call.
class ToolDispatchOutcome {
  const ToolDispatchOutcome({
    required this.toolResponse,
    this.places = const [],
    this.pendingConfirmation,
    this.navigated = false,
  });

  /// JSON object sent back to Gemini Live in `toolResponse`.
  final Map<String, dynamic> toolResponse;

  /// Verified places to render as interactive cards in the assistant feed.
  final List<AssistantPlaceItem> places;

  /// Non-null when the action requires explicit user confirmation before commit.
  final PendingActionConfirmation? pendingConfirmation;

  final bool navigated;
}

/// Executes approved OneWay tools requested by Gemini Live while enforcing:
/// - Authentication & RBAC (user / businessOwner / admin)
/// - Grounded Firestore reads (never hallucinated places)
/// - Explicit Confirmation Gate on every write/create action
/// - Zero AI access to role escalation, account deletion, or OneWay field badges
class OneWayActionDispatcher {
  OneWayActionDispatcher({
    Future<List<PlacesRecord>> Function()? placesProvider,
    Future<Position?> Function()? positionProvider,
    String Function()? uidProvider,
    Future<void> Function(String route, Map<String, String> params)?
        navigateHandler,
  })  : _placesProvider = placesProvider,
        _positionProvider = positionProvider,
        _uidProvider = uidProvider,
        _navigateHandler = navigateHandler;

  final Future<List<PlacesRecord>> Function()? _placesProvider;
  final Future<Position?> Function()? _positionProvider;
  final String Function()? _uidProvider;
  final Future<void> Function(String route, Map<String, String> params)?
      _navigateHandler;

  List<AssistantPlaceItem> _lastPlaces = const [];
  List<AssistantPlaceItem> get lastPlaces => _lastPlaces;

  static const Set<String> _userAllowedRoutes = {
    'HomeDashboard',
    'ExploreMap',
    'SearchFilters',
    'FavoritesPage',
    'UserProfile',
    'EditProfile',
    'SettingsPage',
    'EmergencySOS',
    'MyReports',
    'NotificationsPage',
    'HelpSupportPage',
    'SubmitAccessibilityReport',
    'SuggestPlace',
    'BusinessRegistration',
    'PrivacyPolicy',
    'TermsOfUse',
    'AboutApp',
  };

  static const Set<String> _ownerRoutes = {'BusinessAdminDashboard'};
  static const Set<String> _adminRoutes = {'AdminDashboard', 'ReportModeration'};

  String get _uid => _uidProvider != null ? _uidProvider() : currentUserUid;

  Future<List<PlacesRecord>> _loadPlaces() async {
    if (_placesProvider != null) return _placesProvider();
    return PlacesRepository.instance.getVerifiedPlaces(limit: 200);
  }

  Future<Position?> _loadPosition() async {
    if (_positionProvider != null) return _positionProvider();
    try {
      return await EmergencyService.determineCurrentPosition()
          .timeout(const Duration(seconds: 4));
    } catch (_) {
      return null;
    }
  }

  Future<ToolDispatchOutcome> dispatch(
    LiveToolCall call, {
    required LiveSessionBootstrap session,
    BuildContext? context,
  }) async {
    final args = call.args;
    switch (call.name) {
      case 'search_nearby_places':
        return _searchNearbyPlaces(args, session: session);
      case 'get_place_details':
        return _getPlaceDetails(args, session: session);
      case 'get_directions':
        return _getDirections(args);
      case 'navigate_to_screen':
        return _navigateToScreen(args, session: session, context: context);
      case 'get_my_profile':
        return _getMyProfile(session);
      case 'get_my_favorites':
        return _getMyFavorites();
      case 'get_my_reports':
        return _getMyReports();
      case 'toggle_favorite':
        return _toggleFavorite(args);
      case 'call_phone':
        return _callPhone(args);
      case 'update_app_setting':
        return _updateAppSetting(args, context: context);
      case 'update_my_profile':
        return _prepareUpdateProfile(call, session);
      case 'submit_review':
        return _prepareSubmitReview(call);
      case 'submit_accessibility_report':
        return _prepareSubmitReport(call);
      case 'suggest_new_place':
        return _prepareSuggestPlace(call, session);
      case 'trigger_emergency_sos':
        return _triggerEmergencySos(call, context: context);
      case 'get_egypt_hotlines':
        return _getEgyptHotlines(args);
      default:
        return ToolDispatchOutcome(
          toolResponse: {
            'status': 'denied',
            'error': 'Unknown or unauthorized tool: ${call.name}',
          },
        );
    }
  }

  // ---------------------------------------------------------------------------
  // 1. Read & Search Tools
  // ---------------------------------------------------------------------------

  Future<ToolDispatchOutcome> _searchNearbyPlaces(
    Map<String, dynamic> args, {
    required LiveSessionBootstrap session,
  }) async {
    final rawCategory = (args['category'] as String? ?? '').trim();
    final rawFeature = (args['accessibility_feature'] as String? ?? '').trim().toLowerCase();
    final rawQuery = (args['query'] as String? ?? '').trim();
    final radiusKm = (args['radius_km'] is num)
        ? (args['radius_km'] as num).toDouble().clamp(1.0, 100.0)
        : 20.0;

    final allPlaces = await _loadPlaces();
    final pos = await _loadPosition();
    final mobility = session.mobilityType.isNotEmpty
        ? session.mobilityType
        : FFAppState().mobilityType;

    final normCategory = _canonicalCategoryToken(rawCategory);
    final normQuery = ArabicNormalizer.normalize(rawQuery);

    final scored = <(AssistantPlaceItem, double)>[];
    for (final p in allPlaces) {
      final f = p.accessibilityFeatures;
      if (rawFeature.isNotEmpty && !_matchesFeature(f, rawFeature)) {
        continue;
      }

      double matchScore = 0;
      if (normCategory.isNotEmpty) {
        final placeCat = ArabicNormalizer.normalize('${p.category} ${p.name}');
        if (!_matchesCategory(placeCat, normCategory)) {
          continue;
        }
        matchScore += 30;
      }

      if (normQuery.isNotEmpty) {
        final hay = ArabicNormalizer.normalize(
          '${p.name} ${p.address} ${p.city} ${p.governorate} ${p.category}',
        );
        final tokens = normQuery.split(RegExp(r'\s+')).where((t) => t.length >= 2);
        final hitCount = tokens.where(hay.contains).length;
        if (hitCount == 0 && normCategory.isEmpty) continue;
        matchScore += hitCount * 20;
      }

      double? distKm;
      if (pos != null && p.hasLocation()) {
        distKm = _haversineKm(
          pos.latitude,
          pos.longitude,
          p.location!.latitude,
          p.location!.longitude,
        );
        if (normQuery.isEmpty && distKm > radiusKm && allPlaces.length > 10) {
          // Keep far matches only if very few nearby exist; penalize distance.
          matchScore -= (distKm - radiusKm) * 0.5;
        } else {
          matchScore += math.max(0, 25 - distKm);
        }
      }

      final compat = AccessibilityScorer.evaluatePlace(
        p,
        mobilityType: mobility.isEmpty ? null : mobility,
      );
      matchScore += compat.scorePercent * 0.4;
      if (p.isGenuinelyVerified) matchScore += 10;

      scored.add((
        AssistantPlaceItem(
          place: p,
          compatibility: compat,
          distanceKm: distKm,
        ),
        matchScore,
      ));
    }

    scored.sort((a, b) => b.$2.compareTo(a.$2));
    final top = scored.take(4).map((e) => e.$1).toList();
    _lastPlaces = top;

    if (top.isEmpty) {
      return ToolDispatchOutcome(
        toolResponse: {
          'status': 'no_results',
          'message':
              'لا توجد أماكن مطابقة في قاعدة بيانات وان واي حالياً بهذا الفلتر. اقترح توسيع البحث أو البحث بدون فلتر.',
          'has_gps': pos != null,
        },
      );
    }

    return ToolDispatchOutcome(
      places: top,
      toolResponse: {
        'status': 'ok',
        'count': top.length,
        'has_gps': pos != null,
        'places': top.map(_serializePlaceForModel).toList(),
      },
    );
  }

  Future<ToolDispatchOutcome> _getPlaceDetails(
    Map<String, dynamic> args, {
    required LiveSessionBootstrap session,
  }) async {
    final placeName = (args['place_name'] as String? ?? '').trim();
    final match = await _resolvePlace(placeName);
    if (match == null) {
      return ToolDispatchOutcome(
        toolResponse: {
          'status': 'not_found',
          'message': 'لم أجد مكاناً بهذا الاسم في قاعدة بيانات وان واي.',
        },
      );
    }

    final mobility = session.mobilityType.isNotEmpty
        ? session.mobilityType
        : FFAppState().mobilityType;
    final pos = await _loadPosition();
    final distKm = (pos != null && match.hasLocation())
        ? _haversineKm(
            pos.latitude,
            pos.longitude,
            match.location!.latitude,
            match.location!.longitude,
          )
        : null;
    final item = AssistantPlaceItem(
      place: match,
      compatibility: AccessibilityScorer.evaluatePlace(
        match,
        mobilityType: mobility.isEmpty ? null : mobility,
      ),
      distanceKm: distKm,
    );
    _lastPlaces = [item];

    return ToolDispatchOutcome(
      places: [item],
      toolResponse: {
        'status': 'ok',
        'place': _serializePlaceForModel(item, detailed: true),
      },
    );
  }

  Future<ToolDispatchOutcome> _getDirections(Map<String, dynamic> args) async {
    final placeName = (args['place_name'] as String? ?? '').trim();
    final place = await _resolvePlace(placeName);
    if (place == null || !place.hasLocation()) {
      return const ToolDispatchOutcome(
        toolResponse: {
          'status': 'not_found',
          'message': 'لم أجد إحداثيات هذا المكان حالياً.',
        },
      );
    }
    final loc = place.location!;
    final uri = Uri.parse(
      'https://www.google.com/maps/dir/?api=1&destination=${loc.latitude},${loc.longitude}&travelmode=walking',
    );
    try {
      AnalyticsService.instance.logNavigationStarted(
        placeId: place.reference.id,
        navigationMode: 'live_voice_maps',
      );
      await launchUrl(uri, mode: LaunchMode.externalApplication);
      return ToolDispatchOutcome(
        toolResponse: {
          'status': 'ok',
          'place_name': place.name,
          'message': 'تم فتح خرائط جوجل بالاتجاهات إلى ${place.name}.',
        },
      );
    } catch (_) {
      return const ToolDispatchOutcome(
        toolResponse: {
          'status': 'error',
          'message': 'تعذر فتح تطبيق الخرائط على هذا الجهاز.',
        },
      );
    }
  }

  Future<ToolDispatchOutcome> _navigateToScreen(
    Map<String, dynamic> args, {
    required LiveSessionBootstrap session,
    BuildContext? context,
  }) async {
    final screen = (args['screen'] as String? ?? '').trim();
    final category = (args['category'] as String? ?? '').trim();

    if (_adminRoutes.contains(screen) && !session.isAdmin) {
      return const ToolDispatchOutcome(
        toolResponse: {
          'status': 'permission_denied',
          'message': 'هذه الشاشة مخصصة لفريق إدارة وان واي فقط.',
        },
      );
    }
    if (_ownerRoutes.contains(screen) && !session.isBusinessOwner) {
      return const ToolDispatchOutcome(
        toolResponse: {
          'status': 'permission_denied',
          'message': 'لوحة صاحب العمل متاحة لأصحاب الأماكن المسجلين فقط.',
        },
      );
    }
    final allowed = _userAllowedRoutes.contains(screen) ||
        (_ownerRoutes.contains(screen) && session.isBusinessOwner) ||
        (_adminRoutes.contains(screen) && session.isAdmin);
    if (!allowed) {
      return ToolDispatchOutcome(
        toolResponse: {
          'status': 'invalid_route',
          'message': 'الشاشة المطلوبة غير متوفرة: $screen',
        },
      );
    }

    final params = <String, String>{
      if (category.isNotEmpty) 'category': category,
    };

    if (_navigateHandler != null) {
      await _navigateHandler(screen, params);
      return ToolDispatchOutcome(
        navigated: true,
        toolResponse: {'status': 'ok', 'screen': screen},
      );
    }

    if (context != null && context.mounted) {
      try {
        context.pushNamed(screen, queryParameters: params);
        return ToolDispatchOutcome(
          navigated: true,
          toolResponse: {'status': 'ok', 'screen': screen},
        );
      } catch (_) {}
    }

    return const ToolDispatchOutcome(
      toolResponse: {
        'status': 'error',
        'message': 'تعذر فتح الشاشة الآن.',
      },
    );
  }

  ToolDispatchOutcome _getMyProfile(LiveSessionBootstrap session) {
    final name = session.displayName.isNotEmpty
        ? session.displayName
        : currentUserDisplayName;
    final mobility = session.mobilityType.isNotEmpty
        ? session.mobilityType
        : FFAppState().mobilityType;
    return ToolDispatchOutcome(
      toolResponse: {
        'status': 'ok',
        'display_name': name,
        'governorate': session.governorate,
        'mobility_type': mobility,
        'role': session.role,
      },
    );
  }

  Future<ToolDispatchOutcome> _getMyFavorites() async {
    final uid = _uid;
    if (uid.isEmpty) {
      return const ToolDispatchOutcome(
        toolResponse: {'status': 'unauthenticated'},
      );
    }
    try {
      final snap = await FavoritesRecord.collection
          .where('userId', isEqualTo: uid)
          .limit(10)
          .get()
          .timeout(const Duration(seconds: 6));
      final items = snap.docs.map((d) {
        final data = d.data();
        return {
          'name': data['placeName'] ?? '',
          'category': data['placeCategory'] ?? '',
        };
      }).toList();
      return ToolDispatchOutcome(
        toolResponse: {
          'status': 'ok',
          'count': items.length,
          'favorites': items,
        },
      );
    } catch (_) {
      return const ToolDispatchOutcome(
        toolResponse: {'status': 'error', 'message': 'تعذر تحميل المفضلة حالياً.'},
      );
    }
  }

  Future<ToolDispatchOutcome> _getMyReports() async {
    final uid = _uid;
    if (uid.isEmpty) {
      return const ToolDispatchOutcome(
        toolResponse: {'status': 'unauthenticated'},
      );
    }
    try {
      final snap = await AccessibilityReportsRecord.collection
          .where('createdBy', isEqualTo: uid)
          .limit(8)
          .get()
          .timeout(const Duration(seconds: 6));
      final items = snap.docs.map((d) {
        final data = d.data();
        return {
          'place': data['place_name'] ?? '',
          'category': data['problemCategory'] ?? '',
          'status': data['status'] ?? 'new',
        };
      }).toList();
      return ToolDispatchOutcome(
        toolResponse: {
          'status': 'ok',
          'count': items.length,
          'reports': items,
        },
      );
    } catch (_) {
      return const ToolDispatchOutcome(
        toolResponse: {'status': 'error', 'message': 'تعذر تحميل بلاغاتك حالياً.'},
      );
    }
  }

  Future<ToolDispatchOutcome> _toggleFavorite(Map<String, dynamic> args) async {
    final uid = _uid;
    if (uid.isEmpty) {
      return const ToolDispatchOutcome(
        toolResponse: {'status': 'unauthenticated'},
      );
    }
    final placeName = (args['place_name'] as String? ?? '').trim();
    final add = args['add'] != false;
    final place = await _resolvePlace(placeName);
    if (place == null) {
      return const ToolDispatchOutcome(
        toolResponse: {
          'status': 'not_found',
          'message': 'لم أجد المكان المقصود لحفظه.',
        },
      );
    }

    try {
      final docRef = FavoritesRecord.collection.doc('${uid}_${place.reference.id}');
      if (add) {
        await docRef.set({
          'userId': uid,
          'placeId': place.reference.id,
          'placeName': place.name,
          'placePhoto': place.photoUrl,
          'placeCategory': place.category,
          'created_at': FieldValue.serverTimestamp(),
        });
      } else {
        await docRef.delete();
      }
      AnalyticsService.instance.logFavoriteToggled(
        placeId: place.reference.id,
        added: add,
      );
      return ToolDispatchOutcome(
        toolResponse: {
          'status': 'ok',
          'added': add,
          'place_name': place.name,
        },
      );
    } catch (_) {
      return const ToolDispatchOutcome(
        toolResponse: {'status': 'error', 'message': 'تعذر تحديث المفضلة الآن.'},
      );
    }
  }

  Future<ToolDispatchOutcome> _callPhone(Map<String, dynamic> args) async {
    final placeName = (args['place_name'] as String? ?? '').trim();
    final place = await _resolvePlace(placeName);
    final number = (place?.phoneNumber ?? '').replaceAll(RegExp(r'\s+'), '');
    if (number.isEmpty) {
      return const ToolDispatchOutcome(
        toolResponse: {
          'status': 'not_found',
          'message': 'لا يوجد رقم هاتف مسجل لهذا المكان.',
        },
      );
    }
    try {
      await launchUrl(Uri(scheme: 'tel', path: number));
      return ToolDispatchOutcome(
        toolResponse: {
          'status': 'ok',
          'place_name': place!.name,
          'phone': number,
        },
      );
    } catch (_) {
      return const ToolDispatchOutcome(
        toolResponse: {'status': 'error', 'message': 'تعذر فتح الاتصال الآن.'},
      );
    }
  }

  Future<ToolDispatchOutcome> _updateAppSetting(
    Map<String, dynamic> args, {
    BuildContext? context,
  }) async {
    final setting = (args['setting'] as String? ?? '').trim();
    final value = (args['value'] ?? '').toString().trim().toLowerCase();
    final appState = FFAppState();

    switch (setting) {
      case 'font_scale_up':
        await appState.setFontScale((appState.fontScale + 0.1).clamp(0.9, 1.35));
        return ToolDispatchOutcome(
          toolResponse: {'status': 'ok', 'font_scale': appState.fontScale},
        );
      case 'font_scale_down':
        await appState.setFontScale((appState.fontScale - 0.1).clamp(0.9, 1.35));
        return ToolDispatchOutcome(
          toolResponse: {'status': 'ok', 'font_scale': appState.fontScale},
        );
      case 'high_contrast':
        await appState.setHighContrast(value != 'false');
        return ToolDispatchOutcome(
          toolResponse: {'status': 'ok', 'high_contrast': appState.highContrast},
        );
      case 'simple_mode':
        await appState.setSimpleMode(value != 'false');
        return ToolDispatchOutcome(
          toolResponse: {'status': 'ok', 'simple_mode': appState.simpleMode},
        );
      case 'dark_mode':
        if (context != null && context.mounted) {
          MyApp.of(context).setThemeMode(
            value == 'false' ? ThemeMode.light : ThemeMode.dark,
          );
        }
        return ToolDispatchOutcome(
          toolResponse: {'status': 'ok', 'dark_mode': value != 'false'},
        );
      case 'language':
        final code = value.startsWith('en') ? 'en' : 'ar';
        await appState.setLocaleCode(code);
        return ToolDispatchOutcome(
          toolResponse: {'status': 'ok', 'language': code},
        );
      default:
        return ToolDispatchOutcome(
          toolResponse: {'status': 'unsupported_setting', 'setting': setting},
        );
    }
  }

  // ---------------------------------------------------------------------------
  // 2. Write / Create Tools — ALWAYS GATED BY EXPLICIT CONFIRMATION
  // ---------------------------------------------------------------------------

  ToolDispatchOutcome _prepareUpdateProfile(
    LiveToolCall call,
    LiveSessionBootstrap session,
  ) {
    final name = (call.args['display_name'] as String? ?? '').trim();
    final gov = (call.args['governorate'] as String? ?? '').trim();
    final mobility = (call.args['mobility_type'] as String? ?? '').trim();

    if (name.isEmpty && gov.isEmpty && mobility.isEmpty) {
      return const ToolDispatchOutcome(
        toolResponse: {
          'status': 'missing_fields',
          'message': 'اسأل المستخدم ما البيانات التي يريد تعديلها (الاسم، المحافظة، أو طريقة التنقل).',
        },
      );
    }

    final details = <String, String>{
      if (name.isNotEmpty) 'الاسم / Name': name,
      if (gov.isNotEmpty) 'المحافظة / Governorate': gov,
      if (mobility.isNotEmpty) 'طريقة التنقل / Mobility': mobility,
    };

    return ToolDispatchOutcome(
      pendingConfirmation: PendingActionConfirmation(
        id: 'confirm_${DateTime.now().microsecondsSinceEpoch}',
        toolCallId: call.id,
        toolName: call.name,
        tier: OneWayToolRegistry.tierFor(call.name),
        titleAr: 'تأكيد تعديل بيانات حسابك',
        titleEn: 'Confirm Profile Update',
        summaryAr: 'راجع التعديلات التالية واضغط تأكيد لحفظها في حسابك.',
        summaryEn: 'Review these changes and tap Confirm to save them.',
        details: details,
        payload: {
          if (name.isNotEmpty) 'display_name': name,
          if (gov.isNotEmpty) 'governorate': gov,
          if (mobility.isNotEmpty) 'mobility_type': mobility,
        },
      ),
      toolResponse: {
        'status': 'awaiting_user_confirmation',
        'message':
            'تم عرض كارت مراجعة التعديلات على الشاشة. اطلب من المستخدم يراجع البيانات ويضغط تأكيد عشان نحفظها.',
      },
    );
  }

  Future<ToolDispatchOutcome> _prepareSubmitReview(LiveToolCall call) async {
    final placeName = (call.args['place_name'] as String? ?? '').trim();
    final rawRating = call.args['rating'];
    final rating = rawRating is num ? rawRating.round().clamp(1, 5) : 0;
    final comment = (call.args['comment'] as String? ?? '').trim();

    final place = await _resolvePlace(placeName);
    if (place == null) {
      return const ToolDispatchOutcome(
        toolResponse: {
          'status': 'not_found',
          'message': 'لم أجد هذا المكان في وان واي. اطلب من المستخدم توضيح اسم المكان.',
        },
      );
    }
    if (rating < 1 || rating > 5) {
      return const ToolDispatchOutcome(
        toolResponse: {
          'status': 'missing_fields',
          'message': 'اسأل المستخدم كم نجمة من 1 إلى 5 يعطي للمكان.',
        },
      );
    }

    return ToolDispatchOutcome(
      pendingConfirmation: PendingActionConfirmation(
        id: 'confirm_${DateTime.now().microsecondsSinceEpoch}',
        toolCallId: call.id,
        toolName: call.name,
        tier: OneWayToolRegistry.tierFor(call.name),
        titleAr: 'تأكيد نشر التقييم',
        titleEn: 'Confirm Review Submission',
        summaryAr: 'راجع تقييمك قبل النشر على صفحة المكان.',
        summaryEn: 'Review your rating before publishing it.',
        details: {
          'المكان / Place': place.name,
          'التقييم / Rating': '$rating / 5 ★',
          'التعليق / Comment': comment.isEmpty ? '—' : comment,
        },
        payload: {
          'place_id': place.reference.id,
          'place_name': place.name,
          'rating': rating,
          'comment': comment,
        },
      ),
      toolResponse: {
        'status': 'awaiting_user_confirmation',
        'message':
            'تم تجهيز التقييم على الشاشة للمكان ${place.name}. اطلب من المستخدم يراجعه ويضغط تأكيد للنشر.',
      },
    );
  }

  Future<ToolDispatchOutcome> _prepareSubmitReport(LiveToolCall call) async {
    final placeName = (call.args['place_name'] as String? ?? '').trim();
    final category = (call.args['problem_category'] as String? ?? '').trim();
    final description = (call.args['description'] as String? ?? '').trim();

    final place = await _resolvePlace(placeName);
    if (place == null) {
      return const ToolDispatchOutcome(
        toolResponse: {
          'status': 'not_found',
          'message': 'لم أجد هذا المكان في وان واي. اسأل المستخدم عن اسم المكان بدقة.',
        },
      );
    }
    if (category.isEmpty || description.isEmpty) {
      return const ToolDispatchOutcome(
        toolResponse: {
          'status': 'missing_fields',
          'message': 'اسأل المستخدم عن نوع العائق ووصف مختصر للمشكلة.',
        },
      );
    }

    return ToolDispatchOutcome(
      pendingConfirmation: PendingActionConfirmation(
        id: 'confirm_${DateTime.now().microsecondsSinceEpoch}',
        toolCallId: call.id,
        toolName: call.name,
        tier: OneWayToolRegistry.tierFor(call.name),
        titleAr: 'تأكيد إرسال بلاغ الإتاحة',
        titleEn: 'Confirm Accessibility Report',
        summaryAr: 'سيتم إرسال هذا البلاغ لفريق توثيق وان واي للمراجعة.',
        summaryEn: 'This report will be sent to the ONEWAY verification team.',
        details: {
          'المكان / Place': place.name,
          'نوع المشكلة / Issue': category,
          'الوصف / Description': description,
        },
        payload: {
          'place_id': place.reference.id,
          'place_name': place.name,
          'business_id': place.businessId,
          'problem_category': category,
          'description': description,
          if (place.hasLocation()) 'lat': place.location!.latitude,
          if (place.hasLocation()) 'lng': place.location!.longitude,
        },
      ),
      toolResponse: {
        'status': 'awaiting_user_confirmation',
        'message':
            'تم تجهيز البلاغ على الشاشة للمكان ${place.name}. اطلب من المستخدم يضغط تأكيد لإرساله.',
      },
    );
  }

  Future<ToolDispatchOutcome> _prepareSuggestPlace(
    LiveToolCall call,
    LiveSessionBootstrap session,
  ) async {
    final name = (call.args['name'] as String? ?? '').trim();
    final category = (call.args['category'] as String? ?? '').trim();
    final gov = (call.args['governorate'] as String? ?? session.governorate).trim();

    if (name.isEmpty || category.isEmpty) {
      return const ToolDispatchOutcome(
        toolResponse: {
          'status': 'missing_fields',
          'message': 'اسأل المستخدم عن اسم المكان وتصنيفه والمحافظة.',
        },
      );
    }

    final features = <String, bool>{
      'ramp': call.args['has_ramp'] == true,
      'suitableElevator': call.args['has_elevator'] == true,
      'accessibleRestroom': call.args['has_accessible_restroom'] == true,
      'wheelchairEntrance': call.args['has_wheelchair_entrance'] == true,
    };
    final pos = await _loadPosition();

    return ToolDispatchOutcome(
      pendingConfirmation: PendingActionConfirmation(
        id: 'confirm_${DateTime.now().microsecondsSinceEpoch}',
        toolCallId: call.id,
        toolName: call.name,
        tier: OneWayToolRegistry.tierFor(call.name),
        titleAr: 'تأكيد اقتراح مكان جديد',
        titleEn: 'Confirm New Place Suggestion',
        summaryAr:
            'سيتم إرسال المكان بحالة «قيد المراجعة» لفريق وان واي للتحقق الميداني.',
        summaryEn:
            'The place will be submitted as pending review by the ONEWAY team.',
        details: {
          'اسم المكان / Name': name,
          'التصنيف / Category': category,
          'المحافظة / Governorate': gov.isEmpty ? 'غير محددة' : gov,
          'التجهيزات / Features': _summarizeFeatureFlags(features),
        },
        payload: {
          'name': name,
          'category': category,
          'governorate': gov,
          'features': features,
          if (pos != null) 'lat': pos.latitude,
          if (pos != null) 'lng': pos.longitude,
        },
      ),
      toolResponse: {
        'status': 'awaiting_user_confirmation',
        'message':
            'تم تجهيز اقتراح المكان «$name» على الشاشة للمراجعة والتأكيد. اطلب من المستخدم يضغط تأكيد.',
      },
    );
  }

  ToolDispatchOutcome _triggerEmergencySos(
    LiveToolCall call, {
    BuildContext? context,
  }) {
    final note = (call.args['note'] as String? ?? '').trim();
    return ToolDispatchOutcome(
      pendingConfirmation: PendingActionConfirmation(
        id: 'confirm_${DateTime.now().microsecondsSinceEpoch}',
        toolCallId: call.id,
        toolName: call.name,
        tier: ActionSecurityTier.sensitive,
        titleAr: 'تأكيد إرسال استغاثة طوارئ SOS',
        titleEn: 'Confirm Emergency SOS Alert',
        summaryAr:
            'سيتم تجهيز رسالة طوارئ بموقعك الحالي وإرسالها لجهة اتصال الطوارئ المسجلة.',
        summaryEn:
            'An emergency alert with your current location will be sent to your emergency contact.',
        details: {
          if (note.isNotEmpty) 'ملاحظة / Note': note,
          'الإجراء / Action': 'SOS + GPS Location',
        },
        payload: {'note': note},
      ),
      toolResponse: {
        'status': 'awaiting_user_confirmation',
        'message':
            'تم فتح كارت تأكيد استغاثة الطوارئ على الشاشة. اطلب من المستخدم يضغط تأكيد فوراً لإرسال موقعه لمرافقه.',
      },
    );
  }

  ToolDispatchOutcome _getEgyptHotlines(Map<String, dynamic> args) {
    if (!FeatureFlags.governmentInfo) {
      return const ToolDispatchOutcome(
        toolResponse: {
          'status': 'disabled',
          'message':
              'ميزة المعلومات الحكومية مغلقة حالياً. وجّه المستخدم بلطف لمراجعة الجهات الرسمية مباشرة.',
        },
      );
    }
    final topic = ArabicNormalizer.normalize((args['topic'] as String? ?? 'ارقام الطوارئ'));
    final match = EgyptKnowledgeBase.matchHotlineQuery(topic, isEnglish: false);
    return ToolDispatchOutcome(
      toolResponse: {
        'status': 'ok',
        'info': match?.replyText ??
            'ONEWAY تطبيق مستقل ولا يمثل أي جهة حكومية. يمكنك مراجعة المصادر الرسمية مباشرة.',
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 3. Committing a User-Confirmed Action
  // ---------------------------------------------------------------------------

  Future<({bool success, String messageAr, String messageEn})>
      commitConfirmation(PendingActionConfirmation confirmation) async {
    final uid = _uid;
    final p = confirmation.payload;

    if (confirmation.toolName != 'trigger_emergency_sos' && uid.isEmpty) {
      return (
        success: false,
        messageAr: 'يرجى تسجيل الدخول أولاً لإتمام هذا الإجراء.',
        messageEn: 'Please sign in first to complete this action.',
      );
    }

    try {
      switch (confirmation.toolName) {
        case 'update_my_profile':
          final update = <String, dynamic>{
            if (p['display_name'] is String) 'display_name': p['display_name'],
            if (p['governorate'] is String) 'governorate': p['governorate'],
            if (p['mobility_type'] is String)
              'mobility_type': p['mobility_type'],
            'updated_time': FieldValue.serverTimestamp(),
          };
          await FirebaseFirestore.instance
              .collection('users')
              .doc(uid)
              .update(update)
              .timeout(const Duration(seconds: 12));
          if (p['mobility_type'] is String) {
            await FFAppState().setMobilityType(p['mobility_type'] as String);
          }
          return (
            success: true,
            messageAr: 'تم تحديث بيانات حسابك بنجاح.',
            messageEn: 'Your profile has been updated.',
          );

        case 'submit_review':
          await ReviewsRecord.collection.add({
            'place_id': p['place_id'],
            'createdBy': uid,
            'user_name': currentUserDisplayName.isNotEmpty
                ? currentUserDisplayName
                : 'مستخدم ONEWAY',
            'rating': p['rating'],
            'comment': p['comment'],
            'status': 'published',
            'created_at': FieldValue.serverTimestamp(),
          }).timeout(const Duration(seconds: 12));
          AnalyticsService.instance.logReviewSubmitted(
            placeId: p['place_id'] as String,
            rating: (p['rating'] as int).toDouble(),
          );
          return (
            success: true,
            messageAr: 'تم نشر تقييمك بنجاح. شكراً لمساهمتك!',
            messageEn: 'Your review was published. Thank you!',
          );

        case 'submit_accessibility_report':
          final reportRef = FirebaseFirestore.instance
              .collection('accessibilityReports')
              .doc();
          final businessId = (p['business_id'] as String? ?? '').trim();
          await reportRef.set({
            'place_id': p['place_id'],
            'place_name': p['place_name'],
            if (businessId.isNotEmpty) 'business_id': businessId,
            'createdBy': uid,
            'user_name': currentUserDisplayName.isNotEmpty
                ? currentUserDisplayName
                : 'مستخدم ONEWAY',
            'problemCategory': p['problem_category'],
            'description': p['description'],
            'photo_urls': const <String>[],
            if (p['lat'] is double && p['lng'] is double)
              'location': GeoPoint(p['lat'] as double, p['lng'] as double),
            'status': 'new',
            'created_at': FieldValue.serverTimestamp(),
          }).timeout(const Duration(seconds: 12));
          AnalyticsService.instance.logAccessibilityReportSubmitted(
            placeId: p['place_id'] as String,
            reportedFeatures: [p['problem_category'] as String],
            hasPhotos: false,
          );
          return (
            success: true,
            messageAr: 'تم إرسال بلاغك بنجاح لفريق التوثيق.',
            messageEn: 'Your accessibility report was submitted.',
          );

        case 'suggest_new_place':
          final lat = (p['lat'] as double?) ?? 30.0444;
          final lng = (p['lng'] as double?) ?? 31.2357;
          await FirebaseFirestore.instance.collection('placeSubmissions').add({
            'place_name': p['name'],
            'category': p['category'],
            'governorate': p['governorate'] ?? '',
            'address': '',
            'description': 'اقتراح عبر المساعد الصوتي المباشر',
            'location': GeoPoint(lat, lng),
            'geo': PlacesRepository.buildGeoField(lat, lng),
            'accessibility_features': p['features'] ?? const <String, bool>{},
            'submittedBy': uid,
            if (currentUserDisplayName.isNotEmpty)
              'submitter_name': currentUserDisplayName,
            'source': 'live_voice_assistant',
            'status': 'pending',
            'created_at': FieldValue.serverTimestamp(),
          }).timeout(const Duration(seconds: 12));
          AnalyticsService.instance.logPlaceSuggested(
            category: p['category'] as String,
            hasAccessibilityInfo: true,
          );
          return (
            success: true,
            messageAr: 'تم إرسال اقتراح المكان للمراجعة بنجاح!',
            messageEn: 'Your place suggestion was submitted for review!',
          );

        case 'trigger_emergency_sos':
          final res = await EmergencyService.triggerSOS(
            customNote: (p['note'] as String?)?.isNotEmpty == true
                ? p['note'] as String
                : null,
          );
          return (
            success: res.success,
            messageAr: res.message,
            messageEn: res.message,
          );

        default:
          return (
            success: false,
            messageAr: 'إجراء غير مدعوم.',
            messageEn: 'Unsupported action.',
          );
      }
    } catch (_) {
      return (
        success: false,
        messageAr: 'حصل مشكلة في الاتصال أثناء الحفظ. جرّب تاني.',
        messageEn: 'Connection error while saving. Please try again.',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Internal helpers
  // ---------------------------------------------------------------------------

  Future<PlacesRecord?> _resolvePlace(String rawName) async {
    final norm = ArabicNormalizer.normalize(rawName);
    if (_lastPlaces.isNotEmpty) {
      if (norm.contains('الاول') || norm == '1' || norm.contains('first')) {
        return _lastPlaces.first.place;
      }
      if ((norm.contains('التاني') || norm.contains('الثاني') || norm == '2' || norm.contains('second')) &&
          _lastPlaces.length >= 2) {
        return _lastPlaces[1].place;
      }
      if ((norm.contains('التالت') || norm.contains('الثالث') || norm == '3' || norm.contains('third')) &&
          _lastPlaces.length >= 3) {
        return _lastPlaces[2].place;
      }
      for (final item in _lastPlaces) {
        final pn = ArabicNormalizer.normalize(item.place.name);
        if (pn == norm || pn.contains(norm) || norm.contains(pn)) {
          return item.place;
        }
      }
    }

    final all = await _loadPlaces();
    PlacesRecord? best;
    int bestScore = 0;
    final words = norm.split(RegExp(r'\s+')).where((w) => w.length >= 2).toList();
    for (final p in all) {
      final pn = ArabicNormalizer.normalize(p.name);
      if (pn.isEmpty) continue;
      if (pn == norm || pn.contains(norm) || norm.contains(pn)) {
        return p;
      }
      final hits = words.where(pn.contains).length;
      if (hits > bestScore) {
        bestScore = hits;
        best = p;
      }
    }
    return bestScore > 0 ? best : null;
  }

  Map<String, dynamic> _serializePlaceForModel(
    AssistantPlaceItem item, {
    bool detailed = false,
  }) {
    final p = item.place;
    final f = p.accessibilityFeatures;
    return {
      'name': p.name,
      'category': p.category,
      'governorate': p.governorate,
      if (p.address.isNotEmpty) 'address': p.address,
      if (item.distanceKm != null)
        'distance_km': double.parse(item.distanceKm!.toStringAsFixed(1)),
      'compatibility_percent': item.compatibility.scorePercent,
      'field_verified_by_oneway': p.isGenuinelyVerified,
      'features': {
        'ramp': f.ramp,
        'elevator': f.suitableElevator,
        'accessible_restroom': f.accessibleRestroom,
        'wheelchair_entrance': f.wheelchairEntrance,
        'accessible_parking': f.accessibleParking,
      },
      if (detailed && p.phoneNumber.isNotEmpty) 'phone': p.phoneNumber,
      if (detailed && p.openingHours.isNotEmpty) 'hours': p.openingHours,
      if (detailed && p.rating > 0) 'rating': p.rating,
    };
  }

  static String _canonicalCategoryToken(String raw) {
    final n = ArabicNormalizer.normalize(raw);
    if (n.isEmpty) return '';
    if (n.contains('مستشف') || n.contains('hospital') || n.contains('طبي') || n.contains('عياد')) {
      return 'medical';
    }
    if (n.contains('صيدل') || n.contains('pharmacy')) return 'pharmacy';
    if (n.contains('علاج طبيعي') || n.contains('تاهيل') || n.contains('physio')) {
      return 'physio';
    }
    if (n.contains('مطعم') || n.contains('كافيه') || n.contains('مقهي') || n.contains('restaurant') || n.contains('cafe')) {
      return 'food';
    }
    if (n.contains('مول') || n.contains('تسوق') || n.contains('mall')) return 'mall';
    if (n.contains('بنك') || n.contains('مصرف') || n.contains('bank')) return 'bank';
    if (n.contains('فندق') || n.contains('hotel')) return 'hotel';
    if (n.contains('مترو') || n.contains('محط') || n.contains('مواصلات') || n.contains('transit')) {
      return 'transit';
    }
    if (n.contains('حديق') || n.contains('نادي') || n.contains('park')) return 'park';
    return n;
  }

  static bool _matchesCategory(String hay, String token) {
    switch (token) {
      case 'medical':
        return hay.contains('مستشف') || hay.contains('طبي') || hay.contains('عياد') || hay.contains('مركز طبي');
      case 'pharmacy':
        return hay.contains('صيدل');
      case 'physio':
        return hay.contains('علاج طبيعي') || hay.contains('تاهيل');
      case 'food':
        return hay.contains('مطعم') || hay.contains('مطاعم') || hay.contains('كافيه') || hay.contains('مقهي');
      case 'mall':
        return hay.contains('مول') || hay.contains('تسوق') || hay.contains('تجاري');
      case 'bank':
        return hay.contains('بنك') || hay.contains('مصرف') || hay.contains('بنوك');
      case 'hotel':
        return hay.contains('فندق') || hay.contains('فنادق');
      case 'transit':
        return hay.contains('مترو') || hay.contains('محط') || hay.contains('مواصلات') || hay.contains('قطار');
      case 'park':
        return hay.contains('حديق') || hay.contains('متنزه') || hay.contains('نادي');
      default:
        return hay.contains(token);
    }
  }

  static bool _matchesFeature(dynamic f, String feature) {
    if (feature.contains('ramp') || feature.contains('منحدر') || feature.contains('رامب')) {
      return f.ramp == true;
    }
    if (feature.contains('elevator') || feature.contains('مصعد') || feature.contains('اسانسير')) {
      return f.suitableElevator == true;
    }
    if (feature.contains('restroom') || feature.contains('toilet') || feature.contains('حمام')) {
      return f.accessibleRestroom == true;
    }
    if (feature.contains('entrance') || feature.contains('مدخل')) {
      return f.wheelchairEntrance == true;
    }
    if (feature.contains('parking') || feature.contains('موقف') || feature.contains('باركنج')) {
      return f.accessibleParking == true;
    }
    return true;
  }

  static String _summarizeFeatureFlags(Map<String, bool> f) {
    final labels = <String>[
      if (f['ramp'] == true) 'منحدر',
      if (f['suitableElevator'] == true) 'مصعد',
      if (f['accessibleRestroom'] == true) 'حمام مجهز',
      if (f['wheelchairEntrance'] == true) 'مدخل واسع',
    ];
    return labels.isEmpty ? 'لم يتم تحديد تجهيزات' : labels.join('، ');
  }

  static double _haversineKm(double lat1, double lng1, double lat2, double lng2) {
    const earthKm = 6371.0;
    final dLat = (lat2 - lat1) * math.pi / 180.0;
    final dLng = (lng2 - lng1) * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180.0) *
            math.cos(lat2 * math.pi / 180.0) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return earthKm * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }
}
