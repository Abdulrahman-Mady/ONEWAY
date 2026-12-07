import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderScope;
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth/firebase_auth/auth_util.dart';
import 'auth/firebase_auth/firebase_user_provider.dart';
import 'backend/firebase/firebase_config.dart';
import 'backend/schema/users_record.dart';
import 'core/analytics/analytics_service.dart';
import 'core/constants/app_constants.dart';
import 'core/network/connectivity_service.dart';
import 'core/notifications/push_notification_service.dart';
import 'core/theme/oneway_theme.dart';
import 'features/admin/admin_dashboard_page.dart' show AdminDashboardPage;
import 'flutter_flow/flutter_flow_theme.dart';
import 'flutter_flow/flutter_flow_util.dart';
import 'notifications_page/notifications_page_widget.dart';
import 'widgets/offline_status_banner.dart';
import 'features/voice/global_voice_button.dart';
import 'pages/voice_assistant_interface/voice_assistant_interface_widget.dart'
    show VoiceAssistantInterfaceWidget;
import 'pages/splash_onboarding/splash_onboarding_widget.dart'
    show SplashOnboardingWidget;

/// Runs one startup step without ever letting it block or crash launch.
///
/// Every step before [runApp] is wrapped: an exception or a hang in any single
/// SDK (Firebase, App Check, prefs, connectivity...) must never leave the user
/// stuck on the splash screen, which is exactly what happened in the first
/// Google Play builds.
Future<T?> _startupStep<T>(
  String name,
  Future<T> Function() action, {
  Duration timeout = const Duration(seconds: 6),
}) async {
  try {
    return await action().timeout(timeout);
  } catch (error, stack) {
    debugPrint('Startup step "$name" skipped: $error');
    _startupErrors.add(_StartupError(name, error, stack));
    return null;
  }
}

class _StartupError {
  const _StartupError(this.step, this.error, this.stack);
  final String step;
  final Object error;
  final StackTrace stack;
}

final List<_StartupError> _startupErrors = <_StartupError>[];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  GoRouter.optionURLReflectsImperativeAPIs = true;
  usePathUrlStrategy();

  // Global error handlers are installed first so nothing thrown during startup
  // is lost. They forward to Crashlytics once AnalyticsService is ready.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    AnalyticsService.instance.recordError(
      details.exception,
      details.stack,
      reason: 'Flutter Framework Error',
    );
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Uncaught Platform Error: $error');
    AnalyticsService.instance.recordFatalError(
      error,
      stack,
      reason: 'Uncaught Platform Error',
    );
    return true;
  };

  await _bootstrap();
}

