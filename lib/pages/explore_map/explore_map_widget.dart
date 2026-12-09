import 'dart:math' as math;

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:url_launcher/url_launcher.dart';

import '/auth/firebase_auth/auth_util.dart';
import '/backend/schema/places_record.dart';
import '/components/button/button_widget.dart';
import '/core/analytics/analytics_service.dart';
import '/core/maps/oneway_map_tile_layer.dart';
import '/core/theme/oneway_theme.dart';
import '/features/accessibility/accessibility_score.dart';
import '/features/discovery/discovery_pages.dart' show PlaceDetailPage;
import '/features/discovery/place_categories.dart';
import '/features/discovery/place_share_service.dart';
import '/features/discovery/places_repository.dart';
import '/features/emergency/emergency_service.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/index.dart';
import '/l10n/app_strings.dart';
import 'explore_map_model.dart';
export 'explore_map_model.dart';

class ExploreMapWidget extends StatefulWidget {
  const ExploreMapWidget({
    super.key,
    this.initialCategory,
    this.placesOverride,
  });

  final String? initialCategory;

  /// Optional in-memory places used in widget tests/previews instead of the
  /// live Firestore query.
  final List<PlacesRecord>? placesOverride;

  static String routeName = 'ExploreMap';
  static String routePath = '/map';

  @override
  State<ExploreMapWidget> createState() => _ExploreMapWidgetState();
}

class _ExploreMapWidgetState extends State<ExploreMapWidget> {
  late ExploreMapModel _model;

  final scaffoldKey = GlobalKey<ScaffoldState>();
  final MapController _mapController = MapController();

  String? _selectedCategory;
  PlacesRecord? _selectedPlace;
  bool _rampOnly = false;
  bool _verifiedOnly = false;

  List<PlacesRecord> _allPlaces = const [];
  bool _loadingPlaces = true;
  Object? _loadError;
  ll.LatLng _lastQueriedCenter = _cairo;
  ll.LatLng? _currentCameraCenter;
  ll.LatLng? _userLocation;
  bool _showSearchAreaBtn = false;
  bool _locating = false;

  static const ll.LatLng _cairo = ll.LatLng(30.0444, 31.2357);
  static const double _searchRadiusKm = 30.0;
  static const int _maxCards = 20;

  /// Categories offered as one-tap chips above the map.
  static const List<String> _quickCategoryIds = [
    'medical',
    'shopping',
    'culture',
    'transit',
  ];

