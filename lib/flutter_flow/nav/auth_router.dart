import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';
// Import AuthService from index to avoid BusinessApplicationStatus conflict
import '/index.dart' show AuthService, BusinessApplicationStatus;
// Import other services directly
import '/auth/business_registration_service.dart' show BusinessRegistrationService;
import '/auth/firebase_auth/auth_util.dart';
import '/auth/firebase_auth/firebase_user_provider.dart';
import '/auth/user_profile_service.dart';
import '/auth/verification_service.dart';
import '/backend/backend.dart';
import '/core/network/connectivity_service.dart';
import '/flutter_flow/nav/nav.dart';
import '/flutter_flow/flutter_flow_util.dart';
// Import specific pages
import '/pages/authentication/authentication_widget.dart';
import '/pages/home_dashboard/home_dashboard_widget.dart';
import '/pages/business_registration/business_registration_widget.dart';
import '/pages/business_registration/business_application_status_widget.dart';
import '/pages/authentication/registration_step1_widget.dart';
import '/pages/authentication/complete_profile_widget.dart';
import '/pages/authentication/verify_account_widget.dart';
import '/pages/authentication/account_suspended_widget.dart';
import '/pages/authentication/forgot_password_widget.dart';
import '/features/admin/admin_dashboard_page.dart';
import '/pages/business_admin_dashboard/business_admin_dashboard_widget.dart';

/// Centralized authentication routing logic for OneWay app.
/// Determines the correct destination based on user role, verification status, and profile completion.
class AuthRouter {
  AuthRouter._();
  static final AuthRouter instance = AuthRouter._();

  final AuthService _authService = AuthService.instance;
  final UserProfileService _profileService = UserProfileService.instance;
  final VerificationService _verificationService = VerificationService.instance;
  final BusinessRegistrationService _businessService = BusinessRegistrationService.instance;

  /// Determine the appropriate route for the current user
  Future<AuthRoute> determineRoute() async {
    User? fbUser;
    try {
      fbUser = FirebaseAuth.instance.currentUser;
      if (fbUser != null && fbUser.isAnonymous) {
        await FirebaseAuth.instance.signOut();
        return AuthRoute(route: '/login', reason: 'Anonymous entry disabled');
      }
    } catch (_) {}

    if (fbUser != null && !fbUser.isAnonymous && !_authService.isLoggedIn) {
      final wrapped = OneWayEgyptFirebaseUser(fbUser);
      currentUser = wrapped;
      AppStateNotifier.instance.update(wrapped);
    }

    if (!_authService.isLoggedIn && fbUser == null) {
      return AuthRoute(route: '/login', reason: 'Not logged in');
    }

    final isOffline = ConnectivityService.instance.isOffline;

    // Ensure Firestore user document exists (skip network call when offline)
    if (fbUser != null && !isOffline) {
      try {
        await maybeCreateUser(fbUser).timeout(const Duration(seconds: 4));
      } catch (_) {}
    }

    // Read fresh profile from Firestore (with instant local cache fallback when offline)
    final user = await _profileService.getCurrentUserProfile();
    if (user != null) {
      currentUserDocument = user;
    }
    if (user != null && user.snapshotData['suspended'] == true) {
      return AuthRoute(
        route: '/account-suspended',
        reason: 'Account suspended',
        extra: {'suspensionReason': user.snapshotData['suspension_reason'] ?? ''},
      );
    }

    final role = user?.role ?? _authService.currentUserRole;
    var hasUploadedPlace = isPlaceOwnerRecord(user);

    // 1. Admin role (canonical 'admin' + legacy 'superAdmin' root compatibility)
    if (role == 'admin' || role == 'superAdmin') {
      return AuthRoute(
        route: '/admin-dashboard',
        reason: 'Admin user',
      );
    }

    // 2. Mandatory Email Confirmation on ANY account registration (Customer,
    // Google, or Place Owner). Reload once if online & local state still shows unverified.
    var emailConfirmed = _verificationService.isEmailConfirmed(user);
    if (!emailConfirmed && !isOffline) {
      emailConfirmed = await _verificationService.checkEmailVerified();
    }
    if (!emailConfirmed) {
      return AuthRoute(
        route: '/verify-account',
        reason: 'Email confirmation required',
      );
    }

    // 3. Place Owner role ('businessOwner' or any owner who uploaded a place via
    // Google or normal email account). Also self-heals if businesses/{id} exists
    // for this ownerId even when users/{uid} had not synced business_application_id.
    BusinessesRecord? existingBusiness;
    if (!hasUploadedPlace && role != 'businessOwner' && !isOffline) {
      try {
        existingBusiness = await _businessService.getCurrentUserBusiness();
        if (existingBusiness != null) {
          hasUploadedPlace = true;
          final uid = _authService.currentUserUid;
          if (uid.isNotEmpty) {
            try {
              final userRef = UsersRecord.collection.doc(uid);
              await userRef.update({
                'business_application_id': existingBusiness.reference.id,
                'has_uploaded_place': true,
                'updated_time': FieldValue.serverTimestamp(),
              });
              currentUserDocument = await UsersRecord.getDocumentOnce(userRef);
            } catch (_) {}
          }
        }
      } catch (_) {}
    }

    if (role == 'businessOwner' || hasUploadedPlace) {
      if (isOffline) {
        return AuthRoute(
          route: '/business-admin',
          reason: 'Place owner dashboard (offline cache)',
        );
      }
      final business =
          existingBusiness ?? await _businessService.getCurrentUserBusiness();
      if (business == null && !hasUploadedPlace) {
        return AuthRoute(
          route: '/business-registration',
          reason: 'Place owner without uploaded place yet',
        );
      }
      return AuthRoute(
        route: '/business-admin',
        reason: 'Place owner dashboard',
      );
    }

    // 4. Mandatory Personal Profile Completion before opening HomeDashboard
    // (Full Name, Egyptian Phone, Gender, Birth Date, Governorate, Address, Mobility)
    if (user == null && isOffline) {
      // Allow returning offline user to browse cached Home when local profile cache is cold
      return AuthRoute(
        route: '/home',
        reason: 'Returning user offline with cold profile cache',
      );
    }
    if (user == null || !_profileService.isProfileComplete(user)) {
      final missingFields = _profileService.getMissingFields(user);
      return AuthRoute(
        route: '/complete-profile',
        reason: 'Incomplete personal profile',
        extra: {'missingFields': missingFields},
      );
    }

    return AuthRoute(
      route: '/home',
      reason: 'Regular user email verified & personal profile complete',
    );
  }