/// Everything that may need to be retried from [_StartupFailureApp].
Future<void> _bootstrap() async {
  // Firebase is required by almost every screen. If it cannot start, show a
  // friendly retry screen instead of an endless splash.
  final firebaseReady = await _startupStep(
        'Firebase.initializeApp',
        () async {
          await initFirebase();
          return true;
        },
        timeout: const Duration(seconds: 15),
      ) ??
      false;
  if (!firebaseReady) {
    runApp(const _StartupFailureApp());
    return;
  }

  // Activate Firebase App Check to protect Firestore, Storage, and Functions.
  if (!kIsWeb) {
    await _startupStep(
      'FirebaseAppCheck.activate',
      () => FirebaseAppCheck.instance.activate(
        providerAndroid: kDebugMode
            ? const AndroidDebugProvider()
            : const AndroidPlayIntegrityProvider(),
        providerApple: kDebugMode
            ? const AppleDebugProvider()
            : const AppleAppAttestWithDeviceCheckFallbackProvider(),
      ),
    );
  }

  // Enable Firestore offline persistence with a bounded 50 MB local cache
  // so repeated screen visits & map browses read from disk instead of quota.
  try {
    FirebaseFirestore.instance.settings = const Settings(
      persistenceEnabled: true,
      cacheSizeBytes: 50 * 1024 * 1024,
    );
  } catch (e) {
    debugPrint('Firestore persistence settings skipped: $e');
  }

  // Register background FCM handler for killed / background push delivery.
  if (!kIsWeb) {
    try {
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    } catch (e) {
      debugPrint('FCM background handler registration skipped: $e');
    }
  }

  // Local preferences (theme + persisted app state) are read in parallel.
  final appState = FFAppState();
  await Future.wait<void>([
    _startupStep('FlutterFlowTheme.initialize', FlutterFlowTheme.initialize),
    _startupStep('FFAppState.initializePersistedState',
        appState.initializePersistedState),
  ]);

  // Analytics/Crashlytics and connectivity are independent: start together.
  await Future.wait<void>([
    _startupStep('AnalyticsService.initialize',
        AnalyticsService.instance.initialize),
    _startupStep(
      'ConnectivityService.initialize',
      ConnectivityService.instance.initialize,
      timeout: const Duration(seconds: 3),
    ),
  ]);
  unawaited(_syncBaselineAnalytics(appState));
  _reportStartupErrors();

  // Restore persisted Firebase Auth session BEFORE building GoRouter so closing
  // and reopening the app (even days later) keeps the user signed in reliably.
  await _startupStep(
    'FirebaseAuth restore',
    () async {
      User? persistedUser = FirebaseAuth.instance.currentUser;
      persistedUser ??= await FirebaseAuth.instance
          .authStateChanges()
          .first
          .timeout(
            const Duration(seconds: 4),
            onTimeout: () => FirebaseAuth.instance.currentUser,
          );
      if (persistedUser != null && persistedUser.isAnonymous) {
        await FirebaseAuth.instance.signOut();
        persistedUser = null;
      }
      currentUser = OneWayEgyptFirebaseUser(persistedUser);
      AppStateNotifier.instance.update(currentUser!);
    },
  );

  // Wrap with ProviderScope (Riverpod DI) + ChangeNotifierProvider (legacy FFAppState)
  runApp(
    ProviderScope(
      child: ChangeNotifierProvider(
        create: (context) => appState,
        child: const MyApp(),
      ),
    ),
  );
}

Future<void> _syncBaselineAnalytics(FFAppState appState) async {
  try {
    final analytics = AnalyticsService.instance;
    await analytics.setPreferredLanguage(appState.localeCode);
    await analytics.setHighContrastEnabled(appState.highContrast);
    await analytics.setFontScale(appState.fontScale);
  } catch (e) {
    debugPrint('Baseline analytics sync skipped: $e');
  }
}

/// Sends non-fatal startup failures to Crashlytics (once it is ready) so
/// problems that only happen on testers' devices stay visible.
void _reportStartupErrors() {
  for (final failure in _startupErrors) {
    AnalyticsService.instance.recordError(
      failure.error,
      failure.stack,
      reason: 'Startup step failed: ${failure.step}',
    );
  }
  _startupErrors.clear();
}

/// Minimal app shown only when Firebase itself cannot start (for example a
/// broken release configuration). It explains the problem and lets the user
/// retry instead of freezing on the launch screen.
class _StartupFailureApp extends StatelessWidget {
  const _StartupFailureApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: AppConstants.appNameAr,
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: const Color(0xFF0B2239),
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.wifi_off_rounded,
                        size: 64, color: Colors.white70),
                    const SizedBox(height: 20),
                    const Text(
                      'تعذّر تشغيل التطبيق الآن',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'تأكد من اتصالك بالإنترنت ثم حاول مرة أخرى.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70, fontSize: 16),
                    ),
                    const SizedBox(height: 28),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF1A9E96),
                        minimumSize: const Size(200, 52),
                      ),
                      onPressed: () {
                        _startupErrors.clear();
                        _bootstrap();
                      },
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text(
                        'إعادة المحاولة',
                        style: TextStyle(fontSize: 17),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => MyAppState();

  static MyAppState of(BuildContext context) =>
      context.findAncestorStateOfType<MyAppState>()!;
}

