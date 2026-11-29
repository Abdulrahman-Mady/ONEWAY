import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// google_sign_in 7 requires a single `initialize()` call before use.
/// On Android the web (server) client ID is read automatically from the
/// `default_web_client_id` resource generated from google-services.json.
Future<void>? _initialization;

Future<void> _ensureGoogleSignInInitialized() =>
    _initialization ??= GoogleSignIn.instance.initialize().catchError(
      (Object error) {
        // Allow a later retry if initialization failed (e.g. no Play services).
        _initialization = null;
        throw error;
      },
    );

/// Signs in with Google and returns the Firebase credential, or `null` when
/// the user cancels the account picker.
Future<UserCredential?> googleSignInFunc() async {
  if (kIsWeb) {
    return FirebaseAuth.instance.signInWithPopup(GoogleAuthProvider());
  }

  await _ensureGoogleSignInInitialized();
  final signIn = GoogleSignIn.instance;

  // Always show the account chooser so users can switch Google accounts.
  try {
    await signIn.signOut();
  } catch (_) {}

  final GoogleSignInAccount account;
  try {
    account = await signIn.authenticate(scopeHint: const ['email', 'profile']);
  } on GoogleSignInException catch (e) {
    if (e.code == GoogleSignInExceptionCode.canceled ||
        e.code == GoogleSignInExceptionCode.interrupted) {
      return null;
    }
    rethrow;
  }

  final idToken = account.authentication.idToken;
  if (idToken == null || idToken.isEmpty) {
    throw FirebaseAuthException(
      code: 'missing-google-id-token',
      message: 'Google did not return an ID token.',
    );
  }
  final credential = GoogleAuthProvider.credential(idToken: idToken);
  return FirebaseAuth.instance.signInWithCredential(credential);
}

Future<void> signOutWithGoogle() async {
  if (kIsWeb) return;
  try {
    await _ensureGoogleSignInInitialized();
    await GoogleSignIn.instance.signOut();
  } catch (_) {}
}