  /// Upper bound for resolving the post-login destination. Each Firestore
  /// call inside [determineRoute] has its own short timeout, but several run
  /// in sequence; this cap guarantees the user never waits on a spinner or the
  /// launch splash for longer than this on a slow or blocked network.
  static const Duration routeResolutionTimeout = Duration(seconds: 12);

  /// Resolves [determineRoute] with an overall timeout. On failure it falls
  /// back to Home (the user is authenticated; Home and Firestore rules still
  /// enforce role and verification checks) instead of hanging forever.
  Future<AuthRoute> _resolveRouteSafely() async {
    try {
      return await determineRoute().timeout(routeResolutionTimeout);
    } catch (e) {
      debugPrint('AuthRouter.determineRoute failed, falling back to home: $e');
      if (!_authService.isLoggedIn &&
          FirebaseAuth.instance.currentUser == null) {
        return AuthRoute(route: '/login', reason: 'Route resolution failed');
      }
      return AuthRoute(route: '/home', reason: 'Route resolution failed: $e');
    }
  }

  /// Navigate to the appropriate route after login
  Future<void> navigateAfterLogin(BuildContext context) async {
    final route = await _resolveRouteSafely();
    if (!context.mounted) return;
    _navigate(context, route);
  }

  /// Navigate to the appropriate route after registration
  Future<void> navigateAfterRegistration(BuildContext context) async {
    final route = await _resolveRouteSafely();
    if (!context.mounted) return;
    _navigate(context, route);
  }

  /// Navigate after social login (Google, Apple)
  Future<void> navigateAfterSocialLogin(BuildContext context) async {
    // Ensure Firestore profile doc exists first
    final fbUser = FirebaseAuth.instance.currentUser;
    if (fbUser != null) {
      try {
        await maybeCreateUser(fbUser).timeout(const Duration(seconds: 8));
      } catch (e) {
        debugPrint('maybeCreateUser after social login skipped: $e');
      }
    }
    if (!context.mounted) return;
    final route = await _resolveRouteSafely();
    if (!context.mounted) return;
    _navigate(context, route);
  }

  /// Navigate after business registration submission
  Future<void> navigateAfterBusinessRegistration(BuildContext context) async {
    final route = AuthRoute(
      route: '/business-application-status',
      reason: 'Business application submitted',
      extra: {'status': BusinessApplicationStatus.pending},
    );
    _navigate(context, route);
  }

  /// Navigate after password reset
  Future<void> navigateAfterPasswordReset(BuildContext context) async {
    final route = AuthRoute(
      route: '/login',
      reason: 'Password reset complete',
      extra: {'showSuccess': true},
    );
    _navigate(context, route);
  }

  /// Navigate after email verification
  Future<void> navigateAfterEmailVerification(BuildContext context) async {
    final route = await _resolveRouteSafely();
    if (!context.mounted) return;
    _navigate(context, route);
  }

  /// Navigate after phone verification
  Future<void> navigateAfterPhoneVerification(BuildContext context) async {
    final route = await _resolveRouteSafely();
    if (!context.mounted) return;
    _navigate(context, route);
  }

  /// Navigate to business registration entry
  void navigateToBusinessRegistration(BuildContext context) {
    context.pushNamed(BusinessRegistrationWidget.routeName);
  }

  /// Navigate to login screen
  void navigateToLogin(BuildContext context) {
    context.goNamed(AuthenticationWidget.routeName);
  }

  /// Navigate to customer registration
  void navigateToCustomerRegistration(BuildContext context) {
    context.pushNamed(RegistrationStep1Widget.routeName);
  }

  /// Navigate to forgot password
  void navigateToForgotPassword(BuildContext context) {
    context.pushNamed(ForgotPasswordWidget.routeName);
  }