  @override
  void initState() {
    super.initState();
    _model = createModel(context, () => ExploreMapModel());
    final initial = widget.initialCategory?.trim();
    if (initial != null && initial.isNotEmpty) {
      _selectedCategory = initial;
    }

    final override = widget.placesOverride;
    if (override != null) {
      _allPlaces = override;
      _loadingPlaces = false;
    } else {
      _loadPlacesForArea(_cairo.latitude, _cairo.longitude);
    }
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  String? get _mobilityType =>
      currentUserDocument?.snapshotData['mobility_type'] as String?;

  bool get _hasActiveFilters =>
      _selectedCategory != null || _rampOnly || _verifiedOnly;

  Future<void> _loadPlacesForArea(
    double lat,
    double lng, {
    bool forceRefresh = false,
  }) async {
    if (widget.placesOverride != null) {
      setState(() {
        _lastQueriedCenter = ll.LatLng(lat, lng);
        _showSearchAreaBtn = false;
      });
      return;
    }
    if (mounted) {
      setState(() {
        _loadingPlaces = true;
        _loadError = null;
        _showSearchAreaBtn = false;
      });
    }
    try {
      final places = await PlacesRepository.instance.getNearbyVerifiedPlaces(
        latitude: lat,
        longitude: lng,
        radiusKm: _searchRadiusKm,
        forceRefresh: forceRefresh,
      );
      if (!mounted) return;
      setState(() {
        _allPlaces = places;
        _lastQueriedCenter = ll.LatLng(lat, lng);
        _loadingPlaces = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = e;
        _loadingPlaces = false;
      });
    }
  }

  Future<void> _goToMyLocation() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final pos = await EmergencyService.determineCurrentPosition();
      if (!mounted) return;
      if (pos != null) {
        final here = ll.LatLng(pos.latitude, pos.longitude);
        setState(() => _userLocation = here);
        _mapController.move(here, 14.5);
        await _loadPlacesForArea(pos.latitude, pos.longitude);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              S.t(
                context,
                'تعذر تحديد موقعك بدقة. يرجى التأكد من تشغيل الـ GPS ومنح الإذن.',
                'Could not find your location. Make sure GPS is on and permission is granted.',
              ),
            ),
          ),
        );
      }
    } catch (e) {
      debugPrint('Location center error: $e');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _openNavigation(LatLng location, String placeName) async {
    AnalyticsService.instance.logNavigationStarted(
      placeId: _selectedPlace?.reference.id ?? placeName,
      navigationMode: 'maps',
    );
    final url =
        'https://www.google.com/maps/dir/?api=1&destination=${location.latitude},${location.longitude}&travelmode=walking';
    final uri = Uri.parse(url);
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        await launchURL(url);
      }
    } catch (_) {}
  }

  void _openPlaceList() {
    context.pushNamed(
      SearchFiltersWidget.routeName,
      queryParameters: {
        'category': ?_selectedCategory,
      },
    );
  }

  List<PlacesRecord> _filterPlaces(List<PlacesRecord> places) {
    final query = _selectedCategory;
    final spec = PlaceCategoryCatalog.resolve(query);
    return places.where((place) {
      if (!place.hasLocation()) return false;
      if (query != null) {
        final matches = spec != null
            ? spec.matchesPlace(place)
            : place.category.contains(query);
        if (!matches) return false;
      }
      final features = place.accessibilityFeatures;
      if (_rampOnly && !(features.hasRamp() && features.ramp)) {
        return false;
      }
      if (_verifiedOnly && !place.isGenuinelyVerified) {
        return false;
      }
      return true;
    }).toList();
  }

  void _setCategory(String? query, String analyticsValue) {
    setState(() {
      _selectedCategory = query;
      _selectedPlace = null;
    });
    AnalyticsService.instance.logMapFilterApplied(
      filterType: 'category',
      filterValue: analyticsValue,
    );
  }

  void _selectPlace(_PlacePin pin, {bool moveCamera = false}) {
    final place = pin.place;
    AnalyticsService.instance.logPlaceViewed(
      placeId: place.reference.id,
      category: place.category,
      scorePercent: pin.compat.scorePercent,
      accessibilityLevel: pin.compat.level.name,
      isPersonalized: pin.compat.isPersonalized,
    );
    setState(() => _selectedPlace = place);
    if (moveCamera) {
      // Keep the pin visible above the details sheet.
      _mapController.move(
        pin.point,
        math.max(_mapController.camera.zoom, 15),
        offset: const Offset(0, -170),
      );
    }
  }

  void _closeDetails() {
    if (_selectedPlace != null) setState(() => _selectedPlace = null);
  }

  void _zoomIntoCluster(ll.LatLng center) {
    _mapController.move(
      center,
      math.min(_mapController.camera.zoom + 2, 18),
    );
  }

  double? _distanceMeters(PlacesRecord place) {
    final me = _userLocation;
    final loc = place.location;
    if (me == null || loc == null) return null;
    return PlacesRepository.haversineKm(
          me.latitude,
          me.longitude,
          loc.latitude,
          loc.longitude,
        ) *
        1000;
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mobilityType = _mobilityType;
    final pins = [
      for (final place in _filterPlaces(_allPlaces))
        _PlacePin(
          place: place,
          compat: AccessibilityScorer.evaluatePlace(
            place,
            mobilityType: mobilityType,
          ),
          spec: PlaceCategoryCatalog.forPlace(place),
        ),
    ];
    _PlacePin? selectedPin;
    for (final pin in pins) {
      if (pin.place.reference.id == _selectedPlace?.reference.id) {
        selectedPin = pin;
        break;
      }
    }
    final topInset = MediaQuery.paddingOf(context).top;

    return Scaffold(
      key: scaffoldKey,
      resizeToAvoidBottomInset: false,
      backgroundColor: theme.background,
      body: Stack(
        children: [
          Positioned.fill(
            child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: _cairo,
                initialZoom: 12.5,
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.all,
                ),
                onTap: (_, _) => _closeDetails(),
                onPositionChanged: (camera, hasGesture) {
                  if (!hasGesture) return;
                  _currentCameraCenter = camera.center;
                  final movedKm = PlacesRepository.haversineKm(
                    _lastQueriedCenter.latitude,
                    _lastQueriedCenter.longitude,
                    camera.center.latitude,
                    camera.center.longitude,
                  );
                  if (movedKm > 4.0 && !_showSearchAreaBtn && mounted) {
                    setState(() => _showSearchAreaBtn = true);
                  }
                },
              ),
              children: [
                const OnewayMapTileLayer(),
                if (_userLocation != null)
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: _userLocation!,
                        width: 76,
                        height: 76,
                        child: const _UserLocationDot(),
                      ),
                    ],
                  ),
                _PlaceMarkersLayer(
                  pins: pins,
                  selectedId: selectedPin?.place.reference.id,
                  onPinTap: (pin) => _selectPlace(pin, moveCamera: true),
                  onClusterTap: _zoomIntoCluster,
                ),
              ],
            ),
          ),

          // Search bar + filter chips
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: _buildTopBar(theme, isDark, pins.length),
            ),
          ),

          // "Search this area" when the user pans far from the last query
          if (_showSearchAreaBtn && !_loadingPlaces)
            Positioned(
              top: topInset + 126,
              left: 0,
              right: 0,
              child: Center(
                child: _SearchAreaPill(
                  isDark: isDark,
                  onPressed: () {
                    final target = _currentCameraCenter ?? _lastQueriedCenter;
                    _loadPlacesForArea(target.latitude, target.longitude);
                  },
                ),
              ),
            ),

          // Refreshing indicator (first load is shown inside the sheet)
          if (_loadingPlaces && _allPlaces.isNotEmpty)
            Positioned(
              top: topInset + 126,
              left: 0,
              right: 0,
              child: Center(child: _LoadingPill(isDark: isDark)),
            ),

          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildBottomArea(theme, isDark, pins, selectedPin),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Top bar
  // ---------------------------------------------------------------------------

  Widget _buildTopBar(FlutterFlowTheme theme, bool isDark, int count) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: theme.surface.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(18),
              boxShadow: _floatShadow(isDark),
            ),
            child: Row(
              children: [
                _RoundIconButton(
                  icon: S.isEn(context)
                      ? Icons.arrow_back_rounded
                      : Icons.arrow_forward_rounded,
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: () => context.safePop(),
                ),
                const SizedBox(width: 2),
                Expanded(
                  child: Semantics(
                    button: true,
                    label: S.t(
                      context,
                      'ابحث عن مكان متاح',
                      'Search accessible places',
                    ),
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: _openPlaceList,
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        height: 48,
                        child: Row(
                          children: [
                            Icon(
                              Icons.search_rounded,
                              color: theme.secondaryText,
                              size: 22,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                S.t(
                                  context,
                                  'ابحث عن مكان متاح…',
                                  'Search accessible places…',
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.bodyMedium.copyWith(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: theme.secondaryText,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                _RoundIconButton(
                  icon: Icons.auto_awesome_rounded,
                  tooltip: S.t(context, 'المساعد الذكي', 'AI assistant'),
                  background: theme.navy,
                  iconColor: theme.gold,
                  onPressed: () => context.pushNamed(
                    VoiceAssistantInterfaceWidget.routeName,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 48,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            clipBehavior: Clip.none,
            child: Row(children: _buildChips(theme, count)),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildChips(FlutterFlowTheme theme, int count) {
    final active = PlaceCategoryCatalog.resolve(_selectedCategory);
    final chips = <Widget>[
      _MapChip(
        icon: Icons.apps_rounded,
        label: S.t(context, 'الكل', 'All'),
        selected: _selectedCategory == null,
        count: _selectedCategory == null ? count : null,
        onTap: () => _setCategory(null, 'all'),
      ),
    ];

    // A category opened from another page that has no quick chip.
    final selected = _selectedCategory;
    if (selected != null &&
        (active == null || !_quickCategoryIds.contains(active.id))) {
      chips.add(_MapChip(
        icon: active?.icon ?? Icons.label_rounded,
        label: active?.label(context) ?? selected,
        selected: true,
        count: count,
        onTap: () => _setCategory(null, 'all'),
      ));
    }

    for (final id in _quickCategoryIds) {
      final spec = PlaceCategoryCatalog.presets.firstWhere((s) => s.id == id);
      final isOn = active?.id == id;
      chips.add(_MapChip(
        icon: spec.icon,
        label: spec.label(context),
        selected: isOn,
        count: isOn ? count : null,
        onTap: () => isOn
            ? _setCategory(null, 'all')
            : _setCategory(spec.mapQuery, spec.id),
      ));
    }

    chips.add(Center(
      child: Container(
        width: 1,
        height: 22,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        color: theme.outlineVariant,
      ),
    ));
    chips.add(_MapChip(
      toggle: true,
      icon: Icons.accessible_forward_rounded,
      label: S.t(context, 'منحدر مجهز', 'Ramp'),
      selected: _rampOnly,
      onTap: () {
        setState(() => _rampOnly = !_rampOnly);
        AnalyticsService.instance.logMapFilterApplied(
          filterType: 'ramp',
          filterValue: _rampOnly.toString(),
        );
      },
    ));
    chips.add(_MapChip(
      toggle: true,
      icon: Icons.verified_outlined,
      label: S.t(context, 'تم التحقق فقط', 'Verified only'),
      selected: _verifiedOnly,
      onTap: () {
        setState(() => _verifiedOnly = !_verifiedOnly);
        AnalyticsService.instance.logMapFilterApplied(
          filterType: 'verified',
          filterValue: _verifiedOnly.toString(),
        );
      },
    ));

    return [
      for (var i = 0; i < chips.length; i++) ...[
        if (i > 0) const SizedBox(width: 8),
        chips[i],
      ],
    ];
  }

  // ---------------------------------------------------------------------------
  // Bottom area: floating controls + sheet
  // ---------------------------------------------------------------------------

  Widget _buildBottomArea(
    FlutterFlowTheme theme,
    bool isDark,
    List<_PlacePin> pins,
    _PlacePin? selectedPin,
  ) {
    final showingDetails = selectedPin != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _SosButton(
                compact: showingDetails,
                onPressed: () =>
                    context.pushNamed(EmergencySOSWidget.routeName),
              ),
              const Expanded(
                child: OnewayMapAttribution(
                  alignment: Alignment.bottomCenter,
                  padding: EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
              _MapControls(
                isDark: isDark,
                showExtras: !showingDetails,
                locating: _locating,
                onMyLocation: _goToMyLocation,
                onRecenter: () => _mapController.move(_cairo, 14.0),
                onReport: () => context.pushNamed(
                  SubmitAccessibilityReportWidget.routeName,
                ),
              ),
            ],
          ),
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 280),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.bottomCenter,
            children: [...previous, ?current],
          ),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.12),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: showingDetails
              ? _buildDetailSheet(theme, isDark, selectedPin)
              : _buildPeekSheet(theme, isDark, pins),
        ),
      ],
    );
  }

  Widget _sheetShell(
    FlutterFlowTheme theme,
    bool isDark, {
    required Key key,
    required Widget child,
  }) {
    return Container(
      key: key,
      decoration: BoxDecoration(
        color: theme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.5 : 0.14),
            blurRadius: 30,
            offset: const Offset(0, -8),
          ),
        ],
      ),
      padding: EdgeInsets.only(
        top: 8,
        bottom: 16 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 5,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: theme.outlineVariant,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }

  Widget _buildPeekSheet(
    FlutterFlowTheme theme,
    bool isDark,
    List<_PlacePin> pins,
  ) {
    final n = pins.length;
    final firstLoad = _loadingPlaces && _allPlaces.isEmpty;
    final String title;
    if (firstLoad) {
      title = S.t(context, 'جاري تحميل الأماكن…', 'Loading places…');
    } else if (_userLocation != null) {
      title = S.t(context, '$n مكان متاح بالقرب منك', '$n accessible places near you');
    } else {
      title = S.t(context, '$n مكان متاح على الخريطة', '$n accessible places on the map');
    }
    final subtitle = [
      S.t(context, 'في نطاق ${_searchRadiusKm.round()} كم',
          'Within ${_searchRadiusKm.round()} km'),
      if (_hasActiveFilters) S.t(context, 'الفلاتر مفعّلة', 'Filters on'),
    ].join(' · ');

    final Widget body;
    if (firstLoad) {
      body = SizedBox(
        height: 72,
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: theme.primary,
            ),
          ),
        ),
      );
    } else if (_loadError != null && _allPlaces.isEmpty) {
      body = _SheetMessage(
        icon: Icons.wifi_off_rounded,
        text: S.t(
          context,
          'تعذر تحميل الأماكن. تحقق من الاتصال ثم أعد المحاولة.',
          'Could not load places. Check your connection and try again.',
        ),
        actionLabel: S.t(context, 'إعادة المحاولة', 'Retry'),
        onAction: () => _loadPlacesForArea(
          _lastQueriedCenter.latitude,
          _lastQueriedCenter.longitude,
          forceRefresh: true,
        ),
      );
    } else if (pins.isEmpty) {
      body = _SheetMessage(
        icon: Icons.search_off_rounded,
        text: _hasActiveFilters
            ? S.t(context, 'لا توجد أماكن تطابق الفلاتر المختارة هنا.',
                'No places match these filters here.')
            : S.t(context, 'لا توجد أماكن مسجلة في هذه المنطقة بعد.',
                'No places registered in this area yet.'),
        actionLabel: _hasActiveFilters
            ? S.t(context, 'مسح الفلاتر', 'Clear filters')
            : null,
        onAction: _hasActiveFilters
            ? () => setState(() {
                  _selectedCategory = null;
                  _rampOnly = false;
                  _verifiedOnly = false;
                })
            : null,
      );
    } else {
      final origin = _userLocation ?? _lastQueriedCenter;
      double distTo(_PlacePin p) => PlacesRepository.haversineKm(
            origin.latitude,
            origin.longitude,
            p.point.latitude,
            p.point.longitude,
          );
      final nearest = [...pins]..sort((a, b) => distTo(a).compareTo(distTo(b)));
      final visible = nearest.take(_maxCards).toList();
      // At most [_maxCards] cards, so building them eagerly is cheap and
      // lets the row grow with the user's font size.
      body = SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < visible.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Builder(builder: (context) {
                  final pin = visible[i];
                  final meters = _distanceMeters(pin.place);
                  return _PlaceCard(
                    pin: pin,
                    isDark: isDark,
                    distanceText: meters == null
                        ? null
                        : _formatDistance(context, meters),
                    onTap: () => _selectPlace(pin, moveCamera: true),
                  );
                }),
              ],
            ],
          ),
        ),
      );
    }

    return _sheetShell(
      theme,
      isDark,
      key: const ValueKey('peek-sheet'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        liveRegion: true,
                        child: Text(
                          title,
                          style: theme.titleMedium.copyWith(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: theme.primaryText,
                          ),
                        ),
                      ),
                      Text(
                        subtitle,
                        style: theme.bodySmall.copyWith(
                          fontSize: 12,
                          color: theme.secondaryText,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: _openPlaceList,
                  style: TextButton.styleFrom(
                    foregroundColor: isDark ? theme.primaryLight : theme.primary,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(48, 40),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        S.t(context, 'القائمة', 'List'),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Icon(
                        S.isEn(context)
                            ? Icons.chevron_right_rounded
                            : Icons.chevron_left_rounded,
                        size: 18,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
            child: Wrap(
              spacing: 14,
              runSpacing: 4,
              children: [
                _LegendDot(
                  color: OnewayPalette.accessFull,
                  label: S.t(context, 'مهيأ بالكامل', 'Full'),
                ),
                _LegendDot(
                  color: OnewayPalette.accessPartial,
                  label: S.t(context, 'جزئي', 'Partial'),
                ),
                _LegendDot(
                  color: OnewayPalette.accessLimited,
                  label: S.t(context, 'محدود', 'Limited'),
                ),
              ],
            ),
          ),
          body,
        ],
      ),
    );
  }

  Widget _buildDetailSheet(
    FlutterFlowTheme theme,
    bool isDark,
    _PlacePin pin,
  ) {
    final place = pin.place;
    final compat = pin.compat;
    final spec = pin.spec;
    final features = place.accessibilityFeatures;
    final meters = _distanceMeters(place);
    final accent = spec?.accentColor ?? theme.primary;
    final meta = [
      if (place.category.trim().isNotEmpty) place.category.trim(),
      if (place.city.trim().isNotEmpty) place.city.trim(),
    ].join(' · ');

    final tags = <Widget>[
      if (place.isGenuinelyVerified)
        _InfoTag(
          icon: Icons.verified_rounded,
          label: S.t(context, 'تم التحقق ميدانيًا', 'Field-verified'),
          highlighted: true,
        ),
      if (meters != null)
        _InfoTag(
          icon: Icons.directions_walk_rounded,
          label: S.t(
            context,
            '${_formatDistance(context, meters)} · ${_walkMinutes(meters)} دقيقة مشي',
            '${_formatDistance(context, meters)} · ${_walkMinutes(meters)} min walk',
          ),
        ),
    ];

    final featureTiles = [
      _FeatureTile(
        icon: Icons.accessible_forward_rounded,
        label: S.t(context, 'منحدر', 'Ramp'),
        state: _FeatureState.of(features.hasRamp(), features.ramp),
      ),
      _FeatureTile(
        icon: Icons.elevator_rounded,
        label: S.t(context, 'مصعد مجهز', 'Elevator'),
        state: _FeatureState.of(
          features.hasSuitableElevator(),
          features.suitableElevator,
        ),
      ),
      _FeatureTile(
        icon: Icons.wc_rounded,
        label: S.t(context, 'حمام مجهز', 'Restroom'),
        state: _FeatureState.of(
          features.hasAccessibleRestroom(),
          features.accessibleRestroom,
        ),
      ),
      _FeatureTile(
        icon: Icons.door_front_door_rounded,
        label: S.t(context, 'مدخل كراسي', 'Wheelchair entrance'),
        state: _FeatureState.of(
          features.hasWheelchairEntrance(),
          features.wheelchairEntrance,
        ),
      ),
    ];

    return _sheetShell(
      theme,
      isDark,
      key: ValueKey('detail-${place.reference.id}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: isDark ? 0.22 : 0.12),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    spec?.icon ?? Icons.place_rounded,
                    color: accent,
                    size: 26,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          place.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.titleMedium.copyWith(
                            fontSize: 18,
                            height: 1.35,
                            fontWeight: FontWeight.w800,
                            color: theme.primaryText,
                          ),
                        ),
                      ),
                      if (meta.isNotEmpty)
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.bodySmall.copyWith(
                            fontSize: 12.5,
                            color: theme.secondaryText,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _RoundIconButton(
                  icon: Icons.close_rounded,
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  background: theme.surfaceVariant,
                  onPressed: _closeDetails,
                ),
              ],
            ),
            if (tags.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(spacing: 6, runSpacing: 6, children: tags),
            ],
            const SizedBox(height: 14),
            _LevelPanel(compat: compat, isDark: isDark),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: featureTiles[0]),
                const SizedBox(width: 8),
                Expanded(child: featureTiles[1]),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: featureTiles[2]),
                const SizedBox(width: 8),
                Expanded(child: featureTiles[3]),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  flex: 5,
                  child: ButtonWidget(
                    content: S.t(context, 'الاتجاهات', 'Directions'),
                    variant: 'primary',
                    size: 'medium',
                    fullWidth: true,
                    icon: const Icon(Icons.directions_rounded, size: 18),
                    iconPresent: true,
                    onPressed: () {
                      if (place.hasLocation()) {
                        _openNavigation(place.location!, place.name);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 4,
                  child: ButtonWidget(
                    content: S.t(context, 'تفاصيل الإتاحة', 'Details'),
                    variant: 'outline',
                    size: 'medium',
                    fullWidth: true,
                    icon: const Icon(Icons.info_outline_rounded, size: 18),
                    iconPresent: true,
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => PlaceDetailPage(place: place),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF0E7A46),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 46),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () => PlaceShareService.shareFromContext(
                  context,
                  place,
                  source: 'map_sheet',
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const FaIcon(FontAwesomeIcons.whatsapp, size: 18),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        S.t(
                          context,
                          'ابعت تفاصيل الإتاحة لصاحبك/مرافقك',
                          'Send accessibility details to a friend/companion',
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        SubmitAccessibilityReportWidget(place: place),
                  ),
                ),
                style: TextButton.styleFrom(
                  foregroundColor:
                      isDark ? const Color(0xFFFBBF24) : OnewayPalette.accessPartial,
                  minimumSize: const Size(48, 44),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.report_outlined, size: 18),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        S.t(context, 'فيه عائق هنا؟ بلّغ عنه',
                            'Barrier here? Report it'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Helpers
// =============================================================================

List<BoxShadow> _floatShadow(bool isDark) => [
      BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
        blurRadius: 18,
        spreadRadius: -6,
        offset: const Offset(0, 6),
      ),
      BoxShadow(
        color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.06),
        blurRadius: 3,
        offset: const Offset(0, 1),
      ),
    ];

String _formatDistance(BuildContext context, double meters) {
  if (meters < 1000) {
    final rounded = math.max(10, (meters / 10).round() * 10);
    return S.t(context, '$rounded م', '$rounded m');
  }
  final km = (meters / 1000).toStringAsFixed(1);
  return S.t(context, '$km كم', '$km km');
}

int _walkMinutes(double meters) => math.max(1, (meters / 80).round());

/// Level colour readable as text on the current surface.
Color _levelTextColor(AccessibilityLevel level, bool isDark) {
  switch (level) {
    case AccessibilityLevel.full:
      return isDark ? const Color(0xFF4ADE80) : OnewayPalette.accessFull;
    case AccessibilityLevel.partial:
      return isDark ? const Color(0xFFFBBF24) : OnewayPalette.accessPartial;
    case AccessibilityLevel.limited:
      return isDark ? const Color(0xFFF87171) : OnewayPalette.accessLimited;
  }
}

Color _levelSoftColor(CompatibilityResult compat, bool isDark) =>
    isDark ? compat.color.withValues(alpha: 0.2) : compat.softBackground;

class _PlacePin {
  const _PlacePin({
    required this.place,
    required this.compat,
    required this.spec,
  });

  final PlacesRecord place;
  final CompatibilityResult compat;
  final PlaceCategorySpec? spec;

  ll.LatLng get point =>
      ll.LatLng(place.location!.latitude, place.location!.longitude);

  IconData get icon => spec?.icon ?? Icons.place_rounded;
}

// =============================================================================
// Map markers
// =============================================================================

/// Place pins with simple grid clustering so dense areas stay readable.
class _PlaceMarkersLayer extends StatelessWidget {
  const _PlaceMarkersLayer({
    required this.pins,
    required this.selectedId,
    required this.onPinTap,
    required this.onClusterTap,
  });

  final List<_PlacePin> pins;
  final String? selectedId;
  final ValueChanged<_PlacePin> onPinTap;
  final ValueChanged<ll.LatLng> onClusterTap;

  static const double _cellPx = 64;
  static const double _noClusterZoom = 16;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final zoom = camera.zoom.floorToDouble();
    final dimmed = selectedId != null;

    _PlacePin? selectedPin;
    final singles = <_PlacePin>[];
    final groups = <String, List<_PlacePin>>{};
    for (final pin in pins) {
      if (pin.place.reference.id == selectedId) {
        selectedPin = pin;
        continue;
      }
      if (zoom >= _noClusterZoom) {
        singles.add(pin);
        continue;
      }
      final p = camera.projectAtZoom(pin.point, zoom);
      final key = '${(p.dx / _cellPx).floor()}:${(p.dy / _cellPx).floor()}';
      groups.putIfAbsent(key, () => []).add(pin);
    }

    final markers = <Marker>[];
    for (final group in groups.values) {
      if (group.length == 1) {
        singles.add(group.first);
        continue;
      }
      var lat = 0.0;
      var lng = 0.0;
      for (final pin in group) {
        lat += pin.point.latitude;
        lng += pin.point.longitude;
      }
      final center = ll.LatLng(lat / group.length, lng / group.length);
      markers.add(Marker(
        point: center,
        width: 56,
        height: 56,
        child: _ClusterMarker(
          count: group.length,
          dimmed: dimmed,
          onTap: () => onClusterTap(center),
        ),
      ));
    }
    for (final pin in singles) {
      markers.add(_pinMarker(context, pin, selected: false, dimmed: dimmed));
    }
    if (selectedPin != null) {
      markers.add(_pinMarker(context, selectedPin, selected: true));
    }
    return MarkerLayer(markers: markers);
  }

  Marker _pinMarker(
    BuildContext context,
    _PlacePin pin, {
    required bool selected,
    bool dimmed = false,
  }) {
    return Marker(
      key: ValueKey('pin-${pin.place.reference.id}'),
      point: pin.point,
      width: selected ? 64 : 44,
      height: selected ? 72 : 56,
      alignment: Alignment.topCenter,
      child: Semantics(
        button: true,
        selected: selected,
        label: '${pin.place.name}، ${pin.compat.levelLabel(context)}',
        excludeSemantics: true,
        child: GestureDetector(
          onTap: () => onPinTap(pin),
          child: _PinShape(
            color: pin.compat.color,
            icon: pin.icon,
            selected: selected,
            dimmed: dimmed,
          ),
        ),
      ),
    );
  }
}