class MyAppState extends State<MyApp> {
  ThemeMode _themeMode = FlutterFlowTheme.themeMode;

  late AppStateNotifier _appStateNotifier;
  late GoRouter _router;
  String getRoute([RouteMatchBase? routeMatch]) {
    final RouteMatchBase lastMatch =
        routeMatch ?? _router.routerDelegate.currentConfiguration.last;
    final RouteMatchList matchList = lastMatch is ImperativeRouteMatch
        ? lastMatch.matches
        : _router.routerDelegate.currentConfiguration;
    return matchList.uri.path;
  }

  List<String> getRouteStack() =>
      _router.routerDelegate.currentConfiguration.matches
          .map((e) => getRoute(e))
          .toList();

  late Stream<BaseAuthUser> userStream;
  StreamSubscription<BaseAuthUser>? _userStreamSub;
  StreamSubscription<UsersRecord?>? _authUserSub;
  StreamSubscription<dynamic>? _jwtSub;

  @override
  void initState() {
    super.initState();

    _appStateNotifier = AppStateNotifier.instance;
    _router = createRouter(_appStateNotifier);

    // Initialize OS-level push & local notifications; tapping opens Notifications
    PushNotificationService.instance.initialize(
      initialEnabled: FFAppState().notificationsEnabled,
      onOpenNotifications: () {
        if (_appStateNotifier.loggedIn) {
          _router.pushNamed(NotificationsPageWidget.routeName);
        }
      },
      onOpenAdminAlerts: () {
        if (_appStateNotifier.loggedIn) {
          _router.pushNamed(AdminDashboardPage.routeName);
        }
      },
    );

    userStream = oneWayEgyptFirebaseUserStream();
    _userStreamSub = userStream.listen((user) {
      _appStateNotifier.update(user);
      if (user.loggedIn && (user.uid ?? '').isNotEmpty) {
        AnalyticsService.instance.setUserId(user.uid!);
        PushNotificationService.instance.attachUser(
          user.uid!,
          enabled: FFAppState().notificationsEnabled,
        );
      } else {
        AnalyticsService.instance.clearUserId();
        PushNotificationService.instance.detachUser();
      }
    });

    _authUserSub = authenticatedUserStream.listen(_syncUserAnalyticsAndProfile);

    _jwtSub = jwtTokenStream.listen((_) {});
    Future.delayed(
      const Duration(milliseconds: 1000),
      () => _appStateNotifier.stopShowingSplashImage(),
    );
  }