  /// Navigate to complete profile
  void navigateToCompleteProfile(BuildContext context, {List<String>? missingFields}) {
    context.pushNamed(
      CompleteProfileWidget.routeName,
      extra: {'missingFields': missingFields},
    );
  }

  /// Navigate to verify account
  void navigateToVerifyAccount(BuildContext context, {VerificationStatus? status}) {
    context.pushNamed(
      VerifyAccountWidget.routeName,
      extra: {'verificationStatus': status},
    );
  }

  /// Navigate to business application status
  void navigateToBusinessApplicationStatus(BuildContext context) {
    context.pushNamed(BusinessApplicationStatusWidget.routeName);
  }

  /// Returns true when [location] is a safe, shareable deep-link destination
  /// that should be honored once auth gates (verification/profile) complete.
  static bool isAllowedDeepLinkRedirect(String? location) {
    if (location == null) return false;
    final trimmed = location.trim();
    if (!trimmed.startsWith('/')) return false;
    return trimmed.startsWith('/place/') ||
        trimmed.startsWith('/place-details');
  }

  void _navigate(BuildContext context, AuthRoute route) {
    const postAuthLandingRoutes = <String>{
      '/home',
      '/admin-dashboard',
      '/business-admin',
    };
    const intermediateAuthGates = <String>{
      '/verify-account',
      '/complete-profile',
    };

    if (postAuthLandingRoutes.contains(route.route) &&
        AppStateNotifier.instance.hasRedirect()) {
      final pending = AppStateNotifier.instance.getRedirectLocation();
      AppStateNotifier.instance.clearRedirectLocation();
      if (isAllowedDeepLinkRedirect(pending)) {
        context.go(pending);
        return;
      }
    }

    // Preserve a pending deep link while the user completes email verification
    // or profile completion; clear stale redirects for all other destinations.
    if (!intermediateAuthGates.contains(route.route)) {
      AppStateNotifier.instance.clearRedirectLocation();
    }

    if (route.extra != null) {
      context.goNamed(
        _getRouteName(route.route),
        extra: route.extra,
      );
    } else {
      context.goNamed(_getRouteName(route.route));
    }
  }

  String _getRouteName(String path) {
    // Map paths to route names
    switch (path) {
      case '/login':
        return AuthenticationWidget.routeName;
      case '/home':
        return HomeDashboardWidget.routeName;
      case '/admin-dashboard':
        return AdminDashboardPage.routeName;
      case '/business-admin':
        return BusinessAdminDashboardWidget.routeName;
      case '/business-registration':
        return BusinessRegistrationWidget.routeName;
      case '/business-application-status':
        return BusinessApplicationStatusWidget.routeName;
      case '/complete-profile':
        return CompleteProfileWidget.routeName;
      case '/verify-account':
        return VerifyAccountWidget.routeName;
      case '/account-suspended':
        return AccountSuspendedWidget.routeName;
      default:
        return HomeDashboardWidget.routeName;
    }
  }
}

/// Auth route result
class AuthRoute {
  final String route;
  final String reason;
  final Map<String, dynamic>? extra;

  AuthRoute({
    required this.route,
    required this.reason,
    this.extra,
  });

  @override
  String toString() => 'AuthRoute(route: $route, reason: $reason, extra: $extra)';
}

/// Extension for easy access to auth router
extension AuthRouterExtension on BuildContext {
  AuthRouter get authRouter => AuthRouter.instance;

  Future<void> navigateAfterLogin() async {
    await authRouter.navigateAfterLogin(this);
  }

  Future<void> navigateAfterRegistration() async {
    await authRouter.navigateAfterRegistration(this);
  }

  Future<void> navigateAfterSocialLogin() async {
    await authRouter.navigateAfterSocialLogin(this);
  }

  Future<void> navigateAfterBusinessRegistration() async {
    await authRouter.navigateAfterBusinessRegistration(this);
  }

  Future<void> navigateAfterPasswordReset() async {
    await authRouter.navigateAfterPasswordReset(this);
  }

  Future<void> navigateAfterEmailVerification() async {
    await authRouter.navigateAfterEmailVerification(this);
  }

  Future<void> navigateAfterPhoneVerification() async {
    await authRouter.navigateAfterPhoneVerification(this);
  }

  void navigateToBusinessRegistration() {
    authRouter.navigateToBusinessRegistration(this);
  }

  void navigateToLogin() {
    authRouter.navigateToLogin(this);
  }

  void navigateToCustomerRegistration() {
    authRouter.navigateToCustomerRegistration(this);
  }

  void navigateToForgotPassword() {
    authRouter.navigateToForgotPassword(this);
  }

  void navigateToCompleteProfile({List<String>? missingFields}) {
    authRouter.navigateToCompleteProfile(this, missingFields: missingFields);
  }

  void navigateToVerifyAccount({VerificationStatus? status}) {
    authRouter.navigateToVerifyAccount(this, status: status);
  }

  void navigateToBusinessApplicationStatus() {
    authRouter.navigateToBusinessApplicationStatus(this);
  }
}