/// Teardrop pin showing the place's category icon, coloured by access level.
class _PinShape extends StatelessWidget {
  const _PinShape({
    required this.color,
    required this.icon,
    required this.selected,
    required this.dimmed,
  });

  final Color color;
  final IconData icon;
  final bool selected;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final size = selected ? 48.0 : 38.0;
    final radius = Radius.circular(size / 2);
    return Opacity(
      opacity: dimmed ? 0.5 : 1,
      child: Center(
        child: Transform.rotate(
          angle: -math.pi / 4,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.only(
                topLeft: radius,
                topRight: radius,
                bottomRight: radius,
              ),
              border: Border.all(color: Colors.white, width: 2.5),
              boxShadow: [
                if (selected)
                  BoxShadow(
                    color: color.withValues(alpha: 0.28),
                    spreadRadius: 6,
                  ),
                const BoxShadow(
                  color: Colors.black26,
                  blurRadius: 6,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Transform.rotate(
              angle: math.pi / 4,
              child: Icon(
                icon,
                color: Colors.white,
                size: selected ? 24 : 20,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ClusterMarker extends StatelessWidget {
  const _ClusterMarker({
    required this.count,
    required this.dimmed,
    required this.onTap,
  });

  final int count;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Semantics(
      button: true,
      label: S.t(
        context,
        '$count أماكن، اضغط للتكبير',
        '$count places, tap to zoom in',
      ),
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: Opacity(
          opacity: dimmed ? 0.5 : 1,
          child: Center(
            child: Container(
              width: 42,
              height: 42,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: theme.navy,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: [
                  BoxShadow(
                    color: theme.navy.withValues(alpha: 0.18),
                    spreadRadius: 6,
                  ),
                  const BoxShadow(
                    color: Colors.black26,
                    blurRadius: 8,
                    offset: Offset(0, 3),
                  ),
                ],
              ),
              child: Text(
                '$count',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UserLocationDot extends StatelessWidget {
  const _UserLocationDot();

  static const _blue = Color(0xFF2563EB);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: S.t(context, 'موقعك الحالي', 'Your location'),
      child: Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _blue.withValues(alpha: 0.14),
        ),
        alignment: Alignment.center,
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: _blue,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: [
              BoxShadow(
                color: _blue.withValues(alpha: 0.5),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// Floating controls
// =============================================================================

class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.background,
    this.iconColor,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final String tooltip;
  final Color? background;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: background ?? Colors.transparent,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(13),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(
              icon,
              color: iconColor ?? theme.primaryText,
              size: 22,
            ),
          ),
        ),
      ),
    );
  }
}

class _MapChip extends StatelessWidget {
  const _MapChip({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
    this.toggle = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  /// On/off filter (e.g. ramp) rather than a category.
  final bool toggle;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    Color bg = theme.surface;
    Color fg = theme.primaryText;
    Color iconColor = theme.secondaryText;
    BoxBorder? border;
    if (selected && !toggle) {
      bg = theme.navy;
      fg = Colors.white;
      iconColor = theme.gold;
    } else if (selected && toggle) {
      fg = isDark ? theme.primaryLight : theme.primary;
      bg = isDark
          ? theme.primary.withValues(alpha: 0.24)
          : const Color(0xFFE6F4F3);
      iconColor = fg;
      border = Border.all(color: fg, width: 1.5);
    }

    return Semantics(
      button: true,
      selected: selected,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          boxShadow: _floatShadow(isDark),
        ),
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: border,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    toggle && selected ? Icons.check_rounded : icon,
                    size: 18,
                    color: iconColor,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: theme.labelMedium.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                  if (count != null) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(
                        color: theme.gold.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        '$count',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.7,
                          fontWeight: FontWeight.w800,
                          color: selected && !toggle
                              ? theme.gold
                              : theme.primaryText,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MapControls extends StatelessWidget {
  const _MapControls({
    required this.isDark,
    required this.showExtras,
    required this.locating,
    required this.onMyLocation,
    required this.onRecenter,
    required this.onReport,
  });

  final bool isDark;
  final bool showExtras;
  final bool locating;
  final VoidCallback onMyLocation;
  final VoidCallback onRecenter;
  final VoidCallback onReport;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          decoration: BoxDecoration(
            color: theme.surface,
            borderRadius: BorderRadius.circular(16),
            boxShadow: _floatShadow(isDark),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: Colors.transparent,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ControlButton(
                  tooltip: S.t(context, 'موقعي الحالي', 'My location'),
                  onPressed: onMyLocation,
                  child: locating
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: Color(0xFF2563EB),
                          ),
                        )
                      : const Icon(
                          Icons.my_location_rounded,
                          color: Color(0xFF2563EB),
                        ),
                ),
                if (showExtras) ...[
                  Container(width: 48, height: 1, color: theme.outlineVariant),
                  _ControlButton(
                    tooltip: S.t(context, 'العودة للقاهرة', 'Back to Cairo'),
                    onPressed: onRecenter,
                    child: Icon(
                      Icons.center_focus_strong_outlined,
                      color: theme.primaryText,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (showExtras) ...[
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: theme.surface,
              borderRadius: BorderRadius.circular(16),
              boxShadow: _floatShadow(isDark),
            ),
            clipBehavior: Clip.antiAlias,
            child: Material(
              color: Colors.transparent,
              child: _ControlButton(
                tooltip: S.t(context, 'إبلاغ عن عائق', 'Report a barrier'),
                onPressed: onReport,
                child: Icon(
                  Icons.report_rounded,
                  color: isDark
                      ? const Color(0xFFFBBF24)
                      : const Color(0xFFD97706),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.tooltip,
    required this.onPressed,
    required this.child,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox(width: 48, height: 48, child: Center(child: child)),
      ),
    );
  }
}

class _SosButton extends StatelessWidget {
  const _SosButton({required this.compact, required this.onPressed});

  final bool compact;
  final VoidCallback onPressed;

  static const _red = Color(0xFFDC2626);

  @override
  Widget build(BuildContext context) {
    final size = compact ? 48.0 : 56.0;
    return Tooltip(
      message: S.t(context, 'طوارئ', 'Emergency'),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(color: _red.withValues(alpha: 0.2), spreadRadius: 5),
            BoxShadow(
              color: _red.withValues(alpha: 0.5),
              blurRadius: 16,
              spreadRadius: -4,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Material(
          color: _red,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: Center(
              child: Text(
                'SOS',
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: compact ? 12 : 14,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchAreaPill extends StatelessWidget {
  const _SearchAreaPill({required this.isDark, required this.onPressed});

  final bool isDark;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final bg = isDark ? theme.gold : theme.navy;
    final fg = isDark ? theme.navy : Colors.white;
    return Material(
      color: bg,
      elevation: 6,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.travel_explore_rounded,
                color: isDark ? theme.navy : theme.gold,
                size: 18,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  S.t(context, 'بحث في هذه المنطقة', 'Search this area'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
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

class _LoadingPill extends StatelessWidget {
  const _LoadingPill({required this.isDark});

  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: theme.surface.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(20),
        boxShadow: _floatShadow(isDark),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: theme.primary,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              S.t(context, 'جاري تحميل الأماكن القريبة...',
                  'Loading nearby places...'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.bodySmall.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.primaryText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Sheet content
// =============================================================================

class _PlaceCard extends StatelessWidget {
  const _PlaceCard({
    required this.pin,
    required this.isDark,
    required this.onTap,
    this.distanceText,
  });

  final _PlacePin pin;
  final bool isDark;
  final VoidCallback onTap;
  final String? distanceText;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final compat = pin.compat;
    final levelColor = _levelTextColor(compat.level, isDark);
    final level = compat.levelLabel(context);
    final f = pin.place.accessibilityFeatures;

    return Semantics(
      button: true,
      label: [
        pin.place.name,
        level,
        ?distanceText,
      ].join('، '),
      excludeSemantics: true,
      child: Material(
        color: theme.surface,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            width: 252,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: theme.outlineVariant),
            ),
            child: Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: _levelSoftColor(compat, isDark),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(pin.icon, color: levelColor, size: 26),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pin.place.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.titleSmall.copyWith(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: theme.primaryText,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: levelColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              level,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: levelColor,
                              ),
                            ),
                          ),
                          if (distanceText != null) ...[
                            Text(
                              ' · ',
                              style: TextStyle(color: theme.secondaryText),
                            ),
                            Icon(
                              Icons.directions_walk_rounded,
                              size: 14,
                              color: theme.secondaryText,
                            ),
                            Text(
                              distanceText!,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: theme.secondaryText,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          _FeatureIcon(
                            icon: Icons.accessible_forward_rounded,
                            on: f.hasRamp() && f.ramp,
                          ),
                          _FeatureIcon(
                            icon: Icons.elevator_rounded,
                            on: f.hasSuitableElevator() && f.suitableElevator,
                          ),
                          _FeatureIcon(
                            icon: Icons.wc_rounded,
                            on: f.hasAccessibleRestroom() &&
                                f.accessibleRestroom,
                          ),
                          _FeatureIcon(
                            icon: Icons.door_front_door_rounded,
                            on: f.hasWheelchairEntrance() &&
                                f.wheelchairEntrance,
                          ),
                        ],
                      ),
                    ],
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

class _FeatureIcon extends StatelessWidget {
  const _FeatureIcon({required this.icon, required this.on});

  final IconData icon;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final active = isDark ? theme.primaryLight : theme.primary;
    return Container(
      width: 26,
      height: 26,
      margin: const EdgeInsetsDirectional.only(end: 5),
      decoration: BoxDecoration(
        color: on
            ? active.withValues(alpha: isDark ? 0.22 : 0.12)
            : theme.surfaceVariant,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        icon,
        size: 16,
        color: on ? active : theme.secondaryText.withValues(alpha: 0.45),
      ),
    );
  }
}

class _LevelPanel extends StatelessWidget {
  const _LevelPanel({required this.compat, required this.isDark});

  final CompatibilityResult compat;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final color = _levelTextColor(compat.level, isDark);
    final subtitle = compat.isPersonalized
        ? S.t(
            context,
            'حسب احتياجاتك المسجلة في ملفك الشخصي',
            'Based on the needs in your profile',
          )
        : S.t(
            context,
            'حسب مميزات الإتاحة المسجلة لهذا المكان',
            'Based on the accessibility features recorded here',
          );
    return Semantics(
      container: true,
      label: '${compat.levelLabel(context)}، $subtitle',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: _levelSoftColor(compat, isDark),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: isDark ? theme.surface : Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(
                compat.level == AccessibilityLevel.limited
                    ? Icons.info_outline_rounded
                    : Icons.accessible_rounded,
                color: color,
                size: 28,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    compat.levelLabel(context),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: color,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.bodySmall.copyWith(
                      fontSize: 12,
                      height: 1.5,
                      color: theme.primaryText.withValues(alpha: 0.75),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _FeatureState {
  available,
  unavailable,
  unknown;

  static _FeatureState of(bool recorded, bool value) {
    if (!recorded) return _FeatureState.unknown;
    return value ? _FeatureState.available : _FeatureState.unavailable;
  }
}

class _FeatureTile extends StatelessWidget {
  const _FeatureTile({
    required this.icon,
    required this.label,
    required this.state,
  });

  final IconData icon;
  final String label;
  final _FeatureState state;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final known = state != _FeatureState.unknown;
    final IconData statusIcon;
    final Color statusColor;
    final String statusLabel;
    switch (state) {
      case _FeatureState.available:
        statusIcon = Icons.check_circle_rounded;
        statusColor = _levelTextColor(AccessibilityLevel.full, isDark);
        statusLabel = S.t(context, 'متوفر', 'Available');
      case _FeatureState.unavailable:
        statusIcon = Icons.cancel_rounded;
        statusColor = theme.secondaryText;
        statusLabel = S.t(context, 'غير متوفر', 'Not available');
      case _FeatureState.unknown:
        statusIcon = Icons.help_outline_rounded;
        statusColor = theme.tertiaryText;
        statusLabel = S.t(context, 'غير معروف', 'Unknown');
    }
    return Semantics(
      label: '$label: $statusLabel',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: theme.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color: state == _FeatureState.available
                  ? (isDark ? theme.primaryLight : theme.primary)
                  : theme.tertiaryText,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: known ? theme.primaryText : theme.secondaryText,
                ),
              ),
            ),
            Icon(statusIcon, size: 18, color: statusColor),
          ],
        ),
      ),
    );
  }
}

class _InfoTag extends StatelessWidget {
  const _InfoTag({
    required this.icon,
    required this.label,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = highlighted
        ? (isDark ? theme.primaryLight : theme.primary)
        : theme.secondaryText;
    final bg = highlighted
        ? fg.withValues(alpha: isDark ? 0.2 : 0.1)
        : theme.surfaceVariant;
    return Container(
      constraints: const BoxConstraints(minHeight: 30),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SheetMessage extends StatelessWidget {
  const _SheetMessage({
    required this.icon,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        children: [
          Icon(icon, color: theme.secondaryText, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: theme.bodySmall.copyWith(
                fontSize: 13,
                height: 1.5,
                color: theme.secondaryText,
              ),
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(width: 8),
            FilledButton(
              onPressed: onAction,
              style: FilledButton.styleFrom(
                backgroundColor: theme.primary,
                minimumSize: const Size(48, 44),
              ),
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: theme.secondaryText,
            ),
          ),
        ),
      ],
    );
  }
}