  /// Syncs signed-in user properties to Analytics and flushes any mobility
  /// profile selected during pre-login onboarding into Firestore.
  Future<void> _syncUserAnalyticsAndProfile(UsersRecord? userDoc) async {
    if (userDoc == null) return;
    final analytics = AnalyticsService.instance;
    final data = userDoc.snapshotData;
    final role = userDoc.role;
    final mobility = (data['mobility_type'] as String?) ?? '';
    final emailVerified = data['email_verified'] == true;
    final phoneVerified = data['phone_verified'] == true;
    final verificationStatus = (emailVerified && phoneVerified)
        ? 'verified'
        : (emailVerified || phoneVerified)
            ? 'pending'
            : 'unverified';

    await analytics.setUserRole(role);
    await PushNotificationService.instance.setStaffAlerts(
      const ['admin', 'superAdmin', 'moderator'].contains(role),
    );
    await analytics.setVerificationStatus(verificationStatus);

    if (mobility.isNotEmpty) {
      await analytics.setMobilityType(mobility);
      await FFAppState().setMobilityType(mobility);
    }

    final existingNeeds = (data['access_needs'] as List?)
            ?.map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList() ??
        const <String>[];
    if (existingNeeds.isNotEmpty) {
      await FFAppState().setAccessNeeds(existingNeeds);
    }

    // Apply pending mobility & access needs captured during onboarding before sign-in
    try {
      final prefs = await SharedPreferences.getInstance();
      final pendingMobility =
          prefs.getString(AppConstants.kPendingMobilityTypeKey);
      final pendingNeeds =
          prefs.getStringList(AppConstants.kPendingAccessNeedsKey);
      final updates = <String, dynamic>{};
      if (mobility.isEmpty &&
          pendingMobility != null &&
          pendingMobility.isNotEmpty) {
        updates['mobility_type'] = pendingMobility;
        await FFAppState().setMobilityType(pendingMobility);
        await analytics.setMobilityType(pendingMobility);
      }
      if (existingNeeds.isEmpty &&
          pendingNeeds != null &&
          pendingNeeds.isNotEmpty) {
        updates['access_needs'] = pendingNeeds.take(10).toList();
        await FFAppState().setAccessNeeds(pendingNeeds.take(10).toList());
      }
      if (updates.isNotEmpty) {
        updates['updated_time'] = FieldValue.serverTimestamp();
        try {
          await userDoc.reference.update(updates);
        } catch (_) {
          // Fallback if older deployed rules do not allow access_needs yet
          if (updates.containsKey('mobility_type')) {
            await userDoc.reference.update({
              'mobility_type': updates['mobility_type'],
              'updated_time': FieldValue.serverTimestamp(),
            });
          }
        }
        await prefs.remove(AppConstants.kPendingMobilityTypeKey);
        await prefs.remove(AppConstants.kPendingAccessNeedsKey);
      }
    } catch (e) {
      debugPrint('Pending mobility sync skipped: $e');
    }
  }

  @override
  void dispose() {
    _userStreamSub?.cancel();
    _authUserSub?.cancel();
    _jwtSub?.cancel();
    super.dispose();
  }

  void setThemeMode(ThemeMode mode) => safeSetState(() {
        _themeMode = mode;
        FlutterFlowTheme.saveThemeMode(mode);
      });

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<FFAppState>();
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      title: AppConstants.appNameAr,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [
        Locale('ar', ''),
        Locale('en', ''),
      ],
      locale: Locale(appState.localeCode, ''),
      theme: buildOnewayTheme(
        LightModeTheme(),
        Brightness.light,
        highContrast: appState.highContrast,
        disableAnimations: disableAnimations,
      ),
      darkTheme: buildOnewayTheme(
        DarkModeTheme(),
        Brightness.dark,
        highContrast: appState.highContrast,
        disableAnimations: disableAnimations,
      ),
      themeMode: _themeMode,
      routerConfig: _router,
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final combinedScale = (mq.textScaler.scale(1.0) * appState.fontScale)
            .clamp(AppConstants.minFontScale, AppConstants.maxFontScale);
        return FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Directionality(
            textDirection:
                appState.isEnglish ? TextDirection.ltr : TextDirection.rtl,
            child: MediaQuery(
              data: mq.copyWith(
                textScaler: TextScaler.linear(combinedScale),
                highContrast: mq.highContrast || appState.highContrast,
              ),
              // Official temporary bridge (material_ui): lets dependencies
              // that still use package:flutter/material.dart (flutter_map,
              // fl_chart, dropdown_button2, ...) resolve the app Theme and
              // MaterialLocalizations. Remove once they migrate.
              // ignore: deprecated_member_use
              child: MaterialUiCompatibilityBridge(
                child: GlobalVoiceButton(
                  routeListenable: _router.routerDelegate,
                  currentPath: () {
                    try {
                      return getRoute();
                    } catch (_) {
                      return '';
                    }
                  },
                  hiddenPaths: {
                    '/',
                    '',
                    SplashOnboardingWidget.routePath,
                    VoiceAssistantInterfaceWidget.routePath,
                  },
                  onOpenAssistant: () => _router
                      .pushNamed(VoiceAssistantInterfaceWidget.routeName),
                  child: OfflineStatusOverlay(
                    isEnglish: appState.isEnglish,
                    child: child!,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
